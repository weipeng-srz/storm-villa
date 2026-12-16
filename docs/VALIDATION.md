# 从干净源码验收岬雨

以下命令均从 Git 仓库根目录运行。使用 macOS 14 或更高版本、Apple 芯片、支持 Metal 光追的 GPU、Swift 命令行工具，以及 Node.js 22 或更新版本。验收脚本在本地构建和运行。不要在同一目录同时执行清理、构建和验收。

## 1. 核对当前应用

```sh
npm ci
npm test
npm run build
npm run verify
export EXPECTED_BUILD="$(node mac/Tools/fingerprint.mjs verify mac/Build/岬雨.app)"
codesign --verify --deep --strict "mac/Build/岬雨.app"
npm run smoke
open "mac/Build/岬雨.app"
```

`npm test` 可独立运行。`npm run build` 先生成 `mac/Resources/route.json`，再烘焙网格、天气场和光源。应用启动后按 I，核对构建号、实际渲染尺寸和帧率。先检查雨庭的灯影和近叶，再到客厅体验入座、看海、起身、开门和自动漫步。开始计时前退出交互应用，避免第二个渲染进程影响读数。

`EXPECTED_BUILD` 只适用于这一轮。修改渲染源文件、模型、纹理或其他指纹输入后，重新构建并更新此变量。`build.json` 的编号取决于源码和包内资源，同一应用版本可以有不同构建号。`npm run verify` 校对文件指纹，窗口脚本另验签名和可执行文件自报的编号。

## 2. 复现固定机位

```sh
W=1920 H=1080 N=8 LEVEL=2 TIME=4.735 DT=0.016 \
  bash mac/review.sh lenses 1 2 3 4 6 9 20 19 approach courtGlass poolRake poolDown insideSea entrySea wood pillow stone stairs dew orchid border palm fig 5 16 bluff
W=1920 H=1080 N=8 LEVEL=2 TIME=4.735 DT=0.016 DAYLIGHT=.085 RAIN=1 WIND=.92 LIGHT=1 \
  bash mac/review.sh night 1 4
W=1280 H=720 N=12 FREEZE=1 DT=.016 STEPS=1 TIME=4.735 LEVEL=2 \
  bash mac/review.sh frozen 1 4 6 9 courtGlass stairs
bash mac/check.sh checks frozen
```

运行完成后查看 `mac/Proof/$EXPECTED_BUILD/` 中的 `capture.json`、PNG 和 `verified-build.txt`。`lenses` 是 26 个日景机位，`night` 是两个低天光机位。`frozen` 固定模拟时间逐帧保留 PNG，用于检查建筑边缘和时域历史。它无法代替动态风雨下的连续漫游。只做常规回归时可运行 `npm run check`，无需先拍摄。

可选的摄影分辨率验证会占用更多显存和时间。

```sh
W=3840 H=2160 DT=0 N=16 LEVEL=3 bash mac/review.sh photo4k 1
W=7680 H=4320 DT=0 N=16 LEVEL=3 bash mac/review.sh photo8k 1
```

## 3. 分别测试帧时间、窗口和漫游

每项单独运行，避免多个程序争用 GPU。`npm run bench` 默认生成唯一标签。用以下命令可得到适合视觉审查的固定目录名。

```sh
npm run bench -- performance performance
npm run bench -- present present-1-q2
npm run bench -- paired paired
npm run bench -- passes passes
npm run bench -- walk walk
```

|模式|测量或输出|限制|
|---|---|---|
|performance|四机位，1080p 原生比例，预热 4 秒并测量约 32 秒。输出 perf.md、perf.json、frames.csv|同步等待命令缓冲区完成，未含窗口合成、交互、菜单和声音|
|present|1 号机位，原生 1920 × 1080 纹理、4 秒预热、30 秒测量。输出 summary.json 和 frames.json|小型鼠标穿透窗口，按实际呈现时间计数。报告无有效时间戳的帧数，不能代表全屏实玩|
|paired|同一 GPU、同一场景的两份状态交替执行 AB 和 BA，默认对照停稳筛选和室内光路复用|比较每帧工作量。两份状态并存提高内存负载|
|passes|测量光追结构更新、主视图、水体、天气、成像等阶段|插入采样或同步会改变调度，阶段耗时不能相加换算 FPS|
|walk|56 秒确定性输入，默认 1280 × 720、30 帧每秒。录制相机表、检查点和带 48 kHz 立体声的影片|编码帧率固定。帧率结论只来自性能测量|

已存在的固定标签会被拒绝覆盖。保留旧轮时给新的一次测量换标签，例如 `LEVEL=1 npm run bench -- performance high-1080`。不同构建会写入不同目录。

## 4. 核对画面

可选的 [Python 审查工具](../mac/Tools/visual-check.md)需要 Python 3.9+、Pillow 和 NumPy。安装有 FFmpeg 时还会逐帧分析录像。先核对程序输出的构建标记与相机参数，再查看告警。

```sh
current="mac/Proof/$EXPECTED_BUILD"
python3 -B mac/Tools/visual-check.py "$current" --out "$current/visual"
open "$current/visual/index.html"
```

## 5. 清理

- `npm run clean` 删除构建缓存、可重新生成的路线和标识符匹配的应用。它保留验收记录和安装好的 Node 依赖。
- `npm run clean -- --proof` 还会删除按构建编号分组的本地验收输出。需要比较时，先保存所需的截图和报告。
- `node_modules` 可以单独移除，下次运行 `npm ci` 可恢复。上述路径均不进入版本控制。个人摄影目录不在清理范围内。
