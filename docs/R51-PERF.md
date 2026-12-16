# ROUND51 性能快筛：build30 → build34（M4 10 核实机，离屏）

> 本轮唯一新增性能数据：2026-12-16 20:23–20:36 CST，在 **Apple M4 10 核 CPU / 10 核 GPU / 16 GB / macOS 27.0.1** 的 Mac mini 上，同一会话、同一机器、交错读取 A/B 两次构建。**不是 M3 Max 40 核 / 64 GB 的结果；不是 60 FPS 验收；不是前台呈现测速。** ROUND50 的窗口 3（build20）仍只作历史；build21–33 仍无测量。

## 1. 被测对象与边界

| | A | B |
|---|---|---|
| 构建 | build30 `cr-ce02b83c3137e6d7` | build34 `cr-9f615dabb8d66519`（最终交付候选） |
| 源 | `addc5f5`（工作区 `0ba9d0d`，build30 视觉基准） | `ade0290`（=build33 + a01 镜像叶绕序 / a07 2F 灯格 y 分离 / a08 守卫 / a11 lounge cache inset） |
| 应用 | `/tmp/caperain-opt/final-apps/build30.app` 的隔离快照 | `mac/Build/岬雨.app` |
| 差异包含 | — | 含 20:xx 另一并行工作已合入的 **015 次级门控**；因此 A→B 不是单一改动归因 |

- A 的源/应用在 `/tmp/caperain-r2/A-src/` 独立目录中，`fingerprint.mjs verify` 为 `cr-ce02b83c3137e6d7`；B 在 repo 中，verify 为 `cr-9f615dabb8d66519`。两者均经过 `benchmark.sh` 的签名/指纹/版本前置验证。
- A 的 38 张 1080p 截图与 B 的 38 张 1080p 截图由同一 `review.sh` 路径生成，均带 `verified-build.txt`。B 的 1080p 证据在并发整理中被移出 `mac/Proof`，现存 `/tmp/caperain-opt/round50/r51/r51-B1080-*`。
- 本轮 **未改** 海洋、天空、Film、Water、Rain、House 等着色器；因此 064/海/sky/glass 等项的视觉对比只验证“无回归”，不得把其中微小差异解释成这些领域的改善。

## 2. 命令与方法（可复现）

```bash
# A：在 /tmp/caperain-r2/A-src 内；B：在仓库根目录内
export PATH="/Users/liupengbin/.dsh/dsh-runtimes/dsh-primary-runtime/dependencies/node/bin:$PATH"
W=1920 H=1080 LEVEL=2 SCALE=1 VIEWS=1,2,3,6 WARMUP=4 WARMUP_PER_VIEW=2 DURATION=32 \
  bash mac/benchmark.sh performance r51f-A-q2
W=1920 H=1080 LEVEL=2 SCALE=1 VIEWS=1,2,3,6 WARMUP=4 WARMUP_PER_VIEW=2 DURATION=32 \
  bash mac/benchmark.sh performance r51f-B-q2
# 另有 LEVEL=1 / LEVEL=0（SCALE=1）和 LEVEL=1 SCALE=0.75（MetalFX 均衡）
```

- 4 个离屏机位（1、2、3、6），**每个配置总计测量 32 秒**（不是每机位 32 秒）；开始前预热 4 秒，每个机位切镜后再预热 2 秒；预热帧不计入统计。`DURATION=32` 是本机 60 FPS 验收的**快速筛查**，不是每机位 30 秒的正式测量。
- 固定 1920×1080 输出，内部尺寸为 1920×1080（SCALE=1）或 1440×810（SCALE=0.75，MetalFX 均衡）。同步 `waitUntilCompleted`；不含窗口合成、输入、音频与菜单。
- 同一对配置按 A→B 顺序背靠背执行；没有对每次机位单独做 ABBA 重复。因此只能报告该次同窗口比较，不能消除 1% Low 的短样本波动。
- 原始数据：`/tmp/caperain-r2/perf-final/{A,B}/{q2,q1,q0,q1fx}/perf.json`、`frames.csv`、`meta.json`（A 的原始副本来自 `/tmp/caperain-r2/A-src/mac/Proof/cr-ce02b83c3137e6d7/r51f-A-*`；B 的原始数据来自 `/tmp/caperain-opt/round50/r51/r51f-B-q2`、`/tmp/caperain-opt/round50/r51f/r51f-B-q1fx`、`/tmp/caperain-opt/r51f-proof-raw/r51f-B-q{0,1}`）。

## 3. 结果（同机、同窗口、离屏）

| 档位 / 路径 | A FPS | B FPS | ΔFPS | A 1% Low | B 1% Low | A GPU ms（均值 / P99） | B GPU ms（均值 / P99） | A 呈现墙钟 P99 | B 呈现墙钟 P99 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 极致光追 · 原生 1080p（q2） | 8.352 | 8.340 | −0.14% | 6.335 | 5.899 | 117.8 / 155.0 | 117.8 / 165.3 | 157.5 ms | 168.5 ms |
| 高画质 · 原生 1080p（q1） | 6.761 | 7.295 | **+7.90%** | 4.200 | 4.662 | 142.3 / 199.1 | 131.2 / 195.0 | 217.7 ms | 200.3 ms |
| 流畅 · 原生 1080p（q0） | 9.232 | 9.498 | +2.88% | 5.957 | 5.921 | 105.1 / 157.6 | 102.2 / 160.1 | 162.0 ms | 166.3 ms |
| 高画质 · MetalFX 0.75×（内部 1440×810） | 9.804 | 9.933 | +1.31% | 6.768 | 6.969 | 99.4 / 144.3 | 98.3 / 139.3 | 147.2 ms | 141.8 ms |

- 帧数：q2 A/B=269/268；q1=218/235；q0=298/307；q1fx=317/320。CPU 每帧均值 1.7–2.4 ms；GPU 是主瓶颈。`meta.json` 记录 `lowPowerMode=false`、`thermalStateAtStart/End=0`，4 项均为 M4 10 核 GPU。离屏 `presentedTime` 为零，表中的“呈现墙钟 P99”只是等待命令缓冲完成的墙钟分位，**不是** 20 分钟前台呈现结果的 P99。
- 1% Low 的样本很少（约 2–4 帧），按项目口径为最慢 `ceil(N×1%)` 帧的平均毫秒倒数；仅供筛查，不应拿 q2 单次 1% Low 的 −6.9% 作显卡性能结论。A 的 q2 1% Low 6.335 与 B 的 5.899 落在短样本抖动范围，B 的 q2 没有可测收益。
- 唯一较大的方向性变化是 q1 +7.9%（GPU −7.8%），但本轮同时合入了 015 次级门控，且为单次背靠背；**不能把它归因于 a07 灯格或写成已实现的优化收益**。其余档位差异 ≤3%，与运行噪声同量级。

## 4. 结论（严格区分“测到”与“验收”）

1. **60 FPS 未达到，且差距不是 10% 量级。** 本轮最快的离屏组合（q1 + MetalFX 0.75×）也只有 9.93 FPS，1% Low 6.97 FPS；GPU 均值约 98 ms。不能用这组数据支持“稳定 60 FPS”。
2. **没有证据表明 build34 相对 build30 出现新的性能回退。** 四个配置都在同一会话内持平或小幅向上；q2 基本持平，GPU 均值相同。q1 的 +7.9% 仍需在更安静的 M3 Max 正式窗口中复测。
3. **不是 20 分钟前台验收。** 本机未运行 20 分钟完整前台漫游、真实 16:9 drawable、HUD、输入、声场、完整音频和热稳定；`mac/Proof`/本报告均不含 `present` 的 `summary.json`/`frames.csv`。`present-check` 在本机历史上不可用（无稳定窗口呈现），本轮也未重试。
4. **不是 M3 Max 结果，也不能互推。** 目标机为 M3 Max（40 核 GPU、64 GB）时没有得到任何新数据；本机只有 M4 10 核 / 16 GB。build21–33 仍无测量。
5. **可复核的范围**：只用同机、同窗口、同命令下的离屏快速筛查，支持“build34 与 build30 在这个短测中持平或略快”；不支持“达到 60 FPS”“低档已修复”或“整体验收通过”。

## 5. 测量环境与干扰（如实记录）

- 20:23–20:36 CST，机器空闲度高于 19:57 的探索轮；启动时 load average 约 3.36。后台仍有 WindowServer、屏幕共享、DeepSeek Harness GUI 等系统/桌面负载；更早时段 `coreaudiod` 曾占用约 189% CPU（同一台机器的系统负载，未由本轮构建拉高）。**没有形成专用、完全静默的测量窗口**，因此绝对值偏保守，A/B 比值仅能作方向性证据。
- 19:57–20:11 的探索轮（A 与 real-node build34 `cr-a25d82122be764f4`）在更高的系统负载下进行，出现 B q1fx −40% 的离群；改用 shim 重烘的最终 build34 后同位置复测为 +1.3%，且 load 正常化后该离群不再出现。探索轮不计入结论，只作为负载敏感性的反例保留在 `/tmp/caperain-r2/perf-AB.log`。
- 本轮未修改系统刷新率、电源模式、屏幕分辨率或 GPU 时钟；没有关闭用户进程。测量期间没有其他 CapeRain 进程运行；构建/检查/50 个只读 Agent 已在本轮计时前停止（其报告与代码读取不占 GPU）。
- 构建运行时：real-node build34（`cr-a25d…`）的几何/顶点数与本机默认 shim 构建不同（canopy 96210 vs 96250），因此 real-node 数据不采用为最终值；最终 build34 是 shim 重烘的 `cr-9f615…`，已 adopted。

## 6. 下一步（最小实验，按成本排序）

1. **干净 M3 Max 窗口**：本机与目标机不可互推。先在 M3 Max 40 核 / 64 GB 上按 ROUND50 第 8 节命令重测 q0/q1/q2/q1fx；每个重要档位至少一个机位 30 秒，q2 冷热交替，记录前台 `presentedTime`，再谈 60 FPS。
2. **本机正式窗口**：若必须用本机，先解决/避开 `coreaudiod` 等后台负载，至少做 A/B 各 2 次 ABBA、逐机位 30 秒、`passes` 12 阶段拆分和 `CAPE_FRAME_STATS=1` 20 分钟；保持同一 App 构建与同一 Node pin。
3. **性能归因**：在 build34 上分别用 `CAPE_NO_SECONDARY_CULL=1` 与默认、以及 A 的 015/灯格两条路径做同构建 paired 对照；不能把本轮 q1 的 +7.9% 直接归因给灯格改变。
4. **待修低档根因**：A30/A41/A32 的审计列出了 015 在真实机位几乎不跳过、q0 全屏每像素成本、Transport 每 ray 成本、TLAS 每帧重建等候选；先修 031/032 的前置与工具编译，再决定是否值得接线，不要以删除画面内容换帧率。

## 7. 证据文件索引

| 内容 | 路径 |
|---|---|
| A 的 4 组 perf 原始目录 | `/tmp/caperain-r2/perf-final/A/{q0,q1,q2,q1fx}/` |
| B 的 4 组 perf 原始目录 | `/tmp/caperain-r2/perf-final/B/{q0,q1,q2,q1fx}/` |
| A/B 1080p 截图对照页 | `/tmp/caperain-r2/compare-1080/index.html`（38 对原图 + 拖动滑块） |
| 对照统计 | `/tmp/caperain-r2/compare-1080/summary.json` |
| A/B 1080p 原图 | `/tmp/caperain-r2/compare-1080/A/`、`/tmp/caperain-r2/compare-1080/B/` |
| A 的 1080p 原始采集 | `/tmp/caperain-r2/A-src/mac/Proof/cr-ce02b83c3137e6d7/r51-A-*` |
| B 的 1080p 原始采集 | `/tmp/caperain-opt/round50/r51/r51-B1080-*`（并发整理后移出 repo Proof；`verified-build.txt` 仍为 `cr-9f615dabb8d66519`） |
| 首次探索轮（受负载影响，不采用） | `/tmp/caperain-r2/perf-AB.log` |
| 最终轮日志 | `/tmp/caperain-r2/perf-final-AB.log` |

> **R7/build38 注（21:30）**：R51-PERF 的离屏快筛属 **build34**（8–10 FPS，远未达 60 FPS）；**build38 仅加 item 100（静态同 build34s、闪电帧才走新路径），未单独测**；正式性能口径仍=窗口3 build20 有效 A/B + R51 build34 离屏快筛；b21–33 未测；60 FPS 未达。
