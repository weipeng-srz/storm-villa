# R6 视觉实验记录（b35 / b36 / b37，均未采纳）

> 2026-12-16 20:40–21:00 CST · 基线 = 最终交付 **build34 `cr-9f615dabb8d66519`**（`2148e94`，docs `0b92ac9` 后无代码变化）· 只做 `/tmp` 构建与实拍，未改仓库源码；三个候选均**未采纳**，最终仍为 build34。
> 证据：`/tmp/caperain-opt/visual-verify/shots/{b35,b36,b37}`；`/tmp/caperain-opt/b35-build.log`/`b36-build.log`/`b37-build.log`；`qa5/light/FINDINGS.md §52`、`qa5/world/FINDINGS.md §round50-b36`、`visual-verify/R6-build36-diff.md`。

## 结论

| 候选 | 构建 | 改动 | 结果 | 裁定 |
|---|---|---|---|---|
| **b35** | `cr-6d3b320db616639d` | Light.metal：b19 式 `practicalTint`(1,.51,.18) + 室内 ambient cut（bounce .285/.205→.260/.185、sky .055/.165→.034/.095、opening .015/.045→.009/.027）+ warmGain 1.28/1.18→1.30/1.22 | house ROI Y 68.9→68.3、warm 10.8→**10.1**（target 11.7，反降）、dark 仍 0；v6 63.4→62.1、v9 66.7→65.4、v16 85.7→85.2；night n1 26.75→26.9、n4 27.0→27.3；064 P50 56.8→56.7；pool/海/sky 不变 | **弃**：house/warm 无改善，night 与 064 余量变差 |
| **b36** | `cr-ce24d4f2c4e0d6d9` | Light.metal group8 池面平面反射 ×0.80（ring-lip glint 不动） | v1 pool Y 82.4→**79.0**（target 77.9）、std 31.7→29.0、p95 144.3→137.2、p99 205.3→190.5、sat 45.8→47.1、RGB→(55.6,85.0,88.1)≈target；4K 池 Y 81.2→**77.9**、RGB→(54.1,84.0,87.2)；081 主簇 322→316、pool_right 329→321；**但 082**：ring lap 344.8→291.8（−15.4%）、clean lap 326.8→279.4（−14.5%，跌破 clean≥320）、contrast 7.32→6.84、4K ring 352.5→329.1（−6.6%）、fore 100→79.6<base 93.2、right 181.4→165.7<base 210.6；其余项/海/sky/雨/095/053/054/051/064 不变 | **弃**：以 082 P0-D 环可读性换 085 池色；082 已 PARTIAL 边缘，净收益不成立 |
| **b37** | `cr-043aa6aa2e5525dd` | Light.metal group8 ring-lip glint 1.25→0.80（平面反射保持） | pool/082/081 全部指标与 build34s 相同（pool Y 82.4、p99 205.3、081 主簇 322、082 ring 不变）；全视图逐像素 diff mean<0.02 | **弃**：glint 项在这些机位不主导池面高光，无可测效果 |

## 说明

- **b36 的权衡**：`085`（泳池颜色/亮度）1280 与 4K 同时贴近 target，`081` 主簇小幅下降（322→316，仍 FAIL/PARTIAL）；但 `082` 的环/clean 对比依赖池面反射基底，×0.80 使其跌破 base/卡线。后续若要同时满足，需要把“高光/白反射”与“环对比基底”分开处理（例如只压非环区的反射高光，或提环法线/波幅并补偿池色），而不是整体缩放平面反射。
- **b37 的启示**：`skyGlint*glint` 不是 081 主簇/池面 p99 的主要来源；此前估计的“只压 glint/spec 即可降主簇”不成立。
- **b35 的启示**：`practicalTint` + ambient cut 在 b21 的 Light 档位上已接近饱和；继续同方向只会压低 warm 与 night/064 余量，house 的 p5/dark/sat 差距主要不是靠整体 ambient 再降能补齐。
- 本轮另有并行文档更新（`4a0f326`/`a72b24b`/`0b92ac9`）：`docs/R51-PERF.md`（build30 vs build34 同窗口离屏快筛：q2 8.352→8.340、q1 6.761→7.295、q0 9.232→9.498、q1fx 9.804→9.933；8–10 FPS，远未达 60 FPS；非 20 分钟/M3 Max）、`docs/R51-AGENTS.md`（A01–A50 工作清单）及性能“未测”旧句修正；无构建输入变化。
