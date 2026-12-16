# 岬雨 1.5 渲染架构

> **当前交付版本：build38 `cr-8d2258d42f25e622`（R7/item 100）**；源 commit `cd19995`；R6 71–72 不验收（静态同 build34s，仅闪电帧变化）；详见 `docs/R7-build38.md`、`docs/ROUND50.md §⑱`。

**闪电事件统一来源（R7/item 100）**：`Player` 由 `Sound.Listener` 同一 strike 公式推导 `flashRange`/`flashEnergy`（`880+239 sin(.757t)+61 cos(1.761t)`、`sqrt(760/max(470,range))`），闪光脉冲按事件能量缩放；`Frame.optics.y` 仅在 live flash 活跃时携带事件 range，idle/still/tripod 为 0。`Shared.metal` 提供 `flashSource`/`flashFacing`，**`optics.y==0` 精确走旧路径**（静帧/photo/工具逐位不变）；`Clouds.stormCore` 在事件期间以 `breakDirection*range` 为云闪中心，Ocean 反射继承同一来源；`Light` 迎海面 break 方向受光更多、背风侧更少。`player-check` 断言 range/energy 与 Sound 公式一致、能量缩放、live/tripod/衰减后 `optics.y` 行为。

## 从源资产到应用

1. [export-paths.mjs](../mac/Tools/export-paths.mjs) 读取房间平面、家具占位、门洞、楼梯和相机路线，写出 `mac/Resources/route.json`。当前版本有 20 个地点、103 个障碍物和 29 个巡游关键点。
2. [bake.mjs](../mac/Tools/bake.mjs) 调用 [Scene](../mac/Scene/) 和 [Models](../mac/Models/) 中的几何构造器。它将世界坐标、法线、材质、形变属性打包为 48 字节顶点，索引为 32 位整型；风动阶段另导出 32 字节紧凑形变流。静态实体、门、植被、水面、玻璃按批次组织。室内灯位从网格数据读取（本轮 313 灯：显式 `[x,y,z,power,profile,radius]`，16 槽本房优先与室外补位，灯光半径与 `Light.metal` 统一），灯光查找表与雨滴接触点（本轮 27,356 个）由同一空间生成。灯格为 1.5 m 网格，y 原点为 −3.10 m（格边界 4.40 m）：二层地面 4.44 m 落在上层格，避免同一 16 槽列表混用上下层房间灯；烘焙与 `Light.metal`/`Transport.metal` 的 `lightBin` 必须保持同一原点。叶片薄壳的镜像背面沿用与正面一致的物理对角线和向下绕序，正背共用同一风相位与厚度。最终数量以成功构建的 `scene.json` 为准。
3. [build.sh](../mac/build.sh) 按依赖顺序合并 Metal 源码并做静态/设备端着色器检查，调用 [room-bounds.mjs](../mac/Tools/room-bounds.mjs) 检查可复用光路的室内区域，编译 Swift，写入指纹并签名。认证通过时 `room-bounds.json` 随包并在运行时启用室内光路缓存；**室内区域无法通过认证（或缺 shader/`roomVolume(` 对账）时，光照回退到完整求交，不启用缓存。** 替换旧包前核验签名、指纹与 `--version`，并**默认运行隐藏 `--smoke`**（需图形桌面会话；无 GUI 或仅构建时用 `CAPE_BUILD_SMOKE=0` 显式跳过）；`--smoke` 失败则不替换旧包，安装后再验一次，失败自动回滚旧包。指纹输入清单见 [fingerprint.mjs](../mac/Tools/fingerprint.mjs)，包含 Three.js 实际运行闭包与已签名可执行文件的归一化 Mach-O 摘要（改代码/二进制重签会换号或校验失败）。
4. [Launch.swift](../mac/Sources/Launch.swift) 检查设备、创建窗口并加载 [World.swift](../mac/Sources/World.swift)。[AssetCatalog.swift](../mac/Sources/AssetCatalog.swift) 检查缓冲长度、PNG 尺寸、格式和通道。设备端编译 Metal 源码。参考图、JavaScript 与开发工具均不随应用运行。

## 一帧的执行顺序

|阶段|主要入口|数据与约束|
|---|---|---|
|交互与环境|[Game](../mac/Sources/Game.swift)、[Player](../mac/Sources/Player.swift)、[Navigation](../mac/Sources/Navigation.swift)|更新步行、视线、门、气象、曝光、湿润度和扰动。声音读取平滑后的环境状态|
|风动与加速结构|[Forest](../mac/Sources/Forest.swift)、[World](../mac/Sources/World.swift)|先计算风雨造成的形变，再更新底层网格及顶层实例。极致光追和摄影保留完整风动求交更新|
|主视图|[Renderer](../mac/Sources/Renderer.swift)、[Pipeline](../mac/Shaders/Pipeline.metal)|光栅化不透明面、海水及泳池，输出深度、颜色、法线、发光和分类。门按各自变换参与可见性与求交|
|环境与水面|[Clouds](../mac/Shaders/Clouds.metal)、[Ocean](../mac/Shaders/Ocean.metal)、[Water](../mac/Shaders/Water.metal)|体积云与雾、动态海面、近岸泡沫、池水折射和水面法线读取同一帧状态|
|照明|[Light](../mac/Shaders/Light.metal)、[Transport](../mac/Shaders/Transport.metal)、[Reflections](../mac/Shaders/Reflections.metal)|材质参与直接光、遮挡、间接光和反射。缓存仅覆盖满足条件的静态命中信息|
|天气与玻璃|[Rain](../mac/Sources/Rain.swift)、[Droplets](../mac/Shaders/Droplets.metal)、[Glazing](../mac/Shaders/Glazing.metal)|先准备涟漪和可见雨粒子，按深度绘制降水。可见玻璃使用独立附件计算透射、反射和水滴|
|成像与呈现|[Film](../mac/Shaders/Film.metal)、[Upscaler](../mac/Sources/Upscaler.swift)|结合深度、视角变换和局部亮度界限过滤历史帧，计算高光和显示响应。需要放大时使用 MetalFX 空间超分辨率|
|声音|[Sound](../mac/Sources/Sound.swift)|独立的 48 kHz 立体声混合，在固定 128 样本内部 tick 上推进（输出与设备回调分帧无关）。室内外遮蔽、窗滴/细流/檐滴（受表面湿度 `wetness` 影响）、雷声延迟与脚步使用相机与环境状态；整混音输出级含约 7.2 kHz 一阶低通（去毛刺）。空格暂停时画面与声场的阵风/破浪/雨强演化一起冻结、停止新雨滴（底噪保持静止质感）；**仍可转视角与变焦（及曝光）；行走、入座/起身、自动漫步与滑门暂停、不产生新脚步或门声（已排队雷声尾音仍收完）；解冻后续接；暂停中天气/海况/时间滑杆改动保持冻结值、解冻后过渡，曝光/视角/音量实时**；设备或采样率变化时自动重建，失败提示并重试|

捕获/诊断：`Capture.swift` 当前拒绝 `CAPE_UPSCALER=temporal` 与 `CAPE_MV_DEBUG=1`，并把实际渲染器状态写入 capture 诊断，避免在 031/032 未接线时让 `capture.json` 假称已用时域超分/运动矢量；`031/032` 的 Renderer 接线仍是 batch3 待办。

## 哪些工作可以跳过

- [PresentationGate](../mac/Sources/PresentationGate.swift) 汇总窗口、应用、桌面、显示器与系统通知。失焦、隐藏、最小化或完全遮挡时暂停互动绘制。部分遮挡时继续提交可见窗口所需帧。对应系统接口为 [NSWindow 遮挡状态](https://developer.apple.com/documentation/appkit/nswindow/occlusionstate-swift.property)。
- [Visibility](../mac/Sources/Visibility.swift) 处理视锥筛选。[StillView](../mac/Sources/StillView.swift) 在停稳后细分水面、雨滴和玻璃需求。[ForestStill](../mac/Sources/ForestStill.swift) 用静态遮挡深度和叶片运动边界筛选主视图索引。移动或转向后重新评估。设计原则可对照 [Epic 可见性与遮挡剔除](https://dev.epicgames.com/documentation/en-us/unreal-engine/visibility-and-occlusion-culling?application_version=4.27)。
- 主视图之外的树仍可能在泳池、窗户或阴影中出现。筛选主视图后保留这些光线路径。动态几何采取 [Metal 加速结构 refit](https://developer.apple.com/documentation/metal/mtlaccelerationstructureusage/refit)，这部分当前仍有较高开销。
- 通过认证的室内静态光路可在相机、光照参数和门状态稳定时复用。关键参数变化、分配失败或**认证未通过（回退完整求交）**时重算/不使用缓存；认证失败即关闭缓存。只有手动暂停风雨后，相机、分辨率、环境和水面扰动等连续保持一致并经过 48 帧收敛，才停绘相同画面；暂停同时冻结画面与声场的天气演化（见“声音”行）。
- [MetalFX](https://developer.apple.com/documentation/metalfx) 可降低内部绘制尺寸。性能比较时必须记录实际输入与输出大小，原生比例为 1。动态比例控制使用已完成帧的计时和滞回阈值。
