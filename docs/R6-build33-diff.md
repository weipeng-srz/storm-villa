> **【20:2x 更新：build33 转回退候选（`4891999`/源 `779cb66`）；现最终=build38（R7，item 100），见 `R7-build38.md`/`ROUND50 §⑱`；build34s=前一版/直接回退，见 `R6-build34s-diff.md`/§⑯】**

# build33 vs build30 图像 diff 结论（`cr-d3469b9d6b4f51b8`）— 015 次级门控接线（Swift-only）

**采集**：2026-12-16 19:18:39–19:19:11（lead 启动）；`shots/build33/{lens,night,photo4k,extra,frozen}/`（`verified-build.txt=cr-d3469b9d6b4f51b8`）；`logs/build33/`；`reports/build33_compare.{json,md}`、`build33_after_metrics.json`。**版本**：= build30 视觉（shaders 同 b30）+ **015 次级门控接线（Swift-only）**；无新 R6 报告（R6 沿用 build30 = 71–72）。

## 0. 结论

- **无视觉回归；build33 视觉与 build30 实质逐像素一致**：118 张（lens 6 + night 2 + photo4k 1 + extra 9 + frozen 12×5+…）**全部 mean_abs = 0.000**；单像素 max ≤27（仅孤立点，**pct>8 = 0.000%**、pct>24 = 0.000%）；identical_px 99.98–100%（lens/3 max 27、lens/1 max 16、extra/poolRake max 15 为孤立 1–2 像素，属采集/量化噪声级，不构成画面变化）。
- **指标逐行一致**：`reports/build33_compare.md` 与 `reports/build30_compare.md` 在归一化 build id 后 **diff = 0 行**；`build33_after_metrics.json` 与 b30 一致。
- **R6 仍 = 71–72（70–72；取 71.5）；不验收/未达 90/含已知残余不变**。**建议：check33 绿 → 可切 build33（= b30 视觉 + 015 功能接线）；b30 留视觉基准/回退；b32/b31 历史；b28=71 回退；b26=70 次级**。015 的 Swift 功能行为不在视觉审查范围（由 check33/QA 验证）。

## 1. 关键指标（build33 = build30；target 82.18 口径）

| 项 | build30 | **build33** |
|---|---|---|
| v1 mean/p99/sat/std/p5 | 84.05/192.0/42.0/32.5/42.2 | **同（84.05/192.0/42.0/32.5/42.2）** |
| 064（PASS） | P50 57.4/P95 97.7/sep 40.3/contrast 14.31/>90 9.31%/sat 30.2/rgb (44.1,65.7,39.8) | **同（全卡 PASS）** |
| 056（PASS） | 90.8/141.4/873.9/10.10 | **同** |
| n1 / n4 | 26.75/8.17% / 26.94/24.47% | **同** |
| 海 Ocean v5 | Y 100.0/白 12.27（qa5）/c 13.14/sat 45.8/074 1.42·9.99 | **同** |
| sky b24 降蓝 / gap | 100.3/56.1 / gap 227.7 | **同** |
| 4K v1 / 4K 池 / 4K 环 | 84.11 / 93.1 / 359.2 | **同** |
| 095 / 051 / 082 / 081 / 053 / 054 | 1.83（≤2）/ FAIL / ring 345.8 / 56·7 / 155·2·109·14.27 / 12·558 | **同** |
| clip | 0 | **0** |

## 2. 说明

- `shots/build30/compare/` 为旧 compare 裁图目录（非采集组）；`shots/build33/` 无该目录属正常，不计入回归。
- 015 次级门控（Swift-only）在本次 6 机位+night 1,4+4K+extra 9+frozen 12 采集集内**无任何视觉副作用**；其交互/边界行为需 015 专项/功能测试覆盖。
- 若后续 build 以 b33 为基准继续：视觉回归对比请用 b33（= b30 视觉）。

---

## 3. qa5-light 交叉确认与源码指纹（19:2x）

- **qa5-light 18 张逐像素 diff 与我 118 张同结论**：mean 0.000、>2 级 0.00%、差异 ≤0.02% 像素（lens/1 101px、night/1 157px 等，均孤立点 max≤27）= 无可见回归；**指标全同 b30**：064 P50 57.4/P95 97.7/sep 40.3/c 14.31/satR 30.2/rgb (44.1,65.7,39.8)；056 90.8/141/874/白斑 2；038 129.8/520.0；057 78.9；海 Y 100.0/p95 175/lap 899/c 13.14/satR 45.8；sky Y 108.6/satR 59.6；rain 0.87%；night n1 26.75/8.17、n4 26.94/24.47；051 FAIL 同；053 155/2/109/gray 14.27；054 12/558/palm 11.49/846；082/081 同 b30 → **R6 仍 71–72，check33 绿可切**。
- **源码只读核对（b33 vs repo build30 `addc5f5`）**：**仅 4 个 Swift 文件不同**——`mac/Sources/{Capture,Forest,Renderer,Visibility}.swift`（015 次级门控接线）；**shaders 9 md5 全 = b30**、Models/Scene 无差异；`b12src` 现 Ocean 已回 **v5（0dab0db7 ✓）= b30 视觉**；app=`cr-d3469b9d6b4f51b8`。
- **切换建议**：切 build33 只需合 **4 Swift + docs + app**，**shaders 无需改**（与 `addc5f5` 同）；**b30 = 视觉基准/回退；b33 = b30 视觉 + 015 收尾**；**015 的 Swift 行为由 check33/wind/still/tests 覆盖**（qa5-light/A50 不覆盖功能语义；视觉/构建核对已完成）。

---

## 4. qa5-world 独立核验（19:2x；水/天气）

- **1280×720 lens 像素 diff：build33 vs build30 的 v1/v2/v3/v16 `mean|Δ| = 0.0000`（逐像素一致）**；build33 vs build32：v1 mean|Δ| = 0.1595（= v8+A20 差异）→ 独立证实 b33 = b30 视觉。
- 当前 `b12src`：Ocean 19:17 仍 **v5**（white (.900,.950,.990)）、Reflections 19:17 22594B（**A20 已撤回**）→ b33 = build30 视觉 + 015 Swift-only；**Ocean v8 未合**（若 b34 重收 v8 再按 v8 口径测 sea/074/077/053/095）。
- **水/天气数值全同 b30**：sea Y 99.8/std 34.7/p95 176.4/p99 202.6/sat 39.9/white 12.27/RGB (77.6,103.9,123.8)；Clouds B 134.8/gap .609/.346；095 1.83（4K 9.67）；053/054 44/840、y100–123=0；077 湿滩 146.2/34.8/207.7；082 201.5/284.3/182.0；081 322；n4 26.9/504/109.9/168.4；clip ≤0.013%；071 v1 .595/072 PASS；whole 84.1/32.5/192.0。
- **同意：无视觉/水天气回归 → R6 仍 71–72，可切 build33（b30 留视觉基准/回退）；水/天气无需重测；015 不在水/天气范围**；A47 以 build33（=b30 视觉）收尾。
