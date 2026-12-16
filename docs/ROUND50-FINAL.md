# ROUND50/R7 终态记录（build38，2026-12-16）

> 本文件记录 ROUND50/R7 最终交付候选与已知缺口；**b34s=前一版/直接回退**（R6 同；`3a31970`/源 `ade0290`）；**b33=回退候选**（`4891999`/源 `779cb66`）；**b30=视觉基准**；b28=71 回退；b26=70 次级回退；b35–b37=实验弃（build38 跳过 b35–b37）；b27/29/31/32、b23/24/25、b21/22/12b 历史。**新最终目标**为用户 16:08 提供、已随仓库保存的 `CapeRain-Codex/03-final-target.jpg`（2730×1536；分析 `docs/TARGET-ANALYSIS.md`；旧 `CapeRain-Codex/02-target.png` 仅历史参考）。证据：`docs/R7-build38.md`、`docs/R6-build34s-diff.md`（历史）、`docs/R6-build33-diff.md`、`docs/R6-build30.md`、`docs/ROUND50.md` §⑱、`docs/optimization-table.md`；`/tmp/caperain-opt/` 证据目录不随源码分发。

## 最终交付候选：build38 `cr-8d2258d42f25e622`
- 源 commit：**`cd19995`**（父 `2a472c1`；5 文件 +80/−9：`Shared`/`Clouds`/`Light`.metal、`Player.swift`、`player-check.swift`）；**Proof commit `a7836bd`**；source `9b1b42fa29b2c3e0976fa54f9085f60a8fab1306cfe215fa6850b57955d16716`；**a43-21**（4 输入；7,524B/138 行/sha `c2b9980f…f407`；build-governance 回执见 trace）；repo `mac/Build`=build38；docs-only 收尾（本提交）。
- 组成：**build34s + item 100（闪电来源/能量/方向与雷声同一事件）**；shader 指纹 Light `4b7ce3a9`/Shared `c1eea3bc`/Clouds `27034e5f`，其余同 build34；几何 17,664,092v/21,906,969t；canopy 96250；构建 Shaders 437,253B。
- 100 改动：Player 由 Sound.Listener 同 strike 公式推导 `flashRange/flashEnergy`、energy 缩放、`Frame.optics.y` 仅 live flash 非 0；Shared `flashSource/flashFacing`，`optics.y==0` 走旧路径逐位不变；Clouds `stormCore` 居中 `breakDirection*range`（Ocean 反射继承）；Light 迎海/背风差异；player-check 断言 range/energy/缩放/optics.y/tripod=0/衰减后 0。
- 验证：**checks-b38 全绿**（CHECK_EXIT=0/`Checks complete for cr-8d2258d42f25e622`；still 820/nav 3.879mm/trace 34/26168/gym 156/4/234/gate 16384/shader 24/24；Proof 16 文件 `mac/Proof/cr-8d2258d42f25e622/b38-check/`+日志，**tracked Proof=96**）；tests **122/122/0/0（25 文件）**。
- R6 新目标：**71–72/100（70–72，取 71.5）→ 不验收**；**静态与 build34s 实质相同**（20 机位中 17 个仅 0.001–0.012% 像素差、max 15、>2=0.000%、3 个逐位相同（`lens/9`、`extra/poolDown`、`frozen/9`）；仅闪电帧才变）；`docs/R7-build38.md`、`docs/R6-build34s-diff.md`（历史）。
- 关键读数（同 build34s）：064 全卡 PASS（P50 56.8/P95 97.7/sep 40.8/c 14.32/>90 9.30/>70 31.15/sat 30.6/B 39.2）；053 155/2/109/gray 14.27；054 12/558/palm 11.48；051 FAIL 同；082/081/095/house 同；v16 85.67；n1 26.75/8.18%、n4 26.96/24.35%；4K 84.06；whole 84.0/32.6/192.0；海≈target/sky≈target/rain 不变。
- 100 计数：item 100 未做→**已提交**（此前部分/WIP）；**67 已提交 / 16 部分 / 17 未做 / 0 验证；可独立生效 65；R 118/8/2/4/31**；部分 16=022/023/031/032/046/048/065/075/076/077/078/090/091/092/094/098；未做 17=016/024/026/027/028/035/037/041/042/049/050/084/088/089/093/096/099（不含 100）；015 已提交；a01/a07/a08/a11 已交付（9/9；不计入 100 条计数）。
- 回退：**b34s 前一版/直接回退**（`3a31970`/`ade0290`；R6 同；`docs/R6-build34s-diff.md`）；b33 回退候选（`4891999`/`779cb66`）；b30 视觉基准；b28 71 回退；b26 70 次级；b35–b37 实验弃（编号跳过）。
- 性能：窗口3（16:46–16:51；仅 build20 `cr-c257d5d33ac19b57`）：q2 +25.1%/−21.3%、q1 −28.9%/+38.7%、q0 −30.4%/+42.1%、FX −30.1%/+40.3%，DRIFT OK；低档回退确证；**build34 同窗口离屏快筛（`docs/R51-PERF.md`：8–10 FPS，非 60 FPS 验收）**；**build38 仅加 100（静态同、闪电帧才走新路径），未单独测**；**b21–33 未测**；60 FPS 未达；低档根因未锁定。
- 限制：未测 26 机位/完整 1080p 验收覆盖（R51 仅 38 对离屏截图对照，非验收）、8K、20 分钟、M3 Max、walk/VoiceOver/真机音频/呈现；`LICENSE` 版权人未定（human）；T6b 未修（a43-01/02 未落）；未 push（仅本地提交）。
- R6 实验（b35/b36/b37+cull A/B，均未采纳）：`docs/R6-EXPERIMENTS.md`；build38 跳过 b35–b37。
- 可回退：`git checkout 3a31970`（build34s 前一版/直接回退）或 `4891999`（build33 回退）；repo app 可从 `/tmp/caperain-opt/final-apps/build34s.app`/build33.app 恢复；build38 app=`/tmp/caperain-opt/final-apps/build38.app`。
