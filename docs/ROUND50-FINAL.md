# ROUND50 终态记录（build23，2026-12-16）

> 本文件记录本轮（A01–A50，16:10–17:00；最终裁定 build23 17:40）的最终候选与已知缺口；旧 build21/build12b 转历史参考；**新最终目标**为用户 16:08 提供、已随仓库保存的 `CapeRain-Codex/03-final-target.jpg`（2730×1536；分析见 `docs/TARGET-ANALYSIS.md`；旧 `CapeRain-Codex/02-target.png` 仅历史参考）。证据：`docs/R6-build23.md`、`docs/ROUND50.md`、`docs/optimization-table.md`；`/tmp/caperain-opt/` 证据目录不随源码分发。

## 最终交付候选：build23 `cr-cf511a73d82c95b0`
- 源 commit：**HEAD `5e2969c`**（父 `409e697`；a43-12 11 输入；source `dfad0d7c…`==build23；`verify-commit-source 5e2969c` PASS 139/0）；repo `mac/Build`=build23（fingerprint verify PASS）；docs-only 收尾（本提交）。
- 组成：build22 + 撤 A08-b19 + Ocean v3 + a23-b23 + Paving tail；保留 A03 v4 / P0-A A01/A02 / A25 / Clouds v2 / A27；新烘 17,664,092v/21,906,969t；panel-count 820（Slate 136；still 820）。
- 验证：**checks-b23 全绿**（CHECK_EXIT=0/`Checks complete for cr-cf511a73d82c95b0`；Proof 15 文件 `mac/Proof/cr-cf511a73d82c95b0/checks-b23/` + `b23-check.log`）；tests 113/113/0/0。
- R6 新目标：**69/100（67–71）→ 不验收**（`docs/R6-build23.md`；qa5-light 映射 67–68）；顺序 **b23 69 > b21 67 > b22 63**；旧目标 84–86 仅历史参考。
- 赢项：**064 达卡 PASS**（P50 58.0/P95 97.9/sep 40.0/contrast 14.21/>90 9.48%）、P0-A 修复保持、**056 回卡 PASS**、038 左墙 126.7、057 PASS、海 Y 99.2/白 11.12%、071 v1 PASS、云隙 227.5、4K 环 362.8；无新 P0（b22 过曝收回：v1 84.64/p99 191.2/v3 85.3/n1 26.9/clip 0）。
- 残余：**051 FAIL**（strict 35/tail 0/可见石行 0/lampback 15.66/mid 9.71）；**081 FAIL/PARTIAL**（主簇 325/pool_right 333/p99 205；steps 21.2%）；**082 PARTIAL**（raw 342/contrast 7.29/clean 323.8；right 179.1/夜 right lap 170/roi_lower 427.4）；**053 小退**（short 2/109、整窗 3/134、灰 14.21 FAIL、upper 118.78）；**054 9/451**；**095 PARTIAL**（1.03%/max 101）；060 偏橙；house 平坦；v1 +2.5/v3 85.3/n1 +12.9%/v16 +5.0%；海 contrast 12.24 偏低、露台欠暖；n4 nb 24.28%。
- 历史：build21=67（`8eb0fd2`/docs `409e697`）、build22=63（未采纳）、build24 `cr-1fda2bb00390e8b1` 未采纳（R6 未评/无净提升；House 持平、095/051 小退、sat 更低）、build20=64、build18=65、build17=64、build13 61–63、build12b 旧目标 82–86。
- 性能：窗口3（16:46–16:51；仅 build20 `cr-c257d5d33ac19b57`；`docs/ROUND50-WINDOW.md`/FINAL v8 §14）：q2 +25.1%/−21.3%（8.06/121.2 vs 6.45/154.0）、q1 −28.9%/+38.7%、q0 −30.4%/+42.1%、FX −30.1%/+40.3%，DRIFT OK；低档回退确证；**build23 未测**；60 FPS 未达；低档根因未锁定。
- 限制：未测 26 机位/1080p、8K、20 分钟、M3 Max、walk/VoiceOver/真机音频/呈现；`LICENSE` 版权人未定（human）；T6b 未修（a43-01/02 未落）；未 push（仅本地提交）。
- 可回退：`git checkout 409e697`（build21）或 `8eb0fd2`（build21 源）；repo app 可从 `/tmp/caperain-opt/final-apps/build23.app` 恢复。
