# 岬雨视觉回归

在 `storm-villa` 目录运行 [visual-check.py](visual-check.py)。脚本只读取已有的原生测试产物，在 CPU 上分析，不构建、不采集。需要 Python 3.9 或更新版本、NumPy、Pillow。可选的 FFmpeg 需要支持 H.264 解码和 rawvideo 输出：5.1 或更新版本使用 `-fps_mode passthrough`，旧版自动回退 `-vsync 0`；缺少或不兼容的解码器记为覆盖缺项（gap），不当作数据错误。脚本通过 `-hwaccel none` 关闭硬件解码。可用 `python3 -B mac/Tools/visual-check.py --self-test` 运行合成夹具自检（写临时目录，不触碰仓库）。

## 每轮使用

先按[原生验收指南](../../docs/VALIDATION.md)构建并采集当前包。在仓库根目录运行以下命令。

```sh
id="$(node mac/Tools/fingerprint.mjs verify "$(bash mac/Tools/app-path.sh --require)")"
current="mac/Proof/$id"
python3 -B mac/Tools/visual-check.py "$current" --out "$current/visual"
```

默认按 `lenses/capture.json` 的拍摄时间查找较早、带 `verified-build.txt` 且记录完整的构建，检查目录名、构建号和标记；缺少构建标记或损坏的旧构建会被跳过并给出 note，可显式 `--baseline` 指定。没有符合条件的历史采集时只报告本轮。首次比较可先保存现有实拍，再修改源码并构建新包。把前一次的目录存为 `previous` 后可显式指定基准。

```sh
python3 -B mac/Tools/visual-check.py "$current" --baseline "$previous" --out "$current/visual"
python3 -B mac/Tools/aa-check.py "$previous/lenses" "$current/lenses" \
  --out "$current/aa" --require-stamp --require-poses
```

构建目录按 `lenses`、`night`、`frozen` 子目录识别；同一构建中的 `baseline/` 可补缺。夜景读取 `night`。连续漫游只与另一轮同编号的行走检查点比较，避免误用同名固定机位。

- 默认检查范围为 `lenses night walk performance`，并在 `frozen/` 存在时自动加入冻结序列；`--sections` 可选其中一项或多项（含 `frozen`）。`--sequence DIR` 可追加同构建的 `STEPS=1` 连续 PNG，可重复；主目录有序列时自动检查。冻结序列与动态序列分开记录。
- 日景机位覆盖全部已拍摄的 `lenses` 机位（完整采集为 26 个：`1 2 3 4 6 9 20 19 approach courtGlass poolRake poolDown insideSea entrySea wood pillow stone stairs dew orchid border palm fig 5 16 bluff`）；标准机位未拍到会作为 gap 报告，不静默丢弃。夜景默认 `1 4`。
- `--views` 指定白天机位或单个 capture 目录的子集；被 `--views` 排除的已拍摄机位以 note 说明，`frozen`/`--sequence` 也会按同一列表过滤。
- `--group lenses|night` 用于单个 capture 目录（构建目录无需指定）；`--ffmpeg PATH` 指定解码程序，默认查找 PATH 中的 ffmpeg；`--log PATH` 追加编译/控制台/资源加载日志（单个日志缺失或不可读记为 gap，其余日志继续检查）。
- `--out` 必须写本轮 `visual/` 子目录或输入目录之外；非空目录只有是既有 visual-check 报告时才允许覆盖。`--strict` 让告警或缺项也返回 2。
- 默认退出码 0 表示未发现硬错误，仍需查看警报和缺项；1 表示数据错误、黑屏或单色画面等硬错误；`--strict` 下告警/缺项返回 2；命令行参数错误返回 2。

**构建标记。** 非 `development` 的截图、walk 与 performance 记录都必须带 `verified-build.txt`（由 `review.sh`/`benchmark.sh` 写入）；缺少标记会报错，而不是只给 note。`report.json` 记录输入 SHA-256 与检查脚本哈希，构建标记只用于核对记录一致性，代码签名需另行验证。

## 报告与证据限制

- `index.html` 左列为基线，右列为本轮。点击图片直接打开原图。图注包含实际构建目录、分组和文件名。移动报告时保留它与两轮原图的相对位置。
- `views.csv` 按机位列出基线、本轮和差值（亮度分位数、边缘、纹理、块差/相关、改变像素比例等）。`regions.csv` 给出采样框、亮度、边缘、孤立亮点和暖色占比，含湿石平台、台阶、近处石板和灯光倒影。`report.json` 记录基线选择方式、图片路径、输入 SHA-256、检查脚本哈希、相机参数、序列、性能、警报、缺项与限制。
- 视角状态 `matched` 表示双方已记录的位姿和采样参数可核对。`named-only` 代表至少一侧缺少完整位姿，仅按同名机位和可用参数比较；有 pose 记录但字段不全的旧记录会作为数据错误，不按 `named-only` 处理。`incompatible` 保留原始指标并跳过差值。缺少同角度原图为 `unavailable`。旧版未保存的环境选项按当时默认值归一化，包括由旧风向向量换算的 −25.53973°。元数据没有记录的随机种子和隐含渲染状态无法确认。
- 亮度采用原尺寸输出 RGB 的加权值，范围 0–255。比较 16×9 分块的亮度和高频细节，检查黑屏、洋红异常、曝光变化、纹理损失、阴影压黑和边缘强度。连续 PNG 计算相邻亮度跳变、三帧反转比例及通道极差。漫游视频逐帧解码到 320×180 灰度，仅筛查黑帧和较大的亮度突变；缺少或不兼容解码器记为缺项。反转还可能来自镜头运动、波浪或闪电。静帧不能证明无闪烁，图像指标不能证明资源完整、物体无穿模或材质物理正确。
- 性能依据 `frames.csv` 重算平均 FPS、最近秩 P95/P99、CPU 和 GPU 耗时，并核对 `perf.json`；测量不足 30 秒、缺预热帧或明显热负载会给出 warning/note。样本达到 100 帧时按最慢的向上取整 1% 帧耗时求平均后换算 1% Low。相同条件下，FPS 下降超过 10%、1% Low 下降超过 12%、P95 或 GPU 均值增加超过 12% 会标记复核。离屏测试未覆盖真实桌面呈现、音频和窗口系统开销。所有阈值均用于筛查，视觉质量由独立人工验收。
- 画面差异的成对工具是 `paired-check`（`diff/`、`diff.json`、`changedOver10/24` 等与 `VISUAL_ENFORCE=1`，见[验收指南](../../docs/VALIDATION.md)）；它不替代本脚本的截图比较。本脚本的暖色阈值与 `regions.csv` 口径不同于 [独立视觉审查](../../docs/VISUAL_REVIEW.md) 的暖色/坐标定义，不能直接对照。
