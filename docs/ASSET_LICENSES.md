# 《岬雨》原生版资源、授权与驻留预算

适用版本为 1.5（27）。原生资源清单见 [AssetCatalog.swift](../mac/Sources/AssetCatalog.swift)，打包路径见 [bake.mjs](../mac/Tools/bake.mjs)。应用从本地 `Contents/Resources` 加载。文中的外部链接只供核对来源。

## 作品与许可

|资源|来源与使用范围|
|---|---|
|六张环境与材质 PNG|项目的[图像生成记录](prompts.md)逐项保留海岸、远海、石材、叶片和室内材质图集的提示词。沿用项目内生成的文件。仓库没有为这些生成图另行声明开源许可证，不将它们列为 CC0。|
|[Gallery.png](../mac/Resources/Gallery.png)|馆藏开放图像共 23 件，分配到 33 个画面。完整题名、作者、馆藏编号、署名、原图、开放状态链接、裁切及拼版坐标见随包的 [Gallery.md](../mac/Resources/Gallery.md)。图像经过色彩空间转换、裁切、缩放、留边和拼版。|
|三维模型与材质|[建筑和场景生成](../mac/Scene/estate.js)、[原生模型](../mac/Models/)与 [Metal 着色器](../mac/Shaders/)共同生成。原生烘焙输出顶点和索引，不读取外部 GLTF、GLB、游戏模型或付费材质库。项目没有独立发布这些资产的开源许可。|
|程序场、声音和图标|[云湿度](../mac/Scene/clouds.js)、[海面微观场](../mac/Scene/swell.js)和[降雨接触点](../mac/Scene/hydroAtlas.js)由代码生成。[Sound.swift](../mac/Sources/Sound.swift)实时合成声场。[Icon.swift](../mac/Tools/Icon.swift)绘制应用图标。漫游验收用 WAV、视频与截图不参与场景加载。|
|Three.js 0.180.0|[构建依赖](../package.json)用于离线生成几何。保留 three.js authors 2010–2025 的 [MIT 声明](https://github.com/mrdoob/three.js/blob/r180/LICENSE)。[构建脚本](../mac/build.sh)把当前依赖的完整许可复制为 `THREE-LICENSE.txt`。|

室内第 0 件画作来自[克利夫兰艺术博物馆](https://www.clevelandart.org/open-access)，[《睡莲》馆方记录](https://openaccess-api.clevelandart.org/api/artworks/1960.81)的 `share_license_status` 为 `CC0`。第 1 至 22 件来自[纽约大都会艺术博物馆](https://www.metmuseum.org/hubs/open-access)，对应馆方记录的 `isPublicDomain` 均为 `true`。本次对照了本地保存的 23 条馆方接口响应、原图地址及藏号，并查阅了两馆开放政策。开放标记仅适用于入选图像，遵循 [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) 和[大都会图像政策](https://www.metmuseum.org/policies/image-resources)。馆方署名保留在随包清单中。

### 参考图边界

[改造前截图](../CapeRain-Codex/01-current.webp)和[目标参考图](../CapeRain-Codex/02-target.png)仅供视觉对照。构建使用下表七张 PNG，参考图不进入应用包。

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

以上九张纹理共 **61.71 MiB 磁盘数据、193.58 MiB 逻辑纹理数据**。生成提示词中的目标像素和摄影输出尺寸不代表输入纹理尺寸。

- **颜色与采样。** PNG 沿用底部原点，关闭硬件 sRGB 自动转换，保留原着色器对颜色与数据通道的分别处理。叶片保留 Alpha。海面原始数据在上传后生成 Mip，湿度体数据按单层读取。普通采样器使用线性层间过滤。[铺地](../mac/Shaders/Paving.metal)与[雨圈](../mac/Shaders/Rain.metal)局部使用 4 倍各向异性过滤。
- **画作边界。** 每幅图外沿扩展 32 像素。[画作采样](../mac/Shaders/Gallery.metal)与[反射采样](../mac/Shaders/Reflections.metal)最高使用第 5 层，避免相邻画作串色。预算包含完整 13 层，不能按实际采样到的层数扣减内存。
- **加载与释放。** 应用在后台初始化 [World](../mac/Sources/World.swift)。目录先检查二进制数据长度和记录步幅，再核对清单、PNG 首尾、实际像素、位深与通道。按文件依次解码，最大图集最后处理，逐张释放临时对象。静态图像保留在该场景的纹理字典内，所有机位及反射采样共用。场景和在途 GPU 命令释放后可回收。没有逐房间重复解码或网络请求。
- **加载失败。** 文件缺失、图集尺寸或 Alpha 错误、重复或未知名称、解码失败及 Mip 层数异常均给出带文件名的错误。停止加载损坏的场景，避免静默替换成错误材质。运行时轻量检查不覆盖 PNG 中间每一字节，完整性另由 [fingerprint.mjs](../mac/Tools/fingerprint.mjs) 对源码及包内资源计算 SHA-256。
- **压缩取舍。** 目前保留原始尺寸，摄影模式可独立增大输出。没有把低分辨率图插值成 4K 或 8K，也未引入 KTX2、Basis 转码或有损几何压缩。若后续压缩图集，应先比较细小画框、叶片镂空、反射边缘与解码时间。对多房间反射可见的图集，分区加载必须同时覆盖反射路径。

## 1.5 场景用量

以下为干净构建 `cr-681bcce3b020787f` 的逻辑字节数。实际 GPU 分配量见[性能报告](PERFORMANCE_REPORT.md)。修改构造器后，应从新包的 `scene.json` 及文件长度重新计算。

|数据|规模|字节数|
|---|---:|---:|
|顶点|20,277,429 × 48|973,316,592|
|三角形索引|25,082,055 × 3 × 4|300,984,660|
|直接光查表|27 × 10 × 36 × 16 × 2|311,040|
|雨滴接触点|26,589 × 7 × 4|744,492|

应用还会分配风动位置、加速结构、临时缓冲、纹理和历史帧。两张全分辨率历史纹理、玻璃、线性光照、深度及其他主渲染附件合计每个内部像素 88 字节，另有半分辨率高光链、显示目标和按需分配的室内缓存。提升输出尺寸时应分别核对输入与输出尺寸。

图集和原始纹理属于源资产，保留在 Git 中。源图使用边界由本页和 [Gallery.md](../mac/Resources/Gallery.md) 记录。`mac/Resources/route.json`、烘焙二进制、程序图标及应用包均可从源码重建。
