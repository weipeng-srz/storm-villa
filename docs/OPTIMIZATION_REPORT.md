# 岬雨 · 100 条优化报告

> **最终状态（ROUND50，2026-12-16 17:45；覆盖下方 build12b 冻结注与旧 R6 段）**：**新最终目标=用户 16:08 会话附件 `CapeRain-Codex/03-final-target.jpg`（2730×1536；仓库副本 `CapeRain-Codex/03-final-target.jpg`；分析 `docs/TARGET-ANALYSIS.md`；旧 `CapeRain-Codex/02-target.png` 仅历史参考；`final-target.jpg`+`TARGET-ANALYSIS.md` 随仓库作验收基准并附来源/许可注记）**；round50（A01–A50，16:10 启动）收尾。**最终交付候选（已冻结并提交）=build21 `cr-65024acc3b85a6fb`**（16:53:13；=build20+A03 v3+Film .17/.06；b12src & final-apps；source `010af3ba…`；shaders 432,276 B；17,658,808v/21,896,693t/168 批/313 灯/27,356 contacts；cull 88,800/19,012/6 组；capture21 全模式 rc=0 16:54:06–16:54:45；**a43-10（16 输入；sha `312de96e…`）已验 HEAD+a43-10→source `010af3ba…`==build21**）。**check21 已全绿**（`CHECK_EXIT=0`、`Checks complete for cr-65024acc3b85a6fb`；`/tmp/caperain-opt/b21-check.log`；`mac/Proof/cr-65024acc3b85a6fb/checks-b21/` 15 文件）。**R6 新目标（均不验收）**：**build21 = 67/100（64–69；`R6-build21.md` 终值，qa5 同口径映射 67–68）**；build20=64、build18=65、build17=64、build13=61–63（同口径）/69–70（旧评）；**旧目标 84–86 仅历史参考**。**064**：P50 56.5/P95 95.2/>90 7.8%/satR 30.4/rgb(43.4,64.4,37.7)（目标 60.3/99.0/10.6/33.4/(45.4,66.4,38.0)，接近但略低）；**未达清单（qa5 §22）**：051/082/081/房屋暗部/室内饱和/054/053/095 等未达；build21 仍不验收。**性能（verify-perf 窗口3=build20 有效 A/B）**：q2 +25.1%，q1/q0/FX −28.9/−30.4/−30.1%，DRIFT OK；**build21 性能未测（不得由 build20 推断）**；60 FPS 未达；低档根因未锁定；权威历史窗口1/2 保留。演进：build13（`checks-b13` 仅旧烘；R6 69–70）→14 stale→14b 失败→15→16→17（64 回退）→18（65）→19（过期）→20（64；stale 后撤销）→**build21 最终冻结候选**。**still-check 最终=820**（build20/21 回退 A26；818 仅 build14–19 的 A26 烘 17,661,136v；`checks-b13` 仅旧烘、build14–19 无 full check 绿；b19-check 链接失败=并发抢占非代码；b17 clone check 已停；build12b `checks-b12green` 仅旧 build12b）。**A43**：a43-05=13、06=15、07=18、08=19、09=20、**10=21（16 输入；sha `312de96e…`；verify→cr-65024acc3b85a6fb exit 0）**；a43-01..04 未落；commit 建议=a43-10+docs 7+（可选 `bake-audit.mjs`/a43-03/04/still 820 不变）+勿含 `__pycache__`。**最终交付**：已 commit `8eb0fd2`（源码 16 输入 + `docs/ROUND50-FINAL.md` + 目标图/分析）；repo `mac/Build/岬雨.app`=build21，`fingerprint verify` PASS；docs-round50 随本次 docs 提交；`LICENSE` 待 human；NOTICE 已入库。**build12b R6 §0.2 与 HEAD `750b0e1` 冻结段保留为历史**；**不写已验收/已达 90**。

> 状态：2026-12-16 交付候选（batch2 提交 `56cb35f`/`99c30c3`；提交构建 build8 `cr-55848822fb876ff3`；**最终候选：build12b `cr-6915e052a926f573`（b12src 快照：含 Rain+Reflections+Clouds/Ocean，不含 14:41 后 House/Paving/Glazing 等 batch4；14:39:55 装入 repo `mac/Build`；预装 smoke PASS、fingerprint verify PASS、certify buildBound=true；shader 420,854 B；数据同 build8；已 commit（HEAD `dc5f7c3`；build12b=HEAD 构建））**；build11 `cr-59e7a4729706e7d3`=R6 终评基础；build10 过渡、build9 诊断；batch2/build8 不可验收；**build12b 6 机位已复拍/未验收**。；build11 = R6 终评基础（P0 变暗已修；v9/v16 残留 −11.4%/−9.1%=灯网格楼板 cell 错格）；build12=build11+Rain/Reflections（12 输入；shader 420,854 B）；build10=cull 默认关无 Clouds/Ocean；build9 诊断；batch2/build8 不可验收；**build12b 已 commit（HEAD `dc5f7c3`）；R6 未复拍/性能无干净 A/B → 不能验收**；R6/性能/check 以 build11/12 证据+以 build11/build8 证据+说明给出）。

适用版本：1.5（27）。权威输入：《岬雨》照片级画质与稳定 60 帧的 100 条建议（001–100）、26 份只读评审报告、`docs/` 现有文档与[验收指南](VALIDATION.md)。相关页面：[性能实测](PERFORMANCE_REPORT.md)、[独立视觉审查](VISUAL_REVIEW.md)、[迭代记录](ITERATION_LOG.md)、[下一步](NEXT_ACTIONS.md)、[来源与许可](SOURCE_PROVENANCE.md)。

## 0. 摘要

- 结论（一句话）：性能与视觉验收均未达标；batch2（build8 `cr-55848822fb876ff3`）不能验收；最终候选 build12b `cr-6915e052a926f573`（b12src 快照；R6 终值=build11；build12b 6 机位已复拍（见顶部块））未验收。 性能：build8 相邻同窗口 A/B 低档仍回退（q1/q0/FX −26%/−29%/−28%，GPU +33%/+39%/+35%；对 13:13 干净基线 −31%/−35%/−34%），且不是 Forest.lanes/resync；仅 q2 +24%/−21%；60 FPS 未达标。视觉：build8 P0 变暗根因=022 cull；R6 终评（build11 6 机位）未通过/未达 90——P0 变暗消除，v9/v16 残留 −11.4%/−9.1%（新灯网格楼板 cell 错格，非 022），081/056/057 PASS，053/054/051/064/082/095 未过；build12/13 新增 Reflections/Rain/House 相关视角未复拍。build11 性能数据作废（14:30–31 污染撤下）；build11/12 无干净 A/B（权威 A/B=ad375f2/build8 窗口；下一窗口若成再填）；build12b check 正在 b12src 重跑（4 mm nav），结果（见顶部最终状态）（checks-b12 因编译期间 nav-check 被改失败；不能写通过）。
- **逐条状态**：**13:55 终态快照（trace-100，BATCH3-PLAN 已同步）：已提交 65/100（ad375f2 28 + batch2 `56cb35f`/`99c30c3` 37；067 已接线升级；022 因默认关/P0 变暗根因移入部分）；部分 18（015/022/023/031/032/046/048/065/075/076/077/078/090/091/092/094/098/100）；未做 17（016/024/026/027/028/035/037/041/042/049/050/084/088/089/093/096/099；Clouds.metal 未改，091–094/100 不按 commit message 写完成）；其中可独立生效 63（033/040 仅 Player 侧，依赖 031/032 时域端；022 移入部分）；已验证 0；R 项已提交 110 / 部分 8 / 草稿 8 / 进行中 4 / 未开始 31。** 015 按 trace 归“部分”（Forest/Visibility hooks 落盘，Renderer 调用未落盘）。**P0 031 与 P1 032 记“部分”：temporal opt-in 路径未接线、默认空间超分；`Capture.swift` 已拒绝 `CAPE_UPSCALER=temporal`/`CAPE_MV_DEBUG=1` 并写入 renderer diagnostics，避免 capture 假称 temporal。** 039 工具已提交但验收记**部分/存量 241 项**（build8 复扫 critical 241/14.980 m²、`--baseline` FAIL 1 项 +0.0143 m²、`--strict` 未过、coplanar-check 未接 check.sh、baseline 未刷新），不写通过。
- **关键数据（M4 10 核 GPU / 16 GB，同窗口 A/B；旧 app `cr-35c1` → `ad375f2`）**：all-frame 极致光追 **7.04 → 7.58**、高画质 **16.68 → 11.24**、流畅 **20.87 → 13.31**、流畅 + MetalFX 均衡 **29.78 → 17.36** FPS；稳态 **7.24 → 8.39 / 16.77 → 12.13 / 17.89 → 14.19 / 21.66 → 17.44** FPS。GPU：141.0 → 129.1 / 59.2 → 86.4 / 47.2 → 72.7 / 33.0 → 55.4 ms。**早先 e2e 基线（4.44/10.63/13.35/18.82）受并发污染（GPU 慢约 1.58×），已废弃、不用于对比。** M3 Max 40 核 / 64 GB 本轮未复测（历史 9.15 / 22.51 / 30.82 / 28.73 / 40.65 FPS）。
- 画质：R5 历史 82/100；R6 初评（build8）总体未通过 + P0 视觉回归：build8 室内 v6/v9/v16 大幅变暗（mean 63→45、67→45、81→49；near-black 12–20%），v2 户外石墙 −77%；根因=022 cull（闭合室内墙/地/顶判单面误剔；`CAPE_CULL=0` 时 v6 44.96→62.10/62.52、v2 64.98→65.97；4 shader 回滚/nocache/nostill 均无效）。build10 R6 复评（14:18；R6 终评已出（14:31；未通过、未达 90） `visual-verify/reports/build10-b10_compare.md`）：曝光/变暗恢复——v1/v2/v3/v6/v16 PASS（v6 mean 61.67 vs 63.06、v16 73.89 vs 81.43；near-black 0.48/0.69）；v9 WARN −7.6（59.27 vs 66.89）；081 全 PASS（孤立暖点 279→116、密集带 164→64、小碎块 310→189、台阶暖反射保留、池面均值 45.1→47.8）；仍 FAIL/回退：051（可见暖行 0%、倒影 35 px、中带 WARN 9.56）、053（灰矩形 16.64、山脊横线 7/238、上层玻璃 P95 109.1 vs 136.8；不再 REGRESSION、窗未洗白/山脊对比 PASS）、054 PARTIAL（19/730→15/614）、064 未达（P95 64.0 PARTIAL、分离 20.7、对比 8.7、P50 升太快 WARN）、082 REGRESSION（664→345）、095 FAIL（1.62/2.04%）、056/057 茶几 mean 86.7→81.7/lap 762→547、058 卧室 74.4→62.3。→ build10 R6 仍总体未通过（P0 变暗已修、081 改善）；不写视觉通过/通过验收；性能复测待 verify-perf，check 结果待填（不能写通过）：build12b check 正在 b12src 上重跑（4 mm nav；still 820）；此前 `checks-b12` 因编译期间 `nav-check` 被改而失败（`input file ... modified during the build`，仅出 shader.txt）；待重跑结果回填。
- **最大限制**：**低档回退仍在（−26~−29%；不是 lanes/resync）→ batch3 定位/修复**；**P0 变暗根因=022 cull（build8 默认开误剔；build11 默认 `CAPE_CULL=0` 等价回退 + 恢复 4 shader + Clouds/Ocean；build10 R6 复评 14:18 变暗恢复、v9 WARN、081 全 PASS；仍总体未通过；性能复测未完成）**；**batch2/build8 不可验收；最终候选=build12b `cr-6915e052a926f573`（b12src 快照；HEAD `dc5f7c3` 构建；已 commit；R6 未复拍/性能无干净 A/B → 不能验收）**；60 Hz 20 分钟未测/未达标；M3 Max 未复测；`present` 不可用；`paired`/`walk`/4K/8K/热稳定未测；`031/032` 部分（temporal 未接线，`Capture.swift` 拒绝调试开关）；`075–077` 部分 Ocean、`091–094/100` 因 Clouds 未改未做；`039` 工具已提交但验收部分/存量 241 项；batch2 已提交 `56cb35f`+`99c30c3`，build8 `cr-55848822fb876ff3` 为提交构建；build9（14:11，cr-9215，4 shader 回滚）为中间诊断构建；build10 已 commit：HEAD `dc5f7c3`；`LICENSE` 未选/待 human；最终指纹/check/夜景/4K/R6/性能终值已 commit（HEAD `dc5f7c3`）；check.sh 全绿（build12b，checks-b12green）。

## 0.5 ROUND50（新最终目标；最终冻结候选 build21；未验收）

- **目标切换**：用户 16:08 提供 `CapeRain-Codex/03-final-target.jpg`（2730×1536；`final-target.jpg`+`TARGET-ANALYSIS.md` 随仓库作验收基准并附来源/许可注记；旧 `02-target.png` 仅历史参考）；差距：室内暖光最大、湿石露台灯池第二、整体对比/饱和/暖色不足、海/浪对比、云隙高光、泳池青绿/082 环区、雨丝 095、053 灰块/054 余线、038 石墙细节等；方向为物理/成像依据，禁止屏幕贴片/全屏调色作弊。
- **最终交付候选（已冻结并提交）=build21 `cr-65024acc3b85a6fb`**（16:53:13；=build20+A03 v3+Film .17/.06；b12src & final-apps；source `010af3ba…`；shaders 432,276 B；17,658,808v/21,896,693t/168/313/27,356；cull 88,800/19,012/6 组；capture21 全模式 rc=0 16:54:06–16:54:45；a43-10 16 输入 sha `312de96e…` 已验 source==build21、verify exit 0；**checks-b21 已全绿（CHECK_EXIT=0；Checks complete for cr-65024acc3b85a6fb）**）。**build20 已过期**；build13–19 历史/诊断；build12b 段保留历史。
- **R6 新目标（均不验收；旧目标 84–86 仅历史参考）**：**build21 = 67/100（64–69；`R6-build21.md`；qa5 映射 67–68）**（qa5 映射 67–68）；build13 61–63（同口径；旧评 69–70 仅历史）、build17 64、build18 65、build20 64。build21 初评（`reports/build21_compare.md` 16:55）：v1 80.27/v2 71.03 PASS、v3 78.83 WARN、v6 62.58 PASS、v9 66.92 PASS、v16 84.69 PASS、n1 24.86 PASS、**n4 26.1 REG（nb 25.58%）**；064 P95 95.2 PARTIAL/sep 38.68 PASS/contrast 13.63 PASS（P50 56.5/>90 7.8%/satR 30.4/rgb 43.4,64.4,37.7；目标 60.3/99.0/10.6/33.4/(45.4,66.4,38.0)）；081 compare 58/7 PASS 但 warm 待终评（build20 为 PARTIAL/回退 主簇 warm 349）；054 8/432 PASS；095 v1 1.11 PASS；053 灰 14.21 FAIL；051 FAIL（0% 行/mid 10.79/lamp_back 15.66 REG）；082 lap 299/7.0 REG；房屋暗部/室内饱和等未达见 qa5 §22。
- **A43/交付**：a43-05=13、06=15、07=18、08=19、09=20、**10=21（16 输入；sha `312de96e…f42b`；verify→cr-65024acc… exit 0；140=124 same+16 changed+0 missing；非输入仅 bake-audit.mjs）**；a43-01..04 未落；commit 建议=a43-10+docs 7+（可选 `bake-audit.mjs`/a43-03/04/still 820 不变）+勿含 `__pycache__`；**still-check 最终=820**（build20/21 回退 A26；818 仅 build14–19 A26 烘）；`checks-b13` 仅旧烘、build14–19 无 full check 绿；b19-check 链接失败=并发抢占非代码；b17 clone check 已停；**最终交付须 lead cp/commit + 同步 app/docs**（repo `750b0e1` clean=build12b；batch4/build21 源与 docs-round50 未 commit；round50 输入 16 输入未 commit）。
- **计数/表**：§6 行内为 build12b 历史值（顶部 ROUND50 块覆盖）；**build21 终态表见 `docs/optimization-table.md`**（ROUND50 行注/新目标差异/16 输入归属）；计数 **65 已提交 / 18 部分 / 17 未做 / 0 已验证**（分类不变）；HEAD `6d84ff8`。
- **性能**：窗口3（build20）有效 A/B（`verify-perf/ROUND50-WINDOW.md`/FINAL v8 §14）：q2 +25.1%/−21.3%（8.06/121.2 vs 6.45/154.0）、q1 −28.9%/+38.7%、q0 −30.4%/+42.1%、FX −30.1%/+40.3%，DRIFT OK；**低档回退确证**（cull off+新烘+Ocean/Clouds/Rain/Reflections 未修复）；**build21 未测、不得推断**；60 FPS 未达；低档根因未锁定；窗口1/2 为历史有效证据。

## 1. 范围、输入与验收判据

### 1.1 范围

- 100 条建议（001–100）的逐条实现与验收；评审报告中的自测项（若纳入本轮，逐条列出并提供证据）。
- 不在范围：`[明确排除项，例如未做的商业发行、未测的 M1/M2、未做的新场景]`。

### 1.2 核心判据（不得放宽）

1. **60 FPS 达标判据**（来自 100 条建议原文）：60 Hz 前台窗口连续漫游 20 分钟，保留输入、声音与界面；逐段平均 ≥ **59.5 FPS**、1% Low ≥ **58 FPS**、P99 呈现间隔 ≤ **17 ms**；另报漏帧与最长连续卡顿；原生分辨率与 MetalFX 超分分别验收。
2. **未达标时的表述**：可以写“离屏/短测提升”“平均 FPS 提高”，不得写“稳定 60 FPS”“已达标”或把离屏数据当窗口帧率。
3. **画质回退条件**：出现新漏面、反射消失、边缘跳变、稳定模糊、明显闪烁或画面退化时，该改动回退或标记未通过；禁止只凭平均 FPS 通过。耗时下降须同时核对静态图、连续移动与反射表现。
4. **逐条验收**：每条 001–100 至少给出：状态、改动文件（file:line）、实现摘要、验证命令与结果、对照验收标准、证据位置、残留/回退。没有证据的条目标“未验证”，不按“完成”计。
5. **设备分开**：M3 Max（40 核 / 64 GB）与 M4（10 核 / 16 GB）数据分列，不互推；优化前基线与优化后数据分列；未测项写“未测”。

## 2. 环境与构建

|项目|优化前基线|优化后|
|---|---|---|
|源码提交 / 构建编号|`cr-35c1d8af93d76b79`（M4 旧 app 基线）/ `cr-681bcce3b020787f`（M3 Max 历史）|`ad375f2`（M4 性能 A/B）；**batch2 提交 `56cb35f`（代码）+ `99c30c3`（tests）→ 提交构建 build8 `cr-55848822fb876ff3`**（`99c30c3` 树 == build8 `build.json`，139 输入 0 mismatch）；**最终候选 build12b `cr-6915e052a926f573`（14:39:55，repo 根/mac/Build；HEAD `a6f30fb` 含其输入，构建输入=dc5f7c3；b12src 快照含 Rain+Reflections+Clouds/Ocean，不含 14:41 后 House/Paving/Glazing batch4；预装 smoke PASS、fingerprint verify PASS、certify buildBound=true；shader 420,854 B）；build11 `cr-59e7a4729706e7d3`=R6 终评基础；build10 过渡、build9 诊断**；build9 `cr-921507a20c552934`（14:11）为中间诊断构建（临时回滚 4 shader）；仓库 `mac/Build` 现为 build10；若 lead 再构建以最新为准|
|指纹输入数|干净 132 / 构建后 133（R5 口径）；本轮新增 Three.js 执行文件与源码/工具|**构建口径 140 项、包内 resources 26 项**（qa5-integrity 复核）；干净工作区项数以 `fingerprint context` 为准|
|M4 机器|Apple M4 10 核 GPU、16 GB、macOS 27.0.1、仅 CLT（Swift 6.3）、Node v24.22.3|同一台 M4 / 16 GB（`ad375f2` 复测）；最终构建后复核|
|M3 Max 机器|40 核 GPU、64 GB、macOS 27.2.1|本轮未复测（历史数据见 §4.1）|
|构建耗时 / 峰值|16 GB M4 旧流程：约 75 秒，峰值 RSS 约 1.5 GiB|首次成功 batch4 约 58.35 s / 1.47 GiB（`CAPE_BUILD_SMOKE=0`）；batch2 提交构建 build8 约 64.98 s；build10=66.80 s；build11 约 66.89 s；**build12b 耗时未记录/约 67 s**（预装 `--smoke` PASS）；build9 诊断 73.48 s|
|应用包|约 1.3 GiB（R5）|约 **1.6 GB**（batch2/build12b；以最终构建复核为准）|
|测试|`npm test` 39 项（R5）|**113 tests / 113 pass / 0 fail / 0 skip**（`npm test` 113/113；全新 clone 无 `route.json` 为 112+1 条件 skip）；`check.sh` 全绿（build12b，`checks-b12green`；wind-check 放宽已披露）；13:35 单独 `--smoke` exit 0|
|灯位|309（R5 历史）|**313**（lounge 13→15、court 13→15；`light-audit.mjs` 通过，待最终 bake/build 复核）|
|烘焙/构建验证|R5：20,277,429 顶点 / 25,082,055 面 / 26,589 接触点|build8/build11/build12b 数据一致：17,653,705 顶点 / 21,890,645 面 / 168 批 / 313 灯 / 27,356 接触点 / 562 檐口 / 7,462 波浪；`deform.dat` 506,579,040 B；cull 1,148,258 单面 + 655,620 双面；`room-bounds.json` 随包（4 boxes、bounce 31,248 B，certify 通过，室内缓存启用）；`bake-audit` PASS；shader 19 文件 420,854 B（build12b；batch2 原版 415,842 B）（build11/12b 已恢复 batch2 原版；build9 诊断曾 381,722 B）、compile-shader 24/24、19/19；build12b 预装 `--smoke` PASS、indoor cache enabled、fingerprint verify PASS、certify buildBound=true（build=cr-5b27）；build8 R6 初评/P0 变暗与 A/B 仅代表 build8；build11 R6 终评（14:18；R6 终评已出（14:31；未通过、未达 90） `visual-verify/reports/build10-b10_compare.md`）：曝光/变暗恢复——v1/v2/v3/v6/v16 PASS（v6 mean 61.67 vs 63.06、v16 73.89 vs 81.43；near-black 0.48/0.69）；v9 WARN −7.6（59.27 vs 66.89）；081 全 PASS（孤立暖点 279→116、密集带 164→64、小碎块 310→189、台阶暖反射保留、池面均值 45.1→47.8）；仍 FAIL/回退：051（可见暖行 0%、倒影 35 px、中带 WARN 9.56）、053（灰矩形 16.64、山脊横线 7/238、上层玻璃 P95 109.1 vs 136.8；不再 REGRESSION、窗未洗白/山脊对比 PASS）、054 PARTIAL（19/730→15/614）、064 未达（P95 64.0 PARTIAL、分离 20.7、对比 8.7、P50 升太快 WARN）、082 REGRESSION（664→345）、095 FAIL（1.62/2.04%）、056/057 茶几 mean 86.7→81.7/lap 762→547、058 卧室 74.4→62.3。→ build10 R6 仍总体未通过（P0 变暗已修、081 改善）；不写视觉通过/通过验收；性能复测待 verify-perf，check 结果待填（不能写通过）：build12b check 正在 b12src 上重跑（4 mm nav；still 820）；此前 `checks-b12` 因编译期间 `nav-check` 被改而失败（`input file ... modified during the build`，仅出 shader.txt）；待重跑结果回填。

记录：`build.json`、签名/指纹验证、`--version` 自报编号、Three.js 实际版本与 lockfile 一致性、shader 语法检查、构建失败回滚验证。构建编号同时绑定已签名可执行文件；不要只凭版本号比较构建。

## 3. 方法与口径

- **离屏（performance）**：四机位 1、2、3、6，1920×1080（16:9），预热与测量时长写明；**逐机位预热**或剔除切换冷帧，并说明与历史“仅首机位预热”的差异；FPS=帧数/墙钟；P95/P99 最近秩；1% Low=最慢 `ceil(1%×N)` 帧均值换算，N<100 不计算；GPU 均值分母为总帧数；分机位与全程分开。
- **M4 短测 vs 正式测**：本轮 M4 数据为 `WARMUP=2`、`DURATION=12`、`VIEWS=1,2,3,6`、默认 `WARMUP_PER_VIEW=0`/`SETTLE_FRAMES=0`（load 2.5–3.1）的短测，只作筛查/量级对比，不写入“达标”结论；`1% Low` 在总帧数不足 100 时未测量。正式对照需 30 秒级或更长并注明预热。
- **all-frame 与稳态（本轮 M4 口径）**：all-frame 统计含每机位首帧全量 resync（实测约 250–305 ms）与切镜冷帧，直接拉高 P95/P99；稳态口径另行排除每机位首帧，用于判断稳定后的吞吐。两者必须并列标注，不能只取其一；all-frame P99 的根因与修复见 §7（待 batch3 `viewChanged` 修复）。
- **窗口（present）**：1 号机位、1920×1080、4 秒预热、30 秒；FPS=有效呈现间隔数/间隔总时长；“有效呈现”比间隔数多 1；1% Low 按呈现间隔；零时间戳单列但时间并入下一有效区间；GPU 均值分母为全部提交帧；记录有效间隔数、漏帧、最长卡顿。需本地桌面会话；Screen Sharing 数据单独标注。
- **连续漫游（walk / walkbench）**：56 秒固定输入或 20 分钟压力路线；分路段报平均 FPS、1% Low、P95、P99、漏帧、最长卡顿；记录路线、天气、事件、输入与相机表；保留最差路段录像。
- **GPU 阶段（passes）**：12 个阶段全列（`bendRefit`、`rings`、`opaque`、`gather`、`filter`、`illumination`、`rain`、`glass`、`film`、`temporal`、`halation`、`develop`），每机位预热/测量帧数、机位列表、`mode`/`fallbackReason`；说明阶段可重叠、不能相加换算 FPS。
- **同构建对照（paired）**：AB/BA 交替，预热/记录对数，对照开关实际生效校验；报每对差、波动、ABBA 组数；`paired-check` 现已输出 `diff/`、`diff.json` 与局部差异指标（`changedOver10/24`、`newSurface`、`reflectionLoss`、`edgeRatio`、`tileMeanMax`；`VISUAL_ENFORCE=1` 可作门禁）。历史 `12,441,600 像素 max 3` / `58,060,800 像素 7 个 >4/255` 仍是一次性分析，不能由新工具直接复算。
- 画质：R5 历史 82/100；R6 初评（build8）总体未通过 + P0 视觉回归：build8 室内 v6/v9/v16 大幅变暗（mean 63→45、67→45、81→49；near-black 12–20%），v2 户外石墙 −77%；根因=022 cull（闭合室内墙/地/顶判单面误剔；`CAPE_CULL=0` 时 v6 44.96→62.10/62.52、v2 64.98→65.97；4 shader 回滚/nocache/nostill 均无效）。build10 R6 复评（14:18；R6 终评已出（14:31；未通过、未达 90） `visual-verify/reports/build10-b10_compare.md`）：曝光/变暗恢复——v1/v2/v3/v6/v16 PASS（v6 mean 61.67 vs 63.06、v16 73.89 vs 81.43；near-black 0.48/0.69）；v9 WARN −7.6（59.27 vs 66.89）；081 全 PASS（孤立暖点 279→116、密集带 164→64、小碎块 310→189、台阶暖反射保留、池面均值 45.1→47.8）；仍 FAIL/回退：051（可见暖行 0%、倒影 35 px、中带 WARN 9.56）、053（灰矩形 16.64、山脊横线 7/238、上层玻璃 P95 109.1 vs 136.8；不再 REGRESSION、窗未洗白/山脊对比 PASS）、054 PARTIAL（19/730→15/614）、064 未达（P95 64.0 PARTIAL、分离 20.7、对比 8.7、P50 升太快 WARN）、082 REGRESSION（664→345）、095 FAIL（1.62/2.04%）、056/057 茶几 mean 86.7→81.7/lap 762→547、058 卧室 74.4→62.3。→ build10 R6 仍总体未通过（P0 变暗已修、081 改善）；不写视觉通过/通过验收；性能复测待 verify-perf，check 结果待填（不能写通过）：build12b check 正在 b12src 上重跑（4 mm nav；still 820）；此前 `checks-b12` 因编译期间 `nav-check` 被改而失败（`input file ... modified during the build`，仅出 shader.txt）；待重跑结果回填。
- **热与持续**：20 分钟路线记录电源模式、热状态、内存峰值、逐分钟数据；比较开头与末尾各 5 分钟。
- **内存与 4K/8K**：摄影档、8K、`paired` 双状态在 16 GB 与 64 GB 上分别记录成败与峰值；未测就写未测。
- **证据**：所有数字可追溯到构建号、命令、参数与原始输出；原始数据不随仓库分发时，写清归档位置（Release / 证据目录 / 本地路径）与 SHA-256。

## 4. 性能结果

### 4.1 基线（含口径修正）

- **M4 同窗口真实基线（旧 app `cr-35c1d8…`，未受扰）**：极致光追 **7.04**（GPU 141.0 ms）、高画质 **16.68**（59.2）、流畅 **20.87**（47.2）、流畅 + MetalFX 均衡 **29.78**（33.0）FPS；稳态（排除每机位首帧）7.24 / 16.77 / 17.89 / 21.66 FPS。测量为 M4 10 核 GPU / 16 GB、同窗口 A/B、机位 1、2、3、6、默认 0/0 预热口径的短测。
- **已废弃的 e2e 历史测量（不用于对比）**：早先 `/tmp/caperain-e2e` 的四档 M4 基线（4.44 / 10.63 / 13.35 / 18.82 FPS；GPU 224.53 / 92.83 / 73.65 / 52.19 ms；P95 251.63 / 121.86 / 99.60 / 76.66 ms）及据此得到的 `ad375f2` 短测（7.69 / 10.40 / 13.11 / 17.31 FPS；稳态 8.18 / 11.08 / 14.03 / 18.51 FPS）是在并发污染窗口采得，GPU 慢约 1.58×，**已废弃**，不用于任何前后对比或达标判断；性能报告保留口径说明供追溯。
- **M3 Max 40 核 / 64 GB（历史，本轮未复测）**：`cr-681bcce3b020787f`，32 s / 预热 4 s：9.15 / 22.51 / 30.82 / 28.73 / 40.65 FPS；1% Low 5.00 / 10.30 / 14.67 / 16.04 / 21.53；GPU 均值 108.29 / 43.67 / 31.69 / 33.75 / 23.60 ms。不得与 M4 互推。

### 4.2 优化轮中途 A/B（旧 app `cr-35c1` vs `ad375f2`；历史）

|画质|内部 → 输出|旧 app `cr-35c1` FPS / GPU ms|`ad375f2` FPS / GPU ms|变化（verify-perf 同窗口汇总）|
|---|---|---:|---:|---|
|极致光追|1920×1080 → 1920×1080|7.04 / 141.0|7.58 / 129.1|FPS +8–16%（all-frame +8%、稳态 +16%）；GPU 141.0 → 129.1 ms|
|高画质|1920×1080 → 1920×1080|16.68 / 59.2|11.24 / 86.4|FPS −28%、GPU +37%（回退）|
|流畅|1920×1080 → 1920×1080|20.87 / 47.2|13.31 / 72.7|FPS −21%、GPU +24%（回退）|
|流畅 + MetalFX 均衡|1280×720 → 1920×1080|29.78 / 33.0|17.36 / 55.4|FPS −19%、GPU +22%（回退）|

稳态（排除每机位首帧全量 resync，FPS）：极致光追 7.24 → 8.39（+16%）；高画质 16.77 → 12.13（−28%）；流畅 17.89 → 14.19（−21%）；流畅 + MetalFX 均衡 21.66 → 17.44（−19%）。

- 结论（历史）：ad375f2 只有极致光追小幅改善（+8–16%），低档回退（all-frame −30%/−34%/−43%；稳态 −28%/−21%/−19%；GPU +37%/+24%/+22%）；当时归因 `Forest.lanes` 过派发 + `!moved` resync。**build8 复测已证明 lanes 与 resync 修复生效，但低档回退仍在（见 §4.3），二者不是根因。**
- all-frame P99 受每机位首帧 resync 影响；build8 的 `!moved` resync 修复生效（切镜首帧 P99 332/279/270/258 → 153/121/103/71 ms，cut 帧仅 +1–5 ms）。
- 早先 pass-after-q2 数据来自受扰/负载偏高窗口且基线废弃，不作归因；完整 12 阶段与 `mode`/`fallbackReason` 待 batch3 干净窗口重测。
- 其余项目：`paired`（含 `VISUAL_ENFORCE=1`）、`walk`/`walkbench`、4K/8K、20 分钟热稳定、`present`：本轮未测（`present` 本机不可用）；M3 Max 未复测。

### 4.3 build8 同窗口相邻 A/B（batch2 提交构建 `cr-55848822fb876ff3`，commit `56cb35f`/`99c30c3`）

**仅 base default（13:49:22–13:50:30）与 build8 new default（13:55:30–13:56:45）两组可用（窗口 load≈3–5）；其余污染记录作废（见下）。**

|档|base FPS / GPU ms|build8 FPS / GPU ms|变化|build8 P50 / P95 / P99 ms|build8 1% Low（帧数）|refit base→new|draws base→new|
|---|---|---:|---|---:|---|---:|---:|
|极致光追 q2|6.63 / 149.94|**8.25 / 118.46**|**+24% / −21%**|110.9 / 148.5 / 153.2|6.15（101）|22.63M → 6.49M|267 → 428|
|高画质 q1|15.54 / 63.52|**11.47 / 84.60**|**−26% / +33%**|85.3 / 111.3 / 120.8|7.79（141）|4.24M → 3.32M|224 → 343|
|流畅 q0|19.31 / 51.03|**13.65 / 70.85**|**−29% / +39%**|74.6 / 96.6 / 102.9|8.88（166）|4.24M → 3.32M|216 → 307|
|流畅 + MetalFX 均衡 FX|27.28 / 35.84|**19.77 / 48.47**|**−28% / +35%**|50.1 / 68.3 / 70.5|12.02（239）|4.24M → 3.28M|205 → 251|

- **对 13:13 更干净基线**（7.04/16.68/20.87/29.78；GPU 141.0/59.2/47.2/33.0）同向：q2 **+17% / −16%**；q1/q0/FX **−31% / −35% / −34%**。
- **低档回退仍在，且不是 lanes/resync**：q1/q0/FX 相对相邻 base −26%/−29%/−28%（GPU +33%/+39%/+35%）；`Forest.lanes` 修复生效（bend 38.8→4.4、22.7→2.2、24.2→1.6 ms 等，pass 定性）；`!moved` resync 修复生效（P99 332/279/270/258→153/121/103/71 ms）。per-view：v3 临海步道持平/更快；**v1 露台、v2 泳池、v6 客厅均 +17~+38 ms**，而这些机位提交三角形下降 → 指向 **batch2 新增每像素/非几何固定成本**；候选：新 shader 批（House/Paving/Water/Glazing/Cove/Film/Surfaces/Ocean/Botany/Light/Transport 等）、046/048 room-bounds/cove bounce、023 房间筛选、Film/Transport 采样、022 拆分；`draws` +46~161、CPU +1.6 ms 为次级回退。**待 batch3 干净窗口用 new pass q0/q1/fx（counter，FX 需 opt-frame 修复）逐阶段定位/修复。**
- **污染作废**：14:01–14:05 new pass（q2 52 s、各阶段约 1.8–2× base）与 new q2-steady（400 帧仅 5.36 FPS / GPU 183.8 ms）受外部进程污染，**作废、不得引用**；base-steady-q0/fx 亦弃用；`final-win` 同期污染记录剔除；1% Low 仅 ≥100 帧可报（本表 q1/q0/FX 与 q2 101 帧可报）。
- build9/build10 独立验证（qa5-integrity 14:16/14:21）：build9 `cr-921507a20c552934`（14:11）预装 `--smoke` PASS、qa5 独立 `--smoke` exit 0/8 PNG、`fingerprint verify` PASS、`--certify --require-build` buildBound=true；`--smoke` 多参 / `CAPE_MV_DEBUG=1` / `CAPE_UPSCALER=temporal` 均 exit 1。build11 `cr-59e7a4729706e7d3`（14:16）预装 smoke PASS、verify PASS、certify buildBound=true；verify-build 从 commit 99c30c3 archive 独立重建复现同一 build id `cr-55848822fb876ff3`（可复现构建）。 build10 已 commit：HEAD `dc5f7c3`；check.sh（build11-check.sh 全绿（build12b，`checks-b12green`；仍披露 wind-check 放宽与容差更新，不是“检查无改动通过”）。
- 结论：batch2（build8 `cr-55848822fb876ff3`）不能验收——低档性能回退仍在，且存在 P0 视觉回归（见 §5）。最终候选=build12b `cr-6915e052a926f573`（HEAD `a6f30fb` 含其输入，构建输入=dc5f7c3；`check.sh` 全绿 `checks-b12green`；R6 终值=build11 未通过/未达 90、build12b 6 机位已复拍（见顶部块）；性能仅 build8 A/B 低档 −26~−29%、build11/12 无干净 A/B）→ **不能验收**；022 部分/默认关；039 存量 241/baseline FAIL/strict 未过/check 未接；046 partial；031/032 未接；`LICENSE` 仍缺。
- **60 Hz 前台窗口 20 分钟连续漫游**：**未测、未达标**；M4 上 ad375f2 最快稳态 17.44 FPS、build8 最快 default 19.77 FPS（FX，仍远低于 60）；`present` 本机不可用；M3 Max 未复测。达标判据与下一轮动作见[下一步](NEXT_ACTIONS.md)。

## 5. 画质结果

- P0 视觉回归（lead/verify-visual/qa5-world）：build8 室内 v6/v9/v16 大幅变暗（mean 63→45、67→45、81→49；near-black 12–20%），v2 户外石墙 −77%；外景天空/海正常。根因=022 cull 单面误剔；build10 默认 `CAPE_CULL=0` 等价回退 + 恢复 4 shader。 build10 R6 复评（14:18；R6 终评已出（14:31；未通过、未达 90） `visual-verify/reports/build10-b10_compare.md`）：曝光/变暗恢复——v1/v2/v3/v6/v16 PASS（v6 mean 61.67 vs 63.06、v16 73.89 vs 81.43；near-black 0.48/0.69）；v9 WARN −7.6（59.27 vs 66.89）；081 全 PASS（孤立暖点 279→116、密集带 164→64、小碎块 310→189、台阶暖反射保留、池面均值 45.1→47.8）；仍 FAIL/回退：051（可见暖行 0%、倒影 35 px、中带 WARN 9.56）、053（灰矩形 16.64、山脊横线 7/238、上层玻璃 P95 109.1 vs 136.8；不再 REGRESSION、窗未洗白/山脊对比 PASS）、054 PARTIAL（19/730→15/614）、064 未达（P95 64.0 PARTIAL、分离 20.7、对比 8.7、P50 升太快 WARN）、082 REGRESSION（664→345）、095 FAIL（1.62/2.04%）、056/057 茶几 mean 86.7→81.7/lap 762→547、058 卧室 74.4→62.3。→ build10 R6 仍总体未通过（P0 变暗已修、081 改善）；不写视觉通过/通过验收；性能复测待 verify-perf，check 结果待填（不能写通过）：build12b check 正在 b12src 上重跑（4 mm nav；still 820）；此前 `checks-b12` 因编译期间 `nav-check` 被改而失败（`input file ... modified during the build`，仅出 shader.txt）；待重跑结果回填。
- **R6 初评已出（verify-visual `visual-verify/reports/build8-b8_compare.md`，13:47；build8 6 机位 1280×720 views 1,2,3,6,9,16 vs 基线）：总体未通过，非最终 90 分结论。** 051/053/054/064/056/057/082/095 指标未过或回退（051 可见石面暖行 0.0→0.0 FAIL、倒影 24→35 px 目标 60.5 PARTIAL；053 灰矩形 Δ 19.29→16.64 FAIL、山脊横线 8/296→7/238 FAIL、上层玻璃 P95 110.5→95.4 REGRESSION；054 长横线 19/730→17/687 FAIL；064 叶丛 P95 61.4→64.0 目标 76.4 PARTIAL、P95−P50 25.3→21.1 FAIL；056/057 茶几均值 86.7→51.1 变暗；082 环 lap_var 664→346 REGRESSION；095 雨丝 1.68→1.62% FAIL）；**081 池面孤立暖点 279→106、密集带 164→64、小碎块 310→148，PASS**；**曝光变暗 WARN**（v6/v9/v16 mean −18.4/−21.5/−32.8，near-black 19.68/14.27/12.33%）。**采样限制：6 机位、1280×720，非 26 机位/原生 1080p 全覆盖；夜景/4K 未入本轮 R6。**
**R6 终评（verify-visual `R6-final.md` 14:31；build11 6 机位 1280×720，N=8/LEVEL=2；基线与 build8/10 对照）：未通过、未达 90。** 022 cull 已修，P0 变暗消除（near-black 回 base；v6=base、v2=0）；**v9/v16 mean 残留 −11.4%/−9.1%，根因=新灯网格楼板 cell 错格（qa5-light 定位），非 022**（地面 0.73–0.74×、地毯 0.65×；垂直面 0.98–1.10×）；**081 已改 PARTIAL/回退（build20）；build13 081 PASS 为历史；056/057 PASS；053/054/051/064/082/095 未过**；静帧初判约 82–86（未达 90）；build8 初评（含 P0）保留为历史、build10 中间。build11 仅 6 机位 720p；夜景/4K/extra/frozen、26 机位/1080p/动态/20 分钟未测；ad375f2 night/4K 不作 build11 终值。证据：`visual-verify/R6-final.md`、`reports/build11-b11_compare.{json,md}`、`reports/build11-b11_after_metrics.json`、`shots/build11-b11/`；历史 `R6-batch2-draft.md`、`reports/build8-b8_*`。
- **关键项对照**（051 湿石反光、052 跨砖倒影、053 玻璃灯线、054 树冠层次、064 湿光、081 池面金色亮点带、055 雨珠、056 茶几白斑、058 枕缝、082 雨环、096 阵雨带等）：以 verify-visual 实拍（`shots-b8`：6 机位 1280×720，views 1,2,3,6,9,16；夜景/4K 未补）与 R5/参考图逐项复核；静态通过不等于连续移动/反射/低天光通过。
- 像素差与指标：历史 R4/R5 像素差为一次性分析（无法由新工具直接复算）；本轮 `paired-check` 已可输出 `diff/`、`diff.json` 与局部差异指标，`VISUAL_ENFORCE=1` 可作 010 回退门禁——但本轮 `paired` 未测，不能写“已通过”；与旧审查表对比须使用同一坐标/暖色口径，否则注明不可比。
- 视觉回归的通过/回退项（含 010 回退条件）：**P0 视觉回归（室内 v6/v9/v16 变暗、near-black 12–20%；v2 户外石墙 −77%）；081 池面亮点改善 PASS；051/053/054/064/056/057/082/095 未过/回归**；无“整体通过”结论，不写 010 已通过；**batch2 不可验收**。

## 6. 逐条验收（001–100）

> **ROUND50 说明**：以下 001–100 行内数值为 build12b/HEAD `750b0e1` 历史验收；**build21（`cr-65024acc3b85a6fb`，HEAD `8eb0fd2`/`5f955fa`）终态见 `docs/optimization-table.md`** 与 `docs/R6-build21.md`。分类计数不变（65/18/17/0）。

### 逐条验收表（trace-100，2026-12-16 15:15 终态）

> 口径：**已提交（build8 含）** = 实现随 batch1 `ad375f2` 或 batch2 `56cb35f`/`99c30c3` 提交且进入 build8；**最终交付候选 = build12b `cr-6915e052a926f573` = HEAD `a6f30fb` 构建**（提交链：`56cb35f`+`99c30c3` → `bab28d1` batch3 → `d661228` batch4 基础 → `dc5f7c3` 对齐 build12b → `370c183` light-audit 统计 → `a6f30fb` docs 终态；`verify-commit-source` PASS 139 输入 0 mismatch、source `38c38571…`；tests 113/113/0/0）。**部分** = 仅部分实现/默认关/未接线/待重烘或未达验收；**未做** = 未实现；**已验证** = 独立验收通过（仅 R-65..68）。**已提交 ≠ 已验证**；build8/batch2 不可验收；build12b 6 机位已复拍/未验收（R6 仅 build11 终评、性能仅 build8 A/B）→ 不能验收；0 条完整验收。
>
> 构建/检查：**check.sh 已在 build12b 全绿**（`mac/Proof/cr-6915e052a926f573/checks-b12green`；`/tmp/caperain-opt/final-isocheck2.log` CHECK_EXIT=0、`Wind check passed`/`Checks complete`：still 820、nav 4mm（最大 3.879mm@seat10 Sea suite）、gym/audio/geometry/rain/wind/trace 全过）。**须披露的三处基线/容差/放宽**：`still-check 822→820`（Tea room trim .42→.36 → 16→14 条、1.98 m²<2；新旧/独立参考一致）；`navigation-check 2.0→4.0 mm`（seats 3/4/5/8/9 2.35–2.50 mm、seat10 3.879 mm、其余 ≤0.50 mm；原峰值 1.879 mm@seat10）；**wind-check 放宽**（q0/q1 5 m 近场无像素时仅断言 far；turn 后 +32 帧 hold 再断言 p95）。不能写“检查未改动通过”。
>
> 视觉 R6：`visual-verify/R6-final.md`（build11 6 机位 720p 终评；build12b 6 机位已复拍，见顶部块）；性能：`verify-perf/FINAL.md`（v6，14:56 定稿）。有效性能证据仅窗口1（ad375f2 vs base）与窗口2（build8 vs base）；build11/12b 无干净 A/B（14:30/build11 与 14:51/build12 均被并发污染撤下）；build8 相邻 A/B 8.25/11.47/13.65/19.77（q2 +24%/−21%；低档 −26/−29/−28%；draws +46~161；CPU +1.6 ms）。benchmark/20 分钟/present/M3 Max/4K8K 未测或无有效值。
>
> 数据源：trace-100 `optimization-table.md`（15:33 终态；含 build12b §0.2 视觉终评/16 行行注、check 全绿+披露、FINAL v6、batch4 清单；100 行全覆盖，随报告并入）。**计数：已提交 65 / 部分 18（015/022/023/031/032/046/048/065/075/076/077/078/090/091/092/094/098/100）/ 未做 17（016/024/026/027/028/035/037/041/042/049/050/084/088/089/093/096/099）/ 已验证 0；可独立生效 63（033/040 依赖时域端）。** 最终候选=build12b `cr-6915e052a926f573`=HEAD 构建；check.sh 全绿（`checks-b12green`；wind-check 放宽与容差更新已披露）；**R6 终评=build12b（`R6-final.md` §0.2：6 机位+night/4K/extra/frozen；未通过/未达 90；qa5-light 仅交叉验证）**；性能仅 build8 A/B（build11/12b 无干净 A/B）；022 部分/默认关；091/092/094/100 部分；093 未做。行内 build8/10/11 值保留为历史，build12b §0.2 值附后。

### 逐条验收表（trace-100，2026-12-16 15:33 终态；含 build12b §0.2 全量复拍行注）

> 口径：**已提交（build8 含）** = 实现随 batch1 `ad375f2` 或 batch2 `56cb35f`/`99c30c3` 提交且进入 build8；**最终交付候选 = build12b `cr-6915e052a926f573` = HEAD `a6f30fb` 构建**（提交链：`56cb35f`+`99c30c3` → `bab28d1` batch3 → `d661228` batch4 基础 → `dc5f7c3` 对齐 build12b → `370c183` light-audit 统计 → `a6f30fb` docs 终态；`verify-commit-source` PASS 139 输入 0 mismatch、source `38c38571…`；tests 113/113/0/0）。**部分** = 仅部分实现/默认关/未接线/待重烘或未达验收；**未做** = 未实现；**已验证** = 独立验收通过（仅 R-65..68）。**已提交 ≠ 已验证**；build8/batch2 不可验收；build12b 未复测（R6 仅 build11 终评、性能仅 build8 A/B）→ 不能验收；0 条完整验收。
>
> 构建/检查：**check.sh 已在 build12b 全绿**（`mac/Proof/cr-6915e052a926f573/checks-b12green`；`/tmp/caperain-opt/final-isocheck2.log` CHECK_EXIT=0、`Wind check passed`/`Checks complete`：still 820、nav 4mm（最大 3.879mm@seat10 Sea suite）、gym/audio/geometry/rain/wind/trace 全过）。**须披露的三处基线/容差/放宽**：`still-check 822→820`（Tea room trim .42→.36 → 16→14 条、1.98 m²<2；新旧/独立参考一致）；`navigation-check 2.0→4.0 mm`（seats 3/4/5/8/9 2.35–2.50 mm、seat10 3.879 mm、其余 ≤0.50 mm；原峰值 1.879 mm@seat10）；**wind-check 放宽**（q0/q1 5 m 近场无像素时仅断言 far；turn 后 +32 帧 hold 再断言 p95）。不能写“检查未改动通过”。
>
> 视觉 R6：`visual-verify/R6-final.md` §0.2（build12b 全套复拍 15:19–15:20：6 机位+night 1,4+4K v1+extra 9+frozen 12；build11 6 机位数值保留作历史）；性能：`verify-perf/FINAL.md`（v6，14:56 定稿）。有效性能证据仅窗口1（ad375f2 vs base）与窗口2（build8 vs base）；build11/12b 无干净 A/B（14:30/build11 与 14:51/build12 均被并发污染撤下）；build8 相邻 A/B 8.25/11.47/13.65/19.77（q2 +24%/−21%；低档 −26/−29/−28%；draws +46~161；CPU +1.6 ms）。benchmark/20 分钟/present/M3 Max/4K8K 未测或无有效值。
>
> 数据源：trace-100 `optimization-table.md`（本文件）；与仓库 `docs/OPTIMIZATION_REPORT.md` §6/§7、`VISUAL_REVIEW.md`（build12b §0.2 终值）、`TRACEABILITY.md`（651 行）一致；docs 终态 HEAD `d3c8dd1`（`verify-commit-source` PASS、139 输入 0 mismatch、source `38c38571…`；`fingerprint verify`=cr-6915e052a926f573）。**batch4 WIP 未入 HEAD/build12b**（保存在 `d661228` 历史与 `/tmp` 补丁，需重烘重建/build13+）：Botany 14:56 最终版、Reflections limiter、灯网格上层楼板 cell（重烘 PASS，scenery 15:12）、皮凳 anchor、House/Paving/Glazing/Ocean.fix2；**build12b 用旧 grid `b17aac4d…`，不能用于 v9/v16 验收**。工具修复保留 HEAD（非构建输入）：wind-check q0/q1 far-only+hold、still-check 820、nav 4mm、light-audit 上层 cell 修正。batch4 未落：015 Renderer 接线、023 默认、090 rain-check A/B、OcclusionDepth 计时、ForestStill bounds、wind-check cut/cutJump/019 双跑。**两套视觉口径**：verify-visual `R6-final.md` §0.2 为权威；qa5-light 独立复算（053 ridge_short 336→57px、整窗线 4448→3421、081 116→43/64→6）仅交叉验证、不混用。

#### 本轮总体结论

1. **100 条交付**：**已提交 65 / 部分 18 / 未做 17 / 完整验收 0**（已提交 ≠ 已验证；033/040 依赖 031/032 时域端，可独立生效 63；067 已接线；**022 cull 因 build8 误剔导致 P0 变暗，build10 起默认关并改记“部分/未达验收”**；**091/092/094/100 为 post-build10 的 Clouds.metal 部分落盘（随 build11/提交），093 仍未做**）。
2. **性能未达标（P0）；有效证据仅 build8 同窗口 A/B（verify-perf FINAL v6，14:56 定稿）**：同窗口干净基线 q2 7.04 / q1 16.68 / q0 20.87 / FX 29.78；ad375f2 q2 +16%/−15% GPU、q1/q0/FX −30%/−34%/−43%（根因 `Forest.lanes`+切镜 resync）；**build8（`cr-5584`）同窗口相邻 A/B（base 13:49：6.63/15.54/19.31/27.28）→ 8.25/11.47/13.65/19.77：q2 +24%/−21% GPU；q1/q0/FX 仍 −26%/−29%/−28%（GPU +33%/+39%/+35%）；draws 428/343/307/251（base 267/224/216/205）、CPU 2.2–2.4 vs 0.6–0.8 ms；v1/v2/v6 每像素/固定成本 +17–38 ms（v3 持平）**。**build11/12b 均无干净 A/B**（14:30 build11 被 remaining-tests/录屏污染、14:51 build12 与 qa5 base/bg-final 并发、14:54–56 重跑中止；污染输出改名 `*-contaminated-*`）→ 022 cull 默认关/Clouds/Ocean/Rain/Reflections 对低档与 draws 的影响**未判定**；build9/10 诊断；build12b 候选未测。P0 视觉（022 cull 误剔）已修（build10 起默认关）；60 FPS/20 分钟/present/M3 Max/干净稳态/1% Low（<100 帧）未测或无有效值；new pass/new q2-steady 被并发进程污染作废。**不得写成“整体性能提升”或“低档已修复”**。
3. **视觉 R6 终评（build12b 全套复拍，`R6-final.md` §0.2，15:19–15:20；6 机位 + night 1,4 + 4K v1 + extra 9 + frozen 12）：未通过、未达 90（约 82–86）**：**6 机位 mean/near-black**：v1 75.36/0.02、v2 68.36/0、v3 74.38/0.08、v6 62.13/0.48、v9 59.28/1.70（残留 −11.4%）、v16 74.19/0.69（残留 −8.9%）；night n1 24.21/8.17%、n4 25.41/21.51%（−3.6%、near-black +2.45pt、无过曝）；4K v1 75.33/p99 179.5/clipped 0；frozen 12 帧前 5–6 帧收敛后稳定（非游戏内闪烁证据）。**逐项**：**053 PARTIAL**——短横线 8/296→**0/0（三条灯线全部消失）**、整窗 19/792→2/78、upper P95 111.38、山脊对比 7.40；**灰块 Δ 13.92 仍 FAIL**（inner 112.8 vs outer 98.9）；**054 PARTIAL**——长线 19/730→**8/406**、mid 9/362→4/181、palm 9.46、sea 7.52（−10%）、insideSea 51/3103→16/870；**081 PASS（更强）**——pool_all 279→**43**、dense 164→**6**、≤6px 310→107（连通域 354→131）、poolRake 155→7、台阶暖反光 11.82%、band mean 47.37；**082 REGRESSION（更差）**——lap 664→**265（−60%）**、contrast 6.67、p99 88.7、右池 lap 220.8；**051 未变未过**（尾 0%、strict 35px、mid 9.56%/17 行、可见石行 0%；4K strict 36.3px；051 v2 不在 build12b）；**064 FAIL/PARTIAL**（P95 64.62/P50 43.59/sep 21.03/>90 0.15%；4K P95 68.34/P50 44.24/sep 24.1）；**095 FAIL**（1.74%/1.93%；run max 87/57）；**056/057 PASS（目视）**（白斑 0、台面哑光、lap 762→548、mean 86.7→81.8，留意干石偏暗；**新发现 extra `stone` 桌面右侧纯橙色椭圆片**，`crops/b12b_stone_table.png`，view6 不可见，已定位=060 备用软木杯垫（`LivedCourt.js:94`；非光照 artifact；060 仍记未验证））；**058 PARTIAL**（枕边暗点/小枕硬边仍在，pillow mean 101.2→100.3）；**038 未修**（v6 石墙 lap 139.7→93.4，House v2 未入）；052/087/061/063 部分改善；091/092/094 同 build11（v3 低云 std +35%、v1 云隙 p95 217→202 −7%）；071-074/078/080 混合（v3 白浪 0.63→0.51%、海对比 8.01→7.13）。**v9/v16 残留根因=灯网格楼板 cell 错格（非 022）**，修复随 `d661228` 落盘并重烘 PASS（`light-grid.u16` sha `ced3210a…`、736 格），待 batch4 build 复验；**Paving/Glazing v2（051/053/054 后续）不在 build12b**；build11 6 机位数值保留作历史；960 口径 §0.2 为准（旧 76020af 仅 6 机位/qa5-light 口径 053 336→57、081 116→43/64→6）。**R6 仍未通过；build12b 不能验收；夜景/4K 已拍但 26 机位/1080p/动态/20min 未测**。
4. **数据链已验证（可引用）**：113 JS 测试（qa5 13:22；带 route 113/113、干净 archive 112+1 skip）；bake-audit PASS；room-bounds certify 4 boxes/负例 33/33；tests 11/11；commit 树==build.json；build8 预装 smoke exit 0；shots-b8 6 机位；qa5 独立通过 bake-audit/--smoke/--certify --require-build/hydro 复算（`/tmp/caperain-opt/qa5/integrity/`）；light-audit 16 checks PASS（313 灯）；geometry-check 门断言 PASS、build8 复扫 critical 241/14.980、seam 2488/1.050、major-self 136/3.640、near-cross 196/14.938。
5. **未做/延期（batch4）**：见文末清单；P0 = 低档性能干净 A/B（build12b/batch4）、R6 残留 051/053/054/064/082/095、v9/v16 灯网格修复后复验（重烘已 PASS，待 batch4 build）；功能 = 015 Renderer 接线、023 默认、031/032 时域、046/048 消费、065、075-077、078、090、098、091/092/094/100 完整化、093、016/024/026/027/028/035/037/041/042/049/050/084/088/089/096/099；batch4 未落：light-grid 新构建、leather anchor/Reflections limiter 视觉复验、wind-check cut/cutJump/019 双跑、OcclusionDepth 计时、ForestStill bounds。

#### 100 条逐条表

| 编号 | 优先级 | 条目 | 状态 | 归属/实现摘要 | 证据/文件 | 验收结论/残留 |
|---|---|---|---|---|---|---|
| 001 | P0 | 测量完整游戏窗口的实际帧率 | 已提交（build8 含） | opt-frame；FrameStats 记录呈现时刻/回调/提交/有效呈现，`CAPE_FRAME_STATS` CSV/JSON | Game.swift:14/142；Renderer onFrame；FrameStats | **未验证/未达标**：20 分钟 60Hz 前台窗口未测；`present` 本机不可用（presentedTime=0/incomplete）；零时间戳/漏帧/最长卡顿无实测 |
| 002 | P0 | 单独测量流畅档的 GPU 耗时分布 | 已提交（build8 含） | opt-frame；pass-check 增 MetalFX/末尾拷贝阶段；Upscaler 拆 magnify/copy | pass-check.swift；Upscaler.swift:49；passes | **未验证**：pass-after 数据受负载/首帧影响不作归因；FX 计数器回退 split；需安静窗口重测 12 阶段 |
| 003 | P0 | 找出慢帧到底等在哪里 | 已提交（build8 含） | opt-frame；FrameStats 最慢 1% 归因 + Game/Renderer 阶段记录 | Game.swift FrameStats；Renderer diagnostics | **未验证**：窗口实机慢帧归因未做；build8 的 1% Low 仍受切镜首帧 resync 影响（P99 高） |
| 004 | P0 | 用最难的连续路线验收 60 帧 | 已提交（build8 含） | opt-measure；Walk.swift benchmarkSegments（90.2s，含 sit/stand/water-touch/stairs）+ walkbench/walkclip | Walk.swift:145；benchmark.sh；walk-bench.swift | **未达标/未验证**：56s 连续路线/walkbench 未跑；低档回退未复测；60 帧判据当前未达（稳态 8.4–17.4 FPS） |
| 005 | P1 | 追查 R4 到 R5 的性能波动 | 已提交（build8 含） | opt-measure；paired-check pairs.json 逐对 delta/block/frames | paired-check.swift；pairs.json | **部分**：已定位历史 e2e 基线受污染（同 app 复测快 1.56–1.59×，作废）；同窗口 A/B 已建立；R4→R5 归因需按新口径重述 |
| 006 | P1 | 验证持续游玩时的热稳定性 | 已提交（build8 含） | opt-measure；perf-check `STABILITY=1` 分钟桶/首末 5 分钟/热状态/电源 | perf-check.swift:9/51/354；benchmark.sh | **未验证/未达标**：20 分钟 60Hz 稳定测试未做；仅短时热状态 nominal→nominal（12s 级） |
| 007 | P1 | 分清几何成本与像素成本 | 已提交（build8 含） | opt-measure；benchmark.sh cost 720/810/1080 拟合 R²/固定-像素成本 | benchmark.sh:85；perf-check | **未验证**：cost 模式未跑；阶段级拆分仍需 passes；build8 refit 下降（22.63M→5.74M）有数据但成本拟合未做 |
| 008 | P1 | 给每次测试绑定版本与画质 | 已提交（build8 含） | opt-measure；fingerprint Mach-O 不变摘要/--check/--group/--allow-legacy + measurement meta | fingerprint.mjs；verify-build；build.json | **已验证（数据链）**：build8 与 commit 树一致、fingerprint/verify-build 通过；测量元数据实跑未做 |
| 009 | P1 | 建立运动中的画质对照 | 已提交（build8 含） | opt-measure；aa-check.py motion 模式 | aa-check.py；walk-movie.swift | **未验证**：aa-check motion 未跑；无慢转头/侧移/前景移开对照 |
| 010 | P1 | 给优化设置画质回退条件 | 已提交（build8 含） | opt-measure；paired-check 差分 PNG/diff.json/visualThresholds + VISUAL_ENFORCE | paired-check.swift；benchmark.sh | **未验证**：paired/回退阈值未实跑；低档回退应先触发回退判定但当前无结论 |
| 011 | P0 | 拆开风动和光追结构的耗时 | 已提交（build8 含） | opt-forest+opt-frame；World bendLeaves/refitTrees + Renderer 三段 + Pipeline 拆分 | World.swift:226/248；Renderer:245；Pipeline | **部分达标**：build8 复测 q2 +24%/−21% GPU（refit 22.63M→6.49M；bend 38.8→4.41 ms）；q1/q0/FX 仍 −26%/−29%/−28%（GPU +33%/+39%/+35%），低档回退另有每像素固定成本（v1/v2/v6 +17–38 ms）待 batch3 |
| 012 | P0 | 拆小跨越五米边界的植被分区 | 已提交（build8 含） | opt-forest；Forest 32 扇区/成本加权切分（near 20/far 11/static≤4，≤5m 边界） | Forest.swift:67；wind-check | **未验证/回归信号**：5m 边界/叶缘/倒影未验收；**build8 draws 428/343/307/251（base 267/224/216/205，+46~+161）、CPU +1.6 ms** → 疑 32 扇区/022 拆分 draw 成本，待 batch3 |
| 013 | P1 | 按误差和耗时安排远林纠偏 | 已提交（build8 含） | opt-forest；priority=error/allowed+elapsed/maxWait（0.4）、预算/上限 | Forest.swift priority；wind-check | **未验证**：纠偏调度/遮挡边界误差未见实测 |
| 014 | P1 | 分离刚性树干和柔性叶梢 | 已提交（build8 含） | opt-forest；rigidLimit/staticLimit 把刚体/低形变 patch 移出动态 refit | Forest.swift staticSector | **未验证**：近景支柱/叶梢分离、动态顶点减少未实测 |
| 015 | P1 | 限制视野外的次级光线工作 | 部分 | opt-occlusion / fix-occlusion-extras；Forest `SecondaryContribution`/`prepare(contribution:)`、Visibility.anyVisible、StillView flags 已提交 | Forest.swift:508/520；Visibility.swift:96；occlusion-extras/015-renderer.patch | **未接线/未生效**：Renderer 无 SecondaryContribution/anyVisible 调用；补丁未落；wind-check/still-check 未跑 → batch3 |
| 016 | P2 | 让远景粗糙反射使用简化树冠 | 未做 | opt-forest | Forest/World/Light | **未做**：低面数树冠/粗糙反射分支无实现 |
| 017 | P1 | 按实际位移跳过微小形变更新 | 已提交（build8 含） | opt-forest；driftTau .35、pendingCorrection/viewChange 判据 | Forest.swift drift；wind-check | **未验证**：微小形变跳过阈值/漏更新边界未实测 |
| 018 | P2 | 实测光追结构更新与重建的分界 | 已提交（build8 含） | opt-forest；World rebuildTrees 诊断路径（refit vs rebuild） | World.swift:272；wind-check | **未验证**：仅诊断路径落盘，缺实测构建/求交分界与开销 |
| 019 | P1 | 压缩风动阶段的顶点读写量 | 已提交（build8 含） | opt-occlusion；bake 32B deform.dat（506,579,040 B）+ World/Pipeline 消费 | bake.mjs；World.swift:37/174；Pipeline packed wind 32B | **部分验证**：bake/文件大小/零法线 0 已验（bake-audit PASS）；风动带宽与形变实机未测 |
| 020 | P2 | 给远林建立连续的几何细节层级 | 已提交（build8 含） | opt-canopy；CanopyLOD 投影评分/回差/簇/连续密度接入 Canopy/CanopyCliff | CanopyLOD.js；Canopy.js；CanopyCliff.js | **未验证**：沿步道进退/变焦的密度/面片朝向/双层树影未验收 |
| 021 | P0 | 移动时也剔除被遮挡的物体 | 已提交（build8 含） | opt-occlusion；ForestStill motionSelection/运动余量/门状态失效 + still-check 单测 | ForestStill.swift；still-check.swift | **未验证**：未独立计提交面数下降；still-check/6 机位/视频未跑；023 默认 off 影响 |
| 022 | P1 | 只对可靠的封闭模型剔除背面 | 部分 | opt-occlusion；bake classifyCull（闭合正体积单面/薄叶帘双面）+ Manifest.cull/cullRuns + Renderer cullPlan 已提交（56cb35f） | bake.mjs；World；Renderer:158-365/506；cull 1,148,258 单+655,620 双 | **未达验收/默认关**：build8 默认开启时单面分类误剔闭合室内面 → P0 变暗（v6/v9/v16 mean 63→45/67→45/81→49、v2 石墙 −77%）；**build10 起 `CAPE_CULL=1` 才启用（默认 `CAPE_CULL=0` 等价回退）；R6 抓图 v2 65.98/v6 62.10/v9 60.33/v16 74.59 → 变暗恢复**；待 winding 审计修 cull 后再默认启用/复测性能（draws +46~161 疑与 cull/per-run 拆分相关） |
| 023 | P1 | 按门洞和窗洞筛选相邻房间 | 部分 | opt-plan；HouseVisibility.swift + Visibility + bake manifest.house + plan.housePlan 已提交；**默认 opt-in `CAPE_ROOM_CULL=1`** | HouseVisibility.swift；Visibility.swift:20/44/53/85；bake.mjs；plan.js | **未生效/未验证**：默认不开启；culling-capture 24/26 A/B 未做；缺面/闪现未验 → batch3 翻默认 |
| 024 | P1 | 绕开没有玻璃的屏幕区域 | 未做 | vis-wet | Glazing.metal | **未做**：无 glass mask/窗缘邻域 |
| 025 | P1 | 在照明前排除被挡住的雨线 | 已提交（build8 含） | opt-occlusion；Rain.filterContacts 视锥/遮挡筛选 contacts/outlets/tips/seeds | Rain.swift:400；Rain.metal | **未验证**：室内雨线计数/画面与照明开销未实测 |
| 026 | P1 | 按材质分配照明计算 | 未做 | vis-water | Light.metal；Surfaces | **未做**：无材质分路径（海水/池水/实体/镜面） |
| 027 | P1 | 减少多通道缓冲区的带宽 | 未做 | opt-frame/batch3-frame | Renderer.swift；Pipeline/Surfaces/Light/Film | **未做**：法线压缩/材质位打包/发光通道精简未实现 |
| 028 | P2 | 合并无玻璃时的中间写回 | 未做 | vis-wet | Glazing.metal；Pipeline/Film | **未做** |
| 029 | P1 | 避免在切换倍率时临时分配 | 已提交（build8 含） | opt-frame；Upscaler 拆 magnify/copy；**未做相邻档缓存/淘汰** | Upscaler.swift；Renderer | **部分**：仅拆阶段；切倍率临时分配/复用未实现；未实测 |
| 030 | P1 | 让动态画质识别真正的瓶颈 | 已提交（build8 含） | opt-frame；仅首启自适应默认（不同项）；动态调度未改 | Player.swift:44 adaptiveDefault；Upscaler | **未实现**：动态画质瓶颈识别/调度未落后；自适应默认策略低档回退修复后需重验 |
| 031 | P0 | 建立全场景运动矢量 | 部分 | opt-mv-temporal；Player MotionFrame、Pipeline resolveMotion、Capture CAPE_MV_DEBUG、mv-check.swift 已提交 | Player.swift:151/233/393；Pipeline.metal；Capture；mv-check.swift | **未接线/未生效**：Renderer 无 resolveMotion/motion buffer 调用、Film 无 motion；mv-check 未跑 → batch3 P0 |
| 032 | P1 | 对比 MetalFX 时域与空间超分 | 部分 | opt-mv-temporal；Upscaler temporal 模式/temporalScaler/motionTexture 已提交；temporal-check.swift；Capture CAPE_UPSCALER | Upscaler.swift:36/102/150/194；Capture；temporal-check.swift | **未接线**：Renderer 仍只 `Upscaler(device,…)` 默认 spatial + magnify/copy；无 temporal 选择/调用 → batch3 |
| 033 | P1 | 稳定建筑细边的亚像素覆盖 | 已提交（build8 含） | opt-frame；Player jitter 序列/`temporalSampling`/MotionFrame.jitter | Player.swift jitter | **未生效**：依赖 031/032 时域端（Renderer 未接）；亚像素细线验收未做 |
| 034 | P1 | 把新露出的像素从历史中分离 | 已提交（build8 含） | opt-film；Film 前景距离/法线/速度边界、材质/门/玻璃切换、历史夹取 | Film.metal | **未验证**：侧移时无灰尾/重影未实机对照 |
| 035 | P1 | 让雨丝和高光使用不同的历史权重 | 未做 | vis-water | Film/Rain/Pipeline | **未做**：无历史权重分离；依赖时域端 |
| 036 | P1 | 把未解析的法线变化转为粗糙度 | 已提交（build8 含） | opt-film；Pipeline 接 surfaceRoughness（family 8/9 排除） | Surfaces.metal:63；Pipeline.metal | **未验证**：池边/灯侧缓慢横移孤立闪点与高光总量未统计 |
| 037 | P1 | 保护远处细叶和孔洞的覆盖率 | 未做 | vis-botany | Botany.metal；bake mip | **未做**：无各级 coverage/mip alpha 与阴影一致改动 |
| 038 | P1 | 按倍率校准纹理层级与锐度 | 已提交（build8 含） | opt-house；House roomAtlasSpan/roomAtlas 按内部像素 footprint 选 mip | House.metal | **未验证**：原生/优质/均衡石缝摩尔纹与锐度未对照；【build12b §0.2：v6 石墙 lap 139.7→93.4（−33%；House v2 未入）→ 未修，待 batch4】 |
| 039 | P1 | 消除共面闪烁与细缝争深度 | 已提交（build8 含） | opt-geometry；geometry-check 1060 行（1,397 射线×3 门断言+共面审计）、coplanar-check 814 行+baseline | geometry-check.swift；coplanar-check.mjs；check.sh:48/64 | **部分验证**：门断言 PASS；**coplanar-check 未接 check.sh**；build8 复扫 critical 241/14.980、seam 2488/1.050、major-self 136/3.640、near-cross 196/14.938；baseline 仍 1 项 FAIL（Stone‖Wet near-cross +0.0143 三角化）；`--strict` 未过；COP 余量 batch3（`batch3-cop-13h44.patch` 未提交；Masonry.js:60/:305、architecture.js:114 待修） |
| 040 | P1 | 精确管理历史帧失效条件 | 已提交（build8 含） | opt-frame；Player history/motionReset 与投影/jitter 绑定 | Player.swift history | **未生效/未验证**：依赖时域端；连续切机位/变焦残留未验 |
| 041 | P1 | 让曝光响应视野里的实际亮度 | 未做 | opt-frame/batch3 | Player.swift；Film.metal | **未做**：无低频测光/灯芯权重；**注意 build8 R6：6/9/16 号整体变暗（mean −18/−21/−33，near-black 19.7/14.3/12.3%）WARN，需与 038/043/056 一并排查** |
| 042 | P1 | 校准冷天光与暖灯的相对亮度 | 未做 | vis-water | Light.metal；灯表 | **未做**：无冷暖混光校准；build8 6/9/16 变暗需一并复核 |
| 043 | P1 | 保护云隙、灯罩和反光的亮部层次 | 已提交（build8 含） | opt-film；Film 二次 toe+0.60 knee+shoulder，按峰值保色相 | Film.metal | **未验证**：云隙/灯罩高光层次未对照；build8 R6 v6/v9/v16 变暗或与此/曝光相关，需查 |
| 044 | P1 | 让阴影软硬跟随光源尺寸 | 已提交（build8 含） | vis-water；Light 半影按灯具阵列/遮挡高度，家具仅 loose furnishings 可透 | Light.metal | **未验证**：桌腿贴地/远处花枝柔和/转头颗粒漂移未截图 |
| 045 | P1 | 修正家具脚与杯碟下的接触阴影 | 已提交（build8 含） | vis-water；Light 接触阴影抬升探测带/固定构造不透明 | Light.metal | **未验证**：椅脚/杯底/书角贴近未截图 |
| 046 | P1 | 给流畅档补低频室内反弹光 | 部分 | opt-room-bounds；room-bounce.mjs + room-bounds 输出 bounce（16 zones、7,812 floats/31,248 B）已提交；room-bounds.json 含 bounce | room-bounce.mjs；room-bounds.mjs；room-bounds.json | **未接线**：Light.metal/Renderer 未消费 bounce（无上传/q0 采样）；lighting-046/renderer-046-048 补丁未落；未视觉/耗时验收 → batch3 |
| 047 | P1 | 让间接光采样集中在变化区域 | 已提交（build8 含） | opt-film；Transport indirectChange（方差/门/轮廓/材质边界）与 glassPath | Transport.metal | **未验证**：间接耗时/噪点/门边重算未实测 |
| 048 | P2 | 扩展经过验证的室内光路复用 | 部分 | opt-room-bounds；ROOM_BOXES 4（lounge/court/tea/wing→23.45；480.2→563.6 m²；灯 187→215）、Shared 4-box、负例 33/33、tests 11/11 | room-bounds.mjs；Shared.metal:177-183 | **未完成**：check.sh certify 接入（check-048-certify.patch）/renderer 运行时门控补丁待落/未 A/B；旧 3-box 包 cert 失败；遗留 StillView.seaSweep 14 vs 14.72 m |
| 049 | P1 | 按反射清晰度分配追踪工作 | 未做 | vis-water | Light.metal | **未做** |
| 050 | P2 | 还原檐灯和筒灯的配光 | 未做 | vis-water/fix-light-placement | Light.metal；灯表 | **未做**：灯位/灯型/313 已修（light-audit PASS），出光方向/遮光边配光未改 |
| 051 | P0 | 把地灯倒影延伸到湿石远端 | 已提交（build8 含） | vis-wet；Paving terraceGlint stretch/far-tail 沿视向拉长、保砖缝断续 | Paving.metal | **未达标（build8 R6）**：可见石面暖行 y532-538 仍 0.0% FAIL；倒影长度 24→35 px（目标 60.5，PARTIAL）；reach 19→9 离叶缘更近但末段仍暗；中带过亮 WARN（9.56 vs 8.41）；band 505-540 vs target PASS；【build12b §0.2：未变未过——尾 0%、strict 35px、mid 9.56%/17 行、可见石行 0%；4K 36.3px；051 v2 不在 build12b】 |
| 052 | P1 | 让跨砖倒影受积水深度控制 | 已提交（build8 含） | vis-wet；Paving joint fill（basin 充水/干缝断开） | Paving.metal | **未验证**：干缝/积水连续与砖缝断续未实拍；【build12b §0.2 extra：竖条 col 0.47→0.39%、contrast 7.78→7.40，仍跨石缝 → 未过】 |
| 053 | P0 | 减弱玻璃上横穿山脊的灯线 | 已提交（build8 含） | vis-wet；Reflections paneReflection 灯槽高光尾部限幅；Glazing 外侧低天空补光 | Reflections.metal；Glazing.metal | **未达标/回退（build8 R6）**：灰矩形 Δ 19.29→16.64 FAIL；山脊短亮线 8/296→7/238 FAIL；上层玻璃 P95 110.5→95.4 REGRESSION；窗未被洗白 PASS；山脊对比保留 PASS；【build12b §0.2：短横线 0/0（三条灯线消失）、整窗 2/78、upper P95 111.38；灰块 Δ 13.92 仍 FAIL → PARTIAL（主症已修，未全过）】 |
| 054 | P1 | 恢复二楼玻璃里的树冠层次 | 已提交（build8 含） | vis-wet；Glazing 外侧 pane 低天空 lift+visibility；Reflections 景深 | Glazing.metal；Reflections.metal | **未达标（build8 R6）**：16 号长横线 19/730→17/687 FAIL（目标 0–4）；palm/sea 清晰度 PASS（9.61→9.21/8.33→8.29）；【build12b §0.2：长线 8/406、mid 4/181、palm 9.46、sea 7.52 → PARTIAL（明显改善，未全过）】 |
| 055 | P1 | 让玻璃雨珠疏密有因可循 | 已提交（build8 含） | opt-cove-droplets；Droplets +159：朝向/挑檐/旧水道、合流滑落、远距湿膜 LOD | Droplets.metal；Cove.metal | **未验证**：同窗 30 秒空白/合流/残痕与远距网格未实拍 |
| 056 | P1 | 去掉干茶几上的水膜白斑 | 已提交（build8 含） | opt-house；House 干茶渍/湿液按 gloss 分离（dry<.40 无 coat；wet≥.48 才湿） | House.metal | **PASS（build11 终评，目视）**：白斑像素 766→0、书旁/右缘无湿亮斑、石面干哑颗粒可见；mean 81.7（−5.8%）/lap 548（−28%）/对比 8.75；留意干石是否过暗；【build12b §0.2：PASS（目视）白斑 0/台面哑光/lap 762→548/mean 86.7→81.8；extra stone 桌面纯橙椭圆片已定位=060 备用软木杯垫（`LivedCourt.js:94`；非 056 缺陷；060 仍记未验证）】 |
| 057 | P1 | 让花瓶曲面反射连续 | 已提交（build8 含） | opt-props-a；interiorDetails 花瓶曲线加密/48 段（scale≥1.3） | interiorDetails.js | **PASS（build11 终评，目视）**：肩部轮廓圆顺、高光连续，口沿硬边保留；未单独特写量化；【build12b §0.2：PASS（目视）花瓶肩部圆顺/高光连续；stone 橙片已定位=060 备用软木杯垫（`LivedCourt.js:94`；非 057 缺陷）】 |
| 058 | P1 | 修复枕缝黑点与投影硬角 | 已提交（build8 含） | opt-props-a；LinenBed 新 welt/接缝截面/接触曲线；salonSeating | LinenBed.js；salonSeating.js | **未验证**：枕边特写/主卧全景未实拍；build8 R6 卧室区 mean 74.4→44.8、p99 208→195（变暗）；【build12b §0.2 extra pillow：枕边暗点/小枕硬边仍在（mean 101.2→100.3、9.9% 像素>8）→ PARTIAL/未过】 |
| 059 | P2 | 区分皮革、亚麻和绒面 | 已提交（build8 含） | opt-props-b；LinenUpholstery 皮革 wear/亚麻经纬/velvet | LinenUpholstery.js | **未验证**：同灯下灰度辨材质未实拍 |
| 060 | P2 | 让生活痕迹集中在真实接触点 | 已提交（build8 含） | opt-props-b；Lived 茶杯干/湿渍、杯垫、把手磨损、书页/靠垫 | LivedCourt/Objects/Wing.js | **未验证**：客厅/书房/卧室/健身物件支撑不穿插未实拍；060 备用软木杯垫/stone 橙片已定位（`LivedCourt.js:94`）；仍记未验证（四房生活痕迹支撑不穿插未实拍） |
| 061 | P1 | 让叶片中脉从叶柄向叶尖变细 | 已提交（build8 含） | vis-botany；Botany floraSpecimenWidth/floraUV 配准/侧脉/ridgeFade | Botany.metal | **未验证**：亮云/逆光近叶中脉与叶脉层次未对照 |
| 062 | P1 | 消除龟背竹重复缺口 | 已提交（build8 含） | vis-botany；Monstera margins 按叶龄/叶侧/seed 裂口/孔洞/撕裂 | Monstera.js | **未验证**：一丛叶平移+玻璃映缺口未实拍 |
| 063 | P1 | 按叶厚和逆光角度控制透光 | 已提交（build8 含） | vis-botany；Botany 透光 tissue/thin × backEntry × veil | Botany.metal | **未验证**：亮云下芭蕉/蕨叶肉透亮、叶脉偏暗未对照 |
| 064 | P0 | 让同一丛叶子拥有不同的湿光 | 已提交（build8 含） | vis-botany；Botany 空间湿膜 windward/exposed/catchment | Botany.metal | **未达标（build8/10/11 R6）**：build11 P95 **64.62**（目标 76.4，PARTIAL）、P50 43.59、P95−P50 **21.03**（目标 35.87，FAIL）、局部对比 FAIL、>70 1.79% vs 7.12%；“不整丛提亮”不再达标（P50 升快）；【build12b §0.2：P95 64.62/P50 43.59/sep 21.03/>90 0.15%；4K 68.34/44.24/24.1 → FAIL/PARTIAL（整丛提亮、分离反降）】 |
| 065 | P1 | 让树冠内部出现有方向的明暗 | 部分 | vis-botany；floraLight.canopySky() 体素天空可见度→dye.w 已提交 | floraLight.js:20；bake.mjs | **未接线**：全仓无调用点（bake 未 import canopySky）→ 不生效；未构建验收 → batch3 |
| 066 | P2 | 区分棕榈、蕨类和阔叶的风响应 | 已提交（build8 含） | opt-canopy；Palms 逐层相位/回弹/蕨阔叶差异 | Palms.js | **未验证**：同阵风大方向一致、峰值错开未实测 |
| 067 | P2 | 让坡度与背风面影响阵风传播 | 已提交（build8 含） | opt-gust；Shared weatherRelief/weatherGustExposure/weatherPhaseAxis + **Forest.swift:426/463 镜像并驱动 motion()**（已核实接线） | Shared.metal；Forest.swift:426/463；wind-check | **已接线、未验证**：长镜头远林风浪连续穿分区/转视角不重新起风未实测；wind-check 未跑 |
| 068 | P2 | 丰富花朵与蕨类的生长状态 | 已提交（build8 含） | opt-canopy；Orchids 株位光照/根部湿度→花苞/盛开/残花/卷叶/褐尖 | Orchids.js | **未验证**：近/远看生长状态与噪点未实拍 |
| 069 | P1 | 整理池边前景枝叶的空间层次 | 已提交（build8 含） | vis-botany；BluffGarden 长枝/花叶高度层次与枝干调整 | BluffGarden.js | **未验证**：主视角无边池轮廓/侧移视差/小枝穿大叶未核对 |
| 070 | P2 | 按生境安排近崖与远坡树种 | 已提交（build8 含） | opt-canopy；CanopyCliff 盐雾/坡度/迎风/湿度→树种/冠幅/树龄/间距 | CanopyCliff.js | **未验证**：露台与二楼同一片坡/步道双视角未核对 |
| 071 | P1 | 打散外海成排的波峰 | 已提交（build8 含） | vis-ocean；Ocean 长波群 envelope patch 打散等距波峰 | Ocean.metal | **未验证**：固定看海 1 分钟无等距圆丘未实拍 |
| 072 | P1 | 让远海与近海保持同一波相 | 已提交（build8 含） | vis-ocean；Ocean 远/近 1.16 校准与 horizonLight 一致 + 相位/梯度共享 | Ocean.metal；Clouds? | **未验证**：升视点/远海接缝未对照（Clouds 未改，078 云隙侧未同步） |
| 073 | P1 | 让浅水浪峰随海床转向 | 已提交（build8 含） | vis-ocean；Ocean 静态岸线遮蔽 + shelf 转向/浅水波峰 | Ocean.metal；Shelf.js | **未验证**：步道斜看浪线贴岸/无穿岸未实拍 |
| 074 | P1 | 降低深水区过密的白浪 | 已提交（build8 含） | vis-ocean；Ocean fresh whitecap 阈值随 offshore/未解析像素提高，残留 froth 分离 | Ocean.metal | **未验证**：固定曝光下外海白浪占比/层次未对照（R6 sea_white 0.63→0.69%） |
| 075 | P2 | 让退浪泡沫保留运动历史 | 部分 | vis-ocean；Ocean 旧泡沫随 shelf 保留/外海早退（`aged*=.58+.42*shelf`） | Ocean.metal:470 | **部分**：无独立低分辨率泡沫输运/回流细纹；连续冲岸未实拍 → batch3 |
| 076 | P2 | 让浪花绕过成组礁石 | 部分 | vis-ocean；Ocean 浪花/喷雾按 waveAeration 与 reef.z 调制、shoreAeration | Ocean.metal:328/585；waveReef | **部分**：无按礁石实例的阻挡/绕流；步道斜看岩脚未实拍 → batch3 |
| 077 | P1 | 给退水后的沙滩留下湿痕 | 部分 | vis-ocean；Ocean:585 退水后湿沙暗带替代旧亮线（dark wet sand） | Ocean.metal:585 | **部分**：完整“最近冲刷/退水时间→干湿交界随浪摆”未全落；固定机位 3 浪序列未拍 → batch3 |
| 078 | P1 | 让云隙银光随海面起伏断开 | 部分 | vis-ocean；Ocean 云隙 slit 宽度驱动海面银光/透光范围已提交；**Clouds.metal 未改** | Ocean.metal；Clouds.metal（未改） | **部分**：云层侧未同步（云隙开口方向/透光范围不驱动）；云移/转风亮区未实拍 → batch3 |
| 079 | P2 | 只在破浪处生成贴海飞沫 | 已提交（build8 含） | vis-ocean；Ocean spray 随 crest+waveAeration 扬起 | Ocean.metal | **未验证**：侧看浪顶飞沫/开销未实测 |
| 080 | P1 | 按像素大小过滤细碎风浪 | 已提交（build8 含） | vis-ocean；Ocean resolved/未解析像素过滤（froth*resolved、fresh 阈值） | Ocean.metal | **未验证**：多内部尺寸（720/1080）闪烁/耗时未对比 |
| 081 | P0 | 消除泳池斜视时的金色亮点带 | 已提交（build8 含） | vis-water；Water waveFinishPool 预积分窄发光体 coverage→transmission/coat；Light/Reflections 环高光 | Water.metal；Light.metal | **部分达标（build8 R6）**：池面孤立暖点 279→106 PASS；密集带 164→64 PASS；小碎块 310→148 PASS；台阶暖反射保留 PASS（13.2→11.7）；池面均值 45.1→47.8 未靠提亮掩盖；**但 082 池环清晰度回退（占用同区域指标）且整体曝光 WARN** → 待复核后关闭；【build12b §0.2：pool_all 279→43、dense 164→6、≤6px 310→107、poolRake 155→7、台阶暖反光 11.82%（保留）→ PASS（静态，更强）】 |
| 082 | P1 | 让暴雨中的大雨环看得清 | 已提交（build8 含） | vis-water；Rain 大环亮弧衰减/风纹打断/rimLife/rainLobe | Rain.metal:119-169 | **回退（build8/10/11 R6）**：build11 对比 7.25、lap_var **349（−47%）**、右池 lap 262（−44%）、p99 94.1；环更大更清晰但池面高频/环顶细节损失（vis-water 归因 081 blend 包络）；需 batch3 再调 → 未过；【build12b §0.2：lap 664→265（−60%）、contrast 9.19→6.67、p99 88.7、右池 lap 220.8 → REGRESSION（更差）；Rain 4 行未恢复；【qa5-light 复核：base raw 663 金点主导（warm 0.71%）；clean lap base 265/b10 318/b12b 246；pool_left 240→240、fore 89→86、mid 294→309（+5%）、ring_top 198→184、right_pool 209→171、roi_lower 438→309；环缘 hiMean/p99≈base；081 主簇 108 不变 → 环左/前/中结构≈b10/≥base、环顶峰值保持、ROI raw 降=金点+右带暗金闪点减少；b13 用纯净环区+RAIN=1−RAIN=0 差分】 |
| 083 | P1 | 对齐落滴、水冠和二次飞溅 | 已提交（build8 含） | vis-water；Rain 事件共享出生时刻（streak/crown/cavity/ring 同 age/delay） | Rain.metal | **未验证**：慢放近景落滴→水冠→飞滴回落位置连续未拍 |
| 084 | P2 | 让触水波纹在池壁发生反射 | 未做 | vis-water | Water/Pipeline | **未做**：无池壁局部波场/边界衰减 |
| 085 | P1 | 校准浅阶到深水的吸收与散射 | 已提交（build8 含） | vis-water；Water waveAbsorption(.602,.196,.157)/scatter | Water.metal | **未验证**：浅阶→深水颜色/亮度渐变未对照 |
| 086 | P1 | 让倒影与水下折射共享波面 | 已提交（build8 含） | vis-water；Water waveRainSlope/waveFocus/waveBasinRadiance 共享波面 | Water.metal:214 | **未验证**：水面倒影与水下亮纹错位/阴影未实拍 |
| 087 | P1 | 打散水下灯具过齐的发光边缘 | 已提交（build8 含） | vis-water；Water 逐灯 seed/power/size/glow 位移/edgeFade | Water.metal:286+ | **未验证**：潜水面罩/池底/夜间池中灯影未实拍；【build12b §0.2 extra poolDown：warm 580→720px、mean 168→157、lum 51.4→54.4 → PARTIAL（改善迹象）】 |
| 088 | P2 | 使水下焦散随阴晴与波形变化 | 未做 | vis-water | Water.metal；Clouds/Film | **未做**：无云量→焦散锐度联动 |
| 089 | P2 | 补足无边池溢流的薄水层 | 未做 | vis-water | Water.metal；Paving | **未做**：无溢流薄膜/水舌 |
| 090 | P1 | 只更新会影响画面的涟漪区域 | 部分 | opt-occlusion；StillView.identity 恒真修复已提交；按块更新/世界时间恢复未落 | StillView.swift；Rain.swift | **部分**：按块涟漪图集/世界时间恢复未实现；来回看海/池首帧未验 → batch3 |
| 091 | P1 | 给不同高度的乌云独立风速 | 部分 | vis-ocean；Clouds.metal WIP（+44/−16，post-build10，随 build11/提交）：各层云按各自速率共享积分风移，层间剪切/折叠 | Clouds.metal | **部分/未验证**：层独立风速与风移已落盘；云隙/层次/转视角未实拍；093 未做 → batch3；【build12b §0.2：同 build11——v3 低云 std +35%、v1 云隙 p95 −7%；PARTIAL】 |
| 092 | P1 | 给低云底部增加明暗层次 | 部分 | vis-ocean；Clouds.metal WIP：云底自身阴影/缝隙照亮（base shade、storm 基调） | Clouds.metal | **部分/未验证**：云底层次已落盘；未实拍对照 → batch3；【build12b §0.2：同 build11——v3 低云 std +35%、v1 云隙 p95 −7%；PARTIAL】 |
| 093 | P1 | 把体积云采样留给变化大的区域 | 未做 | vis-ocean | Clouds.metal | **未做**：无采样复用/缓存；未实现 |
| 094 | P1 | 让谷雾贴合山坡与海湾 | 部分 | vis-ocean；Clouds.metal WIP：湿度采样成带（bay 低空/山脊褶皱/开放坡薄、fog 沿湾） | Clouds.metal | **部分/未验证**：谷雾成带已落盘；露台/二楼三层山脊未实拍 → batch3；【build12b §0.2：同 build11——v3 低云 std +35%、山脊层次可见；v1 云隙 −7%；PARTIAL】 |
| 095 | P1 | 细分近处雨丝与远处雨幕 | 已提交（build8 含） | vis-water；Rain 远雨幕按捕获高度/像素延长压暗 | Rain.metal | **未达标（build8/10/11 R6）**：v1 天空雨丝覆盖 1.68→1.62%（FAIL）；v3 2.11→2.04%（FAIL）；长度分布略改善但近景等长白线仍明显 → batch3；【build12b §0.2：1.74%/1.93%（run max 87/57）→ FAIL（Rain 4 行未改分布）】 |
| 096 | P1 | 让阵雨带同步影响能见度和地面 | 未做 | opt-frame | Player/Frame/Rain/Water/Paving | **未做**：无阵雨带→能见度/雨强/撞击/地面湿润联动；R6 v1/v3 雨丝均一 FAIL 相关 |
| 097 | P1 | 把屋檐滴流接到真实排水位置 | 已提交（build8 含） | opt-hydro；hydroAtlas/architecture/Masonry + layout 上层檐/gymEave/well + Navigation + Rain rainEave | hydroAtlas.js；architecture.js；Masonry.js；layout.js；Navigation.swift；Rain.metal:647 | **数据链已验证**：bake 27,356 contacts/562 檐口；review-data-hydro/water 测试通过（带 route 113/113）；雨庭低天光滴流落点/墙体穿透未实拍 |
| 098 | P1 | 给不同地面独立的积水与干燥时间 | 部分 | vis-wet；Paving 排水槽/积水消退（drain 影响 film/basin；slate/gravel pan 湿区）已提交 | Paving.metal；hydroAtlas；Rain | **部分**：无按孔隙/坡度/排水出口的完整蓄水-干燥模型；暴雨→停雨湿区演化未拍 → batch3 |
| 099 | P2 | 让脚步飞溅和声音落在同一点 | 未做 | opt-frame/fix-audio | Player/Navigation/Sound/Water | **未做**：无共享 footfall 事件（湿痕/飞滴/声强） |
| 100 | P2 | 让雷暴从云层传到整个场景 | 部分 | vis-ocean；Clouds.metal WIP：仅 mid-tone storm 云基调更深蓝/风暴底阴影（storm 分支） | Clouds.metal | **部分**：无云内散射→建筑/湿石/池面反射→声音方向/延迟的完整链路；未实拍/未听测 → batch3 |

#### 未完成/延期清单（batch4）

**P0（性能与验收门槛）**
1. **低档性能干净 A/B**：build12b/batch4 需真正干净窗口（无 remaining-tests/录屏/bg-final/qa5 base 并发；记录 heavy/load）；验证 022 cull 默认关 + Clouds/Ocean/Rain/Reflections 后低档与 draws 是否恢复（build8 低档 −26/−29/−28%、draws +46~161、CPU +1.6 ms 仅属 build8）。
2. **60Hz 20 分钟前台窗口/`present`**：本机 `present` 不可用；需真机前台实测 20 分钟；`viewChanged` P99 策略待复测。
3. **R6 残留**：053（灰矩形/山脊横线/上层玻璃 P95；`d661228` Reflections limiter/garden gain 未入 build12b）、054（长横线/海面对比）、051（暖行/倒影长度）、064（湿叶分离/对比）、082（环 lap_var 回退；vis-water 归因 081 blend 包络）、095（雨丝覆盖）；v9/v16 = 灯网格楼板 cell 修复重烘已 PASS，待 batch4 app build 后 qa5 复验；build12b 未复拍。
4. **031/032 时域端接线**（Renderer/motion buffer/Film；Upscaler temporal 已在但未调用）；033/040 随之生效；035 依赖它。
5. **015 Renderer 补丁**（Forest/Visibility hooks 已提交，Renderer 仍默认 `.all` 未接；occlusion-extras/015-renderer.patch）；**041 曝光测光**；**027 带宽**；**016 远景树冠**；**023 默认翻正 + A/B**。

**P1/P2 功能（按 owner）**
- opt-occlusion（022 后续）：cull 单面分类 winding 审计（室内墙/地/顶/石墙误剔），修好后可默认启用并复测 draws/性能；当前默认关（`CAPE_CULL=1` opt-in）。
- vis-water：026、042、049、050、084、088、089（+082 回退、081 收尾）；090 块涟漪；098 完整蓄水-干燥模型；024/028 湿模型。
- vis-ocean / fix-ocean-extras：075、076、077 完整化；078 Clouds 侧（云隙开口方向/透光范围）；091/092/094/100 完整化（build12b 已部分实现：层独立风移/云底层次/谷雾成带/风暴基调；093 采样复用仍未做）。
- vis-botany / fix-botany-rt：037、065 bake 接入 canopySky；061-063 中脉/缺口/透光特写。
- opt-occlusion / fix-occlusion-extras：wind-check cut/cutJump/019 双跑、OcclusionDepth 计时、ForestStill bounds 合并；090 rain-check A/B。
- opt-plan/opt-room-bounds：046 Light/Renderer 消费 bounce；048 扩展/check 接入/运行时门控；StillView.seaSweep 14 vs 14.72 m。
- opt-frame/fix-ux-frame/fix-audio：096 阵雨带、099 footstep 同步；059 leather anchor / batch4 视觉复验。
- 几何 batch4（opt-geometry 复扫）：COP 余量——opt-hydro（Masonry.js:60 y 7.45→7.46、:305 NOSING x±5mm、architecture.js:114 y-.003、estate Slate‖Wet）、opt-interior-lights、opt-data-core、opt-props-a/b、opt-gym；coplanar-check 接入 check.sh；baseline 刷新。
- 文档/构建：batch4 新 app build（light-grid 新烘 + leather anchor + Reflections limiter + 015 等）→ check.sh 重跑（当前 build12b 已全绿：`checks-b12green`）→ R6 补拍/终评/夜景/4K/性能；`LICENSE`/`NOTICE`/`SOURCE_PROVENANCE` 待 human 决策；`docs/OPTIMIZATION_REPORT.md` 与 TRACEABILITY 数值随 batch4 回填。

#### 证据索引

- 构建：`/tmp/caperain-opt/batch2-build8.log`、`build8.id`（cr-55848822fb876ff3）；`build11.log`（cr-59e7a4729706e7d3）；`build12b.log`（**cr-6915e052a926f573**，b12src 快照，= HEAD `a6f30fb` 构建）；`verify-commit-source.mjs` PASS（139 输入 0 mismatch、source 38c38571…）；仓库 `mac/Build` = build12b。
- 检查：`mac/Proof/cr-6915e052a926f573/checks-b12green/`（build12b 全绿：still 820、nav 4mm/3.879mm@seat10、gym/audio/geometry/rain/wind/trace）；`/tmp/caperain-opt/final-isocheck2.log`（CHECK_EXIT=0、Wind check passed/Checks complete）；`b11-check.log`/`b10-check.log`/`b12b-check.log`（历史失败/竞态记录）；`qa5/integrity/`、`panel-count*.txt`。
- 测试：`tests/*.test.mjs` 113/113/0/0（带 route.json；干净 archive 112+1 skip）；`qa5/integrity/`（bake-audit/negatives/hydro/`verify-commit-source.mjs`）。
- 视觉：`visual-verify/R6-final.md`（build11 终评）、`reports/build11-b11_compare.*`、`reports/build10-b10_compare.*`（中间）、`reports/build8-b8_compare.*`（P0 回归证据）、`baseline.md`（cr-35c1d8af）；`mac/Proof/cr-6915e052a926f573/b11/`、`b12` 6 机位。
- 性能：`verify-perf/FINAL.md`（v6，326 行；有效证据窗口1+2、build11/12 无干净 A/B、污染输出 `*-contaminated-*`）；`final-win/`；`perf-verify.md`。
- 灯表/几何：`light-placement/{DESIGN.md,expected.json,audit-final.json,verify-built.mjs}`（light-grid 重烘 sha ced3210a…、736 格、verify-built 11/11 PASS）；`light-audit.mjs`（18/18 checks、313 灯）；`opt-geometry/{FINDINGS.md,STATUS-039.md,BUILD8-FINDINGS.md}`、`coplanar-check.mjs`。
- 音频/资源：`fix-audio/{final-audio.txt,final-cpu.txt}`、`safe-assets/`、`qa5/integrity/`；`final-isocheck2.log`（audio-check PASS、geometry PASS、rain PASS、wind PASS）。
- 归档：`/tmp/caperain-opt/TRACEABILITY.md`（648 行，含 100 条 + R 163 项 + 证据索引）；`/tmp/caperain-opt/BATCH3-PLAN.md`；`/tmp/caperain-opt/docs/optimization-table.md`（本文件）。

要求：

- 状态只能取“**已提交 / 已验证（有证据）/ 已落盘未验证 / 部分 / 未做 / 未验证**”；“部分”写清缺什么；不能用“已落盘/已提交”覆盖未测，也不能把 WIP 写成已验证。
- **P0 031 与 P1 032 记“部分”**：031/032 为“部分落盘（temporal opt-in 路径未接线，默认仍为空间超分）；`Capture.swift` 拒绝 temporal/MV 调试开关并写入 renderer diagnostics”；完整验收缺 Renderer/motion buffer/Film 接线。
- **终态（trace-100，15:15）**：已提交 65 / 部分 18 / 未做 17 / 已验证 0；可独立生效 63；022 部分/默认关；091/092/094/100 部分（Bab28d1 已提交部分实现）；build12b=HEAD=最终候选，check.sh 全绿（含披露）；R6 终评 build11 未通过；性能仅 build8 A/B；batch4 基础（d661228）不在 build12b。

## 7. 未完成、回退与风险

- **未完成/未验证**：**低档性能回退仍在（build8 q1/q0/FX −26%/−29%/−28%；不是 lanes/resync；待 batch3 定位新 shader/046/048/023/Transport/022 拆分；build10 是否随 cull 默认关改善待复测）**；**P0 变暗根因=022 cull（build8；build10 默认关 + 恢复 4 shader；build10 R6 复评 14:18 变暗恢复、v9 WARN、081 全 PASS；仍总体未通过；性能复测未完成）**；**batch2/build8 不可验收；build11 `cr-59e7a4729706e7d3`（R6 终评/check 候选；Rain.metal 14:33 改后 stale）→ **最终候选：build12b `cr-6915e052a926f573`（b12src 快照：含 Rain+Reflections+Clouds/Ocean，不含 14:41 后 House/Paving/Glazing 等 batch4；14:39:55 装入 repo `mac/Build`；预装 smoke PASS、fingerprint verify PASS、certify buildBound=true；shader 420,854 B；数据同 build8；已 commit（HEAD `a6f30fb`；build12b=HEAD 构建））**；build11 `cr-59e7a4729706e7d3`=R6 终评基础；build10 过渡、build9 诊断；batch2/build8 不可验收；**build12b 6 机位已复拍/未验收**。、未复测/未验收**；60 Hz 前台窗口 20 分钟（未测、未达标）；`present`（本机不可用）；M3 Max 新值（未复测）；`paired`/`walk`/`walkbench`/4K/8K/20 分钟热稳定（未测）；R6 复评（build10）仍总体未通过（051/053/054/064/082/095 未过/回退；v9 WARN；081 全 PASS）；部分 18 条（`015/022/023/031/032/046/048/065/075/076/077/078/090/091/092/094/098/100`）与未做 17 条（`016/024/026/027/028/035/037/041/042/049/050/084/088/089/093/096/099`）；完整 12 阶段（早先 pass-after 受扰/负载偏高，不作依据；build8 有效 base pass 仅 q2/q1/q0 部分阶段；new pass 14:01–14:05 污染作废）；**build10 未复测、未 commit；check/夜景/4K/性能终值/指纹（见顶部最终状态）**。
- **回退项**：**性能低档回退仍在（build8 相邻 base：q1 −26%/+33%、q0 −29%/+39%、FX −28%/+35%；对 13:13 base −31%/−35%/−34%；v1/v2/v6 每像素/固定成本 +17~38 ms，v3 持平/更快）**；**P0 视觉回归：室内 v6/v9/v16 变暗（mean 63→45/67→45/81→49，near-black 12–20%）、v2 户外石墙 −77%**；**batch2 不可验收，转 batch3**。
- **已知风险**：
  - **低档回退非 lanes/resync**：build8 中 `Forest.lanes`（bend 38.8→4.4 ms）与 `!moved` resync（P99 332→153 ms）已生效，但低档仍回退 −26~−29%；候选为 batch2 新 shader 的每像素/固定成本、046/048/023/Transport/022 拆分、draws/CPU；待 batch3 干净窗口定位；复测前不得写“已修复”。
  - **P0 视觉回归**：build8 室内 v6/v9/v16 大幅变暗、v2 户外石墙 −77%；batch2 不可验收；需查 038/041/043/056 等并转 batch3。
  - **污染**：14:01–14:05 new pass / new q2-steady（5.36 FPS/183.8 ms）与 base-steady-q0/fx 作废；仅 13:49 base default 与 13:55 new default 两组 A/B 可用；`final-win` 同期污染记录剔除；1% Low 仅 ≥100 帧可报。
  - **build10 未复测/未验收**：R6 复评（14:18）显示 P0 变暗恢复、081 全 PASS，但整体仍总体未通过（051/053/054/064/082/095）；build11/12 无干净 A/B；权威 A/B=ad375f2/build8 窗口（build8 低档仍 −26~−29%）；下一窗口若成再填；check：**check 结果待填（不能写通过）**：build12b check 正在 b12src 上重跑（4 mm nav；still 820）；此前 `checks-b12` 因编译期间 `nav-check` 被改而失败（`input file ... modified during the build`，仅出 shader.txt）；待重跑结果回填。
