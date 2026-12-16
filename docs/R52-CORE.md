# R52 叶片核心合入（check 绿；未独立验收）

> 2026-12-16 23:22。本文记录 R52 叶片专项中**实际合入当前主干**的核心部分，以及它与综合几何分支、cutout-free 光栅优化的关系。50 个岗位的完整诊断与处置见 [R52-AGENTS](R52-AGENTS.md)。

## 1. 分支与状态

- **50 个叶片岗位**：`R52-A01`…`A50` 已完成；读取报告在 `/tmp/caperain-r3/agents/R52-Axx/`。
- **综合几何分支** `r52-leaf`（commit `bf03533`，构建 `cr-19d8e70ddca6d8aa`）：包含叶形、密度、树冠中脉、棕榈扇叶/羽片、蕨类生长态、兰花唇瓣、崖岸抬根与生境叶型、近林补冠等 11 项几何/密度改动；`check.sh` 在 wind-check 失败，**未用于当前主干**。
- **核心分支** `r52-leaf-core`（commit `02ea574`）：保留材质、数据、风相位、工具与测试，排除上述 11 项几何/密度改动；core 构建 `cr-592ecfe84559bf00` 的 `check.sh` 全绿。
- **当前主干**：核心分支与主干的 cutout-free 光栅优化合并，merge commit **`7067dba`**；构建 **`cr-744bf9c873fb4bdb`**。
- 当前 `mac/Build` = 该合并构建；`git` 源 fingerprint 为 `0ba9c4d0ba6d3a83eb73dbe21df8b71a4d439cfd0338d47bd6971e1058332d10`（140 个输入）。
- 测试：**130/130/0/0**；`check.sh`：**CHECK_EXIT=0** / `Checks complete for cr-744bf9c873fb4bdb` / `Wind check passed`；Proof 已入库 `mac/Proof/cr-744bf9c873fb4bdb/r52-merge/`（15 个检查文件 + 完整 check 日志）。
- 构建：**17,664,092 顶点 / 21,906,969 三角**；shader 19 文件、445,716 B、26/26 函数运行；cutout proof = 17,152,659 cut-free triangles + 2,293,922 cutout triangles。

## 2. 核心分支包含的叶片改动

- **Aroid 叶尺度数据**：`Bed.measure` + `leafwidth`/`leaflength`；`Monstera.js`/`floraMesh.js` 导出、`bake.mjs` 读取。当前构建中 **206,788** 个 Aroid 叶顶点的宽度/长度均非零（宽度 115–809 mm，长度 0.215–0.804 m）。
- **Margin 撕裂阔叶**：按 layer/kind/seed/UV 连续/中脉端点整叶统一度量（A03），不再让撕裂片分别得宽/得长。
- **法线**：`Lamina.form` 角度加权法线（A11），接口不变；仍是程序叶脉 + 实拍细纹的采样组合。
- **透光与背叶**：叶背/天空逆光方向、次级透光、反射路径天空项、阴影透射（A16/A20/A21/A28/A29）；`secondaryTransmission` 扩展为叶龄/叶背/UV/曝光路径，主视图/ray 共享。
- **湿与雨**：保留湿度（`weather.z`）驱动湿膜、水珠次像素门控、叶缘 rim 抑制、湿土/苔变暗；雨停后湿叶演化（A15/A17/A24/A33）。
- **夜间/辉光**：Film 保色相 toe（A46）、夜间 clip 0；叶片 AO 接入（A22）未合入（见第 5 节）。
- **叶脉/细节**：叶脉 lodBias 1.11（A14）、香蕉 lateral vein 1.75（A42）、Aroid 顶面/背面/叶尖水珠分类随真实叶尺度恢复。
- **风相位**：family4 `/188`（A27）与 family5 `/384`（A26），以及对应的 wind-check CPU 镜像与测试；当前 core/merged 构建的 `wind-check` 全绿。
- **工具/护栏**：A34 `ForestStill` 风向长度守卫；A35 去除未使用 fwidth；A41 `visual-check.py` 叶 ROI `LEAF_REGIONS`/`leaf_metrics`/`leaves.csv`；新增 `tests/r52-leaf.test.mjs` 与 `tests/a27-palm-phase.test.mjs`。

**不在当前构建中的几何/密度改动**：A01 外层净空渐变、A04 棕榈羽片宽 LOD、A05 棕榈扇叶、A06 蕨类生长态、A07 兰花唇瓣、A08 树冠中脉、A09 LOD 密度 4.8→6.6、A10 崖岸 bench 抬根、A23 鸡蛋花单株色、A38 近林补冠、A39 崖岸生境叶型。它们保留在 `r52-leaf`，等待 wind 探针/扇区预算重新标定后再评估；综合分支的 check 失败证据在 [R52-AGENTS](R52-AGENTS.md)。

## 3. 画面证据（1280×720，同机位/同参数）

064 叶 ROI：

| | 目标 | build38 | 合并构建 |
|---|---:|---:|---:|
| P50 | 60.3 | 56.8 | **57.7** |
| P95 | 99.1 | 97.7 | **98.3** |
| separation | 38.8 | 40.8 | **40.6** |
| contrast | 12.94 | 14.32 | **14.27** |
| >70 | 36.05% | 31.15% | **32.51%** |
| >90 | 10.66% | 9.30% | **9.92%** |
| sat | 33.4 | 30.6 | **31.9** |
| meanRGB | (45.4,66.4,38.2) | (43.6,65.5,39.2) | **(44.8,66.4,38.5)** |

- **4K 叶**：P50 56.7→57.5、P95 101.2→102.1、contrast 11.04→11.06、sat 30.09→31.14、>90 11.39→12.24%。
- **夜景**：n1 mean 26.75→28.44、near-black 8.18→6.70%；n4 mean 26.96→28.43、near-black 24.35→20.24%；clip 保持 0。
- **静息全帧**：合并核心 vs build38 的 MAE 为 lens/1 0.86、lens/2 0.35、lens/3 0.77、lens/6 0.54、lens/9 0.00、lens/16 0.25；天空/海面未改，变化集中在叶片。
- **cutout 视觉一致性**：合并构建 vs core 的同机位 MAE 仅 0.001–0.036（cutout-free 光栅通道对静态画面像素可忽略）。
- 原始截图：`/tmp/caperain-r3/shots/{base38,core,merged}/`；候选 app 快照：`/tmp/caperain-r3/merged.app`。

## 4. check 与构建证据

- `bash mac/check.sh r52-merge` → `Checks complete for cr-744bf9c873fb4bdb`；`wind.txt` 结尾 `Wind check passed cr-744bf9c873fb4bdb`；`verified-build.txt` 记录源 fingerprint/构建输入。
- Proof 路径：`mac/Proof/cr-744bf9c873fb4bdb/r52-merge/`；完整日志见其中 `r52-merge-check.log`。
- 当前 `mac/Build` 与应用版本 `--version` = `cr-744bf9c873fb4bdb`。

## 5. 未做 / 限制

- **独立视觉 QA 未做**：没有新的 082/051/053/054/064 人工或独立 Agent 重评；R6 分数未重算，**不写验收通过/≥90**。
- **性能未复测**：当前构建仍包含主干的 cutout-free 路径，但 R52 材质/透光修正可能改变片段成本；`docs/CUTOUT-PERF.md` 的 `cr-ff0dfa049215fb75` 测数不能直接引用为当前构建的性能。
- **前台 60 FPS / M3 Max / 20 分钟持续漫游未测**；4K/night 仅做本页所列机位。
- **预装 `--smoke` 未跑**（构建使用 `CAPE_BUILD_SMOKE=0`）；`check.sh` 全绿与 tests 130 已覆盖本次构建的编译、检查与接口验证，但没有图形会话 smoke/20 分钟前台验证。
- **A22 冠层 AO**：温和接入使 064 越过现行卡（P50 60.1 / contrast 14.53 / >90 12.27%），未接线。
- **综合几何分支**的 check 失败需单独处理：wind-check 出现扇区 18 未刷新/far probe hit non-foliage，当前根因定位为几何改动与既有探针/扇区预算耦合；核心合入不代表综合几何分支可验收。
- 目标 `docs/TARGET-ANALYSIS.md` 的 fg_left/fg_right 旧目标行已按 03 图复测值校正说明；`fg_left` 已≈目标，不再做全局压蓝。
