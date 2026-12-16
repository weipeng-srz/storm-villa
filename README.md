# 岬雨 · Cape Rain

macOS 原生第一人称漫游，当前源码版本 **1.5（27）**。从观景露台沿无边泳池走进雨庭，再从客厅上楼。可以靠近玻璃观察水痕、在座位上看海，或去二楼健身房。场景包含 20 个地点和 28 个可入座位置。

应用使用 Swift、AppKit、MetalKit 和 Metal 光线追踪。Node.js 与 Three.js 只在开发机上生成网格、灯位、导航和天气数据。运行已构建的应用无需 Node.js、网络或额外服务。

## 从源码启动

准备一台运行 macOS 14 或更高版本的 Apple 芯片 Mac。GPU 必须支持 Metal 光线追踪。开发机需安装 Xcode 命令行工具和 Node.js 22 或更新版本，建议在本地 APFS 卷构建。着色器由 Metal 在启动时编译。参考测试机为 M3 Max，40 核 GPU，64 GB 统一内存。

在此仓库根目录执行以下命令。

```sh
npm ci
npm test
npm run build
open "mac/Build/岬雨.app"
```

构建会生成导航表、烘焙场景、编译 arm64 程序并执行本地临时签名。应用包约 1.3 GiB。再次构建时，只有在新包签名和资源校验通过后才会替换同名旧包。仓库只保存源码、资源、测试和文档。

## 漫游操作

|操作|按键或鼠标|
|---|---|
|移动和加速|W A S D 或方向键，按住 Shift 加速|
|看向四周和变焦|移动鼠标，滚轮变焦。Esc 释放鼠标|
|菜单和返回漫游|Tab 或 Esc，⌘0 返回|
|切换地点|1 至 9 直达前九处，Q 和 E 切换。⌘L 查看全部 20 处|
|自动漫步、回露台、去健身房|T、R、G|
|入座、起身、触碰水面|靠近座位按 Z，移动键也可起身。单击池水产生涟漪|
|暂停风雨与海浪、切换步行起伏、静音|空格、B、M|
|画质、超分辨率、帧率与分辨率|⌘1、X、I|
|全屏、提示、退出|F、H、⌘Q|
|摄影设置、当前取景、竖版壁纸|⌘4、P、V|

照片保存到用户的 `~/Pictures/岬雨`。画质菜单提供流畅、高画质、极致光追和摄影四档。首次启动默认极致光追、原生比例、自适应窗口。追求静态细节可选摄影档，暂停风雨后用 P 拍摄。高分辨率导出支持 4K 和 8K。

**优先漫游流畅度**时可先选流畅、1080p 和 MetalFX 均衡，用 I 核对实际绘制尺寸。本次 M3 Max 四机位离屏复测中，流畅档原生 1080p 平均 30.82 FPS，MetalFX 均衡从 1280 × 720 放大到 1080p 时平均 40.65 FPS。窗口实际呈现与离屏测量口径不同，尚未达到稳定 60 FPS。各档数据见[实测报告](docs/PERFORMANCE_REPORT.md)。

## 检验与清理

|命令|用途|
|---|---|
|`npm test`|运行离线建模、行走、植被、海面和雨水测试，无需先打包|
|`npm run verify`|核对当前源文件、模型输入和包内资源指纹，打印构建编号|
|`npm run smoke`|用已签名应用测试原生窗口、鼠标、菜单、入座和 MetalFX|
|`npm run check`|检查导航、门窗、风雨、植物、音频、座位、遮挡和几何|
|`npm run bench`|按 1、2、3、6 号机位测量 1080p 离屏帧时间|
|`npm run bench -- present`|打开不抢焦点的小型测试窗口，采集实际呈现时间|
|`npm run bench -- walk`|按固定输入录制带环境声的连续漫游并核对相机轨迹|
|`npm run clean`|删除本仓库的构建缓存、已识别的岬雨应用包及生成的导航表，保留验收记录|
|`npm run clean -- --proof`|额外删除本仓库 `mac/Proof` 下按构建编号存放的全部验收记录|

除离线单测外，应用验收命令均需先运行 `npm run build`。截图和测试结果写入 `mac/Proof/<构建编号>/<标签>/`，同一构建拒绝覆盖已有标签。清理命令不会删除个人照片，也不会卸载依赖。要复验一轮固定机位、帧稳定性和漫游，请按[验收指南](docs/VALIDATION.md)操作。

## 源码与文档

|路径|内容|
|---|---|
|[mac/Sources](mac/Sources/)|应用入口、实时渲染、交互、导航、声音|
|[mac/Shaders](mac/Shaders/)|Metal 材质、照明、风雨、海洋、泳池和成像|
|[mac/Scene](mac/Scene/) 与 [mac/Models](mac/Models/)|基础场景、几何构造器、建筑细节、植被、家具与陈设|
|[assets](assets/) 与 [mac/Resources](mac/Resources/)|六张环境纹理、馆藏拼版与作品清单|
|[mac/Tools](mac/Tools/) 与 [tests](tests/)|离线烘焙、指纹、性能测量、回归与画面分析|
|[CapeRain-Codex](CapeRain-Codex/)|原始构图和目标参考图，仅供视觉对照|

- [工程目标](docs/MASTER_PLAN.md) · [渲染架构](docs/RENDERING_ARCHITECTURE.md) · [资源来源与许可](docs/ASSET_LICENSES.md)
- [验收指南](docs/VALIDATION.md) · [实测性能](docs/PERFORMANCE_REPORT.md) · [独立视觉审查](docs/VISUAL_REVIEW.md)
- [迭代记录](docs/ITERATION_LOG.md) · [协作分工](docs/AGENT_TASKS.md) · [下一步](docs/NEXT_ACTIONS.md)
