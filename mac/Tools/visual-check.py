#!/usr/bin/env python3
"""CPU-only CapeRain visual regression from existing PNGs and native benchmark records.

Run from storm-villa with Python 3.9+, Pillow and NumPy. No build or capture is
performed. See visual-check.md for evidence limits, thresholds and invocation.
`--self-test` runs the synthetic-fixture regression suite in a temp directory.
Optional walk-video decoding prefers FFmpeg >= 5.1 (-fps_mode passthrough) and
falls back to -vsync 0 for older releases; a missing or incompatible decoder is
reported as a coverage gap, not a data error.
"""
import argparse
import csv
import hashlib
import html
import json
import math
import os
import re
import select
import shutil
import subprocess
import sys
import tempfile
import time
from collections import Counter
from datetime import datetime
from pathlib import Path
from urllib.parse import quote

try:
    import numpy as np
    from PIL import Image
except ImportError:
    sys.exit("visual-check needs Python 3.9+, NumPy and Pillow")

ROOT = Path(__file__).resolve().parents[2]
PROOF = ROOT / "mac/Proof"
# Canonical views from docs/VALIDATION.md. A complete `lenses` capture has all
# 26. Without --views every captured view is checked and views that are absent
# are reported as uncovered gaps; nothing is silently dropped.
DAY = ("1 2 3 4 6 9 20 19 approach courtGlass poolRake poolDown insideSea entrySea "
       "wood pillow stone stairs dew orchid border palm fig 5 16 bluff").split()
NIGHT = ["1", "4"]
FFMPEG_MIN = (5, 1)
# The previous renderer's fixed wind vector was (0.902, -0.431).
WEATHER = {"rain": ("RAIN", 1), "wind": ("WIND", .92), "windAngle": ("ANGLE", -25.53973),
           "clouds": ("CLOUDS", .87), "swell": ("SWELL", 1), "mist": ("MIST", 1),
           "hour": ("HOUR", 18.5), "daylight": ("DAYLIGHT", 1), "lamplight": ("LIGHT", 1)}
POSE = {"position": .001, "yaw": .0001, "pitch": .0001, "roll": .0001, "zoom": .0001,
        "verticalFovDegrees": .01, "viewProjection": .001}
CAMERA = ("x_m", "y_m", "z_m", "yaw_rad", "pitch_rad", "roll_rad", "zoom", "vfov_rad")
# Region coordinates come from the 1920 × 1080 proof, without resampling the captures.
REGIONS = {
    "1": {"low_cloud": (36, 158, 488, 285), "sea": (56, 430, 461, 575),
          "pool": (640, 826, 1050, 980), "roof_edge": (1340, 171, 1830, 239)},
    "2": {"pool": (205, 720, 975, 1005)},
    "3": {"shore": (86, 488, 1060, 571)},
    "stone": {"table": (714, 560, 1245, 735)},
    "approach": {"wet_landing": (616, 303, 1226, 378), "steps": (638, 434, 1174, 764),
                 "near_slab": (658, 927, 1010, 1054), "reflected_lamp": (1515, 818, 1614, 1009)},
    "poolDown": {"tiles": (662, 126, 1445, 412)},
    "poolRake": {"reflection": (684, 554, 1270, 872)},
}
# Foreground leaf ROIs, defined in the same 1920 x 1080 proof space as REGIONS.
# 064 is the fg_right leaf patch; its target values must be measured after
# resampling the target to the capture resolution (see TARGET-ANALYSIS.md).
LEAF_REGIONS = {
    "1": {"fg_left": (0, 760, 760, 1080),
          "fg_right_064": (1368, 852, 1742, 978)},
}
ISSUES = (OSError, ValueError, KeyError, IndexError, TypeError, OverflowError, csv.Error,
          Image.DecompressionBombError)
LIMITS = [
    "曝光和边缘均采自输出 PNG。无法据此推断物理照度、材质参数、HDR 或具体 Shader 成因。",
    "低纹理、阴影和构图变化仅为复核线索。资源完整性、穿模、遮雨及反射正确性需另验。",
    "构建标记只确认记录相互一致。未验应用代码签名，未记录的相机、随机种子和天气项无法核实。",
    "漫游检查点无法代表连续帧。视频仅筛查较大突变，细小闪烁优先检查原尺寸 STEPS 序列。",
    "性能来自既有离屏同步测量。视频帧率、CPU 图像处理速度和实际游玩帧率互不等价。",
]


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def load(path):
    obj = json.loads(path.read_text(encoding="utf-8"))
    require(isinstance(obj, dict), f"{path} 应为对象")
    return obj


def infer_role(folder, meta=None):
    """Role of a single capture directory from its name, then from recorded daylight."""
    if folder.name in ("lenses", "night", "frozen"):
        return folder.name
    if folder.name == "baseline":
        return "lenses"
    if isinstance(meta, dict):
        weather = meta.get("weather") if isinstance(meta.get("weather"), dict) else {}
        options = meta.get("options") if isinstance(meta.get("options"), dict) else {}
        daylight = weather.get("daylight", options.get("DAYLIGHT"))
        try:
            if daylight is not None and float(daylight) < .5:
                return "night"
        except (TypeError, ValueError):
            pass
    return "lenses"


def previous_build(candidate):
    """Select one older verified build, never one predecessor per view or by directory mtime.

    Corrupt, unmarked or ambiguous older builds are skipped with a note instead of
    aborting the automatic baseline; pass --baseline to choose explicitly.
    """
    notes = []
    direct = (candidate/"capture.json").is_file()
    root = candidate.parent if direct and re.fullmatch(r"cr-[a-f0-9]{16}", candidate.parent.name) else candidate
    if direct:
        anchor = candidate/"capture.json"
        try:
            anchor_group = infer_role(candidate, load(anchor))
        except ISSUES:
            anchor_group = "lenses"
    else:
        anchor_group, anchor = next(
            ((g, root/g/"capture.json") for g in ("lenses", "night", "frozen")
             if (root/g/"capture.json").is_file()), ("lenses", root/"lenses/capture.json"))
        if not anchor.is_file():
            return None, notes

    def created(meta):
        instant = datetime.fromisoformat(meta["created"].replace("Z", "+00:00"))
        require(instant.tzinfo is not None, "拍摄时间缺少时区")
        return instant

    current = load(anchor)
    cutoff = created(current)
    current_build = current.get("build")
    # A standalone development capture may live outside mac/Proof.
    pool = root.parent
    if pool != PROOF and not any(pool.glob("cr-*")):
        if PROOF.is_dir():
            notes.append(f"同级目录没有其他构建，改在 {PROOF} 中查找旧构建")
            pool = PROOF
        else:
            return None, notes
    eligible = []
    for folder in sorted(pool.glob("cr-*")):
        if not folder.is_dir() or folder == root or folder.name == current_build:
            continue
        if not re.fullmatch(r"cr-[a-f0-9]{16}", folder.name):
            continue
        path = folder/anchor_group/"capture.json"
        if not path.is_file():
            continue
        try:
            meta = load(path)
            instant = created(meta)
            if instant >= cutoff:
                continue
            stamp = path.parent/"verified-build.txt"
            if not stamp.is_file():
                notes.append(f"跳过旧构建 {folder.name}: 缺少 verified-build.txt")
                continue
            if stamp.read_text(encoding="utf-8").strip() != meta.get("build") or meta.get("build") != folder.name:
                notes.append(f"跳过旧构建 {folder.name}: 构建标记与目录或记录不一致")
                continue
            eligible.append((instant, folder))
        except ISSUES as exc:
            notes.append(f"跳过旧构建 {folder.name}: {type(exc).__name__} {exc}")
    eligible.sort(reverse=True)
    if len(eligible) > 1:
        if eligible[0][0] == eligible[1][0]:
            notes.append("最近两组旧构建拍摄时间相同，无法自动选择，请用 --baseline 指定")
            return None, notes
    return (eligible[0][1] if eligible else None), notes


def local(folder, filename):
    require(isinstance(filename, str) and filename not in ("", ".", "..")
            and Path(filename).name == filename, f"非法文件名 {filename!r}")
    return folder / filename


def rows(path):
    with path.open(encoding="utf-8-sig", newline="") as f:
        return list(csv.DictReader(f))


def number(x):
    n = float(x)
    require(math.isfinite(n), "出现非有限数值")
    return n


def close(a, b, tol=1e-5):
    if isinstance(a, (list, tuple)) and isinstance(b, (list, tuple)):
        return len(a) == len(b) and all(close(x, y, tol) for x, y in zip(a, b))
    if isinstance(a, (float, int)) and isinstance(b, (float, int)):
        return abs(number(a) - number(b)) <= tol
    return a == b


def changes(a, b):
    return sorted(k for k in a.keys() | b.keys() if not close(a.get(k), b.get(k)))


def pose_diff(a, b):
    if not a or not b:
        return None
    return [k for k, threshold in POSE.items() if not close(a[k], b[k], threshold)]


def settings(m):
    """Normalize legacy command defaults, preserving controls absent from older builds."""
    opts = m.get("options", {})
    require(all(isinstance(m.get(key, {}), dict) for key in ("options", "weather", "poses")),
            "options、weather 和 poses 必须是对象")
    config = {k: m[k] for k in ("gpu", "width", "height", "quality", "samples")}
    config.update(scale=number(m.get("scale", opts.get("SCALE", 1))),
                  time=number(opts.get("TIME", 4.735)), dt=number(opts.get("DT", .016)),
                  exposure=number(opts.get("EV", 1)), freeze=number(opts.get("FREEZE", 0)),
                  fov=number(opts.get("FOV", 55.2)))
    for key, short, dim in (("width", "W", "inputWidth"), ("height", "H", "inputHeight")):
        n = m[key]
        require(isinstance(n, int) and 16 <= n <= 8192 and int(opts.get(short, n)) == n, f"{key} 非法")
        expected = math.floor(n * config["scale"] + .5)
        config[dim] = m.get(dim, expected)
        require(config[dim] == expected, f"{dim} 与缩放系数不符")
    require(m["width"] * m["height"] <= 34_000_000 and .5 <= config["scale"] <= 1, "尺寸或缩放越界")
    require(m["quality"] in range(4) and int(opts.get("LEVEL", m["quality"])) == m["quality"], "画质不符")
    require(isinstance(m["samples"], int) and m["samples"] > 0 and
            int(opts.get("N", m["samples"])) == m["samples"], "采样数不符")
    require(config["freeze"] in (0, 1) and config["dt"] >= 0, "时间参数不符")
    require(close(config["scale"], number(opts.get("SCALE", config["scale"]))), "缩放不符")
    require(str(opts.get("JPG", 0)) != "1", "只支持 PNG")
    for key, (option, fallback) in WEATHER.items():
        x = m.get("weather", {}).get(key, opts.get(option, fallback))
        config[key] = number(x) if x is not None else None
        if option in opts:
            require(close(config[key], number(opts[option]), 1e-4), f"{key} 记录与环境参数不符")
    for k in ("SEED", "LIGHTNING"):
        config[k] = opts.get(k, m.get(k.lower()))
    return config


def check_pose(pose):
    for name in POSE:
        raw = pose[name]
        values = raw if name in ("viewProjection", "position") else [raw]
        require(len(values) == {"position": 3, "viewProjection": 16}.get(name, 1)
                and all(math.isfinite(number(x)) for x in values), f"相机字段异常 {name}")
    require(pose["zoom"] > 0 and 0 < pose["verticalFovDegrees"] < 180, "相机视场非法")


def read_png(path, meta):
    with Image.open(path) as im:
        require(im.format == "PNG" and im.size == (meta["width"], meta["height"]), f"PNG 尺寸或格式错误 {path}")
        return np.asarray(im.convert("RGB"))


def luma(rgb):
    return rgb.astype(np.float32) @ np.array([.2126, .7152, .0722], dtype=np.float32)


def grid(y):
    """Native pixels, fixed 16 × 9 regions. Ignore at most one partial outer row/column."""
    h, w = y.shape
    a, b = h // 9, w // 16
    return y[:a * 9, :b * 16].reshape(9, a, 16, b).mean(axis=(1, 3))


def texture(y):
    c = y[1:-1, 1:-1]
    four = y[1:-1, :-2], y[1:-1, 2:], y[:-2, 1:-1], y[2:, 1:-1]
    grad = np.maximum(abs(c-four[0]), abs(c-four[2]))
    residual = abs(c - .25 * sum(four))
    peaks = c > np.maximum.reduce(four) + 12
    return grad, residual, peaks


def metrics(rgb):
    y = luma(rgb)
    grad, residual, peaks = texture(y)
    r, g, b = rgb.transpose(2, 0, 1)
    p01, p50, p95, p99 = np.percentile(y, [1, 50, 95, 99])
    data = dict(mean=y.mean(), p01=p01, p50=p50, p95=p95, p99=p99, sd=y.std(),
                near_black_pct=100*(y < 4).mean(), clipped_pct=100*(y >= 250).mean(),
                magenta_pct=100*((r > 205) & (g < 40) & (b > 180)).mean(),
                chroma=np.ptp(rgb, axis=2).mean(), edge_pct=100*(grad > 16).mean(),
                texture=residual.mean(), peak_pct=100*peaks.mean(), gradient=grad.mean())
    tiles = dict(light=grid(y), detail=grid(residual), darkness=grid((y < 8).astype(np.float32)))
    return {k: float(v) for k, v in data.items()}, tiles


def absolute(m, night=False):
    alerts = []
    if m["p95"] < 5 or m["near_black_pct"] > 98:
        alerts.append(("error", "黑屏或接近全黑"))
    if m["clipped_pct"] > 93 or m["p01"] > 247:
        alerts.append(("error", "画面接近全白"))
    if m["sd"] < 1.2:
        alerts.append(("error", "画面近乎单色"))
    if m["magenta_pct"] > .015:
        alerts.append(("warn", f"疑似缺失材质的洋红色块 {m['magenta_pct']:.3f}%"))
    if m["near_black_pct"] > (32 if night else 15) or m["clipped_pct"] > 5:
        alerts.append(("warn", "大面积压黑或高光截断"))
    return alerts


def correlate(a, b):
    x = a.astype(np.float64) - a.mean()
    y = b.astype(np.float64) - b.mean()
    denom = np.linalg.norm(x) * np.linalg.norm(y)
    return float(np.clip((x*y).sum() / denom, -1, 1)) if denom > 1e-9 else None


def local_contrast(patch, k=3):
    light = luma(patch)
    if light.shape[0] < 2 * k + 3 or light.shape[1] < 2 * k + 3:
        return 0.0
    mean = np.zeros_like(light)
    for dy in range(-k, k + 1):
        for dx in range(-k, k + 1):
            mean += np.roll(np.roll(light, dy, 0), dx, 1)
    mean /= (2 * k + 1) ** 2
    return float((light[k:-k, k:-k] - mean[k:-k, k:-k]).std())


def leaf_metrics(label, image):
    """Leaf colour/shading proxies for target ROIs 064/fg_left/fg_right."""
    group, view = label.split("/", 1)
    h, w = image.shape[:2]
    if view not in LEAF_REGIONS or abs(w / h - 16 / 9) > .01:
        return {}
    out = {}
    for key, (x, y, right, bottom) in LEAF_REGIONS[view].items():
        box = [round(x * w / 1920), round(y * h / 1080), round(right * w / 1920), round(bottom * h / 1080)]
        patch = image[box[1]:box[3], box[0]:box[2]]
        if min(patch.shape[:2]) < 8:
            continue
        light = luma(patch)
        red, green, blue = patch.transpose(2, 0, 1)
        rgb = patch.reshape(-1, 3).astype(np.float32).mean(axis=0)
        out[key] = dict(box=box, p50=float(np.percentile(light, 50)), p95=float(np.percentile(light, 95)),
                        sep=float(np.percentile(light, 95) - np.percentile(light, 50)),
                        contrast=local_contrast(patch),
                        gt70_pct=float(100 * (light > 70).mean()), gt90_pct=float(100 * (light > 90).mean()),
                        sat=float((patch.max(2) - patch.min(2)).mean()),
                        green_pct=float(100 * ((green > red) & (green > blue)).mean()),
                        mean_rgb=[float(x) for x in rgb])
    return out


def region_metrics(label, image):
    group, view = label.split("/", 1)
    h, w = image.shape[:2]
    out = {}
    if group == "walk" or abs(w/h-16/9) > .01:
        return out
    for key, (x, y, right, bottom) in REGIONS.get(view, {}).items():
        box = [round(x*w/1920), round(y*h/1080), round(right*w/1920), round(bottom*h/1080)]
        patch = image[box[1]:box[3], box[0]:box[2]]
        if min(patch.shape[:2]) < 5:
            continue
        light = luma(patch)
        grad, detail, peak = texture(light)
        red, green, blue = patch.transpose(2, 0, 1)
        warm = (red > 95) & (red > 1.2*blue) & (red > 1.06*green)
        out[key] = dict(box=box, mean=float(light.mean()), p95=float(np.percentile(light, 95)),
                        gradient=float(grad.mean()), texture=float(detail.mean()),
                        warm_pct=float(100*warm.mean()), peak_pct=float(100*peak.mean()))
    return out


def relative(a, b, old, new):
    """Heuristic warnings on like-for-like views. A change can be intentional."""
    notices = []
    delta = {k: b[k]-a[k] for k in a}
    delta["tile_mae"] = float(abs(new["light"] - old["light"]).mean())
    delta["tile_corr"] = correlate(old["light"], new["light"])
    delta["detail_corr"] = correlate(old["detail"], new["detail"])
    if abs(delta["mean"]) > max(9, .22*a["mean"]) or abs(delta["p95"]) > 40:
        notices.append("整体曝光明显变化")
    if delta["near_black_pct"] > 3 or delta["clipped_pct"] > 1:
        notices.append("压黑或高光截断区域增加")
    if b["chroma"] < a["chroma"]*.48 and a["chroma"] > 6:
        notices.append("画面色彩明显丢失")
    if a["gradient"] > 1 and not .55 <= b["gradient"]/a["gradient"] <= 1.8:
        notices.append("边缘强度突变，检查模糊或锐化")
    if delta["peak_pct"] > max(.5, a["peak_pct"]):
        notices.append("孤立亮点增加，检查水面与高光")
    if delta["tile_corr"] is not None and delta["tile_corr"] < .52:
        notices.append("构图相关性低，核对相机与场景遮挡")
    old_detail = old["detail"]
    masks = {"lost_detail": (old_detail > .9) & (new["detail"] < old_detail*.28),
             "darkened": (new["darkness"]-old["darkness"]) > .6}
    for key, mask in masks.items():
        # Locations are one-based (column,row) on the native analysis grid.
        cells = [[int(x)+1, int(y)+1] for y, x in np.argwhere(mask)]
        delta[key] = cells
        if len(cells) >= 3:
            label = "纹理细节减少" if key == "lost_detail" else "新增重阴影或遮挡"
            notices.append(f"{len(cells)} 个区域{label}，先核对 {cells[:3]}")
    return delta, notices


def temporal(frames):
    """Stream native fixed-camera frames, retaining only a three-frame window."""
    prev = diff = lo = hi = None
    n = 0
    max_jump = max_reversal = max_global = 0.
    peak_frame = 0
    for n, pix in enumerate(frames, 1):
        if lo is None:
            lo, hi = pix.copy(), pix.copy()
        np.minimum(lo, pix, out=lo)
        np.maximum(hi, pix, out=hi)
        now = luma(pix)
        if prev is not None:
            d = now-prev
            if abs(float(d.mean())) > max_global:
                max_global, peak_frame = abs(float(d.mean())), n
            max_jump = max(max_jump, float(abs(d).mean()))
            if diff is not None:
                flip = ((d > 24) & (diff < -24)) | ((d < -24) & (diff > 24))
                max_reversal = max(max_reversal, float(100*flip.mean()))
            diff = d
        prev = now
    require(n >= 2, "序列至少需要两帧")
    span = (hi-lo).max(axis=2)
    return dict(frames=n, peak_mean_jump=max_global, peak_frame=peak_frame,
                peak_mae=max_jump, peak_reversal_pct=max_reversal if n > 2 else None,
                range_over2_pct=float(100*(span > 2).mean()), max_range=int(span.max()))


class Review:
    def __init__(self, args):
        self.args = args
        self.findings, self.images, self.sequences = [], [], []
        self.inputs, self.sources, self.builds = {}, {}, {}
        self.walk, self.perf = {}, {}

    def add(self, level, stage, message):
        self.findings.append(dict(level=level, stage=stage, message=str(message)))

    def guarded(self, stage, fn, *args, **kwargs):
        try:
            return fn(*args, **kwargs)
        except ISSUES as exc:
            self.add("error", stage, f"{type(exc).__name__} {exc}")

    def track(self, path):
        name = str(path)
        if name not in self.inputs:
            self.inputs[name] = digest(path)
        return self.inputs[name]

    def register(self, root, path, m, *, adapter=False):
        build = m["build"]
        require(isinstance(build, str) and build, f"缺构建编号 {path}")
        note = "开发记录" if build == "development" else "记录中的构建号"
        expected = root.name if re.fullmatch(r"cr-[\da-f]{16}", root.name) else build
        require(build == expected and build == self.builds.setdefault(str(root), build),
                f"{path} 混用构建 {build}，目录或同组记录不符")
        package = root/"build.json"
        if package.is_file():
            self.track(package)
            require(load(package)["id"] == build, f"{package} 与记录的构建标识不同")
        # Every non-development record (captures, walk, performance) must carry
        # the build stamp written by review.sh / benchmark.sh. A `baseline/`
        # supplement may inherit the build root's stamp because it shares the
        # same build directory.
        candidates = [path.parent / "verified-build.txt"]
        if path.parent.name == "baseline":
            candidates.append(root / "verified-build.txt")
        stamp = next((s for s in candidates if s.is_file()), None)
        if stamp is not None:
            require(stamp.read_text(encoding="utf-8").strip() == build, f"{stamp} 构建号不符")
            self.track(stamp)
            note = "已核对 verified-build.txt"
        elif build != "development":
            raise ValueError(f"缺少构建标记 {candidates[0]}；请通过 review.sh / benchmark.sh 采集或重新生成标记")
        if adapter:
            note = "补拍相机适配器 · " + note
        self.track(path)
        self.sources[str(path)] = dict(build=build, evidence=note, created=m.get("created"))

    def role_of(self, folder, meta):
        """--group only overrides the candidate's own single capture directory."""
        if folder == self.args.candidate and self.args.group:
            return self.args.group
        return infer_role(folder, meta)

    def captures(self, root, group, *, direct_role=None):
        """Read one group of captures.

        A direct capture directory is matched by its own role (directory name,
        recorded daylight or --group for the candidate). Passing direct_role=None
        accepts any direct directory, which is used for --sequence captures.
        """
        if root is None:
            return {}
        direct = (root/"capture.json").is_file()
        if direct:
            role = self.role_of(root, load(root/"capture.json"))
            folders = [root] if direct_role is None or role == direct_role else []
        else:
            folders = [root/group]
            if group == "lenses" and (root/"baseline/capture.json").is_file():
                folders.append(root/"baseline")
        result = {}
        for p in folders:
            path = p/"capture.json"
            if not path.exists():
                continue
            m = load(path)
            # Any build may carry a `baseline/` supplement; mark it by role.
            adapter = p.name == "baseline"
            self.register(root, path, m, adapter=adapter)
            config = settings(m)
            self.sources[str(path)].update(settings=config, driver=m.get("captureDriver"),
                                           weather=m.get("weather"), poses=m.get("poses"))
            angles = m["angles"]
            require(isinstance(angles, list) and angles and len(set(angles)) == len(angles),
                    f"{p} 机位清单为空或重复")
            for v in angles:
                require(isinstance(v, str) and re.fullmatch(r"[a-zA-Z0-9_-]+", v), f"非法机位 {v}")
                pose = m.get("poses", {}).get(v)
                if pose is not None:
                    check_pose(pose)
                elif "poses" in m:
                    self.add("gap", f"{group}/{v}", f"{path} 缺少该机位的位姿")
                if v not in result:
                    result[v] = dict(path=p/(v+".png"), meta=m, config=config, pose=pose)
        return result

    def image(self, label, entry, ref, mismatches, pose_status, *, expect_baseline=True):
        path, meta = entry["path"], entry["meta"]
        self.track(path)
        rgb = read_png(path, meta)
        data, tiles = metrics(rgb)
        for level, text in absolute(data, label.startswith("night/")):
            self.add(level, label, text)
        item = dict(view=label, file=str(path), pose=pose_status, current=data, regions=region_metrics(label, rgb),
                    leaves=leaf_metrics(label, rgb), comparison="unavailable", mismatches=mismatches)
        self.images.append(item)
        if not ref:
            if expect_baseline and self.args.baseline is not None:
                self.add("gap", label, "无同机位基线，仅检查当前截图")
            return
        old = ref["path"]
        self.track(old)
        if old == path:
            prior_rgb, previous, old_tiles = rgb, data, tiles
        else:
            prior_rgb = read_png(old, ref["meta"])
            previous, old_tiles = metrics(prior_rgb)
        item.update(reference=str(old), baseline=previous, baseline_regions=region_metrics(label, prior_rgb),
                    baseline_leaves=leaf_metrics(label, prior_rgb))
        if mismatches:
            item["comparison"] = "incompatible"
            self.add("warn", label, "不可直接比较，参数不同 " + "、".join(mismatches))
            return
        item["comparison"] = "matched" if pose_status == "verified" else "named-only"
        delta, notices = relative(previous, data, old_tiles, tiles)
        pixel_diff = abs(luma(rgb) - luma(prior_rgb))
        delta.update(pixel_mae=float(pixel_diff.mean()), changed8_pct=float(100*(pixel_diff > 8).mean()),
                     changed24_pct=float(100*(pixel_diff > 24).mean()))
        item["delta"] = delta
        for text in notices:
            self.add("warn", label, text)

    def fixed(self, group, subset):
        current = self.captures(self.args.candidate, group, direct_role=group)
        if not current:
            self.add("gap", group, "未提供该组截图")
            return
        before = self.captures(self.args.baseline, group, direct_role=group)
        canonical = NIGHT if group == "night" else DAY
        if subset:
            requested = list(subset)
            skipped = [v for v in current if v not in requested]
            if skipped:
                self.add("note", group, "已拍摄但未检查（--views 子集）: " + " ".join(skipped))
        else:
            # Check every captured view, including ones outside the canonical
            # list, and report canonical views that this capture has no image for.
            requested = [v for v in canonical if v in current] + [v for v in current if v not in canonical]
            uncovered = [v for v in canonical if v not in current]
            if uncovered:
                self.add("gap", group, f"本轮未拍摄 {len(uncovered)}/{len(canonical)} 个预期机位，"
                                       f"未覆盖: " + " ".join(uncovered))
        # A baseline that has no images for this group is reported once instead
        # of producing one gap per view. A direct baseline with another role
        # (for example an explicit .../night directory) lands here too.
        expect_baseline = True
        if self.args.baseline is not None and not before:
            self.add("gap", group, "基线无该组截图，仅检查当前截图")
            expect_baseline = False
        names_only = []
        for v in requested:
            key = group + "/" + v
            if v not in current:
                self.add("gap", key, "当前组未拍摄")
                continue
            now, old = current[v], before.get(v)
            differences, state = [], "unknown"
            if old:
                a, b = old["config"], now["config"]
                differences = changes(a, b)
                diff = pose_diff(old["pose"], now["pose"])
                if diff is None:
                    names_only.append(v)
                else:
                    state = "mismatch" if diff else "verified"
                    differences += ["pose."+k for k in diff]
            self.guarded(key, self.image, key, now, old, differences, state, expect_baseline=expect_baseline)
            if str(now["meta"]["options"].get("STEPS", 0)) == "1":
                self.guarded(key, self.sequence, key, now)
        if names_only:
            self.add("note", group, "缺少一侧完整位姿，仅按机位名称和已知参数对照 " + " ".join(names_only))

    def sequence(self, label, entry):
        path, m = entry["path"], entry["meta"]
        require(str(m["options"].get("STEPS")) == "1", f"{path} 未保存 STEPS=1 帧序列")
        def frames():
            for i in range(1, m["samples"] + 1):
                f = path.with_name(f"{path.stem}-{i:03d}.png")
                self.track(f)
                if i == m["samples"]:
                    require(self.track(f) == self.track(path), f"{label} 末帧与主图不一致")
                yield read_png(f, m)
        config = entry["config"]
        frozen = bool(config["freeze"] or not config["dt"])
        result = temporal(frames())
        self.sequences.append(dict(view=label, folder=str(path.parent), frozen=frozen,
                                   seconds=0 if frozen else config["dt"]*(m["samples"]-1), **result))
        if frozen:
            if result["range_over2_pct"] > .05 or result["max_range"] > 32:
                self.add("warn", label, "冻结帧仍有明显变化，检查随机采样和残留历史")
        elif result["peak_mean_jump"] > 12 or (result["peak_reversal_pct"] or 0) > 3:
            self.add("warn", label, "连续帧出现亮度突变或高频反转，检查闪电、波浪和画面闪烁")
        elif not result["max_range"] and m["samples"] > 3:
            self.add("warn", label, "动态测试帧完全相同，核对时间推进与天气开关")

    def extra_sequence(self, folder):
        stage = "frozen" if folder.name == "frozen" else str(folder)
        if not (folder/"capture.json").is_file():
            self.add("gap", stage, f"{folder} 缺少 capture.json，未检查冻结序列")
            return
        shots = self.captures(folder, None, direct_role=None)
        require(shots, f"{folder} 需要 capture.json")
        build = self.builds.get(str(self.args.candidate))
        if build is not None:
            require(self.builds.get(str(folder)) == build, f"额外序列与当前构建不同 {folder}")
        skipped = []
        for v, item in shots.items():
            if self.args.views and v not in self.args.views:
                skipped.append(v)
                continue
            label = f"{folder.name}/{v}"
            self.guarded(label, self.sequence, label, item)
        if skipped:
            self.add("note", folder.name, "已拍摄但未检查（--views 子集）: " + " ".join(skipped))

    def read_walk(self, root):
        if root is None:
            return None
        folder = root/"walk"
        path = folder/"walk.json"
        if not path.is_file():
            return None
        m = load(path)
        self.register(root, path, m)
        csv_path = local(folder, m["camera"])
        self.track(csv_path)
        data = rows(csv_path)
        n, hz = m["frames"], number(m["outputFramesPerSecond"])
        require(len(data) == n and n >= 2 and hz > 0 and abs(n/hz - m["durationSeconds"]) < .001,
                f"{folder} 帧数、帧率或时长不符")
        for i, row in enumerate(data):
            require(int(row["frame"]) == i and abs(number(row["pts_s"])-i/hz) < .001,
                    f"{folder} 帧号或时间戳错误 {i}")
        route = np.array([[number(row[k]) for k in (*CAMERA, "simulation_s")] for row in data])
        require(np.all(route[:, 6:8] > 0) and np.all(route[:, 7] < math.pi), "漫游视场或变焦非法")
        checkpoints = {}
        for c in m["checkpoints"]:
            i, filename = c["index"], c["png"]
            require(0 <= i < n and i not in checkpoints and filename == data[i]["png"] and
                    abs(number(c["seconds"])-i/hz) < .001, f"漫游检查点不匹配 {i}")
            checkpoints[i] = dict(path=local(folder, filename), meta=m)
        require(checkpoints and len(checkpoints) == sum(bool(row["png"]) for row in data),
                f"{folder} 缺少漫游检查点")
        return m, route, checkpoints

    def walk_checks(self):
        current = self.read_walk(self.args.candidate)
        if current is None:
            self.add("gap", "walk", "未提供漫游数据")
            return
        m, route, points = current
        before = self.read_walk(self.args.baseline)
        baseline_has_walk = before is not None
        if self.args.baseline is not None and not baseline_has_walk:
            self.add("gap", "walk", "基线无漫游数据，仅核对本轮轨迹与检查点")
        distances = np.linalg.norm(np.diff(route[:, :3], axis=0), axis=1)
        angles = abs(np.diff(np.unwrap(route[:, 3:6], axis=0), axis=0))
        self.walk.update(frames=len(route), checkpoints=len(points), peak_step_m=float(distances.max()),
                         peak_angle_deg=float(np.degrees(angles.max())), max_step_frame=int(distances.argmax()+1))
        if distances.max() > .35 or angles.max() > .2 or np.diff(route[:, 8]).min() < -.01:
            self.add("warn", "walk", "漫游相机或模拟时间突然跳变，检查转场和路径")
        mismatch, previous = [], {}
        if before:
            old, initial, previous = before
            def signature(meta):
                keys = ("gpu", "width", "height", "quality", "renderScale", "headBob", "exposure", "lightning",
                        "outputFramesPerSecond", "simulationStepSeconds", "ui", "frames")
                return {**{k: meta[k] for k in keys}, **meta["weather"]}
            mismatch = changes(signature(old), signature(m))
            if len(route) == len(initial):
                different = np.any(abs(route-initial) > .001, axis=1)
                self.walk["changed_pose_or_time_frames"] = int(different.sum())
                if different.any():
                    self.add("note", "walk", f"{different.sum()} 帧位姿、视场或模拟时间有变化")
            if set(previous) != set(points):
                self.add("gap", "walk", "两轮检查点集合不同")
        for i, point in points.items():
            diff = mismatch.copy()
            if i in previous:
                diff.extend(k for k, x in zip((*CAMERA, "simulation_s"), abs(route[i]-initial[i])) if x > .001)
            label = "walk/"+point["path"].stem
            state = "unknown" if i not in previous else "mismatch" if diff else "verified"
            self.guarded(label, self.image, label, point, previous.get(i), diff, state,
                         expect_baseline=baseline_has_walk)
        movie = local(self.args.candidate/"walk", m["movie"])
        if not movie.exists():
            self.add("gap", "walk", "缺少漫游视频，仅核对轨迹和检查点")
        elif not self.args.ffmpeg:
            self.add("gap", "walk", "未找到可用的 FFmpeg，未解码视频逐帧检查")
        else:
            self.track(movie)
            try:
                self.walk["video"] = video_check(movie, len(route), self.args.ffmpeg)
                v = self.walk["video"]
                if v["black_frames"] or v["peak_mean_jump"] > 18 or v["peak_flash_pct"] > 18:
                    self.add("warn", "walk", "视频存在黑帧或大面积单帧突变，检查记录帧号")
            except VideoUnavailable as exc:
                self.add("gap", "walk", f"未完成视频逐帧检查: {exc}")

    def read_perf(self, root):
        if root is None:
            return None
        p = root/"performance"
        path = p/"perf.json"
        if not path.is_file():
            return None
        m = load(path)
        self.register(root, path, m)
        raw = local(p, m["raw"])
        self.track(raw)
        data = rows(raw)
        require(len(data) == m["summary"]["frames"] > 0, f"性能帧数不符 {raw}")
        require(m["views"] == [s["view"] for s in m["segments"]], "性能机位顺序不符")
        total_ns = 0
        for i, row in enumerate(data, 1):
            total_ns += int(row["wall_ns"])
            require(i == int(row["frame"]) and total_ns == int(row["elapsed_ns"]), f"第 {i} 帧时间线不连续")
            require(0 < int(row["draw_ns"]) <= int(row["wall_ns"]) and number(row["gpu_ms"]) > 0
                    and int(row["process_cpu_ns"]) >= 0, f"第 {i} 帧耗时非法")
            number(row["simulation_s"])
        result = {"all": frame_metrics(data, m["summary"])}
        offset = 0
        for i, segment in enumerate(m["segments"], 1):
            count = segment["summary"]["frames"]
            chunk = data[offset:offset+count]
            require(segment["firstFrame"] == offset+1 and len(chunk) == count > 0 and
                    all(int(r["segment"]) == i and int(r["view"]) == segment["view"] for r in chunk),
                    f"性能分段 {i} 不完整")
            result[f"{i}-view{segment['view']}"] = frame_metrics(chunk, segment["summary"])
            offset += count
        require(offset == len(data), "性能分段遗漏了部分帧")
        return m, result

    def performance(self):
        current = self.read_perf(self.args.candidate)
        if not current:
            self.add("gap", "performance", "未提供性能记录")
            return
        m, now = current
        self.perf = dict(current=now, device=m["device"], startup=m.get("startup"),
                         telemetry=m.get("telemetry"), settings=m["settings"])
        if now["all"]["seconds"] < 30:
            self.add("gap", "performance", "测量不足 30 秒，性能差值仅供排查")
        if not m.get("warmupFrames"):
            self.add("warn", "performance", "没有预热帧")
        if (m["device"].get("thermalStateAtEnd", 0) >= 2 or
                m.get("telemetry", {}).get("worstSampledThermal") in ("serious", "critical")):
            self.add("warn", "performance", "测量时有明显热负载")
        if "draw_calls" not in now["all"]:
            self.add("note", "performance", "逐帧提交数和三角面数未记录")
        previous = self.read_perf(self.args.baseline)
        if not previous:
            if self.args.baseline is not None:
                self.add("gap", "performance", "没有基线性能记录")
            return
        old, base = previous
        different = changes(perf_settings(old), perf_settings(m))
        self.perf.update(baseline=base, mismatches=different)
        if different:
            self.add("warn", "performance", "条件不同，未比较性能增减 " + "、".join(different))
            return
        if old["routeSHA256"] != m["routeSHA256"]:
            self.add("note", "performance", "路线资源哈希变化，已核对每段相机位置和朝向")
        if old.get("profileEnabled", False) != m.get("profileEnabled", False):
            self.add("note", "performance", "采样计数开关不同，可能带来额外测量开销")
        self.perf["delta_pct"] = {}
        for k, cur in now.items():
            prior = base[k]
            delta = {metric: 100*(cur[metric]/prior[metric]-1) for metric in
                     ("fps", "low1_fps", "p95_ms", "p99_ms", "gpu_ms", "cpu_ms", "draw_calls", "triangles")
                     if prior.get(metric) and cur.get(metric) is not None}
            self.perf["delta_pct"][k] = delta
            if (delta["fps"] < -10 or delta["p95_ms"] > 12 or delta["gpu_ms"] > 12 or
                    delta.get("low1_fps", 0) < -12):
                low = f" · 1% Low {delta['low1_fps']:+.1f}%" if "low1_fps" in delta else ""
                self.add("warn", "performance/"+k, f"性能变化 FPS {delta['fps']:+.1f}%"
                         f" · P95 {delta['p95_ms']:+.1f}% · GPU {delta['gpu_ms']:+.1f}%{low}")

    def logs(self):
        logs, seen = [], set()
        for path in sorted(self.args.candidate.glob("*.log")) + self.args.log:
            if str(path) not in seen:
                seen.add(str(path))
                logs.append(path)
        pattern = re.compile(r"fatal error|\b(?:shader|metal|pipeline|resource|texture|asset)\b.{0,70}"
                             r"(?:failure|error|failed|not found|missing)|(?:failed to (?:load|compile|open))|"
                             r"\berror:|\b(?:not found|missing) (?:asset|resource|texture)|"
                             r"(?:纹理|资源|着色器).{0,24}(?:失败|缺失|报错|不存在)", re.I)
        checked, unreadable = 0, 0
        for path in logs:
            # One missing or unreadable log must not hide the remaining logs.
            try:
                if not path.is_file():
                    raise FileNotFoundError(f"日志不存在 {path}")
                self.track(path)
                text = path.read_text(encoding="utf-8", errors="replace")
            except ISSUES as exc:
                unreadable += 1
                self.add("gap", "log", f"无法读取日志 {path.name}: {type(exc).__name__} {exc}")
                continue
            checked += 1
            for i, line in enumerate(text.splitlines(), 1):
                if pattern.search(line):
                    self.add("warn", "log", f"{path.name} 第 {i} 行 {line[:180]}")
        summary = f"检查了 {checked} 个日志文件" + (f"，{unreadable} 个不可读" if unreadable else "")
        self.add("note", "log", summary + "。未收集的控制台或编译错误无法核对")

    def run(self):
        for note in self.args.baseline_notes:
            self.add("warn", "baseline", note)
        direct = (self.args.candidate/"capture.json").is_file()
        if self.args.baseline is None:
            self.add("gap", "baseline", "无更早的已核对构建，仅检查本轮输入")
        elif self.args.baseline == self.args.candidate:
            self.add("note", "baseline", "同一目录自检，仅确认数据与检查流程")
        if direct:
            try:
                role = self.role_of(self.args.candidate, load(self.args.candidate/"capture.json"))
            except ISSUES:
                role = self.args.group or "lenses"
            groups = [role] if role in ("lenses", "night", "walk", "performance") else []
            frozen_selected, frozen_folder = role == "frozen", self.args.candidate
        else:
            sections = self.args.sections if self.args.sections is not None else ["lenses", "night", "walk", "performance"]
            groups = [g for g in sections if g != "frozen"]
            frozen_folder = self.args.candidate/"frozen"
            frozen_selected = "frozen" in sections or (self.args.sections is None and frozen_folder.is_dir())
            if self.args.group:
                self.add("note", "group", "--group 仅用于单个采集目录；构建目录按 lenses/night/frozen 子目录识别")
        for group in groups:
            if group in ("lenses", "night"):
                self.guarded(group, self.fixed, group, self.args.views if direct or group == "lenses" else None)
            elif group == "walk":
                self.guarded(group, self.walk_checks)
            elif group == "performance":
                self.guarded(group, self.performance)
        if frozen_selected:
            self.guarded("frozen", self.extra_sequence, frozen_folder)
        for p in self.args.sequence:
            self.guarded(str(p), self.extra_sequence, p)
        self.guarded("log", self.logs)
        if not self.images and not self.perf and not self.sequences:
            self.add("error", "input", "没有可检查的图像、序列或性能数据")
        if not self.sequences and not self.walk.get("video"):
            self.add("gap", "temporal", "未测闪烁，需提供连续 PNG 或可解码的漫游视频")
        if not any(x["frozen"] for x in self.sequences):
            self.add("note", "temporal", "未测冻结帧稳定性")
        return write_report(self)


def frame_metrics(data, summary):
    """Check the exact nearest-rank convention in perf-check.swift against the CSV."""
    wall = sorted(int(r["wall_ns"])/1e6 for r in data)
    n = len(wall)
    seconds = sum(wall)/1000
    p95, p99 = wall[(n*95-1)//100], wall[(n*99-1)//100]
    slow = wall[-math.ceil(n*.01):] if n >= 100 else []
    m = dict(frames=n, seconds=seconds, fps=n/seconds,
             low1_fps=1000*len(slow)/sum(slow) if slow else None, p95_ms=p95, p99_ms=p99,
             over60_pct=100*sum(x > 1000/60 for x in wall)/n,
             gpu_ms=sum(float(r["gpu_ms"]) for r in data)/n,
             cpu_ms=sum(int(r["process_cpu_ns"]) for r in data)/n/1e6)
    expected = {"fps": summary["fps"], "seconds": summary["wallSeconds"],
                "p95_ms": summary["wallMs"]["p95"], "p99_ms": summary["wallMs"]["p99"],
                "gpu_ms": summary["gpuMs"]["mean"], "cpu_ms": summary["cpuMs"]["mean"]}
    if "onePercentLowFps" in summary:
        expected["low1_fps"] = summary["onePercentLowFps"]
    for key, report in (("draw_calls", "drawCalls"), ("triangles", "triangles")):
        if key in data[0]:
            m[key] = sum(int(r[key]) for r in data)/n
            expected[key] = summary[report]["mean"]
    for k, val in expected.items():
        require(close(m[k], val, 1e-4), f"性能摘要 {k} 与原始帧记录不符")
    return m


def perf_settings(m):
    keys = ("views", "height", "width", "inputWidth", "inputHeight", "scale", "quality", "mode",
            "requestedWarmupSeconds", "requestedSeconds", "requestedFrames")
    spec = {**{k: m[k] for k in keys}, **m["settings"]}
    for k in ("gpu", "cpu", "gpuCores", "lowPowerMode", "model"):
        spec[k] = m["device"].get(k)
    for i, segment in enumerate(m["segments"]):
        for k in POSE:
            if k != "viewProjection":
                spec[f"segment{i+1}.{k}"] = segment[k]
    return spec


class VideoUnavailable(Exception):
    """The optional decoder is missing, incompatible or timed out (coverage gap, not bad data)."""


class _UnsupportedOption(Exception):
    """FFmpeg rejected the frame-timestamp option; retry with the older flag."""


def ffmpeg_version(path):
    """Return (major, minor) from `ffmpeg -version`, or None when unknown."""
    try:
        proc = subprocess.run([str(path), "-version"], stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                              timeout=10, text=True)
    except (OSError, subprocess.SubprocessError):
        return None
    if proc.returncode != 0:
        return None
    match = re.search(r"ffmpeg version\s+n?(\d+)\.(\d+)", proc.stdout or "")
    return (int(match.group(1)), int(match.group(2))) if match else None


def _decode_video(movie, frame_count, ffmpeg, mode):
    """Decode to 320x180 gray frames using `mode`, e.g. ('-fps_mode', 'passthrough').

    -fps_mode was added in FFmpeg 5.1; older releases use -vsync 0. A hung
    decoder is killed after a deadline instead of blocking the whole review.
    """
    command = [ffmpeg, "-v", "error", "-nostdin", "-hwaccel", "none", "-threads", "2",
               "-i", str(movie), "-map", "0:v:0", "-an", "-sn", "-dn",
               "-vf", "scale=320:180:flags=area", *mode, "-pix_fmt", "gray", "-f", "rawvideo", "-"]
    size = 320*180
    black, peak, flash = [], (0., 0), (0., 0)
    prev = diff = None
    n = 0
    err = None
    with tempfile.TemporaryFile() as errfile:
        try:
            proc = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=errfile, stdin=subprocess.DEVNULL)
        except OSError as exc:
            raise VideoUnavailable(f"无法启动 FFmpeg: {exc}") from exc
        stream = proc.stdout
        fd = stream.fileno()
        deadline = time.monotonic() + 30 + frame_count * .5
        buf = b""
        try:
            while True:
                while len(buf) < size:
                    remaining = deadline - time.monotonic()
                    if remaining <= 0:
                        proc.kill()
                        proc.wait()
                        raise VideoUnavailable(f"FFmpeg 解码超时（{frame_count} 帧，已处理 {n} 帧）")
                    ready, _, _ = select.select([fd], [], [], min(remaining, 1.0))
                    if not ready:
                        continue
                    chunk = os.read(fd, size - len(buf))
                    if not chunk:
                        break
                    buf += chunk
                if len(buf) < size:
                    break
                raw, buf = buf[:size], buf[size:]
                y = np.frombuffer(raw, dtype=np.uint8).astype(np.int16)
                if y.mean() < 5:
                    black.append(n)
                if prev is not None:
                    d = y-prev
                    peak = max(peak, (abs(float(d.mean())), n))
                    if diff is not None:
                        mask = ((d > 28) & (diff < -28)) | ((d < -28) & (diff > 28))
                        flash = max(flash, (float(100*mask.mean()), n-1))
                    diff = d
                n += 1
                prev = y
            try:
                code = proc.wait(timeout=15)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
                raise VideoUnavailable(f"FFmpeg 解码器未退出（已处理 {n} 帧）")
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
            if stream is not None:
                stream.close()
        errfile.seek(0)
        err = errfile.read().decode("utf-8", errors="replace").strip()
    if buf:
        raise ValueError("漫游视频帧被截断")
    tail = re.sub(r"\s+", " ", err)[-240:]
    if mode[0] == "-fps_mode" and re.search(r"fps_mode|unrecognized option|option .* not found|invalid option", err, re.I):
        raise _UnsupportedOption(tail)
    if code != 0:
        if n == 0 and re.search(r"unknown encoder|decoder .*not found|codec .*not found|not compiled|"
                                r"unrecognized option|option .* not found|invalid option|"
                                r"no such file|cannot open|permission denied", err, re.I):
            raise VideoUnavailable(f"FFmpeg 无法解码该视频: {tail or 'exit ' + str(code)}")
        raise ValueError(f"漫游视频解码失败（{n}/{frame_count} 帧，退出码 {code}）: {tail}")
    if n != frame_count:
        raise ValueError(f"漫游视频帧数不符 {n}/{frame_count}")
    return dict(frames=n, black_frames=black, peak_mean_jump=peak[0], jump_at=peak[1],
                peak_flash_pct=flash[0], flash_at=flash[1])


def video_check(movie, frame_count, ffmpeg):
    """Optional software-only decode. No video frames are exported.

    FFmpeg >= 5.1 uses -fps_mode passthrough; older or unknown versions fall
    back to -vsync 0. Missing/incompatible decoders raise VideoUnavailable
    (recorded as a gap); a decoder that runs but reports wrong data raises a
    data error.
    """
    if not ffmpeg or not Path(ffmpeg).is_file() or not os.access(ffmpeg, os.X_OK):
        raise VideoUnavailable(f"FFmpeg 不可用: {ffmpeg or '未找到'}")
    version = ffmpeg_version(ffmpeg)
    modern = version is None or version >= FFMPEG_MIN
    mode = ["-fps_mode", "passthrough"] if modern else ["-vsync", "0"]
    try:
        return _decode_video(movie, frame_count, str(ffmpeg), mode)
    except _UnsupportedOption:
        if mode[0] == "-fps_mode":
            try:
                return _decode_video(movie, frame_count, str(ffmpeg), ["-vsync", "0"])
            except _UnsupportedOption as exc:
                raise VideoUnavailable(f"FFmpeg 不支持可用的帧时间戳选项: {exc}") from exc
        raise VideoUnavailable("FFmpeg 不支持 -vsync 0")


def write_report(review):
    args, out = review.args, review.args.out
    counts = Counter(r["level"] for r in review.findings)
    pairs = Counter(r["comparison"] for r in review.images)
    status = "error" if counts["error"] else "review" if counts["warn"] else "partial" if counts["gap"] else "checked"
    ref_name = str(args.baseline) if args.baseline is not None else None
    obj = dict(schema=2, status=status, candidate=str(args.candidate), baseline=ref_name,
               baseline_selection=args.selection, checker_sha256=digest(Path(__file__)),
               counts=dict(counts), comparisons=dict(pairs), issues=review.findings, limits=LIMITS,
               images=review.images, temporal=review.sequences, walk=review.walk, performance=review.perf,
               sources=review.sources, sha256=review.inputs)
    out.mkdir(exist_ok=True, parents=True)
    (out/"report.json").write_text(json.dumps(obj, indent=2, ensure_ascii=False, allow_nan=False)+"\n", encoding="utf-8")
    fields = ["view", "comparison", "pose", "mean", "p01", "p50", "p95", "p99", "sd", "near_black_pct",
              "clipped_pct", "chroma", "magenta_pct", "edge_pct", "gradient", "texture", "peak_pct"]
    with (out/"views.csv").open("w", encoding="utf-8-sig", newline="") as f:
        w = csv.writer(f)
        diff_keys = ["tile_mae", "tile_corr", "detail_corr", "pixel_mae", "changed8_pct", "changed24_pct"]
        w.writerow(fields[:3]+["source"]+fields[3:]+diff_keys+["baseline_png", "current_png"])
        for record in review.images:
            for key in ("baseline", "current", "delta"):
                if key in record:
                    vals = [record[key].get(k) for k in fields[3:]+diff_keys]
                    paths = [os.path.relpath(record[k], out) if k in record else "" for k in ("reference", "file")]
                    w.writerow([record[k] for k in fields[:3]]+[key]+
                               [round(v, 5) if isinstance(v, float) else v for v in vals]+paths)
    with (out/"regions.csv").open("w", encoding="utf-8-sig", newline="") as f:
        w = csv.writer(f)
        keys = ("mean", "p95", "gradient", "texture", "warm_pct", "peak_pct")
        w.writerow(["view", "region", "source", "left", "top", "right", "bottom", *keys])
        for item in review.images:
            for key, tag in (("baseline_regions", "baseline"), ("regions", "current")):
                for name, values in item.get(key, {}).items():
                    w.writerow([item["view"], name, tag, *values["box"], *(round(values[k], 5) for k in keys)])
    with (out/"leaves.csv").open("w", encoding="utf-8-sig", newline="") as f:
        w = csv.writer(f)
        keys = ("p50", "p95", "sep", "contrast", "gt70_pct", "gt90_pct", "sat", "green_pct")
        w.writerow(["view", "leaf_roi", "source", "left", "top", "right", "bottom", *keys,
                    "mean_r", "mean_g", "mean_b"])
        for item in review.images:
            for key, tag in (("baseline_leaves", "baseline"), ("leaves", "current")):
                for name, values in item.get(key, {}).items():
                    w.writerow([item["view"], name, tag, *values["box"],
                                *(round(values[k], 5) for k in keys),
                                *(round(v, 5) for v in values["mean_rgb"])])
    summary = (f"{status} · 截图 {len(review.images)} · 位姿可核对 {pairs['matched']} · "
               f"按名称对照 {pairs['named-only']} · 序列 {len(review.sequences)} · "
               f"错误 {counts['error']} · 复核 {counts['warn']} · 缺项 {counts['gap']}")
    lines = [summary, f"本轮 {args.candidate}", f"基线 {ref_name or '无'} · {args.selection}"]
    for kind in ("baseline", "current"):
        if kind in review.perf:
            d = review.perf[kind]["all"]
            low = f"{d['low1_fps']:.2f}" if d["low1_fps"] else "未测"
            name = "本轮" if kind == "current" else "基线"
            lines.append(f"{name}离屏 {d['seconds']:.2f}s · {d['fps']:.2f} FPS · 1% Low {low} FPS · "
                         f"P95 {d['p95_ms']:.2f} ms · CPU {d['cpu_ms']:.2f} ms · GPU {d['gpu_ms']:.2f} ms")
    lines.extend(f"{r['level']} · {r['stage']} · {r['message']}" for r in review.findings)
    esc = html.escape
    page = ['<!doctype html><html lang="zh"><meta charset="utf-8"><title>岬雨 · 视觉回归</title>',
            '<style>body{background:#11202c;color:#e7edf0;font:16px system-ui;margin:2vw}a{color:#8bdcee}'
            'main{display:grid;grid-template-columns:1fr 1fr;gap:1vw}img{display:block;width:100%}'
            'pre{white-space:pre-wrap;font:inherit;line-height:1.6}h2{margin-top:2em}</style>',
            '<h1>岬雨 · 视觉回归</h1><a href="views.csv">图像指标</a>　<a href="regions.csv">局部指标</a>　<a href="leaves.csv">叶片指标</a>　<a href="report.json">完整报告</a>',
            '<pre>'+esc("\n".join(lines+LIMITS))+'</pre>']
    for item in review.images:
        page.append('<h2>'+esc(item["view"]+" · "+item["comparison"])+'</h2><main>')
        for key, title in (("reference", "基线"), ("file", "本轮")):
            if key not in item:
                page.append('<div>未拍摄</div>')
                continue
            href = quote(os.path.relpath(item[key], out))
            source = esc("/".join(Path(item[key]).parts[-3:]))
            page.append(f'<a href="{href}">{title} · {source}<img loading="lazy" src="{href}" alt="{title}"></a>')
        page.append('</main>')
    (out/"index.html").write_text("\n".join(page+['</html>']), encoding="utf-8")
    print("\n".join(lines), "\n", out/"index.html")
    return 1 if counts["error"] else 2 if args.strict and (counts["warn"] or counts["gap"]) else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("candidate", nargs="?", type=Path, help="Proof root or one directory containing capture.json")
    parser.add_argument("--baseline", type=Path, help="Override the preceding verified build with a Proof or capture directory")
    parser.add_argument("--out", type=Path, help="Report directory, e.g. Proof/BUILD/visual")
    parser.add_argument("--sections", nargs="+", choices=("lenses", "night", "walk", "performance", "frozen"),
                        help="Default: lenses night walk performance, plus frozen/ when that capture exists")
    parser.add_argument("--group", choices=("lenses", "night"),
                        help="Role of a single capture directory (candidate only; directory name and recorded daylight are inferred otherwise)")
    parser.add_argument("--views", nargs="+", help="Subset of day views or names in a single capture directory")
    parser.add_argument("--sequence", action="append", type=Path, default=[], help="Additional STEPS=1 capture directories")
    parser.add_argument("--ffmpeg", default=shutil.which("ffmpeg"),
                        help="Optional software FFmpeg (>= 5.1 preferred; older versions fall back to -vsync 0) for walk video")
    parser.add_argument("--log", type=Path, action="append", default=[], help="Additional build or console log")
    parser.add_argument("--strict", action="store_true", help="Also exit 2 on warnings or missing coverage")
    parser.add_argument("--self-test", action="store_true", help="Run synthetic-fixture regression tests in a temporary directory")
    args = parser.parse_args()
    if args.self_test:
        return selftest()
    if args.candidate is None or args.out is None:
        parser.error("需要 candidate 和 --out；或使用 --self-test")
    for key in ("candidate", "out"):
        setattr(args, key, getattr(args, key).expanduser().resolve())
    args.selection = "explicit" if args.baseline else "previous-verified"
    args.baseline_notes = []
    try:
        if args.baseline:
            args.baseline = args.baseline.expanduser().resolve()
        else:
            args.baseline, args.baseline_notes = previous_build(args.candidate)
    except ISSUES as exc:
        # A broken candidate record is reported by the section loader; never
        # abort the whole review just because automatic baseline selection failed.
        args.baseline = None
        args.baseline_notes = [f"自动基线选择失败，可显式指定 --baseline: {type(exc).__name__} {exc}"]
    args.sequence = [p.expanduser().resolve() for p in args.sequence]
    args.log = [p.expanduser().resolve() for p in args.log]
    for folder in (args.candidate, args.baseline, *args.sequence):
        if folder is None:
            continue
        if not folder.is_dir():
            parser.error(f"目录不存在 {folder}")
        inside = args.out == folder or folder in args.out.parents or args.out in folder.parents
        if inside and not (folder == args.candidate and args.out == args.candidate/"visual"):
            parser.error("请将报告写入本轮 visual 子目录或输入目录之外")
    if args.out.exists():
        if not args.out.is_dir():
            parser.error(f"--out 不是目录: {args.out}")
        if any(args.out.iterdir()):
            # Re-running into a previous report directory is fine; overwriting
            # an unrelated non-empty directory is not.
            previous = args.out/"report.json"
            reusable = False
            if previous.is_file():
                try:
                    obj = json.loads(previous.read_text(encoding="utf-8"))
                    reusable = isinstance(obj, dict) and obj.get("schema") == 2 and "checker_sha256" in obj
                except ISSUES:
                    reusable = False
            if not reusable:
                parser.error(f"--out 目录非空且不是既有 visual-check 报告，拒绝覆盖: {args.out}")
    return Review(args).run()


# ---------------------------------------------------------------------------
# Synthetic-fixture regression tests: python3 mac/Tools/visual-check.py --self-test
# Everything is written to a temporary directory; no repository file is touched.
# ---------------------------------------------------------------------------

_SELFTEST_IMAGES = {}


def _selftest_image(name, delta=0):
    key = (name, delta)
    if key not in _SELFTEST_IMAGES:
        h, w = 180, 320
        seed = sum((i + 1) * ord(c) for i, c in enumerate(name)) % 9973
        yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
        base = np.stack([
            55 + 80*xx/w + 25*np.sin(yy/23 + seed*.01),
            75 + 85*yy/h + 18*np.sin(xx/31 + seed*.013),
            95 + 70*xx/w + 14*np.cos((xx+yy)/41 + seed*.017)], axis=2)
        base += np.random.default_rng(seed).normal(0, 5, (h, w, 3))
        _SELFTEST_IMAGES[key] = np.clip(base + delta, 8, 235).astype(np.uint8)
    return _SELFTEST_IMAGES[key]


def _selftest_png(path, image):
    from PIL import Image as PILImage
    path.parent.mkdir(parents=True, exist_ok=True)
    PILImage.fromarray(image, "RGB").save(path)


def _selftest_capture(folder, build, views, created, *, night=False, steps=False, samples=1,
                      width=320, height=180):
    folder.mkdir(parents=True, exist_ok=True)
    options = {"W": str(width), "H": str(height), "LEVEL": "2", "N": str(samples),
               "TIME": "4.735", "DT": "0.016", "SCALE": "1"}
    weather = {"rain": 1, "wind": .92, "windAngle": -25.53973, "clouds": .87, "swell": 1,
               "mist": 1, "hour": 18.5, "daylight": .085 if night else 1, "lamplight": 1}
    if night:
        options["DAYLIGHT"] = ".085"
    if steps:
        options.update({"STEPS": "1", "FREEZE": "1"})
    poses = {}
    for view in views:
        poses[view] = {"position": [1.0, 1.65, -.09], "yaw": .1, "pitch": -.05, "roll": 0.,
                       "zoom": 1., "verticalFovDegrees": 55.2,
                       "viewProjection": [1., 0, 0, 0, 0, 1., 0, 0, 0, 0, 1., 0, 0, 0, 0, 1.]}
        image = _selftest_image(view)
        if steps:
            for i in range(1, samples + 1):
                _selftest_png(folder / f"{view}-{i:03d}.png", image)
        _selftest_png(folder / f"{view}.png", image)
    meta = {"build": build, "gpu": "Selftest GPU", "width": width, "height": height,
            "inputWidth": width, "inputHeight": height, "scale": 1, "quality": 2,
            "samples": samples, "angles": list(views), "options": options, "weather": weather,
            "poses": poses, "created": created}
    (folder / "capture.json").write_text(json.dumps(meta, ensure_ascii=False, indent=1), encoding="utf-8")


def _selftest_perf(root, build, created="2026-12-16T02:00:00Z", frames=100):
    folder = root / "performance"
    folder.mkdir(parents=True, exist_ok=True)
    rows, total = [], 0
    for i in range(1, frames + 1):
        wall = 300_000_000 + (i % 7) * 1_000_000
        total += wall
        rows.append(dict(frame=i, segment=1, view=1, simulation_s=round(4.735 + i * .016, 6),
                         elapsed_ns=total, wall_ns=wall, draw_ns=wall - 1000,
                         gpu_ms=round(wall / 1e6 * .8, 6), process_cpu_ns=50_000,
                         draw_calls=200, triangles=1_000_000))
    walls = sorted(r["wall_ns"] / 1e6 for r in rows)
    n = len(walls)
    seconds = sum(walls) / 1000
    p95, p99 = walls[(n * 95 - 1) // 100], walls[(n * 99 - 1) // 100]
    slow = walls[-math.ceil(n * .01):]
    summary = {
        "frames": n, "wallSeconds": seconds, "fps": n / seconds,
        "onePercentLowFps": 1000 * len(slow) / sum(slow), "onePercentLowFrames": len(slow),
        "wallMs": {"p95": p95, "p99": p99},
        "gpuMs": {"mean": sum(r["gpu_ms"] for r in rows) / n},
        "cpuMs": {"mean": sum(r["process_cpu_ns"] for r in rows) / n / 1e6},
        "drawCalls": {"mean": sum(r["draw_calls"] for r in rows) / n},
        "triangles": {"mean": sum(r["triangles"] for r in rows) / n},
    }
    fields = ["frame", "segment", "view", "simulation_s", "elapsed_ns", "wall_ns", "draw_ns",
              "gpu_ms", "process_cpu_ns", "draw_calls", "triangles"]
    with (folder / "frames.csv").open("w", encoding="utf-8", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)
    pose = {"position": [5.2, 1.65, -.1], "yaw": .3, "pitch": -.05, "roll": 0., "zoom": 1.,
            "verticalFovDegrees": 55.2}
    report = {
        "created": created, "build": build, "source": "selftest", "rendererVariant": "test",
        "resources": str(folder), "shaderSHA256": "0" * 64, "routeSHA256": "1" * 64,
        "startup": {"timeToFirstFrameMs": 1.0}, "telemetry": {"worstSampledThermal": "nominal"},
        "profileEnabled": False, "sceneTriangles": 1000, "markdown": "perf.md",
        "device": {"gpu": "Selftest GPU", "model": "Selftest", "cpu": "Selftest CPU",
                   "gpuCores": 10, "lowPowerMode": False, "thermalStateAtEnd": 0},
        "width": 320, "height": 180, "quality": 2, "inputWidth": 320, "inputHeight": 180,
        "scale": 1, "views": [1],
        "segments": [dict(view=1, firstFrame=1, name="Terrace", summary=summary, **pose)],
        "warmupFrames": 4, "warmupSeconds": 1.0, "requestedWarmupSeconds": 1.0,
        "mode": "fixedFrames", "requestedFrames": frames, "requestedSeconds": 0,
        "durationAtLeast30s": True,
        "settings": {"dt": .016, "initialTime": 4.735, "freeze": False, "rain": 1, "wind": .92,
                     "daylight": 1, "lamplight": 1, "exposure": 1, "lightning": False},
        "summary": summary, "raw": "frames.csv", "method": [],
    }
    (folder / "perf.json").write_text(json.dumps(report, ensure_ascii=False, indent=1), encoding="utf-8")


def _selftest_walk(root, build, created="2026-12-16T02:00:00Z", frames=3, hz=30, movie=False):
    folder = root / "walk"
    folder.mkdir(parents=True, exist_ok=True)
    marks = {0: "00000-terrace.png", frames - 1: f"{frames - 1:05d}-inside.png"}
    fields = ["frame", "pts_s", "walk_s", "simulation_s", "wind_phase", "x_m", "y_m", "z_m",
              "yaw_rad", "pitch_rad", "roll_rad", "zoom", "vfov_rad", "door", "interior",
              "cover", "wetness", "place", "events", "png"]
    rows = []
    for i in range(frames):
        rows.append({"frame": i, "pts_s": f"{i / hz:.6f}", "walk_s": f"{i / hz:.6f}",
                     "simulation_s": f"{4.735 + i * .016:.6f}", "wind_phase": "0.0",
                     "x_m": f"{1.0 + i * .1:.6f}", "y_m": "1.65", "z_m": f"{-0.09 - i * .02:.6f}",
                     "yaw_rad": ".1", "pitch_rad": "-.05", "roll_rad": "0", "zoom": "1",
                     "vfov_rad": ".96", "door": "0", "interior": "0", "cover": "0",
                     "wetness": ".1", "place": "1", "events": "0", "png": marks.get(i, "")})
    with (folder / "camera.csv").open("w", encoding="utf-8", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)
    for index, name in marks.items():
        _selftest_png(folder / name, _selftest_image(name))
    if movie:
        (folder / "CapeRain-walk.mp4").write_bytes(b"selftest movie placeholder")
    info = {
        "build": build, "gpu": "Selftest GPU", "movie": "CapeRain-walk.mp4",
        "width": 320, "height": 180, "quality": 2, "ui": False, "renderScale": 1,
        "headBob": True, "mode": "selftest", "frames": frames,
        "durationSeconds": frames / hz, "outputFramesPerSecond": hz,
        "simulationStepSeconds": .016, "route": "movie", "routeFrames": frames,
        "routeFromSeconds": 0.0, "routeToSeconds": frames / hz,
        "weather": {"rain": 1, "wind": .92, "daylight": 1, "lamplight": 1},
        "exposure": 1, "lightning": False, "camera": "camera.csv",
        "checkpoints": [dict(index=i, seconds=i / hz, png=name) for i, name in sorted(marks.items())],
    }
    (folder / "walk.json").write_text(json.dumps(info, ensure_ascii=False, indent=1), encoding="utf-8")


def _selftest_build(root, build, created, *, day_views=DAY, night_views=NIGHT,
                    frozen_views=("1", "4"), walk=True, perf=True, movie=False):
    _selftest_capture(root / "lenses", build, day_views, created)
    if night_views:
        _selftest_capture(root / "night", build, night_views, created, night=True)
    if frozen_views:
        _selftest_capture(root / "frozen", build, frozen_views, created, steps=True, samples=3)
    if perf:
        _selftest_perf(root, build, created)
    if walk:
        _selftest_walk(root, build, created, movie=movie)
    for name in ("lenses", "night", "frozen", "performance", "walk"):
        if (root / name).is_dir():
            (root / name / "verified-build.txt").write_text(build + "\n", encoding="utf-8")


def _selftest_ffmpeg(path, version, log, raw, mode):
    path.write_text(f"""#!/bin/bash
if [[ "${{1:-}}" == "-version" ]]; then printf 'ffmpeg version {version} Copyright\\n'; exit 0; fi
printf '%s\\n' "$*" >> "{log}"
case "{mode}" in
  modern)
    [[ "$*" == *"-fps_mode passthrough"* && "$*" != *"-vsync"* ]] || {{ echo "modern: unexpected args $*" >&2; exit 9; }} ;;
  legacy)
    [[ "$*" != *"-fps_mode"* ]] || {{ echo "legacy: unexpected -fps_mode" >&2; exit 9; }}
    [[ "$*" == *"-vsync 0"* ]] || {{ echo "legacy: missing -vsync 0" >&2; exit 9; }} ;;
  fallback)
    if [[ "$*" == *"-fps_mode"* ]]; then echo "Unrecognized option 'fps_mode'." >&2; exit 1; fi
    [[ "$*" == *"-vsync 0"* ]] || {{ echo "fallback: missing -vsync 0" >&2; exit 9; }} ;;
  reject-both)
    echo "Unrecognized option 'vsync'." >&2; exit 1 ;;
  corrupt)
    echo "Invalid data found when processing input" >&2; exit 1 ;;
esac
cat "{raw}"
""", encoding="utf-8")
    path.chmod(0o755)


def _selftest_run(args, timeout=180):
    return subprocess.run([sys.executable, "-B", str(Path(__file__).resolve()), *map(str, args)],
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=timeout)


def _selftest_expect(condition, message):
    if not condition:
        raise AssertionError(message)


def _selftest_report(out):
    path = out / "report.json"
    _selftest_expect(path.is_file(), f"missing report {path}")
    return json.loads(path.read_text(encoding="utf-8"))


def _selftest_find(report, stage=None, level=None, text=None):
    found = []
    for item in report["issues"]:
        if stage is not None and item["stage"] != stage:
            continue
        if level is not None and item["level"] != level:
            continue
        if text is not None and text not in item["message"]:
            continue
        found.append(item)
    return found


def selftest():
    checks = 0

    def check(condition, message):
        nonlocal checks
        checks += 1
        _selftest_expect(condition, message)

    with tempfile.TemporaryDirectory(prefix="visual-check-selftest-") as temp:
        root = Path(temp).resolve()
        proof = root / "Proof"
        old = proof / "cr-00000000000000aa"
        current = proof / "cr-00000000000000bb"
        _selftest_build(old, old.name, "2026-12-16T02:00:00Z")
        _selftest_build(current, current.name, "2026-12-16T03:00:00Z", movie=True)
        raw = root / "raw-video.bin"
        raw.write_bytes(b"".join(np.full(320 * 180, value, dtype=np.uint8).tobytes() for value in (100, 104, 108)))
        logs = root / "fflogs"
        logs.mkdir()
        ff_modern = root / "ffmpeg-modern"
        _selftest_ffmpeg(ff_modern, "6.1.1", logs / "main.log", raw, "modern")

        # 1. Default run: all 26 day views, both night views, auto-discovered
        #    frozen/ sequences, walk checkpoints/video and performance.
        out = root / "out-main"
        proc = _selftest_run([current, "--out", out, "--ffmpeg", ff_modern])
        report = _selftest_report(out)
        check(proc.returncode == 0, f"default run exit {proc.returncode}: {proc.stdout}\n{proc.stderr}")
        check(report["status"] == "checked", f"default status {report['status']} {report['issues']}")
        check(report["baseline"] == str(old), f"auto baseline {report['baseline']}")
        check(report["comparisons"].get("matched") == 30, f"matched {report['comparisons']}")
        check(report["comparisons"].get("unavailable", 0) == 0, f"unavailable {report['comparisons']}")
        check(len(report["temporal"]) == 2 and all(s["frozen"] for s in report["temporal"]),
              f"frozen sequences {report['temporal']}")
        check(report["temporal"][0]["view"] == "frozen/1", f"frozen label {report['temporal'][0]['view']}")
        check(report["walk"].get("video", {}).get("frames") == 3, f"walk video {report['walk'].get('video')}")
        check(abs(report["performance"]["current"]["all"]["fps"] - 100 / 30.3) < .01,
              f"performance fps {report['performance']['current']['all']['fps']}")
        check(not _selftest_find(report, text="未覆盖"), "default run should cover all 26 views")
        check(not _selftest_find(report, level="gap") and not _selftest_find(report, level="warn"),
              f"unexpected findings {[i for i in report['issues'] if i['level'] != 'note']}")
        modern_log = (logs / "main.log").read_text(encoding="utf-8")
        check("-fps_mode passthrough" in modern_log and "-vsync" not in modern_log,
              f"modern ffmpeg args {modern_log!r}")

        # 2. Explicit single-directory night baseline is matched by its own role,
        #    not silently ignored under the default lenses group.
        out = root / "out-nightbase"
        proc = _selftest_run([current, "--baseline", old / "night", "--sections", "lenses", "night",
                              "--out", out, "--ffmpeg", ff_modern])
        report = _selftest_report(out)
        check(proc.returncode == 0, f"night baseline exit {proc.returncode}: {proc.stderr}")
        check(report["baseline"] == str(old / "night"), f"night baseline {report['baseline']}")
        by_view = {item["view"]: item for item in report["images"]}
        check(by_view["night/1"]["comparison"] == "matched", f"night/1 {by_view['night/1']['comparison']}")
        check(by_view["night/4"]["comparison"] == "matched", f"night/4 {by_view['night/4']['comparison']}")
        check(by_view["lenses/1"]["comparison"] == "unavailable", "lenses must not use the night baseline")
        check(len(_selftest_find(report, stage="lenses", level="gap")) == 1,
              f"lenses baseline gap {_selftest_find(report, stage='lenses', level='gap')}")
        check(_selftest_find(report, stage="lenses", level="gap", text="基线无该组截图"), "lenses gap text")
        check(not _selftest_find(report, text="无同机位基线"), "no per-view baseline gaps when group has none")

        # 3. Corrupt and unmarked older builds are skipped with warnings; a tie
        #    is reported instead of aborting baseline selection.
        bad_corrupt = proof / "cr-00000000000000cc"
        (bad_corrupt / "lenses").mkdir(parents=True)
        (bad_corrupt / "lenses" / "capture.json").write_text("{broken", encoding="utf-8")
        bad_nostamp = proof / "cr-00000000000000dd"
        _selftest_capture(bad_nostamp / "lenses", bad_nostamp.name, ["1"], "2026-12-16T02:45:00Z")
        out = root / "out-skip"
        proc = _selftest_run([current, "--sections", "lenses", "--views", "1", "--out", out])
        report = _selftest_report(out)
        check(proc.returncode == 0, f"skipped old builds exit {proc.returncode}: {proc.stderr}")
        check(report["baseline"] == str(old), f"skipped old baseline {report['baseline']}")
        check(_selftest_find(report, level="warn", text="跳过旧构建 cr-00000000000000cc"), "corrupt old warning")
        check(_selftest_find(report, level="warn", text="跳过旧构建 cr-00000000000000dd"), "unmarked old warning")
        check(report["comparisons"].get("matched") == 1, f"skip matched {report['comparisons']}")
        proc = _selftest_run([current, "--sections", "lenses", "--views", "1", "--strict", "--out", root / "out-skip-strict"])
        check(proc.returncode == 2, f"strict skipped-old exit {proc.returncode}")
        tie = proof / "cr-00000000000000ee"
        _selftest_capture(tie / "lenses", tie.name, ["1"], "2026-12-16T02:00:00Z")
        (tie / "lenses" / "verified-build.txt").write_text(tie.name + "\n", encoding="utf-8")
        shutil.rmtree(bad_corrupt)
        shutil.rmtree(bad_nostamp)
        out = root / "out-tie"
        proc = _selftest_run([current, "--sections", "lenses", "--views", "1", "--out", out])
        report = _selftest_report(out)
        check(proc.returncode == 0, f"tie exit {proc.returncode}: {proc.stderr}")
        check(report["baseline"] is None, f"tie baseline {report['baseline']}")
        check(_selftest_find(report, level="warn", text="拍摄时间相同"), "tie warning")
        check(_selftest_find(report, stage="baseline", level="gap", text="无更早的已核对构建"), "tie gap")
        shutil.rmtree(tie)

        # 4. walk and performance records require verified-build.txt unless the
        #    record explicitly belongs to a development build.
        for name in ("performance", "walk"):
            stamp = current / name / "verified-build.txt"
            saved = stamp.read_text(encoding="utf-8")
            stamp.unlink()
            out = root / f"out-nostamp-{name}"
            proc = _selftest_run([current, "--sections", name, "--out", out, "--ffmpeg", ff_modern])
            report = _selftest_report(out)
            check(proc.returncode == 1, f"{name} missing stamp exit {proc.returncode}")
            check(_selftest_find(report, level="error", text="缺少构建标记"), f"{name} missing stamp error")
            stamp.write_text(saved, encoding="utf-8")
        dev = root / "dev"
        _selftest_perf(dev, "development")
        out = root / "out-dev"
        proc = _selftest_run([dev, "--sections", "performance", "--out", out])
        report = _selftest_report(out)
        check(proc.returncode == 0, f"development perf exit {proc.returncode}: {proc.stderr}")
        checks_evidence = [s.get("evidence", "") for s in report["sources"].values()]
        check(any("开发记录" in text for text in checks_evidence), f"development evidence {checks_evidence}")
        check(not _selftest_find(report, level="error"), "development perf error")

        # 5. Coverage: a partial capture lists every missing canonical view as a
        #    gap; --views reports the captured-but-unchecked and missing views.
        short_old = proof / "cr-00000000000000f1"
        short = proof / "cr-00000000000000f2"
        _selftest_build(short_old, short_old.name, "2026-12-16T01:00:00Z", day_views=("1", "2", "3"),
                        night_views=(), frozen_views=(), walk=False, perf=False)
        _selftest_build(short, short.name, "2026-12-16T01:30:00Z", day_views=("1", "2", "3"),
                        night_views=(), frozen_views=(), walk=False, perf=False)
        (short / "frozen").mkdir()
        out = root / "out-coverage"
        proc = _selftest_run([short, "--sections", "lenses", "--out", out])
        report = _selftest_report(out)
        check(proc.returncode == 0, f"coverage exit {proc.returncode}: {proc.stderr}")
        gap = _selftest_find(report, stage="lenses", level="gap", text="未覆盖")
        check(gap and "23/26" in gap[0]["message"] and "entrySea" in gap[0]["message"], f"coverage gap {gap}")
        check(report["comparisons"].get("matched") == 3, f"coverage matched {report['comparisons']}")
        proc = _selftest_run([short, "--sections", "lenses", "frozen", "--out", root / "out-frozen-gap"])
        report = _selftest_report(root / "out-frozen-gap")
        check(_selftest_find(report, stage="frozen", level="gap", text="缺少 capture.json"),
              "frozen directory without capture.json")
        out = root / "out-views"
        proc = _selftest_run([current, "--baseline", old, "--sections", "lenses", "--views", "1", "2", "--out", out])
        report = _selftest_report(out)
        check(proc.returncode == 0, f"views exit {proc.returncode}: {proc.stderr}")
        check(report["comparisons"].get("matched") == 2, f"views matched {report['comparisons']}")
        skipped_note = _selftest_find(report, stage="lenses", level="note", text="已拍摄但未检查")
        check(skipped_note and "approach" in skipped_note[0]["message"], "views skipped note")
        check(not _selftest_find(report, stage="lenses", level="gap"), "views subset has no gap")
        out = root / "out-views-unknown"
        proc = _selftest_run([current, "--baseline", old, "--sections", "lenses", "--views", "1", "nope", "--out", out])
        report = _selftest_report(out)
        check(proc.returncode == 0, f"unknown view exit {proc.returncode}: {proc.stderr}")
        check(_selftest_find(report, stage="lenses/nope", level="gap", text="当前组未拍摄"), "unknown view gap")

        # 6. --out safety: no writes into inputs, ancestors, or unrelated non-empty directories.
        base = [current, "--baseline", old, "--sections", "lenses", "--views", "1", "--ffmpeg", ff_modern]
        for target, label in ((current, "candidate"), (old / "lenses", "baseline capture"),
                              (proof, "input ancestor"), (root, "temp root")):
            proc = _selftest_run([*base, "--out", target])
            check(proc.returncode == 2 and "请将报告写入" in proc.stderr,
                  f"out={label} should be rejected: {proc.returncode} {proc.stderr}")
        unrelated = root / "unrelated"
        unrelated.mkdir()
        (unrelated / "keep.txt").write_text("keep", encoding="utf-8")
        proc = _selftest_run([*base, "--out", unrelated])
        check(proc.returncode == 2 and (unrelated / "keep.txt").read_text(encoding="utf-8") == "keep",
              f"unrelated non-empty out should be rejected: {proc.returncode}")
        visual = current / "visual"
        proc = _selftest_run([*base, "--out", visual])
        check(proc.returncode == 0 and (visual / "report.json").is_file(),
              f"candidate/visual allowed: {proc.returncode} {proc.stderr}")
        proc = _selftest_run([*base, "--out", visual])
        check(proc.returncode == 0, f"rerun into previous report should be allowed: {proc.returncode} {proc.stderr}")

        # 7. One unreadable --log must not hide the remaining logs.
        good_log = root / "build-console.log"
        good_log.write_text("normal line\nshader compilation failed for probe\n", encoding="utf-8")
        out = root / "out-log"
        proc = _selftest_run([*base, "--out", out, "--log", root / "missing.log", "--log", good_log])
        report = _selftest_report(out)
        check(proc.returncode == 0, f"log exit {proc.returncode}: {proc.stderr}")
        check(_selftest_find(report, stage="log", level="gap", text="missing.log"), "missing log gap")
        check(_selftest_find(report, stage="log", level="warn", text="shader compilation failed"), "good log scanned")
        check(_selftest_find(report, stage="log", level="note", text="检查了 1 个日志文件，1 个不可读"), "log count note")

        # 8. FFmpeg: >= 5.1 uses -fps_mode, old versions use -vsync 0, unknown
        #    versions fall back, incompatible tools are gaps and bad streams are errors.
        walk_only = proof / "cr-00000000000000a1"
        _selftest_build(walk_only, walk_only.name, "2026-12-16T04:00:00Z", day_views=(), night_views=(),
                        frozen_views=(), walk=True, perf=False, movie=True)
        cases = [
            ("modern", "6.1.1", 0, "checked", None, "modern"),
            ("legacy", "4.4.2", 0, "checked", None, "legacy"),
            ("fallback", "custom-build", 0, "checked", None, "fallback"),
            ("reject-both", "custom-build", 0, "partial", "gap", None),
            ("corrupt", "6.1.1", 1, "error", "error", None),
        ]
        for mode, version, code, status, level, logname in cases:
            tool = root / f"ffmpeg-case-{mode}"
            log = logs / f"{mode}.log"
            _selftest_ffmpeg(tool, version, log, raw, mode)
            out = root / f"out-ff-{mode}"
            proc = _selftest_run([walk_only, "--sections", "walk", "--ffmpeg", tool, "--out", out])
            report = _selftest_report(out)
            check(proc.returncode == code, f"ffmpeg {mode} exit {proc.returncode}: {proc.stdout}\n{proc.stderr}")
            check(report["status"] == status, f"ffmpeg {mode} status {report['status']} {report['issues']}")
            if logname:
                calls = [line for line in log.read_text(encoding="utf-8").splitlines() if line.strip()]
                check(report["walk"].get("video", {}).get("frames") == 3, f"ffmpeg {mode} video {report['walk']}")
                if logname == "fallback":
                    check(len(calls) == 2 and "-fps_mode" in calls[0] and "-vsync 0" in calls[1],
                          f"fallback calls {calls}")
                else:
                    check(len(calls) == 1, f"ffmpeg {mode} calls {calls}")
            else:
                check(_selftest_find(report, stage="walk", level=level), f"ffmpeg {mode} finding {report['issues']}")
                if mode == "reject-both":
                    check(_selftest_find(report, stage="walk", level="gap", text="未完成视频逐帧检查"),
                          "incompatible ffmpeg should be a gap")
                else:
                    check(_selftest_find(report, stage="walk", level="error", text="漫游视频解码失败"),
                          "corrupt stream should be an error")
        out = root / "out-ff-missing"
        proc = _selftest_run([walk_only, "--sections", "walk", "--ffmpeg", root / "no-such-ffmpeg", "--out", out])
        report = _selftest_report(out)
        check(proc.returncode == 0 and _selftest_find(report, stage="walk", level="gap", text="未完成视频逐帧检查"),
              f"missing ffmpeg should be a gap: {proc.returncode} {proc.stderr}")

    print(f"visual-check self-test OK: {checks} checks")
    return 0


if __name__ == "__main__":
    sys.exit(main())
