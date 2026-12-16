# ROUND52 叶片专项 A01–A50 工作清单与合入记录

> **分支/合入说明（2026-12-16 23:22）**：本报告记录 50 个岗位的诊断与**综合几何分支** `r52-leaf`。该综合分支含 11 项几何/密度改动，wind-check 失败，未用于当前 `mac/Build`。核心分支 `r52-leaf-core` 排除这些几何项后 check 全绿，并已与主干的 cutout-free 光栅优化合并为 **`cr-744bf9c873fb4bdb`**（merge `7067dba`）；当前交付证据见 [R52-CORE](R52-CORE.md)。下文“本轮构建/原生 check 未绿”均指综合分支，不代表当前构建；表中“合并/未合入”的读法也以综合分支为准。

- **范围**：2026-12-16 21:10–22:35 CST；50 个真实子角色 `R52-A01`…`R52-A50` 并发（峰值 `running=50, limit=100`），只读诊断并写补丁提案；主控独占仓库写入、构建、采集和计时。10:5x 的 workflow 试运行因并发被节流至约 8，已取消，改为直接 50 子 Agent 并行；最终 50 个角色均有 `report.md`，位于 `/tmp/caperain-r3/agents/R52-Axx/`（本仓库不提交这些原始报告和截图）。
- **失败与重跑**：R52-A42 初实例 `PI_AI_ERROR` → `r52-a42r`；R52-A46 初实例磁盘写入失败（ENOSPC，期间另有并发构建）→ `r52-a46r`；两者均有最终报告。其余角色正常结束。
- **基线/依赖**：开工时 HEAD `2a472c1`、`mac/Build`=build34s；并行会话（性能/闪电）把 main 推到 `a7836bd`、build38 `cr-8d2258d42f25e622`（item 100）。本轮的候选构建在独立 worktree 内完成，基线快照为 build38；**build38 仍是此前的最终交付候选，本轮叶候选尚未被独立 QA 验收**。目标图仍为 `CapeRain-Codex/03-final-target.jpg`。
- **本轮构建**：`cr-19d8e70ddca6d8aa`（Electron/V8 15.2 shim；`17,505,449` 顶点 / `21,713,417` 三角 / 168 批 / 313 灯 / 27,356 接触点；shader 19 文件 443,860 B；编译 24/24 入口；`CAPE_BUILD_SMOKE=0`，预装 smoke 未跑）。
- **测试**：`node --test tests/*.test.mjs` = **127/127/0/0**（25 文件 + 本轮新增 `tests/r52-leaf.test.mjs`；含 A27 的 `tests/a27-palm-phase.test.mjs`）。本轮新增 5 个用例（A27 2 个；R52 3 个：Aroid 度量、Margin 撕裂一致性、shader/风相位契约）。
- **采集**：1280×720 `N=8 LEVEL=2 DT=.016 TIME=4.735`（与 build34s 同口径）以及 4K `N=2 LEVEL=3`、低天光 `DAYLIGHT=.085`。证据在 `/tmp/caperain-r3/shots/{base38,final}/`；基线 app 快照 `/tmp/caperain-r3/base38.app`，候选 `/tmp/caperain-r3/final.app`。
- **原生 check（综合分支候选 cr-19d8…；非当前 build）**：`bash mac/check.sh r52-leaf` 全部前置项（shader 24/24、gate、options、still、player、navigation、trace、gym、audio、geometry、rain）通过，**在 `wind-check` 失败**：`q1-steady-60fps sector 18 was never refreshed during the run`（31 个 dynamic sector，远场 23 个，轻量诊断显示 sector 18/19/24 的 anchor 停在基准时刻；质量 1 每帧 1 个远场修正、30 帧）。未完成全 check，**不得写“check 通过/可验收”**；失败日志在 `/tmp/caperain-r3/check-final.log`，诊断探针日志在 `/tmp/caperain-r3/wind-debug*.log`。禁用 A38/A09 的试验仍以另一失败（`far probe hit non-foliage`）终止，说明这是本轮叶形/风相位与既有 wind 探针/扇区刷新预算的耦合，需在验收阶段再处理。

## 1. 合入/处置总表

| 角色 | 范围 | 阶段 1 结论 | 本轮处置 |
|---|---|---|---|
| A01 阔叶网格不变量 | Lamina/floraMesh/floraPlants | 仅 Windward split 叶尖有真实开口（前后壳 20.3 mm）；外层净空硬阈值导致一壳被裁 | **合入**：`floraMesh.js` 外层 z 净空改 ~0.34 m 渐变（A01 patch） |
| A02 龟背竹/天南星叶 | Monstera/leafDimensions | 206,788 Aroid 叶顶点 width/length 全 0；片段排序/逐行法均不足 | **主控改为精确导出**：`Bed.measure` + `leafwidth/leaflength`（Monstera 叶与 young scroll），bake 读取；不再依赖断裂的行扫描。补丁不采用 A02 候选；新增测试 |
| A03 露台大叶/鹤望兰 | Margin/leafDimensions | 同一 paddle 被撕裂成 7–8 个 run，逐段 width/length 跳变；覆盖 0 缺失 | **合入**：`leafDimensions` 按 layer/kind/seed/UV 连续/中脉端点 ≤1 cm 合并整叶（A03 patch）；rim 仍为低优先残余 |
| A04 棕榈羽片几何 | Pinnae/Palms | 低 LOD 羽片宽度随 pairs 变宽（W/L .368→.09） | **合入**：`Math.max(pairs,46)` 固定最低宽度（A04 patch） |
| A05 棕榈扇叶/树冠 | Palms | 扇叶新参数使三株 y_min 低于根面 | **合入**：spread/curl/droop 三参数回抬（A05 patch） |
| A06 蕨类 | Ferns | 蕨类无生长态；R51 068-02 可应用 | **合入**：R51 蕨类生长/枯尖状态（A06 patch） |
| A07 兰花 | Orchids | k13 唇瓣 98.17% 背壳翻面、最小分离 −0.4208 mm；spent 方向仍反 | **合入** k13 真法线补丁；spent 方向/花萼未入本轮 |
| A08 树冠小叶 | Canopy | leaflet 中脉在 v=0 是平的，缺几何中脉 | **合入**：leaflet 增加中脉隆起（A08 patch） |
| A09 叶片 LOD | CanopyLOD | 无运行期 LOD；leafDensity 默认 low 4.8 与 enter 6.6 错位 | **合入**：low 4.8→6.6（A09 patch） |
| A10 崖岸/花园大叶布局 | BluffGarden | 根点只按 shoulder，真实地形是 shoulder+bench；136/175 埋根 >0.3 m | **合入**：grow 前 `p[1]+=bench`（A10 patch） |
| A11 阔叶轮廓重采样 | Lamina.form | 4582 个非候选叶片 UV 合法；面积加权法线有 106 个翻面 | **合入**：角度加权法线（A11 patch） |
| A12 叶片几何预算 | 全生成器 | 叶片 12.5M 顶点、14.8M 三角；Grove 最大 | **未合入**：减少环数会降近景细节；仅记录预算 |
| A13 Atlas/alpha 叶 | Botany/导出 | k≤3 atlas 分支已休眠；ray 的 alpha 阈值不一致仅在休眠分支 | **无生产改动** |
| A14 叶脉程序纹理 | Botany | k=3/4/5 同时叠 atlas 与程序叶脉，近景有重影风险 | **合入**：modeled 叶统一 `lodBias=1.11`（A14 patch） |
| A15 湿膜/角质层 | Botany/Reflections | 064 余量窄；湿膜 emission 不乘 AO；layer3 rim 不应发宽膜 sheen | **合入**：rim 不发 broad sheen（A15 patch）；其他 064 参数冻结 |
| A16 透光 063 | Botany/Light | 天空透光假 zenith 偏 21°；缺 skyBreakPower 门控；反射端缺天空项/叶龄 | **合入** P0：`normalize(breakDirection)`（A16 patch）；P2 门控/叶龄留后续 |
| A17 水珠/湿高光 | Botany | 次像素水滴产生 sparkle；floraTipBead 已有门控而 floraBead 没有 | **合入**：增加 `aa/radius` 淡出（A17 patch） |
| A18 色素与目标色 | Botany | **简报目标数过期**；fg_left 已≈目标，fg_right 仅差 1–3 级；不应全局压蓝 | **未合入**；按 A18/A43 复测修正目标口径（见 §4） |
| A19 衰老/损伤/新叶 | Botany/Reflections | Reflections k=6 误用 worn 代替 damage | **合入** parity 一行（A19 patch） |
| A20 叶背与法线 | Botany/Light | `floraBack` 的 mix 把真实背面稀释到 .76–1.0；ray 路径无 folded-sheet 回落 | **合入**：共享 `floraFace` / max（A20 patch） |
| A21 反射/间接叶 | Light/Reflections | 反射缺整项天空逆光；secondaryTransmission 缺叶龄/叶背/曝光；茎类误透 .274 | **合入**：secondaryTransmission 6 参数 + ray 天空透光（A21 patch；与 A16/A20/A28 同步） |
| A22 叶片 AO | floraLight/floraMesh | canopySky 未接线；全强度压暗 −14–16%；建议温和乘子 .89+.20*sky | **试后回退**：温和 AO 使 064 P50 57.7→60.1、P95 98.2→101.0、contrast 14.27→14.53、>90 9.83→12.27%，越过现行卡；不接线，保留为后续 A/B |
| A23 花/花苞/苞片 | floraBlooms/Botany | 同一植株 plumeria 花色随 seed 跳变 | **合入**：按植株 tint±.06（A23 patch；低风险 bonus） |
| A24 茎/叶柄/土 | Botany | 湿土/苔 albedo 不随雨变暗 | **合入**：soil `*(1-.17*wet)`（A24 patch） |
| A25 family4 风动 | floraMesh/Shared | 提出相位按 2π 折返以保留近景色彩种子 | **拒绝**：`weatherPulse` 含 .61/1.71/3.05 频率，并非 2π 周期（主控独立数值验证）；折返会产生相位缝/错风。采用 A27/A26 的宽跨度方案 |
| A26 family5/Grove 风动 | forest/Botany/wind-check | 12,688 个 family5 顶点相位饱和（/188） | **合入**：/188→/384 同步 shader/CPU 镜像（A26 patch；实际替换为 `/384` 与 `*384-192`） |
| A27 棕榈风动相位饱和 | Palms/floraMesh/Shaders/wind-check | family4 /96 在 +53.1 m 饱和，8,855 羽片+3,487 茎顶点 | **合入**：/96→/188，Botany/Rain/wind-check 同步；新增 2 测试（A27 patch） |
| A28 叶影/透射阴影 | Light | 叶影透射硬编码 .09+.14*exposure，与真实透光差 1.2–3.4× | **合入**：lampVisibility 改用 secondaryTransmission（适配 A21 参数；A28 patch） |
| A29 叶片反射/间接 | Light/Reflections | 反射叶只有湿 glint，干叶缺直接视图的介电天空反射 | **合入**：secondaryImpl 补干叶反射（A29 patch；与 A20/A21 同步） |
| A30 水/玻璃中的叶 | Light/Glazing/Reflections | 反射叶缺天空逆光；proposed 用 1 次可见性射线 | **未合入**：与 A21 重复；A21 采用无额外射线版本；保留更省成本方案 |
| A31 叶雾/远景 | Botany/Clouds/Film | floraHaze 与共享雾双重消光，附加雾光再被共享雾衰减 | **合入**：附加雾光用共享雾色并抵消二次衰减（A31 patch） |
| A32 曝光/色调 | Film/Player | 不改曝光/色调；EV+0.15 会推 P95/>90 越卡 | **无生产改动** |
| A33 雨停后湿叶 | Botany/Player | floraWetness 混 34% 瞬时 rain，雨停 1 s 内湿度跳变；水珠用 climate.x | **合入**：retained weather.z only；bead 参数同源（A33 patch） |
| A34 可见性/位移 | Forest/Still/Visibility | 包络余量 3.8–61 mm；ForestStill 风速长度只分分量校验 | **合入**：heading 平方和 ≤1.0201（A34 patch） |
| A35 叶片渲染性能 | 全 shader/Forest | 叶片占顶点 89.6%/三角 88.8%，GPU 96–149 ms（历史） | **合入**：删两处未用 footprint fwidth（A35 patch）；AO/lag 成本记录 |
| A36 花园叶布局 | floraPlants/garden | 443 株三层结构合理；池边 2 m 东侧留空是设计 | **无改动** |
| A37 前景枝叶构图 | floraPlants/Margin/garden | 机位 1 覆盖与目标仅差 0.1–3.6 pp；池面 ROI 0 | **无改动**，不改 garden:148 |
| A38 森林冠层 | forest/Grove/Canopy | 近带 93/149 格无 bulk 冠层；东北最空 | **合入**：55% 空格补廉价 grove tree（A38 patch；treeCount 1424→1460，顶点 +7,556） |
| A39 崖岸叶 | garden/CanopyCliff/BluffGarden | speciesFor/habitat 未用于崖岸叶，kind 随机 | **合入**：kind 按生境映射（A39 patch，与 A10 合并；RNG 流保持） |
| A40 室内窗边叶 | interior/Sources | 053/054 玻璃后叶均为室外；view6 室内叶在画外；无异常 | **无改动** |
| A41 叶片量化工具 | visual-check.py | 仓库无叶 ROI 指标，目标口径混用 | **合入**：LEAF_REGIONS、leaf_metrics、leaves.csv（A41 patch，仅工具；未改目标） |
| A42 QA build34 叶片特写 | 证据只读 | 近景香蕉侧脉不可辨、湿高光弱；缺口方直边 | **合入**：banana 侧脉 gain 1.75（A42 patch，单变量已含在整包 A/B）；缺口/机位未改 |
| A43 QA 叶片色彩/饱和 | 证据只读 | fg_left 已≈目标（BRIEF 旧数不成立）；064 sat 偏低 | **无补丁**；目标口径修正（§4） |
| A44 QA 逆光/湿叶/4K/夜 | 证据只读 | 064 仍 PASS 余量窄；4K 叶 P50 低于 4K 卡；夜 clip 0 | **无补丁**；作为验收约束 |
| A45 QA 叶反射/玻璃 | 证据只读 | 053/054 主因是灯线/灰块，不是叶着色；反射叶通路同源 | **无生产改动** |
| A46 QA 夜间/低光叶 | Film.metal | 夜间逐通道 toe 把叶蓝通道裁到 0（85% B=0），灯下叶发荧光 | **合入**：夜间保色相 toe + print 饱和度 ×.25（A46 patch；主控修正 `perChannel` 变量重名，白天逐位不变） |
| A47 QA 风动/静态一致性 | 风/证据 | 静态捕获非冻结，风相位影响 3.5% 顶点 >1cm；固定姿态协议 | **无补丁**；报告要求静态 A/B 固定 TIME/WIND；本轮 view3 大 diff 主因风相位与叶形 |
| A48 QA 叶片性能 | 证据/统计 | 叶片 66 批 758,027 片、10.49M 顶点；减 draw 收益小 | **无改动**；记录 |
| A49 叶片测试缺口 | tests | leafDimensions/双面壳/UV/林层缺测试 | **合入**：新增 Aroid 度量、Margin 一致性、shader/风相位契约 3 用例；A27 2 用例 |
| A50 综合路线图 | 汇总 | 目标口径过期；优先 A17/A20/A10；A02/065 收益大但需单变量 | **按优先级合入 A17/A20/A10/A02（主控实现）等**；A22 因 064 实测回退 |

## 2. 具体改动（21 文件 + 2 测试）

- 几何/导出：`Monstera.js` 栏位尺寸测量；`floraMesh.js` 外层净空渐变 + Aroid 度量属性；`bake.mjs` 读取 `leafwidth/leaflength`；`Lamina.js` 撕裂碎片整叶度量 + 角度加权法线；`BluffGarden.js` bench 抬根 + 生境叶型；`Palms.js` LOD 羽片宽度 + 扇叶参数 + 相位；`Ferns.js` 生长态；`Orchids.js` 唇瓣真法线；`Canopy.js` 中脉；`CanopyLOD.js` 密度默认；`floraBlooms.js` 花色；`forest.js` Grove 相位 + 近林补植；`floraMesh.js` 相位与 Aroid 度量。
- 着色：`Botany.metal`（大叶透光/湿膜/水珠/湿土/rim sheen/叶脉/远端雾/A33 湿度）；`Light.metal`（A16 天空方向、A20/A21/A28/A29 透光与反射、A28 阴影）；`Reflections.metal`（A15 rim、A19 damage）；`Film.metal`（A46 夜间 toe）；`Rain.metal` + `wind-check.swift`（相位镜像）。
- 工具/测试：`Tools/visual-check.py` 叶 ROI 输出；`Tests/r52-leaf.test.mjs`；`Tests/a27-palm-phase.test.mjs`。
- 未改的争议项：canopySky AO（A22，实测 064 超卡）、A25 2π 折返、A30 重复天空项、A12 减面、A18 全局色素、A05 orchid spent/花萼等。

## 3. 验证结果（主控，M4 10 核/16 GB；build38 为基线）

### 3.1 064 叶 ROI（1280×720，`(912,568)-(1161,652)`）
| | 目标 | build38 | 本轮 final |
|---|---:|---:|---:|
| P50 | 60.3 | 56.8 | **57.7** |
| P95 | 99.1 | 97.7 | **98.3** |
| sep | 38.8 | 40.8 | **40.6** |
| contrast | 12.94 | 14.32 | **14.26** |
| >90 | 10.66% | 9.30% | **9.90%** |
| >70 | 36.05% | 31.15% | **32.57%** |
| sat | 33.4 | 30.6 | **31.9** |
| green | 88.7% | 85.1% | **85.2%** |
| meanRGB | (45.4,66.4,38.2) | (43.6,65.5,39.2) | **(44.8,66.4,38.4)** |

结论：064 的卡内余量方向改善（P50/P95/sat/>90 均更近目标，contrast 下降、B 更近），但仍未达到 4K/目标的全部理想区间；**未用此结果宣称“通过 064 卡”之外的新验收**。A22 的 AO 单独试验：P50 60.1 / P95 101.0 / contrast 14.53 / >90 12.27% / sat 32.5（RGB 47.2,69.1,40.6）→ 回退。

### 3.2 其他
- **4K 叶子**（`photo4k/1.png`）：P50 56.7→57.5、P95 101.2→102.1、contrast 11.04→11.05、sat 30.1→31.1、>90 11.39→12.24%。仍接近 4K 卡的 P50 下沿（A44 提示）。
- **夜景**（DAYLIGHT=.085）：n1 mean 26.75→28.45、near-black 8.18→6.63%；n4 mean 26.96→28.45、near-black 24.35→20.15%；clip 0→0。
- **全局**：lens 1/2/6/9/16 平均差 0.0–1.0；**lens/3 diff 4.86（静息 WIND=0/RAIN=0 仍 4.16）**，集中在画面右下部叶片（A38 近林补植、A10/A39 崖岸、A09 LOD、A05/A04 棕榈叶形与风相位）；天空/海面区域不变。该 diff 是叶片专项改动的预期几何/密度变化，不是全屏调色；未做独立全帧评分。
- **Aroid 数据路径**：候选 app 的 `vertices.dat` 三个 aroid 组 206,788 个叶顶点的 `code`（宽 mm）/`length`（m）全部由 0 变为非零（宽度 115–809 mm、长度 215–804 mm）；`Poolside · wet aroids` 等组有完整数据。A03 的 Margin 整叶度量全部 7 片一致（307/215/248/295/240/248/339 mm）。
- **风相位**：family4 /188、family5 /384；新增测试断言饱和守护；`wind-check` 镜像已同步；未做动态 GPU 采集。
- **夜间 Film**：主控在 A46 patch 上修复了 `perChannel` 重名（改为 `perChannelToe`），否则 Metal 编译失败的证据保留在 `/tmp/caperain-r3/build-*.log`。

## 4. 目标口径修正（A18/A43/A50）
在 `03-final-target.jpg` 缩到 1280×720（Lanczos）后，标准 ROI 的目标值（sat=mean(max−min)，与 064 卡一致）：
- `fg_left=(0,507)-(507,720)`：目标 meanRGB **(62.6,86.8,71.9)**、sat **45.3**、P50 75.4、P95 142.9、contrast 16.28；build38 `(66.4,91.0,73.9)` / sat 45.9 / P50 81.4 → **已基本命中，亮度略高**。
- `fg_right=(912,568)-(1161,652)`：目标 **(45.4,66.4,38.2)** / sat **33.4** / P50 60.3 / P95 99.1 / contrast 12.94；build38 `(43.6,65.5,39.2)` / sat 30.6 / P50 56.8 / P95 97.7 / contrast 14.32 → **本轮 final `(44.8,66.4,38.4)`**。
- `docs/TARGET-ANALYSIS.md` 表格中的 fg_left/fg_right 目标行（B 57.9/45.9、sat 55.1/43.0）无法在 03 图上复现，不能作为全局压蓝指令；本轮不改历史表，新增本口径说明，后续以 064/fg 复测值为准。

## 5. 未决与验收边界
- 综合分支是**候选**：未独立 QA 重评，未达 ≥90，未做 20 分钟前台/60 FPS，未做 M3 Max/夜景 4K 全覆盖；064 仍按旧卡读数，未把 A22 的 AO 或 A25 折返合入；综合分支原生 check 未绿（wind-check 失败），**不写“验收通过/可采纳”**；当前合并核心构建见 [R52-CORE](R52-CORE.md)。
- `canopySky` AO（A22）已证明有方向性但会越过现行 064 卡；保留为后续单变量课题（建议面抬高/降强度或先重定 064 卡）。
- Aroid 叶片目前用显式度量属性；通用的 `leafDimensions` 仍依赖行扫描与通配分组。A02 的连通分量建议只作为长期方向，不在本轮扩大改动。
- A06 蕨类近景/新叶、A07 兰花 spent/花萼、A05 扇叶最低叶尖、A15 层3 rim 细节、A31 远景雾、A38 近林 LOD 仍需独立视觉复核；`check` 结果以主控日志为准。
- 叶子“完全像真实世界”不可用单一数值证明；本轮以正确遮挡/透光/湿膜/水珠/叶脉/物种风动/叶尺度/目标色为可量化替代，保留残余。
