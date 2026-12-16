# ROUND50 终态记录（build26，2026-12-16）

> 本文件记录本轮（A01–A50，16:10–17:00；最终裁定 build26 18:05）的最终交付候选与已知缺口；build23=69 保留为回退候选；build24/25、build21/22/12b 转历史。**新最终目标**为用户 16:08 提供、已随仓库保存的 `CapeRain-Codex/03-final-target.jpg`（2730×1536；分析 `docs/TARGET-ANALYSIS.md`；旧 `CapeRain-Codex/02-target.png` 仅历史参考）。证据：`docs/R6-build26.md`、`docs/ROUND50.md`、`docs/optimization-table.md`；`/tmp/caperain-opt/` 证据目录不随源码分发。

## 最终交付候选：build26 `cr-84845c744a2583b5`
- 源 commit：**HEAD `86915f9`**（父 `809f0d6`；a43-15 5 输入；source `bb2e7bfe…`==build26；`a43-verify-commit 86915f9`=SOURCE_MATCH=yes/VERIFY_OK=yes）；repo `mac/Build`=build26；docs-only 收尾（本提交）。
- 组成：build25 + night-aware toe（day .008/night .006）+ a23-b25b；保留 Ocean v4/A03 v4b/Clouds·Paving·Light b23。
- 验证：**checks-b26 全绿**（CHECK_EXIT=0/`Checks complete for cr-84845c744a2583b5`；Proof 15 文件 `mac/Proof/cr-84845c744a2583b5/checks-b26/`+`b26-check.log`）；tests 113/113/0/0。
- R6 新目标：**70/100（69–71）→ 不验收**（`docs/R6-build26.md`）；排序 **b26 70 > b23 69 ≈ b24 69–70（边际）> b21 67 > b25 65 > b22 63**；无新 P0（b25 夜景/室内压黑已修）；旧目标 84–86 仅历史参考。
- 赢项：**064 卡项回齐 PASS-**（contrast 14.44/P50 57.2/P95 97.5/sep 40.3/>90 9.24%/>70 31.4%/sat 30.4/B 39.8/green 85.1；4K P50 57.2/P95 101.1）；**056 回卡 PASS**（90.6/141.4/879.8/10.15）；**057 78.4**；**038 左墙 132.7**/4K 石 718.2；**082 ring 353.4/clean 335.3/4K 环 372.4**；**095 1.05%/max 101**；v1 更贴（+1.68）。
- 残余：**051 FAIL**（strict 35/mid 9.71/lampback 15.48/foot 9.98/石行 0 几何不可达）；**053 ridge short 2/98 未修 + 灰 14.25 + 窗 mean 70.77/upper 119.16**；**054 长线 14/624**（较 b23 9/451、b24 9/448、b25 13/597 更差）；**081 主簇 319（FAIL/PARTIAL）**；**082 PARTIAL**（right 186.6/night right lap 170）；**095 PARTIAL**；**house 暗部/饱和未达**；053/054/082/081/095 等残余见 qa5 §22。
- 回退候选：**build23=69**（`809f0d6`/源 `5e2969c`；`docs/R6-build23.md` 保留）。
- 历史：build24=69–70（边际，未采纳）、build25=65（night P0，未采纳）、build21=67、build22=63、build20=64、build18=65、build17=64、build13 61–63、build12b 旧目标 82–86。
- 性能：窗口3（16:46–16:51；仅 build20 `cr-c257d5d33ac19b57`；`docs/ROUND50-WINDOW.md`/FINAL v8 §14）：q2 +25.1%/−21.3%（8.06/121.2 vs 6.45/154.0）、q1 −28.9%/+38.7%、q0 −30.4%/+42.1%、FX −30.1%/+40.3%，DRIFT OK；低档回退确证；**build23–26 未测**；60 FPS 未达；低档根因未锁定。
- 限制：未测 26 机位/1080p、8K、20 分钟、M3 Max、walk/VoiceOver/真机音频/呈现；`LICENSE` 版权人未定（human）；T6b 未修（a43-01/02 未落）；未 push（仅本地提交）。
- 可回退：`git checkout 809f0d6`（build23）或 `5e2969c`（build23 源）；repo app 可从 `/tmp/caperain-opt/final-apps/build23.app` 恢复；build26 app 见 `/tmp/caperain-opt/final-apps/build26.app`。
