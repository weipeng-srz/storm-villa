# 《岬雨》协作分工

本表记录 20 个专业角色与两项追加的性能分工。主控负责场景入口、Swift 与 Metal 数据布局、渲染提交、菜单、依赖精简、打包与统一验收。分轮记录见 [迭代日志](ITERATION_LOG.md)。基线为构建 `cr-fcfcacb63d56e646`。角色是协作过程标签，不构成作者署名或版权主体；版权归属与许可见 [NOTICE](../NOTICE) 与[来源说明](SOURCE_PROVENANCE.md)。2026-12-16 的 100 条优化轮另按文件所有权拆分执行，逐项结果见[优化报告](OPTIMIZATION_REPORT.md)。

|角色|负责人|代码归属|本轮任务|
|---|---|---|---|
|01 全局光照|art|mac/Shaders/Transport.metal、mac/Models/Gallery.js|间接光、色彩反弹与窗边明暗|
|02 PBR|stone|mac/Shaders/Paving.metal|湿石、缝隙、金属、屋檐干湿过渡|
|03 阴影|qa_interior|mac/Shaders/Light.metal|直接光和接触阴影，保留水体与反射接口|
|04 玻璃|glass|mac/Shaders/Glazing.metal、Reflections.metal|薄片光学、窗框边缘与反射|
|05 摄影|qa_frames|mac/Shaders/Film.metal|HDR 响应、细线稳定与抗锯齿|
|06 暴雨|coach|mac/Shaders/Rain.metal、Droplets.metal、mac/Sources/Rain.swift|接触、雨丝、屋檐与遮雨|
|07 海洋|palms|mac/Shaders/Ocean.metal|风涌、冲滩和岸边碎浪|
|08 泳池|water|mac/Shaders/Water.metal|池水光学与溢流|
|09 植物|fern|mac/Shaders/Botany.metal|叶面与叶背、根部与风动|
|10 大气|monstera|mac/Shaders/Clouds.metal|云体、山间雾和海雾|
|11 建筑|kitchen|mac/Models/Masonry.js、mac/Shaders/Cove.metal|倒角、灯槽和檐口|
|12 室内|linen|mac/Shaders/House.metal、Kitchen.metal、mac/Models/Linen*.js|家具、织物、灯罩与房间差异|
|13 地形|orchid|mac/Models/BluffGarden.js、Ridge.js、Coast.js|近岸地表、岩层及植被衔接|
|14 漫游|paths|mac/Sources/Navigation.swift、Rest.swift、mac/Tools/navigation-check.swift|人体运动、座位与观景|
|15 音频|acoustic_native|mac/Sources/Sound.swift、mac/Tools/audio-check.swift、walk-audio.swift|声场、遮挡、混响、雷声延迟与混音|
|16 GPU|canopy|mac/Sources/Forest.swift、ForestPanels.swift、Visibility.swift|分区、遮挡与资源复用|
|17 资源|gym|mac/Sources/AssetCatalog.swift、docs/ASSET_LICENSES.md、docs/SOURCE_PROVENANCE.md、NOTICE|资源完整性、加载、生成来源与授权清单|
|18 自动测试|qa_weather|mac/Tools/visual-check.py|默认核对全部已拍摄日景（完整 26 个）与 2 个低天光机位的回归与异常报告；未覆盖机位作为缺项报告，`--views` 可只查子集|
|19 集成|lived|mac/Tools/perf-check.swift|帧时间分布、启动、内存、提交量|
|20 独立艺术审查|qa_reference|docs/VISUAL_REVIEW.md|仅据实拍评分与排序，不改场景|
|21 窗口节能|window_power|mac/Sources/PresentationGate.swift、mac/Tools/gate-check.swift|遮挡、最小化、屏幕休眠、生命周期|
|22 固定视角|idle_visibility|mac/Sources/StillView.swift|水面索引、雨点、玻璃和可见性缓存|

## 1.5 集成状态

- 01 至 10 的成像、材质和环境修改已并入着色器。05 的画面分析位于 [aa-check.py](../mac/Tools/aa-check.py)。02 的局部铺地调整保留在当前源码，湿石反光长度仍有差距。
- 11 至 15 的构件、软装、崖岸、入座与音频已并入原生应用。13 的两处近景穿叶调整纳入 R5。构建时离线生成模型，运行时由 Swift 读取。
- 16、21、22 的视锥与静态遮挡剔除、窗口暂停和停稳筛选已合入。静止机位仍需更新会影响阴影和反射的风动结构。未采用会降低可见质量的近似方案。
- 17 的资源校验、授权清单与来源说明已接入。18、19 的回归、阶段测量和窗口呈现测试由[验收指南](VALIDATION.md)统一说明。20 完成 R0–R5 六轮对照，详见[独立视觉审查](VISUAL_REVIEW.md)；本轮 100 项优化后的复评见[优化报告](OPTIMIZATION_REPORT.md)。
- 清理时由水体、植被和室内三个分工分别核对导出器。主控复核了 18 份场景输出、独立 Git 导出构建及原生窗口操作；这些是项目内复验，不是第三方审计。生成截图、测试缓存和各分工的临时试验目录不随源码提交。
