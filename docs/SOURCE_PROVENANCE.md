# 来源、生成与许可说明

适用版本：1.5（27）。本页记录随仓库分发的环境纹理、馆藏拼版、参考图与三维内容的来源、生成方式、权利边界和已知未决项。生成提示词原文见[生成记录](prompts.md)，资源清单与驻留预算见[资源与许可](ASSET_LICENSES.md)，第三方组件、馆藏署名与生成内容汇总见仓库根目录 [NOTICE](../NOTICE)，馆藏逐件信息见随包的 [Gallery.md](../mac/Resources/Gallery.md)。

> **先看结论**
>
> - 六张环境纹理（`assets/*.png`）与目标参考图 `CapeRain-Codex/02-target.png` 由 **ChatGPT / gpt-image（OpenAI Media Service API）** 生成，文件内嵌 C2PA 2.2 清单与不可见水印。仓库没有为它们声明开源许可，也**不把它们列为 CC0**；使用须遵守生成工具条款，仓库未另附授权。
> - `prompts.md` 的海岸全景、临海方向、开放海岸三节明确引用了输入图（“the supplied image”“Image 1”）。仓库没有记录该输入图的身份；`02-target.png` 的生成时间晚于六张纹理，**不能**作为它们的输入；仓库内最可能的候选是旧版应用截图 `01-current.webp`，但也不排除是未入库的外部照片。**该项待权利人确认。**
> - 两张参考图都没有进入应用包（由 `bake.mjs`、`build.sh` 与 `fingerprint.mjs` 的拷贝/指纹范围静态核对）。但“仅用于对照”不足以描述提示词对输入图的依赖，相关文档已按“视觉对照；生成时可能被用作输入（身份待确认）”改写。
> - `Gallery.png` 来自 23 件 CC0 / 公有领域馆藏开放图像，经色彩空间转换、裁切、缩放、留边与拼版；源图署名与开放状态保留在 `Gallery.md`。拼版自身许可尚未单独声明，由权利人决定。
> - Three.js 0.180.0 的 MIT 许可完整保留（源码依赖中的 `LICENSE` 与构建产物中的 `THREE-LICENSE.txt`）。除 Three.js 与馆藏开放图像外，仓库**没有根级 LICENSE**；代码、着色器、模型、工具、测试、文档、参考图与生成内容的许可范围待权利人决定，当前不构成任何开源授权。
> - 本页依据文件字节与元数据只读核对；**没有**运行 C2PA 签名/哈希验签或水印检测，也不构成法律意见。

## 1. 资产与生成记录

C2PA 时间为清单记录的生成时间（UTC，括号内为北京时间 UTC+8），不等同于下载或入库时间。像素尺寸、字节数与 SHA-256 见文末附录。

| 文件 | 角色 | 来源 / 生成器 | C2PA 生成时间 | 元数据 | 许可状态 |
|---|---|---|---|---|---|
| [pano.png](../assets/pano.png) | 远景环绕全景（2:1） | ChatGPT / gpt-image（OpenAI Media Service API） | 2026-12-14 09:46:41Z（17:46） | `caBX` C2PA 2.2；`c2pa.created` / `converted` / `watermarked.unbound` | 未声明开源许可；不列 CC0；生成工具条款适用 |
| [slate.png](../assets/slate.png) | 湿石材（提示词写 4×6，实际 4×5） | 同上 | 2026-12-14 09:49:43Z（17:49） | 同上 | 同上 |
| [sea.png](../assets/sea.png) | 远海与海天交界 | 同上 | 2026-12-14 10:05:33Z（18:05） | 同上 | 同上 |
| [shore.png](../assets/shore.png) | 山岬、沙滩与近岸 | 同上 | 2026-12-14 11:25:01Z（19:25） | 同上 | 同上 |
| [finishes.png](../assets/finishes.png) | 木、岩石、织物、洞石 2×2 图集 | 同上 | 2026-12-14 11:26:10Z（19:26） | 同上 | 同上 |
| [botany.png](../assets/botany.png) | 四列透明叶片图集 | 同上 | 2026-12-14 11:27:21Z（19:27） | 同上 | 同上 |
| [02-target.png](../CapeRain-Codex/02-target.png) | 目标参考图（有车版本；不进入应用包） | 同上 | 2026-12-15 09:36:23Z（17:36） | 同上 | 未声明许可；待权利人确认 |
| [01-current.webp](../CapeRain-Codex/01-current.webp) | 旧版应用窗口截图（改造前对照；不进入应用包） | 本项目旧版应用窗口截图（原生或早期界面）；具体构建版本未记录 | 无 C2PA / EXIF / XMP 时间信息 | WebP RGBA，2048×1189，含窗口圆角与 HUD | 项目自有内容；许可范围待权利人确认 |
| [Gallery.png](../mac/Resources/Gallery.png) | 23 件馆藏作品拼版图集 | 23 张馆藏开放图像的裁切、缩放、留边与拼版 | 无 C2PA | PNG RGB8，6144×4608，`sRGB` 与 `eXIf`（ColorSpace=sRGB） | 源图 CC0 / 公有领域；拼版许可待权利人决定 |
| 本轮优化参考目标（仓库外，未入库） | 2026-12-16 优化轮实际对照的目标图（无车版，1672×941） | ChatGPT / gpt-image（OpenAI Media Service API） | 2026-12-16 03:36:14Z（11:36） | `caBX` C2PA 2.2；同字段 | 未随仓库分发；是否入库/如何署名待权利人决定 |

## 2. C2PA 与不可见水印

从 PNG `caBX`（JUMBF）块直接读取到的字段：

- `claim_generator_info.name`：`OpenAI Media Service API`；
- `c2pa.created` 动作：`softwareAgent.name = ChatGPT`、`softwareAgent.version = gpt-image`，`digitalSourceType = http://cv.iptc.org/newscodes/digitalsourcetype/trainedAlgorithmicMedia`；
- 动作列表：`c2pa.created`、`c2pa.converted`、`c2pa.watermarked.unbound`；
- 清单签名主体为 OpenAI OpCo, LLC / OpenAI Media Service（只读字段，未验签）；
- 清单中**没有** `c2pa.ingredient` / `parentOf` 等输入或父级断言，因此文件本身不能证明生成时用了哪张输入图。

按 C2PA 规范，`c2pa.watermarked.unbound` 表示清单声明已插入不可见水印、但未建立 soft binding。本仓库没有运行水印检测工具，无法独立验证水印可读性；也没有运行 `c2patool` 或验证清单哈希与像素字节的绑定。这里只记录“文件内存在这些清单字段”这一事实，不对其有效性作法律结论。

**保留要求。** `bake.mjs`（由 `build.sh` 调用）按字节复制这些 PNG，因此 C2PA 清单会随应用包保留。对生成图重新编码、裁剪、压缩或剥离元数据可能使清单的哈希绑定失效；发布流程不应这样做。若后续因体积需要处理这些 PNG，应先评估 C2PA 保留与许可影响，并更新本页。

## 3. 生成输入（“Image 1” / “supplied image”）

[生成记录](prompts.md) 中以下三节不是纯文本生成，而是以一张输入图为条件：

- 海岸全景（`pano`）：“Same tropical coastal landscape … as **the supplied image** … Follow the photographed setting and lighting faithfully.”
- 临海方向（`sea`）：“**Image 1** is the reference for the exact atmosphere and natural scenery … looking to the LEFT from that same cliff.”
- 开放海岸与山岬（`shore`）：“**Image 1 is the exact sky and coastline photograph used in this project** … Remove all man-made structures including **the entire villa**, paving, driving court, car, lights and pool … Preserve the rest of the image …”

仓库没有记录 `Image 1` / `supplied image` 对应的文件，也没有保存外部输入图；C2PA 无 ingredient 断言。现有证据只支持以下判断：

1. **不可能是 `02-target.png`。** 它的 C2PA 创建时间为 2026-12-15 09:36:23Z，晚于六张环境纹理（2026-12-14 09:46–11:27Z）。除非另有一次未记录的二次导出，否则它不可能是这六张图的输入。
2. **最可能是 `01-current.webp`（待确认）。** 它是 2048×1189 的旧版应用窗口截图，含 HUD、窗口圆角与系统按钮；画面中有整栋别墅、铺地、停着一辆车的落客区、灯、泳池与近景悬垂叶片，与 `shore` 要求移除的对象清单逐项吻合，也与“从同一海崖向左看”的 `sea` 视角相容。`01-current.webp` 本身没有可核的时间或生成器元数据，无法证明其拍摄/导出版本（原生或早期网页界面）。
3. **也可能是未入库的外部照片（待确认）。** `shore` 把输入称为 “the exact sky and coastline photograph used in this project”；若原图是第三方照片，则存在未声明的第三方图片权利，且原图未保留、未署名。目前仓库没有该照片，无法核实。

**处理口径。** 在上一条确认前，本仓库统一写为“可能作为生成输入（身份待确认），也不排除外部照片”，不把 `Image 1` 写成已知文件。`02-target.png` 与 `01-current.webp` 的“参考图”角色和生成输入关系是两件事：参考图不进入应用包是构建事实；`pano`/`sea`/`shore` 的提示词依赖输入图是文本事实。

## 4. 参考图（目标图）的角色

- **`01-current.webp`**：改造前布局截图，用于确认建筑、地形、相机、泳池、植被和入口布局。截图外的黑边、系统窗口按钮和圆角不属于场景。它可能是六张纹理的生成输入（见上）。
- **`02-target.png`**：2026-12-15 由 ChatGPT/gpt-image 生成的目标参考图，画面保留一辆车；项目场景按无车设计，评审时排除参考图中的车辆与倒影。它生成晚于六张纹理，是视觉对照目标，不是六张纹理的生成输入（除非另有未记录的二次导出）。
- **本轮优化参考目标（仓库外）**：2026-12-16 优化轮实际对照的是另一张无车目标图（1672×941，C2PA 创建 2026-12-16 03:36:14Z，生成器同上），未随仓库分发。它与 `02-target.png` 构图相近但画面不同；是否为二次生成、是否纳入仓库、如何署名与记录，待权利人决定。若后续把它入库，应补充文件名、哈希、生成时间与许可说明，并同步本页与 [NOTICE](../NOTICE)。

`CapeRain-Codex/` 下的两张图均不进入应用包：`bake.mjs` 只复制六张 `assets` PNG、`Gallery.png`、`Gallery.md`、`route.json` 与生成数据；`build.sh` 只复制 `Info.plist`、图标、`THREE-LICENSE.txt`、着色器和编译产物；`fingerprint.mjs` 的输入清单不含 `CapeRain-Codex/`；`AssetCatalog.swift` 不加载参考图。

## 5. 馆藏画作与 `Gallery.png`

- 23 件作品（20 位艺术家，33 个画面，4 组双联与 3 组三联）的题名、作者、馆藏号、馆方署名、开放状态、原图地址、裁切与拼版坐标均在 [Gallery.md](../mac/Resources/Gallery.md)。编号 0 为克利夫兰艺术博物馆（CMA）`share_license_status = CC0`；编号 1–22 为纽约大都会艺术博物馆（The Met）`isPublicDomain = true`。
- 2026-12-15 逐件核对馆方记录；2026-12-16 只读复核时 23 件仍为开放状态，题名、藏号、署名、原图地址与尺寸一致。**当次保存的 23 条馆方接口响应、原图字节哈希与图集重建脚本未随仓库分发**；可按 `Gallery.md` 中的 API 链接复查。原图 10 未能在复核时重新取到，编号 10、22 的开放状态仅由 API 记录支持；可读取的 21 张原图 XMP 中带 `dc:rights` CC0 声明。
- 原图 XMP `dc:creator` 记录的是摄影者或馆方，不是画家：编号 2、12 为 The Metropolitan Museum of Art；3 为 Juan Trujillo；5 为 Lee Oi-Cheong；6、8、14、21 为 Trujillo Juan；0 为 Cleveland Museum of Art。`Gallery.md` 已据此说明。
- `Gallery.png` 由上述开放图像经色彩空间转换、裁切、缩放、留边与拼版得到，未嵌入 C2PA；每幅图外沿扩展 32 像素。拼版矩形内为填满矩形所做的重采样不是等比缩放；场景内 `Gallery.js` 按画框重新归一化 UV，23 件作品的最终显示宽高比与原图裁框比例偏差不超过约 0.11%（2026-12-16 复算）。
- 拼版图集自身适用何种许可（与源图一致的 CC0，或项目许可）尚未单独声明；【待权利人决定】。馆方署名与来源说明保留在随包 `Gallery.md` 中。

## 6. 许可与归属现状

| 内容 | 当前状态 | 备注 |
|---|---|---|
| 项目原创代码、着色器、模型、工具、测试、文档 | 无根级 `LICENSE`；未声明开源许可 | 公开可见不等于授权；是否采用及采用何种许可由权利人决定。`package.json` 为 `private: true`，无 `license` 字段；`Info.plist` 版权行见 [NOTICE](../NOTICE) 与待决项 |
| 六张环境纹理、`02-target.png`、仓库外目标图 | 未声明开源许可；不列 CC0；生成工具条款适用 | 保留 C2PA 与不可见水印；如需再分发/商用，请先确认生成工具条款与权利人意见 |
| 参考图 `01-current.webp` | 项目截图；许可范围未单独声明 | 若确认其为生成输入，其权利链与生成图一并确认 |
| `Gallery.png` 拼版 | 源图 CC0 / 公有领域；拼版自身许可待定 | 建议在 LICENSE/NOTICE 中明确拼版许可与署名方式 |
| Three.js 0.180.0 | MIT（three.js authors 2010–2025） | 完整许可保留在依赖与构建产物中；见 [NOTICE](../NOTICE) |
| 馆藏原图与馆方记录 | CMA CC0；The Met 开放获取政策 | 逐件链接与署意见 `Gallery.md`；仅适用于入选图像 |
| 声音、程序场、图标 | 项目代码实时合成 / 生成 | 未使用第三方音频采样、字体、模型或材质库 |

## 7. 核对方法

- **文件哈希**：`shasum -a 256 assets/*.png mac/Resources/Gallery.png CapeRain-Codex/01-current.webp CapeRain-Codex/02-target.png`；结果见附录。
- **C2PA 字段**：只读解析 PNG 块即可看到 `caBX` 中的 `ChatGPT` / `gpt-image` / `trainedAlgorithmicMedia` / `c2pa.watermarked.unbound` 与生成时间；没有运行验签或水印检测。
- **参考图不入包**：阅读 `mac/Tools/bake.mjs` 的资源复制列表（`build.sh` 调用它生成资源）、`mac/build.sh` 的产物复制列表、`mac/Tools/fingerprint.mjs` 的输入清单与 `mac/Sources/AssetCatalog.swift` 的加载项；实际构建后可在 `.app/Contents/Resources` 核对。相关评审代理在 2026-12-16 已按代码与题述核对。
- **馆藏**：`Gallery.md` 中的馆方 API 与图像链接；该次保存的响应快照不在仓库。
- **未验证**：C2PA 签名与哈希绑定、水印可读性、外部输入图身份、原图 10 的 XMP、图集重建脚本/原图哈希、`02-target` 与本轮目标图的生成关系、生成工具条款的适用结论。

## 8. 维护要求

新增或替换环境纹理、参考图、馆藏图像时，应同步更新本页、[NOTICE](../NOTICE)、[生成记录](prompts.md) 与 [Gallery.md](../mac/Resources/Gallery.md)：记录来源/生成器、生成时间、输入依赖、许可、哈希，并保留 C2PA 与不可见水印。若修改 `docs/` 或 `README.md` 中的来源表述，先确认与文件元数据和提示词原文一致；不要把“未确认的输入身份”写成确定事实，也不要把生成图列为 CC0。

## 附录：文件哈希与像素

| 文件 | 像素 / 格式 | SHA-256 |
|---|---|---|
| `assets/pano.png` | 1774×887 RGB8 | `6f421b02a3d2ec9787869853e21651c2ded0e394a29512c0fc64069cdc4bf5b4` |
| `assets/slate.png` | 1254×1254 RGB8 | `de69b864a758788a4f460a40310411f703c515824b924cec0fafece57eac60ee` |
| `assets/sea.png` | 1672×941 RGB8 | `31cb0bedd403d3d3b4199088b2fe6715337dbcb4e4a849b43fe62696e2ab89da` |
| `assets/shore.png` | 1672×941 RGB8 | `47f7339753af1a990a3536528fc3210fce5b494c23b647b554cad33896cdce10` |
| `assets/finishes.png` | 1254×1254 RGB8 | `905a60ef9986513f2d689af89952571d433bdb94cc7cf2186616a643735d4b74` |
| `assets/botany.png` | 1536×1024 RGBA8 | `a2020b3de60fd45ad63cbda7ff9046fcd4a3dfb18e31f46ec72814ee2b0e04a4` |
| `mac/Resources/Gallery.png` | 6144×4608 RGB8 | `c74219269575463e1bef9ca2365df12d9a5acd7547807d24ddd9e3fbbd33dca0` |
| `CapeRain-Codex/01-current.webp` | 2048×1189 RGBA WebP | `7b079299f4976caad88ed5452d06350bcb7bbfbaab37d4572cb8a0f3ea909004` |
| `CapeRain-Codex/02-target.png` | 1672×941 RGB8 | `43556a5962fba9479865881e47660c84cb7820c3ca3c18f1531ef126e8de7bbf` |
| 仓库外本轮目标图（未入库） | 1672×941 RGB8 | `069651544ba3efecea95281f5d1c6c7db1451e17d4593420f704209dcf9834e7` |
