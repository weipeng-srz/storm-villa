#!/usr/bin/env python3
"""Compare two settled stop-filter captures without loading an app or a GPU.

    bash mac/Tools/culling-capture.sh                 # 24 default views
    bash mac/Tools/culling-capture.sh --lenses        # 26 lenses views
    python3 -B mac/Tools/culling-check.py mac/Proof/cr-<build> [--views lenses]

Requires Python 3.9+, NumPy and Pillow. Reads build.json, allObjects/ and
filtered/ plus their sibling .log files, both generated with PROFILE=1 by a
signed build. `--no-still` is not needed: the A group sets CAPE_NO_STILL=1 and
the B group sets CAPE_NO_STILL=0 (a missing value means the default 0). Every
view needs at least 0.4 s of settled time ((N-1)*min(0.1,DT) >= 0.4) so
StillView's settleTime is reached. Only writes to <build>/culling/.
Exit 2 means invalid evidence. --strict also exits 1 on any report warning.
"""
import argparse
import csv
import hashlib
import io
import json
import math
import os
import re
import statistics
import sys
import tempfile
from datetime import datetime
from pathlib import Path

try:
    import numpy as np
    from PIL import Image
except ImportError:
    sys.exit("culling-check requires Python 3.9+, NumPy and Pillow")

PAIR = ("allObjects", "filtered")
FIELDS = ("draw", "triangles", "particles", "refit")
DEFAULT_VIEWS = [str(i) for i in range(1, 21)] + "poolRake insideSea approach entrySea".split()
# The 26 standard daylight lenses (20 places + 6 extra sets) used by
# `review.sh lenses`; `--views lenses` selects this set. The default capture
# set above is 24 views, so a 26-view capture must pass --views lenses (or the
# explicit names) or the exact-set check fails with a clear message.
LENSES_VIEWS = ("1 2 3 4 6 9 20 19 approach courtGlass poolRake poolDown insideSea "
                "entrySea wood pillow stone stairs dew orchid border palm fig 5 16 bluff").split()
VIEW_SETS = {"default": DEFAULT_VIEWS, "lenses": LENSES_VIEWS}
RANKS = {"p50": 500000, "p95": 950000, "p99": 990000, "p99.9": 999000,
         "p99.99": 999900, "p99.999": 999990, "p99.9999": 999999}
WEATHER = {"rain": "RAIN", "wind": "WIND", "windAngle": "ANGLE", "clouds": "CLOUDS",
           "swell": "SWELL", "mist": "MIST", "hour": "HOUR", "daylight": "DAYLIGHT",
           "lamplight": "LIGHT"}
LIMITS = [
    "镜头和投影矩阵取自拍摄清单中的首帧。未记录后续逐帧镜头、门窗姿态、缓存命中或随机种子。",
    "每个机位只比较末帧 PNG。未测中间帧、移动时的闪烁、HDR 线性光、深度和单独的阴影或反射通道。",
    "提交量仅统计末帧。粒子数是绘制前压实的雨丝和水花实例数，无法由此反推出雨滴发射计算量。",
    "GPU 日志只有前两帧和末帧，精度 0.1 ms。两组顺序采集，未控制温度或后台负载，未做交替重复试验。",
    "未测可持续 FPS、1% Low、P95 帧时间、CPU 时间、内存、功耗和实际 GPU 利用率。提交量差异不代表耗时变化。",
    "只覆盖静态停稳末帧；移动/转向中的遮挡复用、离屏恢复、首帧不空白与单通道独立收益（StillView/ForestStill）请用 still-check、wind-check、CAPE_OCC_STATS 日志与漫游录像复核。",
    "已核对构建清单内的哈希关系及记录标记。未重验应用签名、二进制、全部资源或截图的采集时签名。",
]


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def packed(value):
    # fingerprint.mjs digests JSON.stringify in the manifest's key order.
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"), allow_nan=False).encode()


def unique(pairs):
    obj = {}
    for key, value in pairs:
        require(key not in obj, f"JSON 重复字段 {key}")
        obj[key] = value
    return obj


def number(value):
    return type(value) in (int, float) and math.isfinite(value)


def same(a, b, path="capture"):
    require(type(a) is type(b), f"{path} 数据类型不同")
    if isinstance(a, dict):
        require(a.keys() == b.keys(), f"{path} 字段不同 {sorted(a.keys() ^ b.keys())}")
        for key in a:
            same(a[key], b[key], f"{path}.{key}")
    else:
        require(a == b, f"{path} 不一致，拒绝混合采集记录")


class Evidence:
    def __init__(self, root):
        self.root = root
        self.hashes = {}

    def read(self, name):
        path = self.root / name
        require(path.is_file() and not path.is_symlink(), f"缺少原始文件或文件为软链接 {path}")
        data = path.read_bytes()
        self.hashes[name] = sha(data)
        return data

    def json(self, name):
        data = json.loads(self.read(name), object_pairs_hook=unique)
        require(isinstance(data, dict), f"{name} 必须为 JSON 对象")
        packed(data)  # reject infinities and NaN, including in extension fields
        return data

    def build(self):
        manifest = self.json("build.json")
        build = self.root.name
        require(re.fullmatch(r"cr-[0-9a-f]{16}", build) and manifest["id"] == build,
                "构建目录与 build.json 不一致")
        for group in ("inputs", "resources"):
            items = manifest[group]
            require(isinstance(items, dict) and items and
                    all(re.fullmatch(r"[a-f0-9]{64}", h) for h in items.values()),
                    f"build.json 缺失有效的 {group} 摘要")
        source = sha(packed(manifest["inputs"]))
        expected = "cr-" + sha(packed(dict(source=source, resources=manifest["resources"])))[:16]
        require(manifest["source"] == source and build == expected, "构建清单哈希链不一致")
        return build

    def capture(self, name, build, expected):
        folder = self.root / name
        require(folder.is_dir() and not folder.is_symlink(), f"需要实际采集目录 {name}")
        require(self.read(f"{name}/verified-build.txt").decode().strip() == build,
                f"{name} 构建校验标记不匹配")
        data = self.json(f"{name}/capture.json")
        require(data["build"] == build and data["gpu"].strip(), f"{name} 构建或 GPU 标记缺失")
        created = data.pop("created")
        require(datetime.fromisoformat(created.replace("Z", "+00:00")).tzinfo is not None,
                f"{name} 时间戳缺少时区")
        options = data["options"]
        require(all(isinstance(v, str) for v in options.values()), f"{name} 的环境变量必须是字符串")
        # The A group must explicitly disable the stop filter. The B group is
        # the default (enabled) state, so an unset CAPE_NO_STILL is equivalent
        # to the documented "0" and must not fail an otherwise valid capture.
        expected_flag = "1" if name == PAIR[0] else "0"
        require(options.pop("CAPE_NO_STILL", "0") == expected_flag,
                f"{name} 的 CAPE_NO_STILL 应为 {expected_flag}"
                + ("（A 组须显式设 1）" if name == PAIR[0] else "（B 组设 0，未设即默认 0）"))
        for key in ("JPG", "STEPS", "FREEZE"):
            require(options.get(key, "0") == "0", f"{name} 必须为动态天气下的单张末帧 PNG，检查 {key}")
        for key, option in (("width", "W"), ("height", "H"), ("samples", "N"), ("quality", "LEVEL")):
            require(type(data[key]) is int and data[key] == int(options[option]),
                    f"{name} 的 {key} 与 {option} 不一致")
        w, h, scale = data["width"], data["height"], data["scale"]
        require(16 <= w <= 8192 and 16 <= h <= 8192 and w*h <= 34000000 and
                number(scale) and .5 <= scale <= 1 and 0 <= data["quality"] <= 3 and
                data["samples"] >= 3, f"{name} 尺寸、画质或帧数无效")
        require(scale == float(np.float32(options.get("SCALE", "1"))) and
                all(data["input"+axis] == math.floor(float(np.float32(size*scale))+.5)
                    for axis, size in (("Width", w), ("Height", h))), f"{name} 内部分辨率不匹配")
        dt = float(options["DT"])
        require(0 < dt < math.inf and math.isfinite(float(options["TIME"])), f"{name} 时间设置无效")
        # StillView only starts culling water/contact tiles after settleTime
        # (0.4 s) of unchanged camera. A shorter capture compares the full
        # draw in both groups and cannot attribute anything to the stop
        # filter; reject it before decoding any PNG.
        dwell = (data["samples"] - 1) * min(.1, dt)
        minimum = 1 + math.ceil((.4 - 1e-9) / min(.1, dt))
        require(dwell >= .4 - 1e-9,
                f"{name} 名义停留 {dwell:.4f} s < 0.4 s：StillView 需停稳 0.4 s 才筛选，"
                f"请增大 N（DT={dt:g} 时至少 N={minimum}；生成脚本默认 N=48）")
        for field, option in WEATHER.items():
            value = data["weather"][field]
            require(number(value) and (option not in options or value == float(np.float32(options[option]))),
                    f"{name} 天气字段无效 {field}")
        views = data["angles"]
        require(isinstance(views, list) and views and len(set(views)) == len(views) and
                all(re.fullmatch(r"[a-zA-Z0-9_-]+", v) for v in views), f"{name} 机位列表无效或重复")
        require(set(views) == set(expected) == set(data["poses"]), f"{name} 机位或镜头清单不完整")
        images = {p.name for p in folder.iterdir() if p.suffix.lower() in (".png", ".jpg", ".jpeg")}
        require(images == {v+".png" for v in views}, f"{name} 有缺失或额外图像")
        for view in views:
            pose = data["poses"][view]
            xyz, matrix = pose["position"], pose["viewProjection"]
            params = [pose[k] for k in ("yaw", "pitch", "roll", "zoom", "verticalFovDegrees")]
            require(len(xyz) == 3 and len(matrix) == 16 and all(number(x) for x in xyz+matrix+params)
                    and 0 < params[-1] < 180 and params[-2] > 0 and
                    abs(np.linalg.det(np.array(matrix).reshape(4, 4))) > 1e-12,
                    f"{name}/{view} 镜头参数或投影矩阵无效")
        return data, created

    def log(self, name, data):
        rows = [s.strip() for s in self.read(name+".log").decode().splitlines() if s.strip()]
        build = data["build"]
        require(len(rows) == 2+2*len(data["angles"]) and
                Path(rows[0]).parts[-2:] == (build, name) and rows[1] == f'Build {build} · {data["gpu"]}',
                f"{name}.log 路径、构建、设备或记录数量不符（需要 PROFILE=1 生成的逐机位 "
                "Final submitted 与 GPU 行；请用 mac/Tools/culling-capture.sh）")
        result = {}
        for i, view in enumerate(data["angles"]):
            row, timing = rows[2+2*i:4+2*i]
            key = re.escape(view)
            counts = re.fullmatch(rf"Final submitted {key} (\d+) (\d+) (\d+) (\d+)", row)
            gpu = re.fullmatch(rf'GPU {key} {data["width"]} {data["height"]} ms (\[.*\]) last (\S+)', timing)
            require(counts and gpu, f"{name}.log 机位 {view} 的标签、顺序、尺寸或数据格式不符"
                    "（日志须由 PROFILE=1 生成：Final submitted 与 GPU 行）")
            ms = [float(x) for x in json.loads(gpu[1])] + [float(gpu[2])]
            require(len(ms) == 3 and all(t >= 0 and math.isfinite(t) for t in ms),
                    f"{name}.log 机位 {view} GPU 计时无效")
            result[view] = dict(zip(FIELDS, map(int, counts.groups())), gpu_ms=ms)
        return result

    def png(self, name, size):
        data = self.read(name)
        try:
            return self.decode_png(name, size, data)
        except (OSError, SyntaxError, Image.DecompressionBombError) as exc:
            raise ValueError(f"{name} 文件损坏或解码失败") from exc

    @staticmethod
    def decode_png(name, size, data):
        require(data[12:16] == b"IHDR" and data[24:26] in (b"\x08\x02", b"\x08\x06"),
                f"{name} 需要 8 位 RGB 或 RGBA 原图")
        with Image.open(io.BytesIO(data)) as image:
            require(image.format == "PNG" and image.size == size and not image.is_animated,
                    f"{name} 图像格式或尺寸不符")
            image.verify()
        with Image.open(io.BytesIO(data)) as image:
            image.load()
            require(image.getexif().get(274, 1) == 1, f"{name} 含非标准 EXIF 方向")
            profile = [image.mode] + [image.info.get(k) for k in ("icc_profile", "srgb", "gamma", "chromaticity")]
            pixels = np.asarray(image)
            require(image.mode == "RGB" or (image.mode == "RGBA" and pixels[:, :, 3].min() == 255),
                    f"{name} 含非不透明像素")
            return pixels[:, :, :3], profile


def quantiles(hist, offset=0):
    total = int(hist.sum())
    if not total:
        return dict.fromkeys(RANKS)
    cdf = hist.cumsum()
    return {k: offset+int(np.searchsorted(cdf, (total*n+999999)//1000000)) for k, n in RANKS.items()}


def metrics(hist, channels):
    n = int(hist.sum())
    levels = np.arange(256)
    changed = n-int(hist[0])
    return {
        "pixels": n, "changed": changed, "changed_pct": 100*changed/n,
        "max": int(np.flatnonzero(hist)[-1]), "over_1": int(hist[2:].sum()), "over_4": int(hist[5:].sum()),
        "mean_max": float(hist @ levels)/n, "rgb_mae": float(channels @ levels)/(3*n),
        "rgb_rmse": math.sqrt(float(channels @ (levels**2))/(3*n)),
        "all": quantiles(hist), "changed_only": quantiles(hist[1:], 1),
        "histogram": {str(i): int(hist[i]) for i in np.flatnonzero(hist)},
    }


def compare_pixels(evidence, view, size, totals):
    (a, profile_a), (b, profile_b) = [evidence.png(f"{name}/{view}.png", size) for name in PAIR]
    require(profile_a == profile_b, f"{view} PNG 模式或色彩配置不一致")
    diff = np.abs(np.subtract(b, a, dtype=np.int16))
    peak = diff.max(axis=2)
    hist = np.bincount(peak.ravel(), minlength=256)
    channels = np.bincount(diff.ravel(), minlength=256)
    totals[0] += hist
    totals[1] += channels
    result = metrics(hist, channels)
    if result["max"]:
        y, x = divmod(int(peak.argmax()), size[0])
        result["peak"] = {"x": x, "y": y, PAIR[0]: a[y, x].tolist(), PAIR[1]: b[y, x].tolist()}
    return result


def compare(evidence, expected):
    build = evidence.build()
    (a, created_a), (b, created_b) = [evidence.capture(name, build, expected) for name in PAIR]
    same(a, b)
    before, after = [evidence.log(name, a) for name in PAIR]
    warnings, rows = [], []
    totals = np.zeros((2, 256), dtype=np.int64)
    for view in a["angles"]:
        x, y = before[view], after[view]
        delta = {field: y[field]-x[field] for field in FIELDS}
        delta["gpu_last_ms"] = round(y["gpu_ms"][-1]-x["gpu_ms"][-1], 3)
        pixels = compare_pixels(evidence, view, (a["width"], a["height"]), totals)
        rows.append(dict(view=view, allObjects=x, filtered=y, delta=delta, pixels=pixels))
    tests = [
        ("单个像素 RGB 最大通道差超过 4", lambda r: r["pixels"]["max"] > 4),
        ("变化像素超过画面 0.1%", lambda r: r["pixels"]["changed_pct"] > .1),
        ("绘制调用增加", lambda r: r["delta"]["draw"] > 0),
        ("提交三角形增加", lambda r: r["delta"]["triangles"] > 0),
        ("末帧雨粒子数改变", lambda r: r["delta"]["particles"] != 0),
        ("末帧加速结构更新三角形数改变", lambda r: r["delta"]["refit"] != 0),
        ("末帧提交三角形数未减少", lambda r: r["delta"]["triangles"] == 0),
        ("末帧 GPU 耗时样本升高", lambda r: r["delta"]["gpu_last_ms"] > 0),
    ]
    for title, test in tests:
        affected = [r["view"] for r in rows if test(r)]
        if affected:
            warnings.append({"issue": title, "views": affected})
    elapsed = (a["samples"]-1)*float(a["options"]["DT"])
    counts = {}
    for field in FIELDS:
        x, y = [sum(r[name][field] for r in rows) for name in PAIR]
        counts[field] = dict(allObjects=x, filtered=y, delta=y-x,
                             delta_pct=100*(y-x)/x if x else None,
                             reduced_views=sum(r["delta"][field] < 0 for r in rows))
    timing = {name: statistics.median(r[name]["gpu_ms"][-1] for r in rows) for name in PAIR}
    pixels = metrics(*totals)
    pixels["identical_views"] = [r["view"] for r in rows if not r["pixels"]["changed"]]
    return dict(build=build, common=a, captures={key: dict(created=t, CAPE_NO_STILL=flag)
                for key, t, flag in zip(PAIR, [created_a, created_b], ["1", "0"])},
                nominal_elapsed_s=elapsed, pixels=pixels, counters=counts, gpu_last_median_ms=timing,
                warnings=warnings, unmeasured=LIMITS, views=rows, input_sha256=evidence.hashes,
                script_sha256=sha(Path(__file__).read_bytes()))


def csv_table(rows):
    output = io.StringIO()
    writer = None
    for r in rows:
        p = r["pixels"]
        line = {"view": r["view"]}
        for field in FIELDS:
            for key in (*PAIR, "delta"):
                line[f"{field}_{key}"] = r[key][field]
        for name in PAIR:
            for label, t in zip(["first", "second", "last"], r[name]["gpu_ms"]):
                line[f"gpu_{label}_ms_{name}"] = t
        line["gpu_last_ms_delta"] = r["delta"]["gpu_last_ms"]
        for field in ("pixels", "changed", "changed_pct", "max", "over_1", "over_4",
                      "mean_max", "rgb_mae", "rgb_rmse"):
            line[field] = p[field]
        for dist in ("all", "changed_only"):
            line.update({dist+"_"+k: v for k, v in p[dist].items()})
        for field in ("x", "y", *PAIR):
            line["peak_"+field] = p.get("peak", {}).get(field)
        if writer is None:
            writer = csv.DictWriter(output, fieldnames=line, lineterminator="\n")
            writer.writeheader()
        writer.writerow(line)
    return output.getvalue()


def report_md(report):
    m, p, rows = report["common"], report["pixels"], report["views"]
    timing, opts = report["gpu_last_median_ms"], m["options"]
    worst = [r["view"] for r in rows if r["pixels"]["max"] == p["max"] and p["max"]]
    text = [
        f'# 固定镜头剔除对照 · {report["build"]}', "",
        f'已核对同一构建的 {len(rows)} 对末帧 PNG。共 {p["pixels"]:,} 个像素，'
        f'{p["changed"]:,} 个发生变化（{p["changed_pct"]:.6f}%），最大通道差 {p["max"]}/255。'
        + (f'峰值位于机位 {"、".join(worst)}。' if worst else ""),
        f'像素完全一致的机位为 {"、".join(p["identical_views"]) or "无"}。'
        f'差值大于 1 的有 {p["over_1"]:,} 个像素，大于 4 的有 {p["over_4"]:,} 个。', "",
        'A 组为 `allObjects`（`CAPE_NO_STILL=1`），B 组为 `filtered`（`CAPE_NO_STILL=0`）。'
        '`CAPE_NO_STILL=1` 同时关闭 StillView（水体/接触点/玻璃停稳筛选）与 ForestStill'
        '（细叶遮挡筛选）；Forest 的视锥/面板裁剪（Forest.project）、Visibility 与全部'
        '射线树几何在两组中保持开启。所有差值均为 B 减 A，是两类停稳筛选的共同结果，'
        '不是仅 StillView。',
        f'两组均使用 {m["gpu"]}，输出 {m["width"]} × {m["height"]}，内部 {m["inputWidth"]} × {m["inputHeight"]}，'
        f'画质 {m["quality"]}，每机位 {m["samples"]} 帧。动态天气从 {opts["TIME"]} 秒开始，'
        f'步长 {opts["DT"]} 秒，名义推进 {report["nominal_elapsed_s"]:.6f} 秒。',
        '除采集时间和指定开关外，两组拍摄清单完全相同。构建指纹、验证标记、'
        '日志中的机位顺序、设备、图像尺寸、PNG 类型和成对色彩配置均已核对。'
        f'机位集合按 {"default (24)" if len(rows)==24 else f"显式/预设 ({len(rows)})"} 校验；'
        '如需 26 个标准日景机位，请用 `culling-capture.sh --lenses` 与 `--views lenses`。'
        '每机位末帧前至少停稳 0.4 s。', "",
        '## 警报与复核', "",
        '像素差超过 4 或变化面积超过 0.1% 时列入人工复核。两项阈值仅用于筛查。末帧耗时仅为单次样本。', "",
    ]
    for warning in report["warnings"]:
        text.append(f'- {warning["issue"]}（{len(warning["views"])} 个机位），'
                    f'涉及 {"、".join(warning["views"])}。')
    if not report["warnings"]:
        text.append("本次未触发复核条件。")
    text += ["", "## 末帧提交量", "", "每项合计取各机位最后一次同步提交的计数。", "",
             "|项目|A 合计|B 合计|差值|相对 A|减少机位数|",
             "|---|---:|---:|---:|---:|---:|"]
    for field, label in zip(FIELDS, ["绘制调用", "提交三角形", "雨粒子", "加速结构更新三角形"]):
        c = report["counters"][field]
        pct = f'{c["delta_pct"]:+.4f}%' if c["delta_pct"] is not None else "无基数"
        text.append(f'|{label}|{c["allObjects"]:,}|{c["filtered"]:,}|{c["delta"]:+,}|{pct}|{c["reduced_views"]}|')
    text += ["", f'跨机位末帧 GPU 耗时中位数为 A 组 {timing["allObjects"]:.2f} ms、'
             f'B 组 {timing["filtered"]:.2f} ms。只凭这两组数据，不能把耗时差异归因于剔除。', "",
             "## 像素偏差", "", "原尺寸、无配准、无重采样。偏差为同坐标 8 位 RGB 三通道绝对差的最大值。"
             "分位数取累计直方图中第 ⌈分位 × 像素数⌉ 个样本。坐标从左上角 (0, 0) 起算。"
             f'全部 RGB 通道的平均绝对误差为 {p["rgb_mae"]:.8f}，均方根误差为 {p["rgb_rmse"]:.8f}。', "",
             "|样本|"+"|".join(x.upper() for x in RANKS)+"|", "|---|"+"---:|"*len(RANKS)]
    for key, label in (("all", "全部像素"), ("changed_only", "仅变化像素")):
        text.append(f'|{label}|'+"|".join("—" if v is None else str(v) for v in p[key].values())+"|")
    text += ["", "## 各机位明细", "",
             "机位链接指向 A 组原图，变化像素数链接指向 B 组。Δ 列为末帧提交量变化。"
             "P99.999 计算全部像素，峰值坐标只列第一个。", "",
             "|机位|变化像素|P99.999|最大差|峰值坐标|Δ 调用|Δ 三角形|Δ 雨粒子|Δ 更新三角形|GPU A → B (ms)|",
             "|---|---:|---:|---:|---|---:|---:|---:|---:|---:|"]
    for row in rows:
        v, delta, q = row["view"], row["delta"], row["pixels"]
        xy = f'({q["peak"]["x"]}, {q["peak"]["y"]})' if q["max"] else "—"
        d = "|".join(f"{delta[field]:+,}" for field in FIELDS)
        gpu = " → ".join(f'{row[key]["gpu_ms"][-1]:.1f}' for key in PAIR)
        text.append(f'|[{v}](../allObjects/{v}.png)|[{q["changed"]}](../filtered/{v}.png)|'
                    f'{q["all"]["p99.999"]}|{q["max"]}|{xy}|{d}|{gpu}|')
    text += ["", "## 未测项及证据范围", ""] + ["- "+item for item in LIMITS]
    text += ["", "[逐机位完整数据](views.csv) · [原始计数、直方图与校验摘要](report.json) · "
             "[输入 SHA-256 清单](inputs.sha256)", ""]
    return "\n".join(text)


def export(root, report):
    out = root/"culling"
    files = {
        "views.csv": csv_table(report["views"]),
        "report.json": json.dumps(report, ensure_ascii=False, indent=2, allow_nan=False)+"\n",
        "inputs.sha256": "".join(f"{h}  {name}\n" for name, h in sorted(report["input_sha256"].items())),
        "report.md": report_md(report),
    }
    require(not out.is_symlink(), "拒绝将结果写入软链接目录")
    out.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out) as temp:
        for name, body in files.items():
            (Path(temp)/name).write_text(body, encoding="utf-8")
        for name in files:
            os.replace(Path(temp)/name, out/name)
    return out/"report.md"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build", type=Path, help="mac/Proof/cr-<id>")
    parser.add_argument("--views", nargs="+", default=["default"], metavar="SET|VIEW",
                        help="预期机位集合：default（24 个默认机位，默认）、lenses（26 个标准日景机位）或显式机位名列表")
    parser.add_argument("--strict", action="store_true", help="存在复核警报时仍导出结果并返回 1")
    args = parser.parse_args()
    try:
        views = args.views
        if len(views) == 1 and views[0] in VIEW_SETS:
            views = VIEW_SETS[views[0]]
        root = args.build.resolve(strict=True)
        result = compare(Evidence(root), views)
        path = export(root, result)
    except (OSError, KeyError, TypeError, ValueError, AttributeError, IndexError, OverflowError,
            Image.DecompressionBombError) as exc:
        print(f"校验失败，未更新对照报告。{exc}", file=sys.stderr)
        return 2
    p = result["pixels"]
    print(f'{path} · {len(result["views"])} views · changed {p["changed"]}/{p["pixels"]} · max {p["max"]}/255')
    for warning in result["warnings"]:
        print(f'WARN {warning["issue"]} ({" ".join(warning["views"])})')
    return int(args.strict and bool(result["warnings"]))


if __name__ == "__main__":
    sys.exit(main())
