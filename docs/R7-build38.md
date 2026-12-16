# R7 · build38 终审记录（item 100 闪电事件统一来源）— 2026-12-16

> **最终交付候选 = build38 `cr-8d2258d42f25e622`**（R7：item 100 已提交；R6 静态视觉与 build34s 实质相同 → **R6 仍 71–72（70–72，取 71.5），不验收**）。本文件记录 item 100 改动、静态等价 diff、player-check 断言、check38/tests/Proof、R6 不变与 build38 编号说明。证据：`/tmp/caperain-opt/` 证据目录不随源码分发。

## 1. 版本与提交
- **源 commit**：`cd19995`（`opt: 100 — lightning source, energy and direction follow the same event as thunder`；5 文件 +80/−9：`mac/Shaders/Shared.metal`、`mac/Shaders/Clouds.metal`、`mac/Shaders/Light.metal`、`mac/Sources/Player.swift`、`mac/Tools/player-check.swift`；父 `2a472c1`）。
- **Proof commit**：`a7836bd`（`proof: build38 check proof`；`mac/Proof/cr-8d2258d42f25e622/b38-check` 16 文件；**tracked Proof=96**：b23 16+b26 16+b30 16+b33 16+b34s 16+b38 16）。
- **source hash**：`9b1b42fa29b2c3e0976fa54f9085f60a8fab1306cfe215fa6850b57955d16716`（旧 build34 `c0ef012f…` 已过时）。
- **shader 指纹（md5，沿用既有口径）**：Light `e060912a`、Shared `40ea1dfe`、Clouds `7a5779c1`；其余同 build34（Ocean `0dab0db7`、Film `1e059ad8`、Rain `18b94cdb`、Botany `77dad7a3`、Reflections `49edb35f`、House `2415a9dd`、Paving `0f8caf53` 等）。源文件 SHA256 前缀：Light `4b7ce3a9`、Shared `c1eea3bc`、Clouds `27034e5f`。几何 17,664,092v / 21,906,969t；canopy 96250。
- **a43-21**：4 输入（`Shared.metal`/`Clouds.metal`/`Light.metal`/`Player.swift`；`player-check.swift` 为测试）；`/tmp/caperain-opt/round50/a43-21-build38-inputs-vs-HEAD.patch` 7,524B/138 行/sha256 `c2b9980f…f407`；`a43-verify-commit a7836bd` 自验 PASS（build38.app）；build-governance 终态回执见 trace。

## 2. item 100：闪电来源 / 能量 / 方向与雷声同事件
- **Player**：`flashRange`/`flashEnergy` 由 `Sound.Listener` 同一 strike 公式推导（`880+239 sin(.757t)+61 cos(1.761t)`、`sqrt(760/max(470,range))`）；闪光脉冲按事件能量缩放；`Frame.optics.y` 仅在 live flash 活跃时暴露 range，idle/still/tripod 为 0。
- **Shared**：`flashSource`/`flashFacing` 助手；**`optics.y==0` 精确走旧路径**，静帧、photo、工具逐位不变。
- **Clouds**：`stormCore` 在事件期间将云内闪光中心放在 `breakDirection*range`；Ocean 反射继承同一来源。
- **Light**：面向海面 break 方向的立面接更多闪光，背风侧更少。
- **player-check 断言**：range/energy 匹配 Sound 公式（`|Δrange|<0.5`、`|Δenergy|<0.0001`、470<range<1180）；flash energy 缩放（`|Δair|<0.002`）；live flash 帧 `optics.y==eventRange`；tripod `optics.y==0`；衰减 180 帧后 `air.x<0.0002` 且 `optics.y==0`。

## 3. 静态等价 diff（build38 vs build34s）
- **20 个同机位（build34s/b38 均存在）**：**17 个微差**（0.001–0.012% 像素、max 15、`>2=0.000%`）+ **3 个逐位相同**（`lens/9`、`extra/poolDown`、`frozen/9`）；无结构/ROI/整屏变化。
- **verify-visual 全量 96 张复核**：17 张逐位同、79 张仅稀疏残差；合计 **1,970 px = 0.0021%**、`>2` 仅 15 px、`>8` 仅 2 px、max 15；frozen 每帧 ≤64 px、max≤2（night frozen 9/9 逐位同）。差异集中在湿面/池沿/水面高光（`poolRake(370,231)` +B15、`lens/3(184,468)` +13、`night/1(527,361)` max6；天空 ≤4–10 px）→ 与 shader 重编译的稀疏浮点/调度残差一致，非逻辑变化。
- **仅闪电帧走新逻辑**：`optics.y==0` 走旧路径（`flashFacing` 返回 1、`stormCore` 用旧世界锁核）；100 只在 live 闪电事件帧改变云闪/海面反射/受光面。photo/tripod/still 的 `optics.y=0` 保持旧路径；但 day 静态帧受 shader 重编译影响存在上述 ≤15/255 稀疏浮点差（非严格逐位；frozen night 逐位同）。
- 结论：**无视觉回归、无卡项回退、无新 P0**；R6 仍 71–72（70–72，取 71.5）不验收；`docs/R6-build34s-diff.md` 保持历史（build38 静态与它相同）。

## 4. 验证
- **check38 绿**：`CHECK_EXIT=0`/`Checks complete for cr-8d2258d42f25e622`；still 820、nav 3.879mm、trace 34/26168、gym 156/4/234、gate 16384、shader 24/24。
- **tests**：122/122/0/0（25 文件）；a01/a07/a08/a11 9/9 已交付但不计入 100 条计数；015 已提交。
- **计数**：item 100 **部分→已提交**；**67 已提交 / 16 部分 / 17 未做 / 0 验证**；可独立生效 **65**；R 118/8/2/4/31 不变；部分 16=022/023/031/032/046/048/065/075/076/077/078/090/091/092/094/098；未做 17=016/024/026/027/028/035/037/041/042/049/050/084/088/089/093/096/099（不含 100）。
- 性能：R51-PERF 为 **build34** 的离屏快筛（8–10 FPS，远未达 60 FPS）；build38 仅加 100（静态同、闪电帧才走新路径），**未单独测**；正式口径仍=窗口3 build20 有效 A/B + R51 build34 离屏快筛；b21–33 未测；60 FPS 未达；低档根因未锁定。

## 5. R6/回退与 build38 编号
- **R6 不变**：71–72（70–72，取 71.5）→ 不验收；`docs/R7-build38.md` 为本次记录，R6 视觉终值仍见 `docs/R6-build34s-diff.md`。
- **回退**：b33 回退（`4891999`/源 `779cb66`）；b30 视觉基准；**b34s=前一版/直接回退**（R6 同；`3a31970`/源 `ade0290`）；b28=71；b26=70；b27/29/31/32 历史。
- **build35–b37 跳过**：b35/b36/b37 为 R6 视觉实验构建（均弃、未入源码/未入库）；build38 沿用 b34s 之后编号，跳过 b35–b37；详见 `docs/R6-EXPERIMENTS.md`。
- real-node b34 `cr-a25d82122be764f4` 作废/仅参考；round51=real-node 未采纳→shim 重烘 build34 采纳；a43-20=build34；**a43-21=build38**；运行时 pin 长期项。

## 6. 回退命令
- 回到 build34s：`git checkout 3a31970`（或源 `ade0290`）；repo app 可从 `/tmp/caperain-opt/final-apps/build34s.app` 恢复；build38 app=`/tmp/caperain-opt/final-apps/build38.app`。
