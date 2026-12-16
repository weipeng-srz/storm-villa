# 岬雨视觉回归

在 `storm-villa` 目录运行 [visual-check.py](visual-check.py)。脚本只读取已有的原生测试产物，在 CPU 上分析。需要 Python 3.9 或更新版本、NumPy、Pillow。可选的 FFmpeg 需要支持 H.264 解码和 rawvideo 输出。脚本通过 `-hwaccel none` 关闭硬件解码。

## 每轮使用

先按[原生验收指南](../../docs/VALIDATION.md)构建并采集当前包。在仓库根目录运行以下命令。

```sh
id="$(node mac/Tools/fingerprint.mjs verify mac/Build/岬雨.app)"
current="mac/Proof/$id"
python3 -B mac/Tools/visual-check.py "$current" --out "$current/visual"
```

默认按 `lenses/capture.json` 的拍摄时间查找较早且带 `verified-build.txt` 的构建，检查目录名、构建号和标记。没有符合条件的历史采集时只报告本轮。首次比较可先保存现有实拍，再修改源码并构建新包。把前一次的目录存为 `previous` 后可显式指定基准。

```sh
python3 -B mac/Tools/visual-check.py "$current" --baseline "$previous" --out "$current/visual"
python3 -B mac/Tools/aa-check.py "$previous/lenses" "$current/lenses" \
  --out "$current/aa" --require-stamp --require-poses
```

白天采集优先读取 `lenses`，同一构建中的 `baseline` 可补缺。夜景读取 `night`。连续漫游只与另一轮同编号的行走检查点比较，避免误用同名固定机位。

- `--sections lenses night walk performance` 为完整目录的默认检查范围。可选其中一项或多项。
- `--views` 指定白天机位或独立截图子集。正式轮默认检查 1、2、3、4、6、9、courtGlass、stone、dew、insideSea、poolRake、poolDown、19、20、approach。夜景检查 1 和 4。
- `--sequence DIR` 追加同构建的 `STEPS=1` 连续 PNG，可重复。主目录有序列时自动检查。冻结序列与动态序列分开记录。
- `--ffmpeg PATH` 指定解码程序，默认查找 PATH 中的 ffmpeg。无解码器时仍核对漫游检查点和 camera.csv。可通过 `--log PATH` 追加编译、控制台或资源加载日志。
- 默认退出码 0 表示脚本未发现硬错误，仍需查看警报和缺项。1 表示数据错误、黑屏或单色画面等硬错误。使用 `--strict` 后，警报或缺项也会返回 2。命令行参数错误同样返回 2。

## 报告与证据限制

- `index.html` 左列为基线，右列为本轮。点击图片直接打开原图。图注包含实际构建目录、分组和文件名。移动报告时保留它与两轮原图的相对位置。
- `views.csv` 按机位列出基线、本轮和差值。最后两列为相对报告目录的两张原图路径。`regions.csv` 给出采样框、亮度、边缘、孤立亮点和暖色占比，含湿石平台、台阶、近处石板和灯光倒影。
- `report.json` 记录基线选择方式、图片绝对路径、输入 SHA-256、检查脚本哈希、相机参数、序列、性能、警报和未覆盖项。构建标记仅用于核对记录一致性，代码签名需单独验证。

视角状态 `matched` 表示双方已记录的位姿和采样参数可核对。`named-only` 代表至少一侧缺少完整位姿，仅按同名机位和可用参数比较。`incompatible` 保留原始指标并跳过差值。缺少同角度原图为 `unavailable`。旧版未保存的环境选项按当时默认值归一化，包括由旧风向向量换算的 −25.53973°。元数据没有记录的随机种子和隐含渲染状态无法确认。

亮度采用原尺寸输出 RGB 的加权值，范围 0–255。比较 16×9 分块的亮度和高频细节，检查黑屏、洋红异常、曝光变化、纹理损失、阴影压黑和边缘强度。连续 PNG 计算相邻亮度跳变、三帧反转比例及通道极差。漫游视频逐帧解码到 320×180 灰度，仅筛查黑帧和较大的亮度突变。反转还可能来自镜头运动、波浪或闪电。静帧不能证明无闪烁，图像指标不能证明资源完整、物体无穿模或材质物理正确。

性能依据 `frames.csv` 重算平均 FPS、最近秩 P95/P99、CPU 和 GPU 耗时，并核对 `perf.json`。样本达到 100 帧时按最慢的向上取整 1% 帧耗时求平均后换算 1% Low。相同条件下，FPS 下降超过 10%、1% Low 下降超过 12%、P95 或 GPU 均值增加超过 12% 会标记复核。离屏测试未覆盖真实桌面呈现、音频和窗口系统开销。所有阈值均用于筛查，视觉质量由独立人工验收。
