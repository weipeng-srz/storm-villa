# 岬雨环境纹理制作记录

以下六节是随原生应用分发的六张环境纹理的生成提示词原文。为保留生成记录，英文原文（含“Image 1”“the supplied image”等指代）不作改写；提示词描述制作意图，实际像素、采样规则、来源与许可见[资源清单](ASSET_LICENSES.md)与[来源说明](SOURCE_PROVENANCE.md)。馆藏作品另见[画作清单](../mac/Resources/Gallery.md)。

## 生成来源与输入图

六张 PNG 均由 **ChatGPT / gpt-image（OpenAI Media Service API）** 生成，文件内嵌 C2PA 2.2 清单与不可见水印（`c2pa.created`、`c2pa.converted`、`c2pa.watermarked.unbound`）；仓库未为它们声明开源许可，也不把它们列为 CC0。生成时间与清单字段见[来源说明](SOURCE_PROVENANCE.md)。提示词中的“Image 1 / the supplied image”是生成时的输入图；仓库没有记录其身份，也没有保存外部输入图。`pano`、`sea`、`shore` 三节依赖这张输入图，因此生成记录并不只是“视觉对照”：六张纹理可能以某张输入图为条件生成（身份待确认）；仓库内两张参考图可能参与其中，也可能不是同一张图，但都不进入应用包。`02-target.png` 生成于 2026-12-15，晚于六张纹理（2026-12-14），不能作为它们的输入；仓库内最可能的输入候选是 `01-current.webp`，也不排除未入库的外部照片。详见[来源说明](SOURCE_PROVENANCE.md)。

| 资产 | 提示词小节 | C2PA 生成时间（UTC） |
|---|---|---|
| [pano.png](../assets/pano.png) | 海岸全景 | 2026-12-14 09:46:41 |
| [slate.png](../assets/slate.png) | 石材纹理 | 2026-12-14 09:49:43 |
| [sea.png](../assets/sea.png) | 临海方向 | 2026-12-14 10:05:33 |
| [shore.png](../assets/shore.png) | 开放海岸与山岬 | 2026-12-14 11:25:01 |
| [finishes.png](../assets/finishes.png) | 木、岩石、织物与洞石材质图集 | 2026-12-14 11:26:10 |
| [botany.png](../assets/botany.png) | 四类叶片透明图集 | 2026-12-14 11:27:21 |

输入图对应的原始表述：

- `pano`：“Same tropical coastal landscape … as **the supplied image** … Follow the photographed setting and lighting faithfully.”
- `sea`：“**Image 1** is the reference for the exact atmosphere and natural scenery.”
- `shore`：“**Image 1 is the exact sky and coastline photograph used in this project** … Remove all man-made structures including **the entire villa**, paving, driving court, car, lights and pool … Preserve the rest of the image.”

以下提示词按原样保留。

## [海岸全景](../assets/pano.png)

Use case: photorealistic-natural. Create a high resolution seamless 360x180 EQUIRECTANGULAR spherical environment panorama, exact 2:1 landscape aspect, for immersive 3D skybox texture. Same tropical coastal landscape, same dark slate blue dramatic storm, same dusk light and exact photographic tones as the supplied image. This is the view of the pristine natural landscape around that villa BEFORE it was built, from about 30m up, over the edge of the tropical hillside. NO architecture, no villa, no cars, no pool, no furniture or manmade objects, no railings, no people. Distant environment only. Full sky hemisphere, level sea horizon exactly HALF way down the image. Top half of the entire panorama is continuous cinematic threatening layered storm clouds, deep dark navy at the zenith, very faint silver natural light leaking through just above ocean horizon to left. Lower half shows an expansive dark blue-gray sea on the left with frothy white breakers and distant misty receding headlands in the middle at the coastline disappearing into rainy atmospheric perspective like source. On the right a steep tropical cliff covered in lush detailed dense coconut palms, broadleaf jungle and wet dark rocks. At the bottom nadir are lush deep-green tropical plants. Viewed looking out to sea from above a steep forested cliff, epic scale. Left third ocean, middle the curved long strip of sandy beach 30 meters below with white foam and misty mountains fading into distance, right third rich densely forested tropical hills. Follow the photographed setting and lighting faithfully. Full 360 degree lat-long projection with continuous matching left and right edge. No obvious water drops, no streaks on lens. Rich dimensional photography, natural contrast. No lettering, labels, diagrams or borders.

## [石材纹理](../assets/slate.png)

Use case: photorealistic-natural. Create a SQUARE SEAMLESS TILEABLE PBR DIFFUSE texture for the blue grey wet natural stone pavers of the villa in the image. Orthographic overhead view of a flat area 3m x 3m in shade on that terrace. Perfectly squared grid of FOUR columns by SIX rows of large rectangular charcoal slate natural stone slabs with very thin dark recessed seams, slightly softened edges. Subtle color variations in dark charcoal grey between slabs with fine mineral flecks and cloudy subtle veins and fine granular rough texture visible on each. Slick rain-soaked finish. Neutral grey, soft bluish overcast light, no strong highlights, no cast shadows, no large reflections, no raindrop circles. No perspective or angle distortions, no depth of field, period repeats along each axis. Fill all of frame edge to edge with just stone pavers, no lights, no plants, no borders or other elements. High definition professional real texture scan, no text.

## [临海方向](../assets/sea.png)

Use case: photorealistic-natural. Image 1 is the reference for the exact atmosphere and natural scenery. Now take a second HORIZONTAL wide photograph looking to the LEFT from that same cliff, standing 30 m up from the water looking toward the open ocean. There is ONLY the tropical sea, distant low stormy coastline, foaming waves and storm sky. Absolutely NO architecture, NO foreground leaves, no plants, no people or structures. Retain the source's detailed photorealism, blue-grey and deep petroleum blue tones, the same weather, subtle mist and overcast storm light. Upper 42 percent of frame is dark ominous layered storm clouds with a streak of soft silver natural light through clouds just above the horizon towards the right. Horizon is horizontal 42 percent of the way from the top. The left half of the frame is vast expansive dark slate blue sea with some very distant headland barely visible in sea haze at the far left edge. Right edge of frame shows a little of the series of receding lush mountainous headlands disappearing into thick rain haze that we see in the source. Below the high cliff vantage point, the bottom half of the frame is filled from left to right edge with spectacular deep dark blue teal storm waves heaving and curling in clear diagonal lines, gorgeous foamy white caps, some dark rocks covered with sea spray at the very bottom. Low-contrast highlights, vivid water detail, crisp real wild ocean photography. Same brooding feeling as source. 16:9 high-definition landscape. No typography, no boats, no artificial lights, NO vegetation in foreground, no borders.

## [开放海岸与山岬](../assets/shore.png)

Use case: photorealistic-natural. Image 1 is the exact sky and coastline photograph used in this project. We need a clean background plate corresponding very closely to its original horizon, topography, colors, foamy sea and rainswept atmosphere. Remove all man-made structures including the entire villa, paving, driving court, car, lights and pool. Remove every overhanging leaf or palm tree close to the camera. Preserve the rest of the image, including the same cloud breaks, same long strip of beach, same exact distance to hills, same blue-grey color tones. Complete the landscape revealed behind these objects. The left half is slate-blue stormy ocean and believable foamy breakers, center the distant beach, right half a sloping coastal cliff entirely covered in thousands of trees, distant lush tropical rain forest in mist, small windblown palms. Below where the pool was is the view down into the surf and the wet tropical greenery of the cliffside. Photograph from the same 30-metre high viewpoint just off that cliff, NOT from the water. Wide 16:9 rectilinear landscape, horizon line EXACTLY 30 percent of image height below the top edge. Same dusk, the clouds overhead are very dark, layers of fine bright atmospheric haze and mist between the headlands. The mountain ridge along the top right reaches the top edge near the rightmost corner. NO foliage in front of the ocean. NO artificial lights or architecture. No visible individual streaks of rain, no droplets on lens: those effects will be rendered separately. Keep the very high clarity and fine natural textures and real photographic lighting of the original. Sony full frame f/5.6 cool RAW film color. No type, no logos.

## [木、岩石、织物与洞石材质图集](../assets/finishes.png)

Use case: photorealistic-natural. A SQUARE seamless material texture atlas. Highest possible resolution. Strict 2 x 2 grid of FOUR different edge-to-edge flat seamless material scans, each quadrant equally sized, no margins or dividers. Each texture fills its whole quadrant. The four textures meet EXACTLY at the central point of the image. No text or labels, no logos, no gaps, no borders.
UPPER LEFT: satin dark warm brown teak hardwood, fine continuous long natural wood grain flowing precisely horizontally left to right. A single plank. Subtle pores, short dark streaks.
UPPER RIGHT: dark-grey warm charcoal lava stone like the rough split stone on the luxury villa columns. Large even mineral structure, grey volcanic rock with tiny pores and hairline veins. No grout lines or cuts, just a single stone slab.
LOWER LEFT: warm neutral oatmeal beige textured linen upholstery, softly nubby woven flax, full view of a 40cm swatch, flat grain and realistic fine brushed flecks. Even fabric, no folds.
LOWER RIGHT: grey taupe and golden pale vein-cut travertine stone marble with elongated veins running horizontally, subtle pores, exquisite mineral structure, quiet modern stone.
Parallel overhead calibrated diffuse albedo scan, perfectly even exposure and illumination. No 3D scene, no photography staging, no material sample thickness, no shadows, no gradients. Extremely high frequency material texture detail.

## [四类叶片透明图集](../assets/botany.png)

Use case: photorealistic-natural. Photogrammetry botanical cutout leaf atlas with transparent alpha, perfectly straight individual specimens. WIDE 3:2 canvas with FOUR vertical separate columns, each column contains one leaf. Each leaf exactly upright, tip to the TOP, short stem at the bottom. No leaf touches or overlaps. The central spine of each leaf should be vertical at 12.5%, 37.5%, 62.5% and 87.5% across the image respectively. Professional overhead botanical scan of 4 freshly picked individual tropical leaves. Wet specular dew micro droplets. COLUMN 1 a single feather-shaped elongated coconut palm frond with many slightly torn slender hanging leaflets on both sides of a straight central rib. COLUMN 2 a single broad waxy green bird-of-paradise banana leaf with wind splits on a few edges. COLUMN 3 one finely divided vibrant green fern frond. COLUMN 4 a single brilliant emerald glossy deeply veined broad lance-shaped ginger leaf. Fine detail, very high resolution, soft diffuse ambient daylight. Dark saturated tropical greens with pale green veins. Only four individual leaves in a single row with generous transparent margins all around each. Absolutely no background, text, labels, ground, flowers, shadows or other objects.

## 生成结果与提示词核对

以下为 2026-12-16 只读核对得到的近似值，用于说明“提示词是意图、不是像素保证”；测量脚本与原始数据未随仓库分发，复算前请以[资源清单](ASSET_LICENSES.md)的实际像素与 [Gallery.md](../mac/Resources/Gallery.md) 的采样规则为准。

| 项目 | 提示词要求 | 实际输出 | 影响 / 处理 |
|---|---|---|---|
| slate 网格 | 4 列 × 6 行（`FOUR columns by SIX rows`） | **4 列 × 5 行**（20 块）；竖缝 x≈313/627/940，横缝 y≈249/500/751/1002 | 着色器按 4×5 切分（[Paving.metal](../mac/Shaders/Paving.metal) 注释与 `count=float2(4,5)`）；提示词保留原文，不改写 |
| sea 地平线 | 距顶部 42% | 约 40.5–41% | 轻微偏差；实际采样按像素内容使用 |
| shore 地平线 | 距顶部 30%（EXACTLY 30） | 约 30.8–31% | 轻微偏差；不影响使用 |
| pano 地平线与接缝 | 地平线在正中；左右接缝连续 | 地平线约 49.6%；左右接缝平均差 8.72/255，为相邻列 3.90/255 的 2.24 倍 | 接缝是否在应用中可见未单独验证；样例中天空混采内陆层 |
| finishes 可平铺性 | 严格无缝平铺 | 象限原始 PNG 非严格可平铺（如 UL 左右 wrap 13.03 vs 相邻 2.22） | [House.metal](../mac/Shaders/House.metal) 用镜像折叠采样规避，不依赖整图平铺 |
| botany 叶片位置 | 四列中脉在 12.5% / 37.5% / 62.5% / 87.5% | 第 4 片叶质心约 87.95% | 数值在 0.5 个百分点内；叶片按列取样 |
| slate 上下平铺 | 沿两轴周期重复 | 上下边缘不可平铺（wrap 差 33.88 vs 相邻 9.41） | `cutSlate` 按每块石头内部取样，不依赖整图平铺 |

**提示词偏差不改写原文。** 若后续重生成，应重新核对上表并更新本页与[来源说明](SOURCE_PROVENANCE.md)；若要把实际输出当成精确规范，应改写着色器或提示词，而不是修改本页的记录。
