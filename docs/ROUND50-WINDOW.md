> **交付状态（21:30）**：最终候选=build38 `cr-8d2258d42f25e622`（R7/item 100；源 commit `cd19995`；=build34s+闪电事件统一来源）；**b34s=前一版/直接回退**（`3a31970`/源 `ade0290`）；回退候选=build33 `cr-d3469b9d6b4f51b8`（`4891999`/源 `779cb66`）；视觉基准=build30 `cr-ce02b83c3137e6d7`；b28 71 回退、b26 70 次级；**性能 clean A/B 仍仅针对 build20 `cr-c257d5d33ac19b57`（窗口3）**；build21–33 未测；build34 已有同窗口离屏快筛（`docs/R51-PERF.md`，非干净 A/B/非验收）；build38 未单独测，不继承 build20 数字；60 FPS 未达。

# 窗口3（Round 50）干净 A/B 报告 — verify-perf


> **状态：有效干净窗口（2026-12-16 16:46:04–16:51:57，DURATION=16，4 块 base→b12b→bF→base2）**
> 操作者：verify-perf（一人连跑；qa5-perf 只读观察 + 独立复算）；lead 冻结窗口、不启动 build/check/capture。
> **clean A/B 结论仅针对 build20 `cr-c257d5d33ac19b57`**；之后 build21（仅 Botany/Reflections/Film 3 shader 调参，为修 064/饱和）**性能未测，不得推断为已测**。

## 1. 每块 app / 工具 / 路径（实测）

| 块 | app 路径 | build id | 可执行 sha256（前16） | 测量工具 |
|---|---|---|---|---|
| base（16:46:04–16:47:29） | `/tmp/caperain-e2e/mac/Build/岬雨.app` | `cr-35c1d8af93d76b79` | `7cce2bc67ae4793e` | `verify-perf/bin-base/measure` |
| b12b（16:47:29–16:48:59） | `/tmp/caperain-opt/verify-perf/root-b12/mac/Build/岬雨.app` | `cr-6915e052a926f573` | `b33ce69463e62eb2` | `verify-perf/bin-b11/measure` |
| bF（16:48:59–16:50:31） | `/tmp/caperain-opt/final-apps/build20.app` | `cr-c257d5d33ac19b57` | `69363512ca92ff13` | `verify-perf/bin-b11/measure` |
| base2（16:50:31–16:51:57） | `/tmp/caperain-e2e/mac/Build/岬雨.app` | `cr-35c1d8af93d76b79` | `7cce2bc67ae4793e` | `verify-perf/bin-base/measure` |

- 工具哈希：`bin-base/measure` `a13c0cd3680af68dfc0d8aa3f3a7280fb6488310c5d69925a7d4ffce15013e85`；`bin-b11/measure` `758a18a40fb15aa401cfc663f84d08e4960d1b3680ef7021f89ec679b8d5ea17`；`bin-b11/pass/pass-check` `238ac49e2381c1e8e31c32ffce9b08f19b5f61d1965f8ddddf78d20240955bba`；`perf-check.swift` `1b2853773d2fdb2694e1db561fa4e64d90d4b47bfd92164a97adfa41d88d68cc`；`pass-check.swift` `8f514921e7503ec2d2a66902f5c4f65378efd1212b1fec36042353c3e1040ac8`。
- 口径：`VIEWS=1,2,3,6 WARMUP=2 DURATION=16 W=1920 H=1080`；q2 LEVEL=2 SCALE=1；q1 LEVEL=1 SCALE=1；q0 LEVEL=0 SCALE=1；FX LEVEL=0 SCALE=0.6666666667（1280×720→1920×1080）。`RAIN=1 WIND=0.92 DAYLIGHT=1 LIGHT=1 EV=1`。
- 输出：`/tmp/caperain-opt/final-win/round50/{base,b12b,bF,base2}/<tier>-default/{perf.json,frames.csv,perf.md,meta.json}`；日志 `round50/window.log`、`driver.log`。

## 2. 有效性 / 污染证据

- **16 次 preflight（每档前）全部 `heavy=0`**；`WindowServer 0.9–1.9%`、`avconferenced 0.3–1.3%`、`VTEncoder 0.0%`、`/tmp free 11GiB`、`load1 2.0–3.8`（纯滞后；无重进程）。窗口期间无 build/check/capture/编译；qa5 只读观察未发现重进程。
- **基线与基线2 漂移（`DRIFT_RESULT=OK`）**：
  - q2：6.36/156.1 → 6.53/151.9（FPS **+2.7%**，GPU −2.7%）
  - q1：15.37/64.2 → 15.58/63.4（**+1.4%**，−1.3%）
  - q0：19.12/51.4 → 18.82/52.0（**−1.6%**，+1.1%）
  - FX：26.79/36.3 → 27.21/36.1（**+1.6%**，−0.7%）
  - 均 |ΔFPS|≤2.7%<5% → 窗口稳定；基线与 13:49 窗口2 base（6.63/15.54/19.31/27.28）相差 −1~−4%，相互印证。
- 日志小 bug（不影响数据）：`window.log` 的 `load=` 由 `awk '{print $1}'` 取到 `{`（正确为 `$2`）；本文件 load 值取自 `sysctl -n vm.loadavg` 的第二字段；脚本已修，后续窗口生效。
- 背景说明：本窗口 `avconferenced/VTEncoder/WindowServer` ≈0–2%（与 13:45–14:30 的 20–40% 不同），故这是**比窗口1/2 更干净**的窗口；build20 数据有效。`new-*` 20:01–20:03 窗口3 前无其他测量。
- 污染/无效目录（历史，已隔离）：`*-b11-contaminated-1430`、`*-b12-contaminated-1451`、`*-contaminated-1345`、`*contaminated-1451`。本文件仅引用 `round50/`。

## 3. 主结果（DURATION=16；FPS 由 1000/mean(wall) 复核，1%Low k=ceil(n/100)）

| 块 | 档 | frames | FPS | GPU mean ms | P50 | P95 | P99 | 1%Low all (n) | 1%Low drop1 (n) | CPU ms | refit M | tris M | draws |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| base | q2 | 104 | 6.36 | 156.08 | 151.6 | 178.7 | 181.7 | 5.45 (104) | 5.40 (100) | 0.97 | 22.63 | 8.80 | 257 |
| base | q1 | 248 | 15.37 | 64.24 | 62.3 | 81.8 | 84.1 | 11.77 (248) | 11.77 (244) | 0.67 | 3.66 | 7.88 | 212 |
| base | q0 | 309 | 19.12 | 51.42 | 49.3 | 67.2 | 69.2 | 14.21 (309) | 14.21 (305) | 0.56 | 3.53 | 7.86 | 205 |
| base | FX | 431 | 26.79 | 36.34 | 34.2 | 51.2 | 53.4 | 18.27 (431) | 18.27 (427) | 0.80 | 3.29 | 7.98 | 199 |
| base2 | q2 | 107 | 6.53 | 151.91 | 143.9 | 173.5 | 183.0 | 5.41 (107) | 5.41 (103) | 1.12 | 22.63 | 8.69 | 249 |
| base2 | q1 | 252 | 15.58 | 63.42 | 62.2 | 80.9 | 83.4 | 11.87 (252) | 11.88 (248) | 0.63 | 3.70 | 7.82 | 210 |
| base2 | q0 | 304 | 18.82 | 52.00 | 49.6 | 67.1 | 68.7 | 13.35 (304) | 12.99 (300) | 0.68 | 3.59 | 7.84 | 207 |
| base2 | FX | 438 | 27.21 | 36.08 | 33.8 | 50.1 | 52.7 | 18.75 (438) | 18.75 (434) | 0.57 | 3.30 | 7.95 | 197 |
| b12b | q2 | 133 | 8.22 | 118.96 | 113.5 | 147.5 | 153.4 | 6.12 (133) | 6.54 (129) | 2.53 | 6.04 | 7.43 | 362 |
| b12b | q1 | 182 | 11.25 | 86.51 | 85.4 | 114.5 | 120.6 | 7.72 (182) | 8.29 (178) | 2.10 | 3.32 | 6.87 | 285 |
| b12b | q0 | 218 | 13.49 | 71.83 | 75.3 | 97.6 | 103.8 | 8.93 (218) | 9.70 (214) | 1.91 | 3.35 | 6.62 | 255 |
| b12b | FX | 313 | 19.45 | 49.32 | 49.9 | 68.6 | 72.3 | 12.19 (313) | 13.76 (309) | 1.81 | 3.23 | 6.51 | 216 |
| **bF** | **q2** | 131 | **8.06** | **121.17** | 113.1 | 154.6 | 157.9 | 5.85 (131) | 6.34 (127) | 2.76 | 6.06 | 7.51 | 381 |
| **bF** | **q1** | 178 | **11.00** | **88.54** | 87.5 | 117.7 | 126.1 | 7.23 (178) | 8.00 (174) | 2.12 | 3.35 | 6.86 | 287 |
| **bF** | **q0** | 213 | **13.21** | **73.46** | 75.8 | 101.7 | 106.2 | 8.80 (213) | 9.41 (209) | 1.93 | 3.36 | 6.61 | 260 |
| **bF** | **FX** | 304 | **18.87** | **50.82** | 52.3 | 72.3 | 75.9 | 11.77 (304) | 13.10 (300) | 1.90 | 3.27 | 6.48 | 221 |

- **1% Low 口径**：全部档 n≥100（本窗最长 16s/机位），all-frame 与 drop1（去每机位首帧）均可报；两口径差异小（切镜首帧已因 resync 修复不再尖峰，bF 最大帧仅 P99 75.9–157.9ms，无 300ms 级尖峰）。q2 帧数 131（k=2）。
- base→bF（base/base2 均值）delta：**q2 +25.1% FPS / −21.3% GPU**；**q1 −28.9% / +38.7%**；**q0 −30.4% / +42.1%**；**FX −30.1% / +40.3%**。
- b12b（base/base2 均值）：q2 +27.5%/−22.7%；q1 −27.3%/+35.6%；q0 −28.9%/+38.9%；FX −28.0%/+36.2%。
- **bF vs b12b**：q2 −1.9%/+1.9%；q1 −2.2%/+2.3%；q0 −2.1%/+2.3%；FX −3.0%/+3.0% → 在漂移量级内，基本持平/略慢。
- 对比 build8（cull ON，窗口2，13:49 base）：build8 q2 +24%/−21%，q1/q0/FX −26/−29/−28%；**build20（cull OFF + 新 bake + Ocean/Clouds/Rain/Reflections）低档回退仍 −29~−30%，未改善**；q2 收益保持 +25%。
- CPU：bF 2.76/2.12/1.93/1.90 ms vs base 0.97/0.67/0.56/0.80（+1.1~1.8ms，约 2.4–3.5×）；draws：bF 381/287/260/221 vs base 257/212/206/199（+124/+75/+54/+22，仍显著高于 base；v2/v6 集中）；tris：bF 7.51/6.86/6.61/6.48M vs base 8.80/7.88/7.86/7.98M（低 13–19%）；refit：q2 6.06M vs 22.63M，低档 3.35/3.36/3.27 vs 3.66/3.53/3.29（更低/持平）。

## 4. 逐机位（bF vs base，GPU ms / tris M / draws / refit M）

| 档 | 机位 | bF GPU | base GPU | ΔGPU | bF tris / base | bF draws / base | bF refit / base |
|---|---|---:|---:|---:|---|---|---|
| q2 | 1 露台 | 146.8 | 170.5 | −23.7 | 12.16 / 13.69 | 432 / 260 | 5.70 / 22.63 |
| q2 | 2 泳池 | 108.1 | 147.4 | −39.2 | 7.44 / 8.63 | 468 / 286 | 5.28 / 22.63 |
| q2 | 3 步道 | 100.3 | 139.1 | −38.8 | 1.60 / 1.79 | 200 / 140 | 7.72 / 22.63 |
| q2 | 6 客厅 | 143.0 | 171.9 | −29.0 | 11.55 / 12.56 | 479 / 363 | 5.04 / 22.63 |
| q1 | 1 | 112.7 | 80.1 | **+32.6** | 11.27 / 12.43 | 300 / 285 | 3.22 / 4.24 |
| q1 | 2 | 82.4 | 56.0 | **+26.4** | 6.76 / 6.67 | 354 / 184 | 3.26 / 3.53 |
| q1 | 3 | 69.2 | 68.5 | +0.7 | 1.39 / 1.39 | 136 / 86 | 5.33 / 7.69 |
| q1 | 6 | 103.1 | 57.7 | **+45.4** | 11.11 / 11.28 | 419 / 295 | 0.62 / 0.00 |
| q0 | 1 | 97.0 | 65.7 | **+31.3** | 11.13 / 12.28 | 282 / 283 | 3.21 / 4.24 |
| q0 | 2 | 71.4 | 47.0 | **+24.4** | 6.54 / 6.51 | 318 / 176 | 3.29 / 3.53 |
| q0 | 3 | 56.0 | 57.4 | −1.4 | 1.30 / 1.32 | 114 / 77 | 5.30 / 7.70 |
| q0 | 6 | 82.2 | 41.8 | **+40.5** | 10.85 / 11.01 | 393 / 273 | 0.61 / 0.00 |
| FX | 1 | 68.5 | 49.3 | **+19.2** | 10.75 / 12.25 | 221 / 277 | 3.20 / 4.24 |
| FX | 2 | 51.7 | 33.8 | **+17.9** | 6.21 / 6.38 | 259 / 167 | 3.25 / 3.53 |
| FX | 3 | 39.8 | 45.5 | **−5.7** | 1.20 / 1.26 | 86 / 72 | 5.28 / 7.72 |
| FX | 6 | 51.1 | 26.0 | **+25.1** | 10.53 / 10.85 | 361 / 258 | 0.63 / 0.00 |

- **v3 临海步道持平/略好；v1/v2/v6 低档 +17.9~+45.4ms**（上表为**全帧均值**口径，与本报告 §3 主表一致）。**去首帧中位（稳态）口径同样成立且更强**：q0/v1 bF **95.9ms**（draws **212**、tris 10.64M）vs base **65.4ms**（draws **282**、tris 12.21M）→ **draws 反而更少仍 +30.5ms**；q1/v1 111.5 vs 80.1（+31.5，draws 212 vs 282）；v2 q0 71.6 vs 46.7（+24.9，draws 306 vs 131）；v6 q0 82.8 vs 41.3（+41.5，draws 394 vs 227）；v3 q0 55.8 vs 57.4（−1.7）。→ **draws 数不是 v1 主因，v2/v6 的 draws 增量（+175/+167）也不足以解释 +25~+42ms；非几何（tris 更低）、非 refit**。q2 因 refit 22.63→5–7.7M 而各机位 −24~−39ms。

## 4b. 内存 / 启动 / 切镜首帧（本窗口附带数据；q2 档）

- **内存（q2，telemetry 峰值）**：bF metalSampledPeak **4.491GiB** vs base 4.200GiB（**+291MiB**）；physicalFootprintPeak **5.225GiB** vs 4.902GiB（**+323MiB**）；residentPeak **2.163GiB** vs 1.871GiB（**+292MiB**）→ build20 内存较 base 上升约 +6%（物理/Metal）/+16%（常驻）；与 ad375f2 时（+40–50MiB）相比，batch2/bake/019/新资源使内存开销明显增加；需纳入验收（16GB 机器仍安全，但 8GB 不可测）。
- **启动（q2 冷启动首跑）**：bF `rendererInitMs` 4500ms vs base 23ms（冷 shader 编译/缓存；非冷启应低，build20 warm 未复测）；`worldLoadMs` 4042 vs 3809ms（+233ms）；`timeToFirstFrameMs` 8896 vs 4071ms（+4.8s，含冷编译）。`firstGpuMs` 263 vs 202ms。
- **切镜首帧**：bF **v1 首帧 GPU 超稳态 +27.8~38.9ms**（q2 +36.3、q1 +30.4、q0 +27.8、FX +38.9），v2/v3/v6 为 −4~+12ms；base v1 仅 +1.0~+4.6ms。resync 修复后首帧为 near+budget 而非全量 22.5M，但仍高于稳态；DURATION=16 下对 FPS 影响 <0.5%，对 P99 有轻微贡献（无 300ms 级尖峰）。
- **1%Low k 值**：all-frame k=ceil(n/100)：q2 131→k=2、q1 178→2、q0 213→3、FX 304→4；drop1：q2 127→2、q1 174→2、q0 209→3、FX 300→3。base2 q0 drop1 n=300 k=3（12.99）vs all k=4（13.35）。

## 5. 结论

1. **窗口有效**：16 次 preflight heavy=0；ws/avconf/vt ≈0–2%；base→base2 漂移 ≤2.7%（OK）；与 13:49 base 一致（−1~−4%）。
2. **build20 `cr-c257d5d33ac19b57` 性能**：q2 **+25.1%/−21.3%**（真实收益；refit 22.63→6.06M）；**低档 q1/q0/FX 仍 −28.9%/−30.4%/−30.1% FPS，GPU +38.7%/+42.1%/+40.3%** → **不达标**。b12b 与 build20 基本持平（差 −2~−3%，在漂移量级）；cull 默认关 + 新 bake（tris −13~19%）+ Ocean/Clouds/Rain/Reflections 未改善低档。
3. **低档回退性质（干净窗口确证）**：非几何（tris 降、refit 降/持平）、非 draw 数主导（**去首帧中位：v1 q0 draws 212 vs 282 更少仍 +30.5ms**）；**v3 持平、v1/v2/v6 +18–45ms** → v1/v2/v6 特有的每像素/固定阶段成本（候选：batch2 新 shader 批 House/Light/Transport/Film/Surfaces、046/048 room-bounds/cove、023 房间筛选、Transport/Film 采样、Clouds/Ocean/Reflections；需 pass 阶段或 shader 回退 A/B 定位）。draws（全帧均值 +22~+124，v2/v6 集中）与 CPU（+1.1~1.8ms）是次级回退，需一并修；内存 +~300MiB、冷启动 TTFF +4.8s 亦需纳入。
4. **口径**：本文件 clean A/B 仅针对 **build20 `cr-c257d5d33ac19b57`**；**build21 `cr-65024acc3b85a6fb`**（`final-apps/build21.app`，16:54；仅 Botany/Reflections/Film 3 shader 调参修 064/饱和）与 **build21–33** 性能未测（build34 仅 `docs/R51-PERF.md` 离屏快筛、非干净 A/B/非验收；b34s 前一版/直接回退；b33 回退；b30 视觉基准；b28 回退；b26 次级）；**build38 未单独测**，不得用 build20 数字代替——**build21 的 `check.sh` 已绿（`b21-check.log` 16:58：`Checks complete for cr-65024acc3b85a6fb`、`Wind check passed`、`CHECK_EXIT=0`）**，即 build21 是“check 通过的未测性能候选”；build20 的 `check.sh` 在本窗口时未绿（b19 check 因并发 check 冲突失败；build20 check 于窗口后跑），需补绿后验收。qa5 A49 独立复算（`FINDINGS-round50-window.md` + `out/window3-recompute.*`）逐项吻合；已采纳其两点小注（逐机位口径、load 日志 bug）。
5. **待补（建议）**：① build20 `pass q0/q1/fx`（counter；90s 干净窗口）直接定位 +18–45ms 阶段；② shader 回退 A/B（House/Light/Transport/Film vs batch2 原版）或 `CAPE_*` 开关；③ `FRAMES=400 SETTLE=24` 稳态（1% Low 已有 n≥100 的 default 值）；④ paired/wind/成本拟合/walkbench；⑤ build21 性能；⑥ 视觉 P0（cull off 后亮度）确认；⑦ build20 全量 check + commit。

## 6. 证据

- 主数据：`/tmp/caperain-opt/final-win/round50/{base,b12b,bF,base2}/<tier>-default/`（`perf.json`、`frames.csv`、`meta.json`、`perf.md`）。
- 日志：`/tmp/caperain-opt/final-win/round50/window.log`（16 条 PREFLIGHT、BLOCK、DRIFT、ROUND50 DONE）、`driver.log`。
- 脚本：`/tmp/caperain-opt/verify-perf/scripts/run-round50.sh`（窗口执行）、`run-perf.sh`、`build-tools.sh`。
- 报告：`/tmp/caperain-opt/verify-perf/FINAL.md`（§14 引用本文件）；副本 `/tmp/caperain-opt/ROUND50-WINDOW.md`。
