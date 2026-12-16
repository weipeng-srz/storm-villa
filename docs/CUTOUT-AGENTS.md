# 本轮 50 个只读审计 Agent 摘要

> **范围**：2026-12-16；50 个岗位 **R01–R50** 全部启动。受本会话调度器限制，峰值并行 8 个，岗位分批运行；审计阶段不改生产文件、不 build、不启动 GPU 测量。实现、构建、采集和回退判断由主控完成。本文只汇总主控直接收到的结论；完整结构化回报在会话中，未逐条复制到仓库。**不是 50 个独立 QA 通过，也不构成 60 FPS 验收。**

## 与最终交付的关系

最终实现是**叶片 cutout-free 光栅通道**（见 [CUTOUT-PERF.md](CUTOUT-PERF.md)）：把 88.2% 永不触发 fragment discard 的叶片三角形在烘焙期证明出来，分到无 discard 管线以恢复遮挡剔除，其余 11.8% 保留原 cutout 管线。这个具体方案来自主控对 `discard_fragment` 的受控诊断，而不是某个岗位的现成补丁；50 个岗位用于并行排查其他渲染热路径、确认哪些看似可行的方案会降画质/不可验证，以及约束最终验收范围。没有把审计岗位计为作者；也没有为了“每个岗位都有提交”制造无效改动。

## 岗位分布与关键结论

### A. Pass、队列、加速结构与可见性（R01–R16）

范围：Renderer pass 依赖/并行/同步/目标带宽/提交剔除、BLAS/TLAS 构建与 refit、风动 bend、Forest/ForestStill/ForestPanels 分区与裁剪、视锥与室内房间剔除、StillView、离线可见性数据。

- **R07（refit）**：没有可安全按 sector 跳过的冗余 refit；动态叶片的阴影/反射/水/间接 ray 使用全部实例，不能因主视图不可见而停更。静态 BLAS 可尝试 `.preferFastIntersection`，但收益未测、不值得单独构建。
- **R08（TLAS）**：现有矩阵相等门控已经精确，整表 37×64B 的 CPU 写入不是瓶颈；tlas 阶段历史均值约 0.2–1ms，不是 q2 100ms 的根因。
- **R13（视锥/房间）**：光栅的视锥 AABB 剔除已保守实现；光线、阴影、反射、间接光不能做同样剔除。`CAPE_ROOM_CULL` 因 5×5 门洞采样不保守仍是 opt-in；可删房间批次仅约全场景 7.7% 三角形，收益 <1–2ms，不能靠它冲 60 FPS。
- **R04（目标/带宽）**：G-buffer/历史/附件约 90.7B/px，1080p q2 的带宽量级在 M4 上不是主瓶颈；没有可删的整张 load；只有 Rain 深度 store 等 ≤0.1ms 微项。
- **R16（离线房间/可见性）**：房间图 BFS 可离线，但只在使用 opt-in 房间剔除时省 CPU 0.1–1ms/帧，GPU 收益 0；不建议为它增加场景数据。

### B. 光照、间接光与缓存（R17–R23）

范围：RoomLighting 状态/预算、gatherLight、diffuseFilter、illuminate、Reflections、直接灯缓存与 light grid。

- **R17（室内缓存）**：q1/q2 双缓存、State 门控、预算和 fail-closed 证书已完整；剩余候选是 q0 扩直照缓存、q1/q0 门状态/停稳门控优化，收益依赖静止机位，未合入。
- **R18（间接光缓存）**：现有 bounce cache 只覆盖认证室内静态材料；q0 间接缓存和 `indirectChange` 对 family4/5 的固定上限探测可省，属小幅、需单独验证。
- **R19/R22/R35（直接光）**：16 槽和 shadow budget 不能减；灯侧 `indoorAt/roomVolume` 可预计算进 Light 的空闲字段，循环可做精确剪枝（收益约 0.3–2ms/帧）；水的 early-out 可删掉部分无用计算。没有合入本轮。
- **R23（反射）**：反射没有独立 ray 实现，主要求交在 Light/Transport；认证盒内反射可用静态实例 mask，低空天空补光可删重复求交；均未 build/采集，不写成已实现。

### C. 光栅/光追着色器、海/云/水/玻璃与材质（R24–R35）

范围：G-buffer 光栅、Clouds、Ocean、Water、Glazing、Droplets、Rain、Film/temporal/halation/develop、Botany、Paving/House/Kitchen/Cove、Shared、lightBin。

- **R27（Water）**：没有值得单独构建的无损机会；池面法线/波纹已经共享，唯一大项是 Light 里的每池面像素反射射线（属 Light/Transport），不在 Water 内重复。
- **R32（Botany）**：确认三组精确 early-out：零柔性顶点可跳过风场；`k==0` 或 `near≤0.001` 时未使用的叶脉框架/导数可跳过；物种 6/零 pockets 时可先判 wet/side 再算水珠。没有改变着色方程，但未在本轮合入。
- **R34（Shared）**：`weatherGustSway` 的地形曝光 `s` 只依赖 xz 与风向，可缓存成逐顶点 float；非 family2 的初始 `linearize` 可延后。均为精确项、未合入。
- **R35（lightBin）**：当前不是每像素固定 16 槽遍历，哨兵会提前 break；不能合并上下层或改原点（会破坏 A07 隔离）。灯侧常量预计算是安全小项。
- **R24–R31、R33** 的材质/成像审计结论总体一致：SPP、阴影/反射预算、可见效果和精度都不能动；可做的多为亚毫秒到数毫秒的精确剪枝或缓存，没有足以改变量级的第二方案。

### D. 资源、离线预计算、启动与测量（R36–R50）

- **R38（懒加载/内存）**：7 张纹理均在用，Gallery 可被画作/反射条件命中；把 Gallery 推迟只会省常驻内存并给首次可见引入门控，没有逐帧 ms 收益。发现的无用 mip 仅约 37KiB，`wind` 前导空槽约 23MiB，均不值得通过重排/新索引流来省。
- **R41（海面预计算）**：波谱已是编译期表，泡沫/细波已离线；把 `waveSwell` 的静态深度/礁场再烘成顶点侧流最多 <0.5%，且 JS f32/GPU f32 有舍入风险，暂不合入。
- **R42（云）**：体积云每步积分依赖方向/眼位/天气/漂移/质量 jitter/cover/aperture，离线表会引入新近似；现有 96³ R8 湿度场已是可离线部分，结论为 noGo。
- **R47（画质协议）**：`visual-check.py` 算出了 pixel_mae/changed8/24 但不判定；R6/R7 视觉证据不在仓库内。建议的最小复核包含 1080p q2 的 1/2/3/6/9/16 与叶片/玻璃/反射特写、night 1/4、photo4k 1、frozen 12 帧、walk 全检查点；本轮只完成了 26 个 1080p 日景 + check，night/4K/frozen/walk 继续列为未测。
- **R47（继续）**：不能把离屏短测写成前台 60 FPS；未测项必须保持“未测”。

## 另外 32 个岗位

R01–R03（pass 依赖/并行/CPU-GPU 流水）、R05–R06（提交/AS 构建）、R09–R12（bend/Forest/ForestStill/ForestPanels）、R14–R15（房间剔除/StillView）、R20–R21（gather/filter）、R24–R26（G-buffer/ Clouds/ Ocean）、R28–R31（玻璃/雨滴/雨/film 链）、R33（Paving/House/Kitchen/Cove）、R36–R37（shader 特化/Rain.swift）、R39–R40（首帧加载/纹理 mip）、R43–R46（天空/离线几何/管线状态/性能门禁）、R48–R50（A/B/缓存失效/全链路冗余）均已创建并在本轮会话中运行；主控直接收到的摘要没有第二个“不降画质且可测”的数量级机会。由于调度器、工具返回状态与汇总时间限制，未把 50 份岗位报告全部展开到本页；这不是 50 个独立人工验收，也不应被引用为“50 个岗位均验证通过”。

## 结论

1. 50 个岗位的并行排查没有发现除叶片 cutout 分流以外能单独改变帧率量级的无损方案；主要瓶颈仍是高密度叶片几何、光栅和光追，而不是资源懒加载或带宽。
2. 未合入的候选（灯侧预计算、q0 缓存、风场缓存、材质 early-out）需要各自单变量构建、pass 计时和像素 A/B；本轮不以未测数字充数。
3. 最终性能证据严格绑定 `build38` 与 `cr-ff0dfa049215fb75`、M4 10 核 / 16 GB、离屏 1080p、4 机位 32 秒 A/B/A；它与 60 FPS、M3 Max、前台 20 分钟和 4K/night/walk 验收保持明确边界。
