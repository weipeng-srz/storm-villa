> **【21:30 R7 更新：build38（`cd19995`，item 100）静态视觉与本文 build34s 实质相同（17/20 机位仅 0.001–0.012%、max 15、>2=0.000%、3 个逐位相同（`lens/9`、`extra/poolDown`、`frozen/9`）；仅闪电帧才变）；build34s 现为前一版/直接回退；最终=build38，见 `docs/R7-build38.md`】**
>
> **【历史 20:2x：check34s 绿（CHECK_EXIT=0）；build34s 曾由 lead 采纳为最终交付；源 commit `ade0290`；本文为 build34s 历史终稿】**

# R6 · build34s（B-shim `cr-9f615dabb8d66519`）diff 报告 — b33 → build34s 全量 diff + 关键指标

**采集**：2026-12-16 20:14:18–20:15:02（lead 启动；`shots/build34s/`，`verified-build.txt=cr-9f615dabb8d66519`；`logs/build34s/`）；`reports/build34s_compare.{json,md}`、`build34s_after_metrics.json`、`build34s_analysis.txt`（b30|b33|b34s）；目标 `/tmp/caperain-opt/target/final-target.jpg`；卡 `ROUND50 §④–§⑥`。
**版本**：**build34s `cr-9f615dabb8d66519` = `f197016` 源 + shim（Electron/V8 15.2；repo branch `round51-build34`）**；**canopy 96250 / verts 17,664,092（= b30 几何）**；tests 122；= build33（= b30 视觉 + 015）+ **a01 镜像叶 winding / a07 2F 灯格 y 分离 / a08 测试 / a11 lounge cache inset 18.82**；**这次为 shim bake（与 b33 同运行时），无 real-node low-spray/far-cliff 4/5 差异**。**check34s 进行中（20:16）**。

## 0. 结论（急件；check34s 待完成）

- **视觉：无可见回归、无卡项回退、无新 P0**；变化为**局部**（与 b34 real-node 版同位置：stairs 2F 灯区 / dew 叶高光 / insideSea·lens/16 窗海面反射 / courtGlass 玻璃反射 / night4 右上 / 4K 左下），且**比 real-node b34 更干净**（无 far-cliff/low-spray 4/5 差异：lens/2 0.040 vs 0.139、poolRake 0.039 vs 0.103、lens/1 0.120 vs 0.153）。
- **关键指标与 b33 基本持平、小幅正向**：**064 仍全卡 PASS**（P50 56.8 余 0.8/P95 97.7/sep 40.8/c **14.32**/>90 9.30/>70 31.15/sat 30.6/rgb (43.6,65.5,**39.2**)；B 更贴 38.2、sat 更贴 33.4）；**054 long 12/558/palm 11.48 同；我 ROI “sea” 75.6→77.9（+2.3）经 qa5-light 定位 = lounge 暖区伪差（真实海面 Δ≈+0.11）→ 不作海面改善**；**053：我口径 ridge 109→97、qa5-light 口径 109 不变（差异≤12px/阈值级）→ 不作实质改善**；**051 FAIL 同**；**056/038/057 同**；**海/sky/rain/095 完全相同**；**lens/3 diff 0.001 ≈不变（077 湿滩/海景）**；n4 27.0/24.3%（略好）；v1 84.01（−0.04）/v9 66.70（+0.09）/**v16 85.67（+0.67 更过亮，代价）**；4K 84.06/4K ring 352.5（−6.7）；clip 0。
- **R6 ≈ 71–72（≈ b33；054/053 小改善边际 +0.2–0.3；不构成档位提升）；不验收/未达 90/含已知残余**。
- **建议**：**check34s 绿（期望 canopy 96250/verts 17,664,092/CHECK_EXIT=0）+ qa5-world 071/072/077/053/054/082/081/095 无回退 → adopt build34s（= b33 + a01/a07/a11；b33 回退、b30 视觉基准；b28=71、b26=70 保留）**；否则留 b33（37644af；repo docs 4891999）。当前 repo/app 仍 build33（`cr-d3469b9d6b4f51b8`），b34s 未入库（`/tmp/caperain-opt/r51build`）。

## 1. b33 → build34s 逐像素 diff（96 张；RGB 通道 mean|Δ|）

| 文件 | mean\|Δ\| | max | p99 | >8% | >24% | 语义/区域（与 real-node b34 对照） |
|---|---:|---:|---:|---:|---:|---|
| extra/stairs (+frozen) | **1.94** | 107 | 36 | **9.01%** | 3.68% | 2F 楼梯灯区（a07）；同 b34（1.95） |
| extra/dew | **0.884** | 111 | 23 | 5.18% | 1.43% | 叶高光（a01）；同 b34（0.89） |
| extra/insideSea | **0.711** | 46 | 13 | 5.85% | 0.51% | 窗海面/反射叶；同 b34（0.72） |
| lens/16（054 view） | **0.658** | 69 | 12 | 4.62% | 0.45% | 窗左下海面/反射叶（a01）；同 b34（0.67）；**054 sea +2.3** |
| extra/approach | 0.430 | 97 | 14 | 1.95% | 0.72% | 叶/石局部；同 b34（0.43） |
| extra/courtGlass (+frozen) | 0.184 | 152 | 4 | 0.715% | 0.14% | 玻璃反射（a01）；同 b34（0.19） |
| night/4 | 0.122 | 93 | 3 | 0.65% | 0.04% | 右上小（a07/灯）；同 b34（0.13） |
| photo4k/1 | 0.120 | 117 | 2 | 0.51% | 0.15% | 左下局部（叶/反射）；同 b34（0.12） |
| lens/1 | 0.120 | 85 | 3 | 0.51% | — | 叶局部；real-node b34 为 0.153（多 low-spray/far-cliff 差异） |
| lens/9 / 6 | 0.099 / 0.060 | — | — | ≤0.30% | — | 叶/窗局部 |
| lens/2 | **0.040** | 65 | 1 | 0.20% | — | real-node b34 为 0.139（far-cliff 4/5 差异已无） |
| lens/3 | **0.001** | 35 | 0 | 0.002% | 0.00% | **≈不变（077/海景/雨景）** |
| poolRake / poolDown / stone / pillow | 0.039 / 0.022 / 0.032 / 0.041 | — | ≤3 | ≤0.17% | ≤0.01% | 基本不变（poolRake real-node b34 为 0.103） |
| frozen/* | 与 extra 同分布 | — | — | — | — | 收敛/一致 |

→ **build34s 的 diff ≈ real-node b34 的 diff 去掉 far-cliff/low-spray 分量**；局部语义全同（a01/a07/a11）；**无全景偏移、无整屏漂移**。

## 2. 关键指标（b30 | b33 | **build34s**；target 82.18 口径）

| 项 | b30 | b33 | **b34s** | 判定 |
|---|---|---|---|---|
| 全局 v1/v2/v3/v6 | 84.05/77.03/84.89/63.39 | 同 | **84.01/77.02/84.89/63.39** | v1 −0.04（噪声）；p99 192.0/sat 42.0/std 32.6/p5 42.1；clip 0 |
| v9 / v16 | 66.61 / 85.00 | 同 | **66.70 / 85.67（sat 84.2/warm 43.9/nb 1.02）** | v9 +0.09；**v16 +0.67（更过亮，代价）** |
| n1 / n4 | 26.75/8.17% / 26.94/24.47% | 同 | **26.8/8.2% / 27.0/24.3%** | 稳；n4 mean +0.1/nb −0.2（略好） |
| **064** | P50 57.4/P95 97.7/sep 40.3/c 14.31/>90 9.31/>70 31.67/sat 30.2/B 39.8 | 同 | **P50 56.8（余 0.8）/P95 97.7/sep 40.8/c 14.32/>90 9.30/>70 31.15/sat 30.6/rgb (43.6,65.5,39.2)** | **仍全卡 PASS**；B 39.2 更贴 38.2、sat 30.6；P50 −0.6、R −0.5；4K leaves P50 57.4→56.7/sep 43.8→44.4/c 11.04/>90 11.39/sat 30.1 |
| **051** | 35/36/9.71/5.52/0；lampback 15.66/foot 9.98 | 同 | **同（lampback 15.66/foot 9.98/band 5.52）** | **FAIL 不变**；4K 051 strict 36/mid 9.54/vis 0 |
| **053** | 155/2/109/gray 14.27/upper 119.16/窗 70.87 | 同 | **155/2/97（我口径；qa5-light 口径 109 不变）/gray 14.27/upper 119.19/窗 70.87** | ridge 差异≤12px/阈值级 → **不作实质改善**；gray/窗未变 |
| **054** | 12/558/palm 11.49/sea 75.6·27.7·9.52 | 同 | **12/558/palm 11.48/lap 843/“sea” 77.9·29.3·9.78** | **“sea” +2.3 = lounge 暖区伪差（a11；真实海面 Δ≈+0.11）→ 不作海面改善**；long 同 |
| **082/081** | ring 345.8/clean 327.8/p99 92.7；081 56/7/steps 8.11 | 同 | **ring 344.8/clean 326.8/p99 92.7；081 56/7/steps 8.11；4K ring 359.2→352.5** | 基本同（ring −1.0/4K ring −6.7，噪声级） |
| **海/sky/rain/095** | sea 100.0/45.8/13.14；sky 100.3/56.1；gap 227.7；095 0.87% | 同 | **完全相同（sea 100.0/45.8/13.14；sky 100.3/56.1；gap 227.7；095 0.87%/run 10.82/max 101；v3 0.69%）** | 海/天/雨不变；**077（lens/3 diff 0.001）≈不变**；071/072 待 qa5-world（预期同） |
| **056/038/057** | 90.8/141.4/873.9/10.10；038 129.8；057 78.9 | 同 | **同（056 90.8/141.4/873.7/10.10；038 129.8；4K 703.2·846.8；057 78.9）** | 不变 |
| **house** | Y 69.0/w 10.8/s 25.8（qa5-light） | 同 | **待 qa5-light（real-node b34 为 68.9；预期 ≈68.9–69.0）** | 等价 |
| 4K | 84.11/p99 195.7/sat 42.0/池 93.1/环 359.2 | 同 | **84.06/p99 195.7/sat 42.0/池 93.0/环 352.5** | 基本同；064 Y 59.3→59.0/lap 788→779 |
| clip | 0 | 0 | **0** | 保持 |

## 3. 判定与建议（待 check34s + qa5-world）

- **无可见回归 / 无卡项回退 / 无新 P0**；局部变化与 a01/a07/a11 语义一致、且比 real-node b34 更干净（无 far-cliff/low-spray 差异）；目视画面一致。
- **小幅正向（校正后）**：**064 B 39.8→39.2（更贴 38.2）/sat 30.2→30.6、4K sep +0.6、n4 mean 26.94→27.0/nb 24.47→24.35%（略好）**；054 “sea” +2.3 为 lounge 暖区伪差（真实海面 Δ≈+0.11）、053 ridge 差异阈值级 → 均**不计为改善**。
- **小幅代价**：**v16 85.00→85.67（+0.67，更过亮）**、064 P50 −0.6（仍 PASS，余 0.8）、R −0.5、4K leaves P50 −0.7、4K ring −6.7、stairs lum −0.84、insideSea +0.72。
- **R6 ≈ 71–72（70–72；取 71.5；边际 +0.2–0.3，不构成档位提升）；不验收/未达 90/含已知残余**。
- **建议**：**check34s 绿（canopy 96250/verts 17,664,092/CHECK_EXIT=0）+ qa5-world 071/072/077/053/054/082/081/095 无回退 → adopt build34s（b33 回退、b30 视觉基准、b28=71、b26=70 保留）**；否则留 b33（37644af / docs 4891999）。当前 repo/app 仍 build33（`cr-d3469b9d6b4f51b8`）；build34s 未入库（`/tmp/caperain-opt/r51build`）；若 adopt，需合 9 文件（floraMesh.js、Light.metal、Shared.metal、light-audit.mjs、room-bounds.mjs、4 tests）+ app + Proof + docs。

## 4. 证据

| 路径 | 内容 |
|---|---|
| `R6-build34s-diff.md` | 本文件（b33→build34s 全量 diff + 关键指标 + 建议） |
| `R6-build34-diff.md` | real-node b34 报告（作废/仅参考；§8 运行时根因） |
| `R6-build33-diff.md`、`R6-build30.md` 等 | 历史/基准 |
| `reports/build34s_compare.{json,md}`、`build34s_after_metrics.json`、`build34s_analysis.txt` | build34s 对比/三方（b30|b33|b34s）原始量 |
| `shots/build34s/`、`shots/build33/`、`logs/build34s/` | 采集（verified-build=cr-9f615dabb8d66519） |
| `qa5-light`、`qa5-world`（待） | 交叉证据 |


---

## 5. qa5-light §50 交叉复验与口径校正（20:1x）

- **qa5-light §50 与我的 diff 一致**：b33↔b34s 局部、4 修复区与 real-node b34 完全一致；**仅 far-cliff/low-spray 差异消失**（lens/2 0.066 vs real-node 0.221？其口径；我口径 0.040 vs 0.139；poolRake 0.039 vs 0.103）；stairs 2.609/insideSea 1.382/dew 1.254/lens16 1.288/courtGlass 0.396/approach 0.613/night4 0.232/4K 0.180（其通道和口径 ≈ 我 ×2）。
- **分类校正（关键）**：
  - **054 “sea” 75.6→77.9（+2.3）= lounge 暖区伪差**（a11 lounge inset 18.82 落在该 ROI 暖区；**真实海面 Δ≈+0.11**）→ **不作海面/反射改善**。
  - **053 ridge**：我口径 109→97、qa5-light 口径 2/109 不变（upper 119.19/gray 14.27 同）→ 差异 ≤12px/阈值级 → **不作实质改善**。
  - **064**：**全卡 PASS**（P50 56.8 余 0.8/P95 97.7/sep 40.9（其口径）/c 14.32/>70 31.1/>90 9.31/satR 30.6/rgb (43.6,65.5,39.2)；B 更贴、R −1.8）；4K 84.11→84.06。
  - **056/038/057 同 b33**（90.8/141/874/白斑 2；129.8/388.5/519.9/726.5；78.9）；house 68.9；night n1 26.75/8.18、n4 26.96/24.35；海/sky/rain 完全相同；051 FAIL 同；082/081 基本相同（4K ring lap 724→715）；v1 84.01/v2 77.02/v3 84.89/v6 63.39/v9 66.70/**v16 85.67（+0.67，a11/a07 暖溢）**；extra stairs 67.10（−0.84）/insideSea 83.97（+0.72）/dew 64.29/courtGlass 52.05/approach 56.09。
- **qa5-light 判定**：**无可见回归/无卡项回退/无新 P0；b34s = b33 + 4 修复，同档（R6 ≈ 71–72；QA-light ≈ 63.4 同）**；**check34s 绿 + qa5-world 无回退 → 可切 build34s（b33 回退、b30 基准）；否则留 b33**。
- **A50 校正后判定**：**b34s = b33 + a01/a07/a11 修复，视觉无回归、无卡项回退、无新 P0；R6 ≈ 71–72（≈ b33；改善项仅为 064 B/sat 更贴、4K sep +0.6、n4 微好；054/053 的“改善”不计）**；**adopt 条件 = check34s 绿（canopy 96250/17,664,092/CHECK_EXIT=0；Proof 16 文件：15+log）+ qa5-world 071/072/077/053/054/082/081/095 无回退**；adopt 时合 9 文件（floraMesh.js、Light.metal `651c7a1c`、Shared.metal `44c4288d`、light-audit.mjs、room-bounds.mjs、4 tests）+ app（`cr-9f615dabb8d66519`）+ Proof + docs；b33 回退、b30 视觉基准、b28=71、b26=70 保留。
- **check34s 状态（20:18）**：`check.sh checks-b34s` pid 33821 于 20:15 启动，仍在 still-check/route 段；`b34s-check.log` 9 行；`mac/Proof/cr-9f615dabb8d66519/checks-b34s` 仅 shader.txt → 进行中；完成后 qa5-light 核 Proof 16 文件/指纹（Light `651c7a1c`、Shared `44c4288d`、Botany `77dad7a3`、Reflections `49edb35f`、Ocean `0dab0db7`）/app=`cr-9f615dabb8d66519`。
