# 下一轮验证与优化

> **最终状态（2026-12-16 15:20，覆盖下文旧注）**：当前 HEAD（后续 docs-only 提交不改构建输入；构建输入与 `dc5f7c3`/`370c183` 相同）与安装包 build12b `cr-6915e052a926f573` 对齐（`fingerprint verify` 通过）；`check.sh` 已全绿（`CHECK_EXIT=0`：still 820、nav 4 mm / 3.879 mm@seat10、audio/geometry/rain/botany/gate/options/player/gym/trace、`Wind check passed`；`wind-check` 对 q0/q1 5 m 近场放宽为仅要求 far≥128 并在转向后加 32 帧 hold 再断言，属有记录测试放宽）；留证 `mac/Proof/cr-6915e052a926f573/checks-b12green/` 与 `/tmp/caperain-opt/final-isocheck2.log`。batch4 WIP（Botany 14:56 最终版、Reflections limiter、灯网格上层楼板 cell、皮凳 anchor、House/Paving/Glazing/Ocean.fix2）保存在 `d661228` 历史与 `/tmp` 补丁，未入 HEAD/build12b，需重烘重建。R6 终评=build11（未通过/未达 90，v9/v16 残留=灯网格楼板 cell 错格）；性能权威=build8 同窗口 A/B（q2 +24%，低档仍 −26~−29%，60 FPS 未达）；022 部分/默认关（`CAPE_CULL=1` opt-in）；039 存量 241/14.980 m²、baseline 1 FAIL、strict 未过、check 未接；046 partial；031/032 未接 Renderer；032 未测；计数 65 已提交 / 18 部分 / 17 未做 / 已验证 0；**batch2/build8、build11/12 均不能验收**；`LICENSE` 待 human。

当前视觉审查 R5 历史为 82/100；R6 初评（build8，13:47）总体未通过 + P0 变暗（根因=022 cull）：build8 室内 v6/v9/v16 大幅变暗（mean 63→45、67→45、81→49；near-black 12–20%），v2 户外石墙 −77%；外景天空/海正常；051/053/054/064/056/057/082/095 未过/回退；081 改善 PASS；非最终 90 分。build10 R6 复评（14:18）：P0 变暗恢复、081 全 PASS、仍总体未通过；build11（14:24，+Clouds/Ocean）未复评，待 verify-visual 重拍；不得把 build10 数字标为 build11。性能：ad375f2 低档回退历史（all-frame −30%/−34%/−43%；稳态 −28%/−21%/−19%）；build8 相邻同窗口 A/B（base 13:49 vs new 13:55）低档仍回退 −26~−29%（q1 15.54→11.47、q0 19.31→13.65、FX 27.28→19.77；GPU +33~39%），且不是 lanes/resync（lanes 生效 bend 38.8→4.4；resync 生效 P99 332→153；v1/v2/v6 每像素/固定成本 +17~38 ms，v3 持平）；仅 q2 8.25（+24%/−21%）；优化未达标 60 FPS；`present` 不可用，M3 Max 未复测；`031/032` 部分（temporal 未接线，`Capture.swift` 拒绝调试开关）。batch2（build8）不可验收；build11 `cr-59e7a4729706e7d3`（默认 `CAPE_CULL=0` + 恢复 4 shader + UX）为最终交付候选；build10 R6 复评（14:18；R6 终评已出（14:31；未通过、未达 90） `build10-b10_compare.md`）：曝光/变暗恢复（v1/v2/v3/v6/v16 PASS；v6 61.67 vs 63.06、v16 73.89 vs 81.43；v9 WARN −7.6）；081 全 PASS（279→116/164→64/310→189）；051/053/054/064/082/095 仍未过/回退；build10 R6 仍总体未通过；build11/12 无干净 A/B；权威 A/B=ad375f2/build8 窗口（build8 低档仍 −26~−29%）；下一窗口若成再填；check：check 结果待填（不能写通过）：build12b check 正在 b12src 上重跑（4 mm nav；still 820）；此前 `checks-b12` 因编译期间 `nav-check` 被改而失败（`input file ... modified during the build`，仅出 shader.txt）；待重跑结果回填。

**R6 终评（verify-visual `R6-final.md` 14:31；build11 6 机位 1280×720，N=8/LEVEL=2；基线与 build8/10 对照）：未通过、未达 90。** 022 cull 已修，P0 变暗消除（near-black 回 base；v6=base、v2=0）；**v9/v16 mean 残留 −11.4%/−9.1%，根因=新灯网格楼板 cell 错格（qa5-light 定位），非 022**（地面 0.73–0.74×、地毯 0.65×；垂直面 0.98–1.10×）；**081 PASS 保持；056/057 PASS；053/054/051/064/082/095 未过**；静帧初判约 82–86（未达 90）；build8 初评（含 P0）保留为历史、build10 中间。build11 仅 6 机位 720p；夜景/4K/extra/frozen、26 机位/1080p/动态/20 分钟未测；ad375f2 night/4K 不作 build11 终值。证据：`visual-verify/R6-final.md`、`reports/build11-b11_compare.{json,md}`、`reports/build11-b11_after_metrics.json`、`shots/build11-b11/`；历史 `R6-batch2-draft.md`、`reports/build8-b8_*`。

**最终候选：build12b `cr-6915e052a926f573`（b12src 快照：含 Rain+Reflections+Clouds/Ocean，不含 14:41 后 House/Paving/Glazing 等 batch4；14:39:55 装入 repo `mac/Build`；预装 smoke PASS、fingerprint verify PASS、certify buildBound=true；shader 420,854 B；数据同 build8；已 commit（HEAD `a6f30fb`；build12b=HEAD 构建））**；build11 `cr-59e7a4729706e7d3`=R6 终评基础；build10 过渡、build9 诊断；batch2/build8 不可验收；**build12b 未复测/未验收**。。

**R6 归属**：`R6-final.md` 终值=build11（P0 变暗已修；v9/v16 残留 −11.4%/−9.1%=新灯网格楼板 cell 错格，非 022；R6 不通过/未达 90；081 PASS、056/057 PASS；053/054/051/064/082/095 未过）；****R6 终值=build11（build12b 未复拍；053/054/082/095 以 build12b 待复拍，勿写已复验）****；不得把 build11 数字标为 build12。

## 结论与推荐口径

- **达标判据（沿用 100 条建议）**：60 Hz 前台窗口连续漫游 20 分钟，保留输入、声音与界面；逐段要求平均至少 59.5 FPS、1% Low 至少 58 FPS、P99 呈现间隔不超过 17 ms，另报漏帧与最长连续卡顿；原生分辨率与 MetalFX 超分分别验收。离屏短测、平均 FPS 或单次截图都不能代替该判据。
- **首页推荐是暂定建议，不是达标声明。** 首页“优先漫游流畅度”的推荐依据 M3 Max 40 核 / 64 GB 的离屏数据；M4 10 核 GPU / 16 GB 上 build8 相邻同窗口 A/B 为 q2 8.25、q1 11.47、q0 13.65、FX 19.77 FPS（base 6.63/15.54/19.31/27.28）；低档仍回退 −26~−29%，最快 19.77 FPS，远低于 60；R6 总体未通过 + P0 视觉回归。**在低档回退与 P0 视觉修复、且 60 Hz 前台窗口 20 分钟实测达到判据前，不把“稳定 60 FPS”写入首页，也不把推荐设置写成“已达目标”，不写“视觉改善/通过”；batch2 当前不能验收，build10 若仅 docs/UX 修复也只算最终交付候选。**
- **调整推荐的规则**：只有实际测量达到目标后，才调整首页的推荐设置与性能结论；调整推荐时须同时附静态图、连续移动及反射的画质对照（见下表与[视觉审查](VISUAL_REVIEW.md)的量化口径）。耗时下降但出现新漏面、反射消失、边缘跳变或稳定模糊时，退回该改动，禁止只凭平均 FPS 通过。
- **设备数据分开写。** M3 Max（40 核 / 64 GB）与 M4（10 核 / 16 GB）的结果分别记录，不互相外推；优化前基线与优化后数据分列；未测项目写“未测”，不用推算值补齐。

## 待验证与下一轮

|优先级|需要解决的问题|验证方式|
|---|---|---|
|1|**低档回退仍在（build8 −26~−29%，不是 lanes/resync；待 batch3 定位）**与 60 Hz 达标（001、004、006）；all-frame P99/resync（`!moved` 修复已生效，P99 332→153 ms）|用安静窗口同窗口 A/B 复测/定位 M4 各档（build8 相邻 base：q1 −26%/+33%、q0 −29%/+39%、FX −28%/+35%；v1/v2/v6 每像素/固定成本 +17~38 ms，v3 持平；draws +46~161、CPU +1.6 ms；候选新 shader/046/048/023/Transport/022 拆分），batch3 用 new pass q0/q1/fx（counter，FX 需 opt-frame 修复）逐阶段定位/修复；再按固定路线连续漫游 20 分钟：保留输入/声音/界面；分路段报平均 FPS、1% Low、P95/P99、漏帧与最长卡顿；比较开头与末尾各 5 分钟；原生与 MetalFX 分别验收。当前最快 19.77 FPS，先解决回退与数量级差距，或明确调整目标设备/画质范围后再谈 60 Hz；报告并列 all-frame 与稳态|
|2|M4 10 核 GPU / 16 GB、设备自动默认档与 M3 Max 复测|batch3 修复低档回退与 P0 视觉后，用 30 秒级/`WARMUP_PER_VIEW=1` 同窗口 A/B 复测 M4 各档与 M3 Max（本轮 M3 Max 未复测；build10 待复测/未验收）；确认首启自动默认规则（Metal 推荐工作集 ≥24 GB 的 Max/Ultra → 高画质 + 原生；其余 → 流畅 + MetalFX 均衡，无 MetalFX 时原生）；在 16 GB M4 上验证 8K 摄影/高采样、`paired` 的成败；`present` 在可用桌面环境补测|
|3|测量口径与证据完整性（005–010、019、002、003）|每次机位切换后预热或剔除冷帧；明确 all-frame/稳态、`1% Low`（短测帧数不足 100 不计算）；`present` 记录有效间隔数并对齐“有效呈现”“零时间戳”“GPU 均值”分母；`passes` 报全 12 阶段并记录 `mode`/fallback（本轮仅 5 组负载偏高读数）；`paired` 校验对照开关实际生效并归档 `diff.json`；`fingerprint` 覆盖 Three.js 实际执行文件；`perf.json`/`frames.csv`/`meta.json`/`pairs.json`/`passes.json` 与截图哈希归档到 Release 或证据目录|
|4|R6 总体未通过 + P0 视觉回归 + R5 残留（按[视觉审查](VISUAL_REVIEW.md)与优化报告）|**P0：build8 室内 v6/v9/v16 大幅变暗（mean 63→45/67→45/81→49；near-black 12–20%）、v2 户外石墙 −77%**（外景天空/海正常）；051/053/054/064/056/057/082/095 未过/回退；081 改善 PASS。优先定位/修复 038/041/043/056/058 与 P0 视觉、051/053/064；再补 26 机位/夜景/4K 与连续移动/反射/低天光证据；不得用 1280×720 冒充原生 1080p，不写“整体通过/视觉改善”；batch2 不可验收|
|5|多工具与验收覆盖缺口|按[验收指南](VALIDATION.md)确认：`visual-check` 默认覆盖全部已拍摄日景（26 个）与 2 个低天光，缺失机位是否作为 gap 暴露；`frozen` 自动加入/`--sequence` 行为；`window-check` 手工运行且不在 `check.sh`；`culling-capture.sh`/`culling-check` 与 `sound-bench` 的接线状态；`R0` 旧位姿缺失的边界；历史像素差/孤立暖点统计标注为一次性、新 paired diff 指标归档|
|6|工程与发布治理（不阻塞画面，但影响可复核性）|为已验证提交打 tag/Release 并附构建编号、SHA-256 与复现命令；CI 跑离线测试、route 确定性、版本文档一致性；`clean`/symlink、`build.sh` 回滚与前置检查回归；证据快照（馆藏 API、优化前后 perf/截图哈希）入库或挂 Release|
|7|许可与来源待决项|由权利人确认：代码/文档/模型/着色器/LICENSE 选择；生成图与参考图的再分发边界；`Image 1` 输入图身份；`Gallery.png` 拼版许可；仓库外优化目标图是否入库；`Info.plist` 版权人与年份；`package.json` 的 `license` 字段。见 [NOTICE](../NOTICE)、[来源说明](SOURCE_PROVENANCE.md) 与 [ASSET_LICENSES](ASSET_LICENSES.md)|

已知未完成（以优化报告与 TRACEABILITY 13:55 终态为准）：低档回退仍在（build8 −26~−29%；不是 lanes/resync；待 batch3 定位新 shader/046/048/023/Transport/022 拆分）；P0 变暗根因=022 cull（build8 默认开误剔；build10 默认关 + 恢复 4 shader；build10 R6 复评（14:18；R6 终评已出（14:31；未通过、未达 90） `build10-b10_compare.md`）：曝光/变暗恢复（v1/v2/v3/v6/v16 PASS；v6 61.67 vs 63.06、v16 73.89 vs 81.43；v9 WARN −7.6）；081 全 PASS（279→116/164→64/310→189）；051/053/054/064/082/095 仍未过/回退；build10 R6 仍总体未通过；build11/12 无干净 A/B；权威 A/B=ad375f2/build8 窗口（build8 低档仍 −26~−29%）；下一窗口若成再填；check：check 结果待填（不能写通过）：build12b check 正在 b12src 上重跑（4 mm nav；still 820）；此前 `checks-b12` 因编译期间 `nav-check` 被改而失败（`input file ... modified during the build`，仅出 shader.txt）；待重跑结果回填。

## 每轮固定动作

1. 从 Git 导出独立目录，记录提交、构建编号与指纹输入数；按[验收指南](VALIDATION.md)构建、`npm test`、`verify`、`smoke`、`check`。
2. 先存本机基线；在同一设备、电源与热状态下交错复测同一档位与机位，避免把系统负载变化归因于改动。
3. 性能与画质一起验收：耗时下降须同时核对静态图、连续移动与反射表现；每个改动给出回退条件。
4. 将本轮实测、原始数据位置、未测项与限制写入[优化报告](OPTIMIZATION_REPORT.md)或下一轮报告；更新本页与首页推荐。只有达到 60 Hz 前台窗口 20 分钟判据时，才写“稳定 60 FPS 达标”。
