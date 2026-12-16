# 《岬雨》原生版资源、授权与驻留预算

适用版本为 1.5（27）。原生资源清单见 [AssetCatalog.swift](../mac/Sources/AssetCatalog.swift)，打包路径见 [bake.mjs](../mac/Tools/bake.mjs)。应用从本地 `Contents/Resources` 加载。文中的外部链接只供核对来源。第三方组件、馆藏署名与生成内容的汇总见仓库根目录 [NOTICE](../NOTICE)；生成输入、C2PA 与许可边界的说明见[来源、生成与许可说明](SOURCE_PROVENANCE.md)。

## 作品与许可

|资源|来源与使用范围|
|---|---|
|六张环境与材质 PNG|由 **ChatGPT / gpt-image（OpenAI Media Service API）** 按[生成记录](prompts.md)的提示词生成；文件保留 C2PA 2.2 清单与不可见水印。沿用项目内生成的文件。仓库没有为这些生成图另行声明开源许可证，**不将它们列为 CC0**；生成工具条款适用，详见[来源说明](SOURCE_PROVENANCE.md)。|
|[Gallery.png](../mac/Resources/Gallery.png)|馆藏开放图像共 23 件，分配到 33 个画面。完整题名、作者、馆藏编号、署名、原图、开放状态链接、裁切及拼版坐标见随包的 [Gallery.md](../mac/Resources/Gallery.md)。图像经过色彩空间转换、裁切、缩放、留边和拼版；源图为 CC0 / 公有领域，拼版自身许可尚未单独声明。|
|三维模型与材质|[建筑和场景生成](../mac/Scene/estate.js)、[原生模型](../mac/Models/)与 [Metal 着色器](../mac/Shaders/)共同生成。原生烘焙输出顶点和索引，不读取外部 GLTF、GLB、游戏模型或付费材质库。项目没有独立发布这些资产的开源许可。|
|程序场、声音和图标|[云湿度](../mac/Scene/clouds.js)、[海面微观场](../mac/Scene/swell.js)和[降雨接触点](../mac/Scene/hydroAtlas.js)由代码生成。[Sound.swift](../mac/Sources/Sound.swift)实时合成声场。[Icon.swift](../mac/Tools/Icon.swift)绘制应用图标。漫游验收用 WAV、视频与截图不参与场景加载。|
|Three.js 0.180.0|[构建依赖](../package.json)用于离线生成几何。保留 three.js authors 2010–2025 的 [MIT 声明](https://github.com/mrdoob/three.js/blob/r180/LICENSE)。[构建脚本](../mac/build.sh)把当前依赖的完整许可复制为 `THREE-LICENSE.txt`；完整文本同时列在 [NOTICE](../NOTICE)。|
|参考图|[改造前截图](../CapeRain-Codex/01-current.webp)与[目标参考图](../CapeRain-Codex/02-target.png)不进入应用包；角色、C2PA 与生成输入关系见[参考图边界](#参考图边界)与[来源说明](SOURCE_PROVENANCE.md)。|

### 生成工具、C2PA 与不可见水印

六张环境纹理与 `02-target.png` 的 PNG `caBX` 块中均含 C2PA 2.2 清单：`claim_generator_info` 为 `OpenAI Media Service API`，`c2pa.created` 的 `softwareAgent` 为 `ChatGPT / gpt-image`，`digitalSourceType` 为 `trainedAlgorithmicMedia`，动作含 `c2pa.created`、`c2pa.converted`、`c2pa.watermarked.unbound`；`c2pa.watermarked.unbound` 表示清单声明插入了不可见水印、未建立 soft binding。清单中**没有** ingredient/parent 断言，因此文件本身不能证明生成输入是哪张图。

`bake.mjs` 按字节复制这些 PNG，C2PA 清单会进入应用包。请勿重新编码、裁切或剥离元数据；那可能破坏清单哈希绑定。本仓库未运行 C2PA 验签或水印检测，详见[来源说明](SOURCE_PROVENANCE.md)。

### 参考图边界

[改造前截图](../CapeRain-Codex/01-current.webp)与[目标参考图](../CapeRain-Codex/02-target.png)不进入应用包。构建使用下表七张 PNG（六张环境纹理与 `Gallery.png`）；`CapeRain-Codex/` 不参与打包，也不在指纹输入中。

需要区分两件事：

- **不进入应用包是构建事实。** `bake.mjs` 只复制六张 `assets` PNG、`Gallery.png`、`Gallery.md`、`route.json` 与生成数据；`build.sh` 只复制 `Info.plist`、图标、`THREE-LICENSE.txt`、着色器和编译产物；`fingerprint.mjs` 的输入清单不含 `CapeRain-Codex/`。实际构建后可在 `.app/Contents/Resources` 核对。
- **“仅用于对照”不足以描述生成依赖。**[生成记录](prompts.md)的 `pano`、`sea`、`shore` 三节明确引用了输入图（“Image 1 / the supplied image”）。仓库没有记录该输入图的身份：`02-target.png` 生成于 2026-12-15，晚于六张纹理（2026-12-14），不能作为它们的输入；`01-current.webp` 是旧版应用截图，是仓库内最可能的候选，也不排除未入库的外部照片。**该输入身份待权利人确认**；若为外部照片，需要补充授权与署名，或替换相关纹理。

`02-target.png` 由 ChatGPT / gpt-image 生成（2026-12-15，C2PA 与不可见水印），是与六张纹理分开管理的目标参考图；场景保留无车设计，评审时排除参考图中的车辆与倒影。2026-12-16 优化轮实际对照的另一张无车目标图位于仓库外、未入库；是否纳入仓库、如何署名待权利人决定。

### 自有内容许可范围

仓库没有根级 `LICENSE`。除 Three.js（MIT）与馆藏开放图像（CC0 / 公有领域）外，代码、着色器、模型生成器、工具、测试、文档、参考图、生成纹理与 `Gallery.png` 拼版的许可范围均未单独声明；公开可见不等于授权。是否采用以及采用何种开源许可证由权利人决定：

- **代码、着色器、模型、工具、测试、文档**：当前未授予开源许可；若后续采用 LICENSE，应以该文本为准。
- **六张生成图、`02-target.png` 与仓库外目标图**：不列为 CC0，也不并入项目开源许可；生成工具条款适用。
- **`Gallery.png` 拼版**：源图为 CC0 / 公有领域；拼版自身的许可待权利人决定（建议与源图一致采用 CC0，或在 LICENSE/NOTICE 中另行明确并保留署名）。
- **Three.js**：MIT 保留；`node_modules/three/LICENSE` 与构建产物 `THREE-LICENSE.txt` 均为完整文本。

`package.json` 为 `private: true`，暂无 `license` 字段；`Info.plist` 的版权行见 [NOTICE](../NOTICE)。详细权利清单与待决项见[来源说明](SOURCE_PROVENANCE.md)。

室内第 0 件画作来自[克利夫兰艺术博物馆](https://www.clevelandart.org/open-access)，[《睡莲》馆方记录](https://openaccess-api.clevelandart.org/api/artworks/1960.81)的 `share_license_status` 为 `CC0`。第 1 至 22 件来自[纽约大都会艺术博物馆](https://www.metmuseum.org/hubs/open-access)，对应馆方记录的 `isPublicDomain` 均为 `true`。2026 年 12 月 15 日逐件核对；2026 年 12 月 16 日只读复核时 23 件仍为开放状态。核对时对照了当时保存在本地的 23 条馆方接口响应、原图地址及藏号，并查阅了两馆开放政策；**这些接口响应与原图字节哈希未随仓库分发**，可按 `Gallery.md` 的 API 链接复查。开放标记仅适用于入选图像，遵循 [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) 和[大都会图像政策](https://www.metmuseum.org/policies/image-resources)。馆方署名保留在随包清单中。可读取的 21 张原图 XMP 带 CC0 声明；编号 10 未能在复核时重新取到、编号 22 原图无 XMP，均以馆方 API 为准；原图 XMP 的 `dc:creator` 是摄影者或馆方，不是画家，详见 `Gallery.md`。

## 图像与纹理

磁盘字节来自源文件。常驻列按 2D 图像上传为每像素 4 字节并分配全部 Mip 层计算，包含第 0 层。每级宽高分别向下折半，最小为 1。数字均为逻辑数据量，1 MiB 为 1,048,576 字节。

|文件|用途|实际像素与源格式|磁盘字节|Mip 层数|常驻 MiB|
|---|---|---|---:|---:|---:|
|[sea.png](../assets/sea.png)|远海色彩与海天交界|1672 × 941 RGB8|2,641,722|11|7.999|
|[pano.png](../assets/pano.png)|远景环绕地形|1774 × 887 RGB8|2,513,203|11|7.998|
|[slate.png](../assets/slate.png)|湿石材和反射取样|1254 × 1254 RGB8|3,465,711|11|7.996|
|[botany.png](../assets/botany.png)|叶面颜色与轮廓透明度|1536 × 1024 RGBA8|2,790,205|11|8.000|
|[finishes.png](../assets/finishes.png)|木、岩石、织物和洞石|1254 × 1254 RGB8|3,661,662|11|7.996|
|[shore.png](../assets/shore.png)|山岬、沙滩与近岸颜色|1672 × 941 RGB8|2,834,019|11|7.999|
|[Gallery.png](../mac/Resources/Gallery.png)|室内画作图集|6144 × 4608 RGB8|45,321,687|13|144.000|
|`sea.rgba`|四通道海面微观场|384 × 384 RGBA8|589,824|9|0.750|
|`humidity.r8`|三维云湿度场|96 × 96 × 96 R8|884,736|1|0.844|

以上九张纹理共 **61.71 MiB 磁盘数据、193.58 MiB 逻辑纹理数据**。生成提示词中的目标像素和摄影输出尺寸不代表输入纹理尺寸。`slate.png` 的提示词写 4 列 × 6 行，实际输出为 4 列 × 5 行（20 块），[Paving.metal](../mac/Shaders/Paving.metal) 按 4×5 切分；其余提示词意图与实际输出的偏差见[生成记录](prompts.md)。

- **颜色与采样。** PNG 沿用底部原点，关闭硬件 sRGB 自动转换，保留原着色器对颜色与数据通道的分别处理。叶片保留 Alpha。海面原始数据在上传后生成 Mip，湿度体数据按单层读取。普通采样器使用线性层间过滤。[铺地](../mac/Shaders/Paving.metal)与[雨圈](../mac/Shaders/Rain.metal)局部使用 4 倍各向异性过滤。六张环境纹理与 `02-target.png` 的 C2PA 清单随 PNG 字节保留；`Gallery.png` 无 C2PA。
- **画作边界。** 每幅图外沿扩展 32 像素。[画作采样](../mac/Shaders/Gallery.metal)与[反射采样](../mac/Shaders/Reflections.metal)最高使用第 5 层，避免相邻画作串色。预算包含完整 13 层，不能按实际采样到的层数扣减内存。图集矩形内为填满矩形所做的重采样不是等比缩放；场景内 [Gallery.js](../mac/Models/Gallery.js) 按画框重新归一化 UV，23 件作品最终显示宽高比与原图裁框比例偏差不超过约 0.11%，以 `Gallery.md` 的坐标与场景几何为准。
- **加载与释放。** 应用在后台初始化 [World](../mac/Sources/World.swift)。目录先检查二进制数据长度和记录步幅，再核对清单、PNG 首尾、实际像素、位深与通道。按文件依次解码，最大图集最后处理，逐张释放临时对象。静态图像保留在该场景的纹理字典内，所有机位及反射采样共用。场景和在途 GPU 命令释放后可回收。没有逐房间重复解码或网络请求。
- **加载失败。** 文件缺失、图集尺寸或 Alpha 错误、重复或未知名称、解码失败及 Mip 层数异常均给出带文件名的错误。停止加载损坏的场景，避免静默替换成错误材质。运行时轻量检查不覆盖 PNG 中间每一字节，完整性另由 [fingerprint.mjs](../mac/Tools/fingerprint.mjs) 对源码、包内资源、Three.js 运行闭包与已签名可执行文件（归一化 Mach-O 摘要）计算 SHA-256。
- **压缩取舍。** 目前保留原始尺寸，摄影模式可独立增大输出。没有把低分辨率图插值成 4K 或 8K，也未引入 KTX2、Basis 转码或有损几何压缩。若后续压缩图集，应先比较细小画框、叶片镂空、反射边缘与解码时间。对多房间反射可见的图集，分区加载必须同时覆盖反射路径。压缩/重编码生成纹理前，应先确认 C2PA 保留与许可影响。

## 1.5 场景用量

以下为干净构建 `cr-681bcce3b020787f` 的逻辑字节数。实际 GPU 分配量见[性能报告](PERFORMANCE_REPORT.md)。修改构造器后，应从新包的 `scene.json` 及文件长度重新计算。

|数据|规模|字节数|
|---|---:|---:|
|顶点|20,277,429 × 48|973,316,592|
|三角形索引|25,082,055 × 3 × 4|300,984,660|
|直接光查表|27 × 10 × 36 × 16 × 2|311,040|
|雨滴接触点|26,589 × 7 × 4|744,492|

应用还会分配风动位置、加速结构、临时缓冲、纹理和历史帧。两张全分辨率历史纹理、玻璃、线性光照、深度及其他主渲染附件合计每个内部像素 88 字节，另有半分辨率高光链、显示目标和按需分配的室内缓存。提升输出尺寸时应分别核对输入与输出尺寸。

2026-12-16 优化轮首次成功构建 `cr-c34913385258f162`（13:34；**不是最终验收构建**）与 **batch2 提交构建（build8，13:44，commit `56cb35f`/`99c30c3`）`cr-55848822fb876ff3`** 的烘焙输出一致：**17,653,705 顶点 / 21,890,645 三角形索引 / 168 批 / 313 灯 / 27,356 接触点 / 562 檐口 / 7,462 波浪**；紧凑风动流 `deform.dat` 506,579,040 B；cull 1,148,258 单面 + 655,620 双面；`room-bounds.json` 在包内（4 boxes、bounce 31,248 B，认证通过，室内缓存启用）；`bake-audit` 通过；包内 `resources` 26 项。****build11 已构建 `cr-59e7a4729706e7d3`（14:24，repo 根/mac/Build，66.89 s，预装 `--smoke` PASS、indoor cache enabled、shader 19 文件 420,248 B=batch2 415,842 B + Clouds/Ocean 新视觉修复；已 commit：HEAD `dc5f7c3`；最终交付候选）**；最终数字以 build10 的 `scene.json`/`build.json` 为准（build12b 已 commit：HEAD `dc5f7c3`；check.sh 全绿（build12b，`checks-b12green`；仍披露 wind-check 放宽与容差更新，不是“检查无改动通过”））。** 按同一口径换算：

|数据|规模|字节数|
|---|---:|---:|
|顶点|17,653,705 × 48|847,377,840|
|三角形索引|21,890,645 × 3 × 4|262,687,740|
|雨滴接触点|27,356 × 7 × 4|765,968|

灯位由 309 增至 **313**（lounge 15 + court 15；显式 profile/radius、16 槽本房优先），接触点由 26,589 增至 **27,356**（`light-audit.mjs` 通过）。直接光查表与风动/历史/室内缓存的最终字节数以及顶点/三角形较 R5 的减少量，以最终成功构建的 `scene.json` 与文件长度为准；历史 `cr-681bcce3b020787f` 数字保留作对照。重构后 `source` 与包内资源指纹会变化。

图集和原始纹理属于源资产，保留在 Git 中。源图使用边界由本页、[来源说明](SOURCE_PROVENANCE.md)、[NOTICE](../NOTICE) 与 [Gallery.md](../mac/Resources/Gallery.md) 记录。`mac/Resources/route.json`、烘焙二进制、程序图标及应用包均可从源码重建。

## ROUND50 目标图（非仓库）

- 用户 16:08 提供 `CapeRain-Codex/03-final-target.jpg`（用户 16:08 会话附件；非仓库文件；建议将 `final-target.jpg`+`TARGET-ANALYSIS.md` 入 repo 作验收基准并附来源/许可注记）（2730×1536；`（仓库副本 `CapeRain-Codex/03-final-target.jpg`；`/tmp` 证据目录）`，非仓库文件，不随源码分发）；仅作本轮视觉验收准绳，不改变仓库 `CapeRain-Codex/02-target.png` 与既有许可/来源说明。生成图仍不列 CC0；第三方资产许可不变；`LICENSE` 仍待 human。
