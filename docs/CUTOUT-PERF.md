# 叶片 cutout-free 光栅通道：ROUND52 性能实测

> **结论（2026-12-16，Apple M4 10 核 GPU / 16 GB，macOS 27.0.1）**：在不改变分辨率、采样数、阴影/反射/间接光预算、几何三角形或可见材质的前提下，把满足“永不触发 fragment discard”的叶片三角形拆到一条无 discard 的光栅通道，其余三角形仍走原通道。M4 1080p 离屏 q2 的 A/B/A 平均帧率从最好基线 **9.12 FPS 提升到 10.16 FPS（+11.3%）**，GPU 均值 **107.6 → 96.8 ms（−10.1%）**；q1 从 11.41 → 14.11 FPS（+23.7%），q0 从 14.75 → 17.20 FPS（+16.7%），q1+MetalFX 从 17.18 → 19.23 FPS（+11.9%）。**仍未达到 60 FPS，仍不是前台窗口 20 分钟验收，也不代表视觉目标验收。**

## 1. 基线、候选与证据

- **A（基线）**：`build38` / `cr-8d2258d42f25e622`，源 `26f984d`，`mac/Build` 在构建前的既有包。
- **B（候选）**：`cr-ff0dfa049215fb75`，源为 `b249208`（主仓 `12d9bb1` + `b249208`；实现提交也复现在 `r52-perf` 分支）。场景几何保持 **17,664,092 顶点 / 21,906,969 三角形 / 313 灯 / 27,356 雨接触点**。
- **采集条件**：M4 10 核 CPU/GPU、16 GB、macOS 27.0.1；1920×1080 原生渲染；机位 1 观景露台、2 无边泳池、3 临海步道、6 听雨客厅；每档 A→B→A 顺序各 32 s，机位预热 4 s、每机位额外预热 2 s，离屏同步 `perf-check`。这是**同机相邻测量**，不是 M3 Max、4K、8K 或前台窗口测速。
- **原始证据**：`/tmp/caperain-r52` 下的 `final-r52f-*.log`、两棵独立源码树的 `mac/Proof/<构建号>/r52f-*`，以及汇总 `summary.json`。仓库内 `mac/Proof/cr-ff0dfa049215fb75/` 保存了 check 证明、`cutout-perf-summary.json` 与 `cutout-visual.json`（其中 `r52-leaf-checks-final/` 为最终构建的 15 个检查文件；采集时的原始图片与日志仍在 `/tmp/caperain-r52`）。基线、候选源码树分开，比较不共享构建产物。

### 1.1 最终 A/B/A 结果

| 档位 | A FPS | B FPS | A2 FPS | B 相对 A2 | B GPU ms | A2 GPU ms | 1% Low A2 → B |
|---|---:|---:|---:|---:|---:|---:|---:|
| q2 极致 | 8.448 | 10.157 | 9.124 | **+11.3%** | 96.75 | 107.64 | 6.92 → 7.65 |
| q1 高 | 11.083 | 14.105 | 11.405 | **+23.7%** | 69.20 | 85.71 | 4.99 → 10.74 |
| q0 流畅 | 13.896 | 17.203 | 14.746 | **+16.7%** | 56.64 | 66.22 | 10.53 → 13.01 |
| q1 + MetalFX 0.75× | 17.196 | 19.226 | 17.182 | **+11.9%** | 50.54 | 56.74 | 12.69 → 14.62 |

表中“B 相对 A2”采用更好的重复基线（更保守）。q2 的首次 A 运行受系统负载影响（P95 178.5 ms，明显高于 A2 的 133.2 ms），所以同时保留三次原值；B 的 P95/P99 也低于 A2（q2 P99 137.1 → 125.7 ms）。q1 的 A/A2 两次基线一致（11.08/11.41 FPS），B 的 14.11 FPS 与 10.74 FPS 的 1% Low 是可重复的相邻测量结果，不是由一次异常基线造成。

早先在“证明已计算、尚未烘焙进包”的同一渲染实现上还做过一次 q2 A/B/A（9.136 / 9.086 → 10.05 FPS），方向与幅度和本表一致。该临时版本的启动开销来自运行时构建证明，已在最终 B 中移到 bake，见 §3。

### 1.2 逐机位（q2，A2 → B）

| 机位 | A2 FPS | B FPS | 变化 |
|---|---:|---:|---:|
| 1 观景露台 | 7.59 | 8.56 | +12.7% |
| 2 无边泳池 | 10.30 | 11.83 | +14.9% |
| 3 临海步道 | 10.74 | 11.51 | +7.2% |
| 6 听雨客厅 | 7.88 | 8.72 | +10.7% |

## 2. 为什么改这里

叶片材质在缺口、撕裂、残存 atlas-alpha 和花园翼开口处使用 `discard_fragment()`。Metal/Apple TBDR 对含 discard 的片元程序不能像纯不透明片元那样安全地提前删除被遮挡的片元，叶片之间的重叠会产生重复着色。作为诊断，只删除所有 `discard_fragment()` 调用（**仅用于定位，不进入交付**）在同一 q2 采集里把 GPU 均值从约 107.8 ms 降到 90.2 ms（约 −16%）。这证明瓶颈不是几何、灯光或采样预算，而是 discard 让光栅通道失去了遮挡剔除收益。

本轮没有删除任何 cutout，也没有减少叶片、改变 UV/孔洞/叶龄/材质或光照方程；而是把“肯定不会有 cutout 的三角形”与“可能 cutout 的三角形”严格分成两组：

1. **bake 预计算证明**：`mac/Tools/bake.mjs` 在导出顶点/索引后生成 `leafcut.bin`，每顶点 1 字节，1 表示必须走 cutout 通道。判定规则镜像 `floraLeafGap`、`floraGroveGap` 和 `floraSpecimen` 的 atlas-alpha 分支：family 4 的 `k==5` 孔洞、`k=1..4` 且 `age>0.71` 的撕裂、`k<=3 && layer==0` 的 dormant alpha，以及 family 5 的花园翼开口。由于孔洞随 UV 和年龄变化，证明按三角形可触发的风险分类，并把风险沿共享顶点做连通分量传播；**任何可能混合的三角形都会被整组归入 cutout 侧**。烘焙期还会验证没有跨越边界的三角形，失败则构建失败。
2. **两条片元通道**：全部 discard 点都用 `cutoutsEnabled` 函数常量包住。`paint` 编译为 `true`（原路径）和 `false`（编译期删除所有 discard）两个专用函数；`paintLeafSafe` 配对 `geometryLeafSafe`，`paintLeafCut` 配对 `geometryLeafCut`。
3. **顶点分流**：`geometryLeafSafe` / `geometryLeafCut` 在读取几何属性之前按 `leafRisk[idx]` 把不属于自己通道的顶点裁到屏幕外；两条通道合起来覆盖与原来完全相同的三角形，完整顶点着色和材质计算没有翻倍。
4. **绘制接入**：`Renderer` 增加两条叶片管线；`Forest.draw` 和 `ForestStill.draw` 对每个原 draw call 依次走 safe/cut 两条管线。索引、BLAS、TLAS、StillView 遮挡证明和阴影/反射/间接光路径都不变。

**构建产物**：B 的 26 个机位 1080p 采集中有 **17,152,659 / 19,446,581 个叶片三角形（88.2%）** 走无 discard 通道，**2,293,922 个（11.8%）** 走 cutout 通道；`leafcut.bin` 与三角形流的核对结果为 **0 个混合三角形**。新增测试 `tests/leaf-cutout-proof.test.mjs` 锁定“所有 discard 都受 `cutoutsEnabled` 保护、两条顶点通道读取证明、bake 导出证明与规则同步”等约定。

**启动与内存**：证明在 bake 中生成，运行时只加载 17.66 MB 的 `leafcut.bin`，没有每帧 CPU 计算。旧的 `scene.json` 没有该文件时 `World`/`Forest` 会以内置同规则回退重建，因此旧场景仍可加载；B 构建走预计算路径。临时运行时版本的 `worldLoadMs` 约 4.27 s，预计算 B 回落到约 2.06 s（同一 M4 环境的一次测量，仅用于说明没有把证明计算留在启动路径）。

## 3. 视觉无回归核对

- **同一几何/材质**：没有删减几何，没有改叶片着色、孔洞条件、贴图、灯光、阴影、反射或采样预算；两条通道只改变哪些三角形进入哪条管线，以及同一组三角形的绘制次序。
- **26 个日景机位**：A 与 B 均以 1920×1080、N=8、LEVEL=2、TIME=4.735、DT=0.016 拍摄（`lenses` / `lenses-final2`）。逐像素统计：全部 26 个机位的平均绝对差最大 **0.0747/255**，`>4/255` 像素比例最大 **0.3389%**，`>8/255` 最大 **0.1189%**，最大单像素差 89。差异集中在叶片边缘的零散像素和双层叶片的共面排序处，没有发现整片叶片、孔洞或遮挡缺失。
- **与重拍噪声对照**：同一 build38 A 在 3、fig、1 三个机位上重拍 A2，A/A2 的平均绝对差分别约 0.175、0.077、0.227，`>4/255` 比例约 0.193%、0.019%、0.807%。B/A 在相同三机位分别约 0.043、0.075、0.016，`>4/255` 约 0.224%、0.339%、0.064%。fig 的尾差略高于这次 A/A2，但密区 256×256 目视对照只显示边缘零散差异，没有结构或覆盖差异；A/A2 的差异幅度说明本场景的离屏采集本身存在运行间波动，不能把 0 像素差当作该构建的可实现门限。
- **自动检查**：`node --test tests/*.test.mjs` 为 **125/125**（含新增 3 个）；`bash mac/check.sh r52-leaf-checks` 通过：`CHECK_EXIT=0`，`Checks complete for cr-ff0dfa049215fb75`（still 820、wind、gate、shader 等，15 个证明文件）。实际应用窗口的 `review.sh cutout-smoke --smoke` 也通过：`Seven panels, sitting, resume, clock and 8K photo controls OK` / `AppKit MTKView: 18 frames, mouseMoved, menus, resize, MetalFX, orchids and gym OK`（证明目录 `mac/Proof/cr-ff0dfa049215fb75/cutout-smoke/`，未入库）。候选使用 Electron/V8 15.2 烘焙链，几何计数与基线一致（17,664,092 顶点 / 21,906,969 三角形）。
- **未覆盖**：夜景、4K/8K、12 帧冻结序列、连续漫游、MetalFX 下的逐帧画质、M3 Max 和多小时热稳定没有在本轮重新采集；不把它们写成“通过”。按要求的最小协议，后续应补 night、photo4k 1、frozen 1 4 6 9 courtGlass stairs、walk 全检查点；本轮只为证明“光栅分流在 26 个 1080p 机位和独立重拍噪声内不改变画面”。

## 4. 50 个只读审计 Agent

本轮按 **50 个岗位**启动只读子 Agent（R01–R50；受本会话调度器限制分批并行，峰值并行 8），覆盖 pass 调度、各光栅/光追材质、叶片/云/海/水、加速结构、bake 预计算、资源懒加载、画质协议与 A/B 方法。它们不修改仓库、不构建、不启动 GPU 测量；实现、构建、采集和上述判断由主控完成。审计范围、主控直接收到的回报和未采纳项见 [CUTOUT-AGENTS.md](CUTOUT-AGENTS.md)。与性能直接相关的主要结论：

- 没有第二个能在不降画质前提下给出数量级收益的现成方案；`Reflections`/`gatherLight`/`illuminate` 的预算、SPP、阴影数、分辨率、LOD 和可见效果都不能动。
- 多个岗位独立指出以下较小、精确的机会：灯光侧 `indoorAt/roomVolume` 预计算（R19/R22/R35）、q0 直照缓存扩展（R17/R19）、`weatherGustSway` 地形曝光缓存（R34）、零柔性顶点/未用叶脉框架的 early-out（R32）。这些没有并入本轮交付，理由是本轮主收益已由 cutout 分流实现，且它们分别需要自己的构建/计时/回归证据。
- 性能采集工具、视觉协议和缓存失效边界分别由 R46–R49 审计；R47 特别提醒不能用平均帧率代替画质，也不要在未测的 4K/night/walk 上写“通过”。

## 5. 残余与下一步

- 仍远未达到 60 FPS：q2 最好约 10.2 FPS；q1+MetalFX 约 19.2 FPS。要继续提升，必须处理剩余 11.8% 的 cutout 叶片、双层叶片绘制次序/重复提交，或光追阶段本身；这些不能以降低画质换取。
- 两条通道使叶片 draw call 和提交三角形数大约翻倍，顶点 shader 对不属于本通道的顶点做早期裁出；这换来的是 88.2% 叶片在片元侧恢复 HSR。后续如要消除早期裁出的固定代价，需要按三角形重排索引流，而不是继续加阈值或近似。
- 本轮没有改动前台窗口、MetalFX temporal、窗口遮挡/停稳策略、`CAPE_CULL`、`CAPE_ROOM_CULL` 或其他未验证试验。性能结论只适用于本页记录的构建、机器、档位、机位和离屏测量。

## 6. 复现

```sh
# 基线源码树（26f984d）与候选源码树（12d9bb1/b249208）分别放在独立工作树
W=1920 H=1080 VIEWS=1,2,3,6 WARMUP=4 WARMUP_PER_VIEW=2 DURATION=32 \
  LEVEL=2 SCALE=1 CAPE_APP=/tmp/caperain-opt/final-apps/build38.app \
  bash mac/benchmark.sh performance r52f-A-q2
W=1920 H=1080 VIEWS=1,2,3,6 WARMUP=4 WARMUP_PER_VIEW=2 DURATION=32 \
  LEVEL=2 SCALE=1 CAPE_APP=$PWD/mac/Build/岬雨.app \
  bash mac/benchmark.sh performance r52f-B-q2
```

完整证据与采集脚本在 `/tmp/caperain-r52`；本文数字来自 `summary.json` 和对应的 `perf.json`。构建号由源、资源和已签名可执行文件共同决定；`verify-build`/`fingerprint` 在采集前后均验证。
