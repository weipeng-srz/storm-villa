# ROUND50 终态记录（build33，2026-12-16）

> 本文件记录本轮（A01–A50）最终交付候选与已知缺口；**build30 保留视觉基准/回退**；build28=71 回退候选；build26=70 次级回退；build27/29/31/32、build23/24/25、build21/22/12b 转历史。**新最终目标**为用户 16:08 提供、已随仓库保存的 `CapeRain-Codex/03-final-target.jpg`（2730×1536；分析 `docs/TARGET-ANALYSIS.md`；旧 `CapeRain-Codex/02-target.png` 仅历史参考）。证据：`docs/R6-build33-diff.md`、`docs/R6-build30.md`、`docs/ROUND50.md`、`docs/optimization-table.md`；`/tmp/caperain-opt/` 证据目录不随源码分发。

**round51/build34 未采纳（20:00）**：build34 `cr-a25d82122be764f4`（源 `f197016`，=b33 + a01 镜像叶 winding / a07 2F 灯格 y+0.10 / a08 测试 / a11 lounge inset 18.82；4 新 tests→122）check34 失败（`canopy 96210 != source reference 96250`）根因 = **Node/V8 运行时差异**（real Node V8 13.6 烘 build34→canopy 96210；Electron shim V8 15.2 源参考→96250；同运行时下 be3092a/f197016 结果相同、a01 不改 counts）→ 跨运行时假红、非代码缺陷；R6≈71–72≈b33 无提升 → 不采纳，`reset --hard be3092a`，分支 `round51-build34` 留档；最终仍 **build33 `cr-d3469b9d6b4f51b8`（HEAD `be3092a`）**。

## 最终交付候选：build33 `cr-d3469b9d6b4f51b8`
- 源 commit：**HEAD `779cb66`**（父 `0ba9d0d`；4 Swift：`Capture`/`Forest`/`Renderer`/`Visibility`；source `c8a4fb05…`==build33；`a43-verify-commit 779cb66`=SOURCE_MATCH=yes/VERIFY_OK=yes；a43-18）；repo `mac/Build`=build33；docs-only 收尾（本提交）。
- 组成：**b30 视觉（shaders 同 b30）+ 015 次级门控接线（Swift-only 4 Sources）**；无 shader 变更；**118 图 diff 全 0.000（视觉无回归）**；**b30 保留视觉基准/回退**。
- 验证：**checks-b33 全绿**（CHECK_EXIT=0/`Checks complete for cr-d3469b9d6b4f51b8`；Proof 15 文件 `mac/Proof/cr-d3469b9d6b4f51b8/checks-b33/`+`b33-check.log`）；tests 113/113/0/0。
- R6 新目标：**71–72/100（取 71.5；范围 70–72）→ 不验收**（`docs/R6-build33-diff.md`；R6 与 build30 同）；排序 **b33 71–72 ≈ b30 视觉基准/回退 ≈ b32 71.5（A20 无效，历史）> b28 71（回退候选）> b26 70（次级回退）> b27 70–71 ≈ b29 70–71 > b23 69 ≈ b24 69–70 > b21 67 > b25 65 > b22 63**；b31 历史；旧目标 84–86 仅历史参考。
- 015：**015 次级门控接线已提交**（4 Sources：Capture/Forest/Renderer/Visibility；R6 diff=0；**交互/边界功能待 015 专项验证**）；**计数 66 已提交（build33 含）/17 部分/17 未做/0 验证；可独立生效 64**；R 118/8/2/4/31。
- 赢项（同 b30）：064 全卡 PASS、056 回卡 PASS、038 左墙 129.8/4K 520.0/704·847、057 78.9、海≈target（Y 100.0/p95 176/白 12.27）、sky≈target（sat 56.1/B~135/gap .348）、095 1.83≤2/4K 9.67、n1 26.75/n4 26.94、v1 84.05/p99 192.0、v3 84.89、4K 84.11、rain 0.87%。
- 残余（同 b30）：051 FAIL、053 ridge 2/109+灰 14.27+upper 119.16+窗 70.87、054 12/558/palm 11.49、053/054 v16 44/840px（FAIL/PARTIAL）、082 PARTIAL（ring 345.8）、081 FAIL/PARTIAL（主簇 322/pool_right 329/p99 205.3；孤立 56/密带 7✓；steps 21.2%）、095 4K 9.67、house 平、v9/v16 过暖。
- 回退：**b30 视觉基准/回退**（`docs/R6-build30.md`；源 `addc5f5`）；b28=71 回退；b26=70 次级回退（`0ba9d0d`/源 `86915f9`）。
- 性能：窗口3（16:46–16:51；仅 build20 `cr-c257d5d33ac19b57`；`docs/ROUND50-WINDOW.md`/FINAL v8 §14）：q2 +25.1%/−21.3%（8.06/121.2 vs 6.45/154.0）、q1 −28.9%/+38.7%、q0 −30.4%/+42.1%、FX −30.1%/+40.3%，DRIFT OK；低档回退确证；**build21–33 未测**；60 FPS 未达；低档根因未锁定。
- 限制：未测 26 机位/1080p、8K、20 分钟、M3 Max、walk/VoiceOver/真机音频/呈现；`LICENSE` 版权人未定（human）；T6b 未修（a43-01/02 未落）；未 push（仅本地提交）。
- 可回退：`git checkout 0ba9d0d`（build30 视觉基准/回退）；repo app 可从 `/tmp/caperain-opt/final-apps/build30.app` 恢复；build33 app=/tmp/caperain-opt/final-apps/build33.app。
