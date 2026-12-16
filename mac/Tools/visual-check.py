#!/usr/bin/env python3
"""CPU-only CapeRain visual regression from existing PNGs and native benchmark records.

Run from storm-villa with Python 3.9+, Pillow and NumPy. No build or capture is
performed. See visual-check.md for evidence limits, thresholds and invocation.
"""
import argparse
import csv
import hashlib
import html
import json
import math
import os
import re
import shutil
import subprocess
import sys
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
ORIGINAL = ROOT / "mac/Proof/cr-fcfcacb63d56e646"
DAY = "1 2 3 4 6 9 courtGlass stone dew insideSea poolRake poolDown 19 20 approach".split()
NIGHT = ["1", "4"]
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


def previous_build(candidate):
    """Select one older verified build, never one predecessor per view or by directory mtime."""
    direct = (candidate/"capture.json").is_file()
    root = candidate.parent if direct and re.fullmatch(r"cr-[a-f0-9]{16}", candidate.parent.name) else candidate
    anchor = root/"lenses/capture.json"
    if not anchor.exists():
        anchor = candidate/"capture.json" if direct else root/"night/capture.json"
    if not anchor.is_file():
        return None

    def created(meta):
        instant = datetime.fromisoformat(meta["created"].replace("Z", "+00:00"))
        require(instant.tzinfo is not None, "拍摄时间缺少时区")
        return instant

    current = load(anchor)
    cutoff = created(current)
    # A standalone development capture may live outside mac/Proof.
    pool = root.parent
    if not any(pool.glob("cr-*/lenses/capture.json")):
        pool = ORIGINAL.parent
    eligible = []
    for path in pool.glob("cr-*/lenses/capture.json"):
        folder = path.parent.parent
        if folder == root or folder.name == current["build"] or not re.fullmatch(r"cr-[a-f0-9]{16}", folder.name):
            continue
        stamp = path.parent/"verified-build.txt"
        if not stamp.is_file():
            continue
        meta = load(path)
        instant = created(meta)
        if instant < cutoff:
            require(stamp.read_text().strip() == meta["build"] == folder.name, f"历史构建标记不一致 {folder}")
            eligible.append((instant, folder))
    eligible.sort(reverse=True)
    if len(eligible) > 1:
        require(eligible[0][0] != eligible[1][0], "前两组拍摄时间相同，请用 --baseline 指定")
    return eligible[0][1] if eligible else None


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

    def guarded(self, stage, fn, *args):
        try:
            return fn(*args)
        except ISSUES as exc:
            self.add("error", stage, f"{type(exc).__name__} {exc}")

    def track(self, path):
        name = str(path)
        if name not in self.inputs:
            self.inputs[name] = digest(path)
        return self.inputs[name]

    def register(self, root, path, m, *, capture=False, adapter=False):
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
        stamp = path.parent / "verified-build.txt"
        if capture or stamp.exists():
            if stamp.exists():
                require(stamp.read_text().strip() == build, f"{stamp} 构建号不符")
                self.track(stamp)
                note = "已核对 verified-build.txt"
            elif build != "development":
                raise ValueError(f"缺少构建标记 {stamp}")
        if adapter:
            note = "补拍相机适配器 · " + note
        self.track(path)
        self.sources[str(path)] = dict(build=build, evidence=note, created=m.get("created"))

    def captures(self, root, group):
        if root is None:
            return {}
        if (root/"capture.json").is_file():
            folders = [root] if group == self.args.group else []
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
            adapter = p.name == "baseline" and root.name == ORIGINAL.name
            self.register(root, path, m, capture=True, adapter=adapter)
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

    def image(self, label, entry, ref, mismatches, pose_status):
        path, meta = entry["path"], entry["meta"]
        self.track(path)
        rgb = read_png(path, meta)
        data, tiles = metrics(rgb)
        for level, text in absolute(data, label.startswith("night/")):
            self.add(level, label, text)
        item = dict(view=label, file=str(path), pose=pose_status, current=data, regions=region_metrics(label, rgb),
                    comparison="unavailable", mismatches=mismatches)
        self.images.append(item)
        if not ref:
            if self.args.baseline is not None:
                self.add("gap", label, "无同机位基线，仅检查当前截图")
            return
        old = ref["path"]
        self.track(old)
        if old == path:
            prior_rgb, previous, old_tiles = rgb, data, tiles
        else:
            prior_rgb = read_png(old, ref["meta"])
            previous, old_tiles = metrics(prior_rgb)
        item.update(reference=str(old), baseline=previous, baseline_regions=region_metrics(label, prior_rgb))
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
        current = self.captures(self.args.candidate, group)
        if not current:
            self.add("gap", group, "未提供该组截图")
            return
        before = self.captures(self.args.baseline, group)
        requested = subset if subset else (NIGHT if group == "night" else DAY)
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
            self.guarded(key, self.image, key, now, old, differences, state)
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
        group = self.args.group
        shots = self.captures(folder, group)
        require(shots, f"{folder} 需要 capture.json")
        build = self.builds.get(str(self.args.candidate))
        if build is not None:
            require(self.builds[str(folder)] == build, f"额外序列与当前构建不同 {folder}")
        for v, item in shots.items():
            if self.args.views and v not in self.args.views:
                continue
            label = f"{folder.name}/{v}"
            self.guarded(label, self.sequence, label, item)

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
            self.guarded(label, self.image, label, point, previous.get(i), diff, state)
        movie = local(self.args.candidate/"walk", m["movie"])
        if not movie.exists():
            self.add("gap", "walk", "缺少漫游视频，仅核对轨迹和检查点")
        elif self.args.ffmpeg:
            self.track(movie)
            self.walk["video"] = video_check(movie, len(route), self.args.ffmpeg)
            v = self.walk["video"]
            if v["black_frames"] or v["peak_mean_jump"] > 18 or v["peak_flash_pct"] > 18:
                self.add("warn", "walk", "视频存在黑帧或大面积单帧突变，检查记录帧号")
        else:
            self.add("gap", "walk", "未指定可用的 FFmpeg，未解码视频逐帧检查")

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
        logs = sorted(self.args.candidate.glob("*.log")) + self.args.log
        pattern = re.compile(r"fatal error|\b(?:shader|metal|pipeline|resource|texture|asset)\b.{0,70}"
                             r"(?:failure|error|failed|not found|missing)|(?:failed to (?:load|compile|open))|"
                             r"\berror:|\b(?:not found|missing) (?:asset|resource|texture)|"
                             r"(?:纹理|资源|着色器).{0,24}(?:失败|缺失|报错|不存在)", re.I)
        for path in logs:
            self.track(path)
            for i, line in enumerate(path.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
                if pattern.search(line):
                    self.add("warn", "log", f"{path.name} 第 {i} 行 {line[:180]}")
        self.add("note", "log", f"检查了 {len(logs)} 个日志文件。未收集的控制台或编译错误无法核对")

    def run(self):
        direct = (self.args.candidate/"capture.json").is_file()
        if self.args.baseline is None:
            self.add("gap", "baseline", "无更早的已核对构建，仅检查本轮输入")
        elif self.args.baseline == self.args.candidate:
            self.add("note", "baseline", "同一目录自检，仅确认数据与检查流程")
        groups = [self.args.group] if direct else self.args.sections
        for group in groups:
            if group in ("lenses", "night"):
                self.guarded(group, self.fixed, group, self.args.views if direct or group == "lenses" else None)
            else:
                self.guarded(group, self.walk_checks if group == "walk" else self.performance)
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


def video_check(movie, frame_count, ffmpeg):
    """Optional software-only decode. No video frames are exported."""
    command = [str(ffmpeg), "-v", "error", "-nostdin", "-hwaccel", "none", "-threads", "2",
               "-i", str(movie), "-map", "0:v:0", "-an", "-sn", "-dn",
               "-vf", "scale=320:180:flags=area", "-fps_mode", "passthrough", "-pix_fmt", "gray", "-f", "rawvideo", "-"]
    black, peak, flash = [], (0., 0), (0., 0)
    prev = diff = None
    n = 0
    with subprocess.Popen(command, stdout=subprocess.PIPE) as proc:
        while True:
            raw = proc.stdout.read(320*180)
            if not raw:
                break
            require(len(raw) == 320*180, "漫游视频帧被截断")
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
        require(proc.wait() == 0 and n == frame_count, f"漫游视频解码失败或帧数不符 {n}/{frame_count}")
    return dict(frames=n, black_frames=black, peak_mean_jump=peak[0], jump_at=peak[1],
                peak_flash_pct=flash[0], flash_at=flash[1])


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
            '<h1>岬雨 · 视觉回归</h1><a href="views.csv">图像指标</a>　<a href="regions.csv">局部指标</a>　<a href="report.json">完整报告</a>',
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
    parser.add_argument("candidate", type=Path, help="Proof root or one directory containing capture.json")
    parser.add_argument("--baseline", type=Path, help="Override the preceding verified build with a Proof or capture directory")
    parser.add_argument("--out", type=Path, required=True, help="Report directory, e.g. Proof/BUILD/visual")
    parser.add_argument("--sections", nargs="+", choices=("lenses", "night", "walk", "performance"),
                        default=["lenses", "night", "walk", "performance"])
    parser.add_argument("--group", choices=("lenses", "night"), help="Role of a single capture directory")
    parser.add_argument("--views", nargs="+", help="Subset of day views or names in a single capture directory")
    parser.add_argument("--sequence", action="append", type=Path, default=[], help="Additional STEPS=1 captures")
    parser.add_argument("--ffmpeg", default=shutil.which("ffmpeg"), help="Optional software FFmpeg for walk video")
    parser.add_argument("--log", type=Path, action="append", default=[], help="Additional build or console log")
    parser.add_argument("--strict", action="store_true", help="Also exit 2 on warnings or missing coverage")
    args = parser.parse_args()
    for key in ("candidate", "out"):
        setattr(args, key, getattr(args, key).expanduser().resolve())
    args.selection = "explicit" if args.baseline else "previous-verified"
    try:
        args.baseline = args.baseline.expanduser().resolve() if args.baseline else previous_build(args.candidate)
    except ISSUES as exc:
        parser.error(f"选择上一轮构建失败，可显式指定 --baseline。{exc}")
    args.sequence = [p.expanduser().resolve() for p in args.sequence]
    args.log = [p.expanduser().resolve() for p in args.log]
    if args.group is None:
        args.group = "night" if args.candidate.name == "night" else "lenses"
    for folder in (args.candidate, args.baseline, *args.sequence):
        if folder is None:
            continue
        if not folder.is_dir():
            parser.error(f"目录不存在 {folder}")
        if args.out == folder or (folder in args.out.parents and args.out != args.candidate/"visual"):
            parser.error("请将报告写入本轮 visual 子目录或输入目录之外")
    return Review(args).run()


if __name__ == "__main__":
    sys.exit(main())
