# ROUND50 终态记录（build30，2026-12-16）

> 本文件记录本轮（A01–A50）最终交付候选与已知缺口；build28=71 保留为回退候选；build26=70 次级回退；build27/29/31、build23/24/25、build21/22/12b 转历史。**新最终目标**为用户 16:08 提供、已随仓库保存的 `CapeRain-Codex/03-final-target.jpg`（2730×1536；分析 `docs/TARGET-ANALYSIS.md`；旧 `CapeRain-Codex/02-target.png` 仅历史参考）。证据：`docs/R6-build30.md`、`docs/ROUND50.md`、`docs/optimization-table.md`；`/tmp/caperain-opt/` 证据目录不随源码分发。

## 最终交付候选：build30 `cr-ce02b83c3137e6d7`
- 源 commit：**HEAD `addc5f5`**（父 `ee9352b`；source `37318a96…`==build30；a43-build30 a43-16（build30；9,492B/157 行/4 输入/sha `6d55b93d…84ba`；SOURCE_MATCH=yes/VERIFY_OK=yes；build-governance 回执见 trace）；repo `mac/Build`=build30；docs-only 收尾（本提交）。
- 组成：build26 + 4 shader `Film`/`Ocean`/`Clouds`/`Rain`（海=Ocean v5、sky=Clouds 降蓝、Rain 修复、day toe .007/night .006）。
- 验证：**checks-b30 全绿**（CHECK_EXIT=0/`Checks complete for cr-ce02b83c3137e6d7`；Proof 15 文件 `mac/Proof/cr-ce02b83c3137e6d7/checks-b30/`+`b30-check.log`）；tests 113/113/0/0。
- R6 新目标：**71–72/100（取 71.5；范围 70–72；QA-light 63.4 最高）→ 不验收**（`docs/R6-build30.md`）；排序 **b30 71–72 > b28 71（回退候选）> b26 70（次级回退）> b27 70–71 ≈ b29 70–71 > b23 69 ≈ b24 69–70 > b21 67 > b25 65 > b22 63**；b31 ≈ b30（QA-light 63.2）历史；无新 P0；旧目标 84–86 仅历史参考。
- 赢项：**海≈target**（v1 sea Y 100.0/p95 176/c 13.14/white 12.27；074 1.42/9.99；071 PASS/074 PARTIAL）；**sky≈target**（sat 56.1/Y 100.3/c 6.48/B~135/gap .348/.609/satR 59.6）；**064 全卡 PASS**（contrast 14.31/P50 57.4/P95 97.7/B 39.8）；**056 回卡 PASS**（90.8/141/874/白斑 2）；038 左墙 129.8/4K 520.0/704·847；057 78.9；night n1 26.75/n4 26.94；**095 1.83≤2/4K 9.67**；v1 84.05/p99 192.0/sat 40.9；v3 84.89；4K 84.11；rain 0.87%。
- 残余：**051 FAIL**（strict 35/mid 9.71/lampback 15.66/foot 9.98/tail 0 几何不可达）；**053 ridge 2/109+灰 14.27+upper 119.16+窗 mean 70.87**；**054 12/558/palm 11.49**；**053/054 v16 44/840px（FAIL/PARTIAL）**；**082 PARTIAL**（ring 345.8/clean 327.8）；**081 FAIL/PARTIAL**（主簇/qa5-world 终值）；095 4K 9.67；house 平；v9/v16 过暖。
- 回退候选：**build28=71**（`R6-build28.md`）；**build26=70 次级回退**（`ee9352b`；`R6-build26.md`）。
- 历史：b27 70–71、b29 70–71、b31 ≈ b30（QA-light 63.2）、b23=69、b24 69–70、b21 67、b25 65、b22 63、b20 64、b18 65、b17 64、b13 61–63、build12b 旧目标 82–86。
- 性能：窗口3（16:46–16:51；仅 build20 `cr-c257d5d33ac19b57`；`docs/ROUND50-WINDOW.md`/FINAL v8 §14）：q2 +25.1%/−21.3%（8.06/121.2 vs 6.45/154.0）、q1 −28.9%/+38.7%、q0 −30.4%/+42.1%、FX −30.1%/+40.3%，DRIFT OK；低档回退确证；**build21–31 未测**；60 FPS 未达；低档根因未锁定。
- 限制：未测 26 机位/1080p、8K、20 分钟、M3 Max、walk/VoiceOver/真机音频/呈现；`LICENSE` 版权人未定（human）；T6b 未修（a43-01/02 未落）；未 push（仅本地提交）。
- 可回退：`git checkout ee9352b`（build26 次级回退）或 build28 源（`R6-build28.md`）；repo app 可从 `/tmp/caperain-opt/final-apps/build26.app`/build28.app/build30.app 恢复。
