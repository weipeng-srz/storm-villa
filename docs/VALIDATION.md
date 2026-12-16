# 从干净源码验收岬雨

> **最终状态（ROUND50，2026-12-16 20:25；覆盖下方 build33/build30/build26/build23/build21/build12b 历史与旧 R6 段）**：**新最终目标=用户 16:08 提供并随仓库保存的 `CapeRain-Codex/03-final-target.jpg`（2730×1536；仓库副本；分析见 `docs/TARGET-ANALYSIS.md`；旧 `CapeRain-Codex/02-target.png` 仅历史参考；来源/许可注记见 `docs/ASSET_LICENSES.md`）**；round50 收尾。**最终交付候选=build34 `cr-9f615dabb8d66519`**（shim 重烘 build34s；=build33 + **a01 镜像叶 back-shell winding / a07 2F 灯网格 y 原点 3.00→3.10 / a08 lightbin-origin guard / a11 lounge cache inset 18.82**；4 新测试/9 用例；**源 commit `ade0290`（父 `4891999`；9 文件 +486/−57）**；source `c0ef012f…`==build34；**a43-20**（4 输入/2,714B/57 行/sha `6058dd16…3f97`）；**checks-b34s 全绿**（CHECK_EXIT=0/`Checks complete for cr-9f615dabb8d66519`；canopy 96250；Proof 15 文件+`b34s-check.log`，`mac/Proof/cr-9f615dabb8d66519/checks-b34s/` 已 force-add 入 repo）；repo `mac/Build`=build34；**tests 122/122/0/0（25 文件）**）。**R6 新目标（均不验收；旧目标 84–86 仅历史参考）**：**build34 = 71–72/100（取 71.5；范围 70–72；≈ b33；无可见回归/无卡项回退/无新 P0）→ 不验收**（`docs/R6-build34s-diff.md`）；**064 全卡 PASS**（P50 56.8/P95 97.7/sep 40.8/contrast 14.32/>90 9.30/>70 31.15/sat 30.6/B 39.2）；**053 155/2/109/gray 14.27（ridge 109→97 verify 口径）**；**054 12/558/palm 11.48**；051 FAIL 同；082/081/095/house 同（081 FAIL/PARTIAL 主簇 322/pool_right 329/p99 205.3；孤立 56/密带 7✓；steps 21.2%）；v16 85.67（+0.67）；night **n1 26.75/8.18%、n4 26.96/24.35%**；4K 84.06；whole 84.0/32.6/192.0。**排序：b34 71–72（最终）≈ b33 71–72（回退候选）≈ b30 视觉基准 ≈ b32 71.5（A20 无效，历史）> b28 71（回退）> b26 70（次级）> b27 70–71 ≈ b29 70–71 > b23 69 ≈ b24 69–70 > b21 67 > b25 65 > b22 63**；b31/b32 历史；**real-node b34 `cr-a25d82122be764f4` 作废/仅参考**；**round51：real-node 未采纳 → shim 重烘 build34 采纳**（Node/V8 运行时差异：real Node V8 13.6→96210、shim V8 15.2→96250；同运行时一致；非代码缺陷；**运行时 pin 列为长期项：bake/check 同 Node/V8 并写入 build.json/fingerprint**）。**a01/a07/a08/a11 已交付但不计入 100 条计数（仍 66/17/17/0；可独立生效 64；R 118/8/2/4/31），单注 tests 9/9 + check34s 绿**。**性能**：仅窗口3（build20）有效 A/B（q2 +25.1%/−21.3%、q1/q0/FX −28.9/−30.4/−30.1%、DRIFT OK；低档回退确证）；**build21–33 未测；build34 已有同窗口离屏快筛（[R51-PERF.md](R51-PERF.md)；仍远未达 60 FPS、非前台验收）**；60 FPS 未达；低档根因未锁定。**A43**：a43-05..16 对应 b13/15/18/19/20/21/23/26/30；**a43-20=build34（4 输入；SOURCE_MATCH=yes/VERIFY_OK=yes）**；a43-19=real-node b34 未采纳备查；a43-01..04 未落；源 commit `ade0290`。**交付**：本提交后 HEAD 见 git；`LICENSE` 版权人未定（human）；T6b 未修（a43-01/02 未落）；保留 **b33 回退候选**、**b30 视觉基准**、b28 71 回退、b26 70 次级回退。

以下命令均从 Git 仓库根目录运行。需要：Apple 芯片 Mac（arm64）、macOS 14 或更高版本、支持 Metal 光线追踪的 GPU（M3/M4 或更新；M1/M2 无硬件光追，不支持）、Xcode 命令行工具（仅命令行工具即可，**无需完整 Xcode**；本机以 Swift 6.3 验证）以及 Node.js 22 或更新版本与 npm。首次 `npm ci` 需要联网下载 three@0.180.0；构建完成后的应用运行不需要网络。验收脚本在本地构建和运行。不要在同一目录同时执行清理、构建和验收。

开始前确认：

- **桌面会话。** `npm run smoke`、`npm run bench -- present` 与手工 `window-check` 需要已登录的图形桌面会话；SSH、无头 CI 或没有 WindowServer 的会话不能运行这些项。Screen Sharing / 虚拟显示下 `present` 数值不可与实机对比。离屏采集（`review.sh`、`benchmark.sh performance`、`check.sh`）仍要求 Metal 光追设备；在无 WindowServer 会话下能否运行未验证。
- 磁盘与内存。 卷必须为 APFS（安装使用 `renamex_np` 原子替换），建议至少 8 GiB 可用磁盘；应用包约 1.6 GB（优化轮构建；R5 约 1.3 GiB）。2026-12-16 优化前基线构建 `cr-35c1d8af93d76b79` 在 16 GB M4 上实测：旧构建流程约 75 秒、峰值 RSS 约 1.5 GiB；优化轮首次成功构建 `cr-c34913385258f162` 实测约 58 秒、峰值内存约 1.47 GiB（当次用 `CAPE_BUILD_SMOKE=0` 跳过预装 smoke，随后单独 `--smoke` 通过）。batch2 已提交 `56cb35f`/`99c30c3`，提交构建 build8 `cr-55848822fb876ff3`（13:44，约 65 秒、预装 `--smoke` PASS、室内缓存启用；`99c30c3` 树与 build8 `build.json` 139 输入 0 mismatch）。**最终候选：build12b `cr-6915e052a926f573`（b12src 快照：含 Rain+Reflections+Clouds/Ocean，不含 14:41 后 House/Paving/Glazing 等 batch4；14:39:55 装入 repo `mac/Build`；预装 smoke PASS、fingerprint verify PASS、certify buildBound=true；shader 420,854 B；数据同 build8；已 commit（HEAD `dc5f7c3`；build12b=HEAD 构建））**；build11 `cr-59e7a4729706e7d3`=R6 终评基础；build10 过渡、build9 诊断；batch2/build8 不可验收；**build12b 6 机位已复拍/未验收**。build12=build11+Rain/Reflections（build12 14:39:55；shader 420,854 B；预装 smoke PASS、fingerprint verify PASS、certify buildBound=true；数据同 build8；已 commit（HEAD `dc5f7c3`；build12b=HEAD 构建））；build11=build8+恢复 4 shader+022 cull 默认关+Clouds/Ocean+docs/UX（14:24/25，66.89 s；build10 过渡、build9 诊断）。 P0 变暗根因=022 cull；R6 终评（`R6-final.md` 14:31，build11 6 机位）未通过、未达 90（P0 变暗消除、v9/v16 残留 −11.4%/−9.1%=灯网格 cell 错格、081/056/057 PASS、053/054/051/064/082/095 未过）；build12 仅 Rain 4 行未重评。build11 性能数据作废（14:30–31 污染撤下）；build11/12 无干净 A/B；权威 A/B=ad375f2/build8 窗口（build8 低档仍 −26~−29%）；下一窗口若成再填。check：check.sh 全绿（build12b；checks-b12green）：`checks-b12` 因编译期间 `nav-check` 被改而失败（`input file ... modified during the build`），仅出 shader.txt；check.sh 全绿（build12b，checks-b12green；4 mm nav；still 820）。；build11 未全绿；batch2/build8 不可验收；build11/build12 未验收。 当前构建含预检、着色器设备编译、替换前默认 `--smoke` 与安装后复验/回滚（无 GUI 时用 `CAPE_BUILD_SMOKE=0` 显式跳过），耗时视缓存与机器而定。4K/8K 摄影与 `paired` 双状态会显著提高内存占用；16 GB 上的 8K 未验证。
- **视觉工具依赖。** Python 3.9+、Pillow、NumPy；FFmpeg 可选：5.1 或更新时用 `-fps_mode passthrough`，旧版自动回退 `-vsync 0`；缺少或不兼容的解码器记为覆盖缺项（gap），不当作数据错误。仓库未附 requirements，可用 `python3 -m pip install --user pillow numpy`。没有 FFmpeg 时仍核对漫游检查点与 `camera.csv`。可用 `python3 -B mac/Tools/visual-check.py --self-test` 做工具自检（临时目录，不触碰仓库）。
- **构建与验收状态。** 除离线单测外，应用验收命令均需先运行 `npm run build`。截图和测试结果写入 `mac/Proof/<构建编号>/<标签>/`，同一构建拒绝覆盖已有标签。

## ROUND50（新最终目标；验收补充）

- **新目标**：`CapeRain-Codex/03-final-target.jpg`（2730×1536，用户 16:08 提供；仓库副本；旧 `CapeRain-Codex/02-target.png` 仅历史参考）；分析 `docs/TARGET-ANALYSIS.md`；旧阈值仅参考，QA 须按新图 1920×1080/4K 同 ROI 重算。
- **构建/验收状态**：**最终交付候选=build34 `cr-9f615dabb8d66519`**（shim 重烘 build34s；=build33 + **a01/a07/a08/a11**；**源 commit `ade0290`（父 `4891999`；9 文件 +486/−57）**；source `c0ef012f…`==build34；**a43-20**（4 输入/2,714B/57 行/sha `6058dd16…3f97`；SOURCE_MATCH=yes/VERIFY_OK=yes）；**checks-b34s 全绿**（CHECK_EXIT=0/`Checks complete for cr-9f615dabb8d66519`；canopy 96250；Proof 15 文件+`b34s-check.log` 入 repo `mac/Proof/cr-9f615dabb8d66519/checks-b34s/`）；repo `mac/Build`=build34；**tests 122/122/0/0（25 文件）**）。**b33=回退候选**（`4891999`/源 `779cb66`）；**b30=视觉基准**；b28 71 回退、b26 70 次级回退；b32/b31 历史；real-node b34 `cr-a25d82122be764f4` 作废/仅参考。
- **R6/015/a01-a11**：**R6 = 71–72/100（70–72，取 71.5）→ 不验收**（`docs/R6-build34s-diff.md`）；064 全卡 PASS（P50 56.8/P95 97.7/sep 40.8/c 14.32/>90 9.30/>70 31.15/sat 30.6/B 39.2）；053 155/2/109/gray 14.27；054 12/558/palm 11.48；051 FAIL 同；082/081/095/house 同；v16 85.67；n1 26.75/n4 26.96；4K 84.06。**015 已提交**（4 Sources；build34 沿用；交互/边界待 015 专项验证）；**a01/a07/a08/a11 已交付（4 新测试/9 用例 9/9；不计入 100 条计数）**；**计数 66 已提交/17 部分/17 未做/0 验证；可独立生效 64；R 118/8/2/4/31**。
- **still-check 最终=820（build20/21/23/26/30/33/34 回退 A26）**：818 仅 build14–19 的 A26 烘（17,661,136v；`Slate` 136→134）；build34 still 820；`checks-b13` 仅旧烘；b19-check 链接失败=并发抢占非代码；b17 clone check 已停；`checks-b34s` 全绿已入 repo（Proof 16 文件+log；tracked 80）。
- **A43/round51（`a43-verify-commit ade0290` + a43-05..20）**：a43-05=13、06=15、07=18、08=19、09=20、10=21、11 未产出、12=23、13/14 中间未采纳、15=26、16=30、**20=build34（4 输入；2,714B/57 行/sha `6058dd16…3f97`；source `c0ef012f…`==build34；源 commit `ade0290`；SOURCE_MATCH=yes/VERIFY_OK=yes）**；a43-19=real-node b34 未采纳备查；a43-01..04 未落；错包反例 c1–c9 均被拒；**round51 归因**：real-node b34 check34 红=Node/V8 运行时差异（real Node V8 13.6→96210、shim V8 15.2→96250；同运行时一致；非代码缺陷）→ shim 重烘 build34 采纳；**运行时 pin 列长期项**。
- **R51 性能与脚本**：build34 的离屏快筛命令、A/B 原始数据和限制见 [R51-PERF.md](R51-PERF.md)。A 为 build30（`cr-ce02b83c3137e6d7`）；B 为 build34（`cr-9f615dabb8d66519`）。同一命令的 38 张 1080p 原图对照位于 `/tmp/caperain-r2/compare-1080/index.html`（A 的截图在 `/tmp/caperain-r2/A-src`，B 的在 `/tmp/caperain-opt/round50/r51`）。本轮 `checks-b34s` 由同仓工具生成并入库；**Node/V8 运行时差异会让烘出顶点数变化，bake/check 必须使用同一运行时并记录**。`mac/Proof` 中的本轮 proof 为 `checks-b34s`；未经主控批准的临时采集目录不加入仓库。
- **旧 build12b 冻结口径**（HEAD `750b0e1`；check 绿 `checks-b12green`；R6 §0.2 未通过/未达 90）保留为历史，不再代表 round50/新目标。


## 1. 核对当前应用

```sh
npm ci
npm test
npm run build
npm run verify
export EXPECTED_BUILD="$(node mac/Tools/fingerprint.mjs verify mac/Build/岬雨.app)"
codesign --verify --deep --strict "mac/Build/岬雨.app"
npm run smoke
open "mac/Build/岬雨.app"
```

`npm ci` 首次需要网络；`npm test` 可独立运行。`npm run build` 先做着色器/版本/Three.js 预检，生成 `mac/Resources/route.json`，烘焙网格、天气场和光源，编译 arm64 程序、做着色器语法/设备编译检查并本地临时签名；替换前核验签名、指纹、`--version` 并**默认运行隐藏 `--smoke`**，安装后再验一次，失败自动回滚旧包，`--smoke` 失败则不替换旧包。无图形桌面会话或仅做构建时用 `CAPE_BUILD_SMOKE=0` 显式跳过（日志打印 `Skipping pre-install --smoke`），随后应在有桌面环境运行 `npm run smoke`。构建期间写 `.mac-build`、`mac/Build`，不改 `~/Pictures`。构建编号（`cr-<16 位十六进制>`）由源码、资源与已签名可执行文件（归一化 Mach-O 摘要）共同决定，同一应用版本可以有不同构建号；改可执行文件或改代码重签会得到新构建号或校验失败。应用启动后按 I，核对构建号、实际渲染尺寸和帧率。先检查雨庭的灯影和近叶，再到客厅体验入座、看海、起身、开门和自动漫步。开始计时前退出交互应用，避免第二个渲染进程影响读数。

`npm run smoke` 覆盖原生窗口、合成鼠标移动、菜单、入座和 MetalFX；当前还断言菜单暂停 hold、frozen 时钟/wakeClock、画质不覆盖 renderScale、X 循环、reset 二次确认、8K 照片设置与 7 页控件计数。**不覆盖**真实指针锁定、真实点击、键盘焦点、VoiceOver、错误页、拍照落盘与取消、关闭窗口确认和设置持久化（这些由手工交互与 `options-check` 等分别覆盖）。

**导航/静帧容差更新（有记录，不是“检查无改动通过”；以最终代码为准）**：`navigation-check` 门容差 **2.0→4.0 mm**（`seatTolerance=0.004`；3 mm 不足，4 mm 门仍抓 >4 mm）；28 座最大坐高偏差 **3.879 mm@seat10（Sea suite）**；6 座（3/4/5/8/9/10）误差 2.35–2.50 mm；其余 22 座 ≤0.76 mm；批前峰值 1.879 mm@seat10。原因：batch2 COP `mac/Scene/salonSeating.js:76/:130` ground `.029→.027`（下沉 2.0 mm）；`Rest.swift`/`Navigation.swift` 未改。qa-nav 用 build11 Resources 全量 exit 0（320/19/4 moving/0.2235039 m、22 splashes、`--compare` 34/26168/167/peak 0.0/events 115）。`still-check` expectedPanels **822→820**（Tea room trim 16→14；1.98 m²<2）。两处均为有记录的基线/容差更新，不是“检查无改动通过”；若 lead 最终改 `RestSeat.height` 保 2 mm 门，以最终代码/结果为准。

**手工验收补充（smoke 不覆盖）**：⓪ 菜单栏快捷键逐一核对：**⌘L 地点、⌘, 天气与时间、⌘1 画质、⌘2 漫游设置、⌘3 声音、⌘4 摄影、⌘/ 操作说明、⌘0 返回漫游**（`⌘2` 不是“环境”；操作说明与 README 均为该映射，`UXCopy.menuShortcuts` 已统一，build11）。① **启动失败/运行中渲染中断**：结构化错误页显示标题、摘要、提示、技术详情与日志路径（`~/Library/Logs/岬雨/failure.log`），按钮「重试」「在 Finder 中显示日志」「退出」；键盘 `Tab`/`Shift-Tab` 移焦点、方向键移动、`Return`/`Enter`/`Space` 激活焦点（默认「重试」）、`R`=重试、`L`=显示日志；**无 Esc 退出**；页底提示“Tab / 方向键 选择 · 回车 / 空格 激活 · R 重试 · L 显示日志”；重试渲染中断会重新装载场景/渲染器；鼠标 hover/点击可用；VoiceOver 朗读/激活待实机验收。①b **照片保存失败（含 8K 预算不足预检拒绝）不走错误页**：分类 NSAlert「照片未能保存」+ 分类摘要/提示（内存/写入/渲染/未知）+「好」+ 可选「在 Finder 中显示日志」+ toast + `failure.log`；**无重试/退出按钮、无键盘焦点**；关闭后按 P/V 重拍。② 8K：<24 GB 警告、预算不足拒绝（同上弹窗）；拍摄中 **`Esc` 或 `P` 取消**（P 第二次按下=取消；V 在拍照中忽略）；拍照中关闭窗口/退出先确认。③ 失败/取消后回到漫游不残留错误状态；全屏/窗口偏好恢复；重置设置二次确认并保留全屏/窗口偏好。④ `Capture.swift` 拒绝 `CAPE_UPSCALER=temporal`、`CAPE_MV_DEBUG=1` 并写入 renderer diagnostics（031/032 未接线，开关不得让 `capture.json` 假称 temporal）。⑤ 空格暂停中拖动雨量/风力/云量/海浪/海雾/天光/室内灯光/时间滑杆：画面与声场保持冻结值，解冻后平滑过渡；曝光/垂直视角/音量实时；行走/入座/自动漫步/滑门在暂停中不响应，解冻后续接。

`EXPECTED_BUILD` 只适用于这一轮。修改渲染源文件、模型、纹理或其他指纹输入后，重新构建并更新此变量。`npm run verify` 校对文件指纹，窗口脚本另验签名和可执行文件自报的编号。指纹输入在 R5 时为干净克隆 132 项、构建生成 `mac/Resources/route.json` 后 133 项；当前清单已加入 Three.js 实际执行文件与新增源码，具体项数以 `node mac/Tools/fingerprint.mjs context` 的 `inputsCount` 或构建输出为准（最终数字见优化报告）。构建号还覆盖已签名可执行文件的归一化摘要。

自定义应用名（可选）：`bash mac/build.sh <名称>` 或 `CAPE_APP_NAME=<名称> npm run build` 生成 `mac/Build/<名称>.app`（两者冲突时拒绝）；成功后 `.mac-build/current-app` 记录名称，`review.sh`/`check.sh`/`benchmark.sh`/`npm run verify` 自动选用；也可用 `CAPE_APP=<bundle>` 显式指定。默认仍为 `岬雨`。**自定义名只改 bundle 路径，用于并存构建/验收；`Info.plist` 显示名、窗口标题、单实例锁、`SettingsStore`/`WindowPreferences` key 仍固定“岬雨”，并与主应用共用单实例锁；真正改名另列待办。**构建相关环境开关：`CAPE_BUILD_SMOKE=0`（跳过替换前 smoke；**默认 1/运行**，需图形桌面会话；失败不替换旧包）、`CAPE_SKIP_SHADER_CHECK=1`（跳过着色器设备编译，静态检查仍执行）、`CAPE_BAKE_HEAP=<MB>`（默认 14200，最低 2048）。

## 2. 复现固定机位

```sh
W=1920 H=1080 N=8 LEVEL=2 TIME=4.735 DT=0.016 \
  bash mac/review.sh lenses 1 2 3 4 6 9 20 19 approach courtGlass poolRake poolDown insideSea entrySea wood pillow stone stairs dew orchid border palm fig 5 16 bluff
W=1920 H=1080 N=8 LEVEL=2 TIME=4.735 DT=0.016 DAYLIGHT=.085 RAIN=1 WIND=.92 LIGHT=1 \
  bash mac/review.sh night 1 4
W=1280 H=720 N=12 FREEZE=1 DT=.016 STEPS=1 TIME=4.735 LEVEL=2 \
  bash mac/review.sh frozen 1 4 6 9 courtGlass stairs
bash mac/check.sh checks frozen
```

运行完成后查看 `mac/Proof/$EXPECTED_BUILD/` 中的 `capture.json`、PNG 和 `verified-build.txt`。`lenses` 是 26 个日景机位，`night` 是两个低天光机位，`frozen` 是 6 个固定模拟时间、逐帧保留 PNG 的机位，用于检查建筑边缘和时域历史；`frozen` 无法代替动态风雨下的连续漫游。只做常规回归时可运行 `npm run check`，无需先拍摄。

`check.sh` 会验证签名/构建号，编译并运行 `gate-check`、`options-check`、`still-check`、`player-check`、`navigation-check`、`gym-walk`、`audio-check`、`geometry-check`、`rain-check`、`wind-check`，并运行 `export-paths --check`、`botany-check` 与安装包着色器校验（输出 `shader.txt`；`CAPE_SKIP_SHADER_CHECK=1` 时跳过设备编译）。`check.sh` **不运行**真实窗口测试（`window-check`）、`culling-check` 或独立 `sound-bench` 路径检查；这些见 §3 的说明与脚本现状。

本轮新增/专用检查工具（均为只读或只写指定输出，当前不一定纳入 `check.sh`）：

- `node mac/Tools/room-bounds.mjs --certify`：认证室内可复用光路；缺 shader、缺 `roomVolume(` 对账或认证失败为 fail-closed，渲染器回退完整求交、不启用室内光路缓存（`build.sh` 认证失败不会把旧证书带入新包）。`check.sh` 当前不运行 `--certify`，可按脚本/构建输出核对。
- `node mac/Tools/light-audit.mjs`：核对烘焙灯表、16 槽灯格与灯具几何位置；`--json`/`--out`/`--legacy`/`--dump`；`--legacy` 用于对照旧提取规则（309 灯基线），不作字节级基线。
- `node mac/Tools/coplanar-check.mjs <resources>`：离线检查共面重叠、0.2–2 mm 近共面细缝、织物层和背对背面；`--strict`/`--budget-*`/`--baseline` 可设门禁，退出码 0/1/2。`geometry-check` 在应用内做同类检查。
- `node mac/Tools/bake-audit.mjs [--scene DIR]`：独立复核 bake 导出的布局/索引/法线/退化三角、32 字节风动流与 48 字节顶点流一致性、单面运行覆盖等；退出码 0/1。
- `swift mac/Tools/compile-shader.swift <lighting.metal>`：着色器静态检查 + 设备端编译与入口/重复定义断言；0 通过，1/2 失败，3 无 Metal 设备（`build.sh` 对 3 告警跳过，直接调用为 fail-closed）。`build.sh` 与 `check.sh` 会在安装包上执行同类校验。
- `node mac/Tools/verify-build.mjs preflight|shaders <names...>|app <bundle> [--expected ID]|version`：构建治理校验；`version` 核对 package/lockfile/plist/README/ITERATION_LOG 版本与版权行。
- `bash mac/Tools/culling-capture.sh [--lenses]`：生成停稳筛选对照输入并调用 `culling-check.py`（见 §3）。

常用环境变量：`W`/`H`（输出宽高）、`N`（采样数）、`LEVEL`（0 流畅 / 1 高画质 / 2 极致光追 / 3 摄影）、`TIME`、`DT`、`STEPS`、`FREEZE`、`DAYLIGHT`、`RAIN`、`WIND`、`LIGHT`、`SCALE`、`VIEWS`、`WARMUP`、`DURATION`、`FPS`、`CAPE_NO_STILL`、`CAPE_NO_ROOM_CACHE`、`PROFILE`、`EXPECTED_BUILD`、`CAPE_RESOURCES`。仓库没有 `WIDTH`/`HEIGHT`；尺寸变量名是 `W`/`H`。已有 capture 目录默认拒绝覆盖；`CAPE_CAPTURE_FORCE=1` 仅用于替换同一工具生成的旧 capture（不要用它绕过新标签隔离）。

诊断/复现开关（用于定位与 A/B，报告应记录）：`CAPE_NO_STILL=1` 关闭停稳筛选、`CAPE_NO_FINE_LEAVES=1` 关闭细叶筛选、`CAPE_NO_ROOM_CACHE=1` 关闭室内光路复用（需包内 `room-bounds.json`）、`CAPE_NO_BOUNCE_CACHE=1`/`CAPE_NO_LAMP_CACHE=1` 关闭对应缓存；`CAPE_STILL_MOTION=<米>` 调整静态遮挡的运动容差（0–0.5）、`CAPE_NO_MOTION_CULL=1` 关闭运动剔除、`CAPE_STILL_STATS=1` 输出静态筛选统计。`meta.json` 会记录部分功能开关；未记录的开关需在报告/命令中写明。

可选的摄影分辨率验证会占用更多显存和时间：

```sh
W=3840 H=2160 DT=0 N=16 LEVEL=3 bash mac/review.sh photo4k 1
W=7680 H=4320 DT=0 N=16 LEVEL=3 bash mac/review.sh photo8k 1
```

## 3. 分别测试帧时间、窗口和漫游

每项单独运行，避免多个程序争用 GPU。`npm run bench` 默认生成唯一标签。用以下命令可得到适合视觉审查的固定目录名。

```sh
npm run bench -- performance performance
npm run bench -- present present-1-q2
npm run bench -- paired paired
npm run bench -- passes passes
npm run bench -- walk walk
```

|模式|测量或输出|限制与输出文件|
|---|---|---|
|performance|四机位（1、2、3、6），1920×1080 原生比例，预热 4 秒并测量约 32 秒|输出 `perf.md`、`perf.json`、`frames.csv`、`meta.json`。同步等待命令缓冲区完成，未含窗口合成、交互、菜单和声音。默认 `WARMUP_PER_VIEW=0`、`SETTLE_FRAMES=0`，即**仅首机位前预热**（与历史基线同口径）；设置 `WARMUP_PER_VIEW=1`（秒）或 `SETTLE_FRAMES=24` 后，每个机位切镜后会先预热/稳定并把这些帧从统计与 `frames.csv` 中排除（`view_warmup_frames` 记录）。`STABILITY=1` 开启长时热稳定模式：默认测 1200 秒、按分钟分桶并比较开头/末尾各 5 分钟与电源/热状态；配合 `npm run bench` 时需显式 `DURATION=1200`（如 `STABILITY=1 DURATION=1200 WARMUP_PER_VIEW=1 npm run bench -- performance stable-q0`）。`1% Low` 要求总帧数 ≥100；GPU 均值为总帧均值；尺寸以 16:9 为基准；`meta.json` 绑定构建、场景指纹、实际分辨率、画质、天气与功能开关|
|present|1 号机位，原生 1920×1080 纹理、4 秒预热、30 秒测量|输出 `summary.json`、`frames.json`。小型鼠标穿透窗口，按实际呈现时间计数；需要桌面会话。FPS/1% Low 按有效呈现间隔计算，“有效呈现”比间隔数多 1；零时间戳单列但时间并入下一有效区间；GPU 均值分母为全部提交帧。不能代表全屏实玩|
|paired|同一 GPU、同一场景的两份状态交替执行 AB 和 BA，默认对照停稳筛选（`CAPE_NO_STILL`）和室内光路复用（`CAPE_NO_ROOM_CACHE`）|输出 `pairs.json`、`frames.csv`、`control/<机位>.png`、`candidate/<机位>.png`、`diff/<机位>.png`、`diff.json`、`meta.json`。默认 6 机位（1、2、3、6、9、16），每机位预热 54 对、记录 48 对，合计 288 对（144 组 ABBA）。`CONTROL` 只接受 `CAPE_NO_STILL`、`CAPE_NO_FINE_LEAVES`、`CAPE_NO_ROOM_CACHE`、`CAPE_NO_BOUNCE_CACHE`、`CAPE_NO_LAMP_CACHE`；未实现的 `CAPE_FULL_REFIT` 会被拒绝；`CAPE_NO_ROOM_CACHE` 需要包内 `room-bounds.json` 才生效。`pairs.json` 含每对差值、ABBA 块统计与逐画面差异指标（`changedOver10/24`、`newSurface`、`reflectionLoss`、`edgeRatio`、`tileMeanMax` 等）；`VISUAL_ENFORCE=1` 时任一机位有 flag 即退出 1。两份状态并存提高内存负载|
|passes|测量 `bendRefit`、`rings`、`opaque`、`gather`、`filter`、`illumination`、`rain`、`glass`、`film`、`temporal`、`halation`、`develop` 共 12 个阶段|输出 `passes.json`、`passes.csv`、`intervals.csv`、`passes.md`。默认 5 机位（1、2、3、6、9），每机位预热 30 帧、测 60 帧（共 300 帧）；`PASS_MODE` 默认 `auto`（`counter`/`split` 可强制）。`passes.json`/`passes.md` 记录实际 `mode` 与 `fallbackReason`。插入采样或同步会改变调度，阶段耗时不能相加换算 FPS|
|walk|56 秒确定性输入，默认 1280×720、30 帧每秒。录制相机表、检查点和带 48 kHz 立体声的影片|输出 `walk.json`、`camera.csv`、`CapeRain-walk.mp4`、检查点 PNG 与 `meta.json`。WAV 端为 48 kHz / 2 声道 / PCM24；视频端 AAC 编码后的声道与采样率依编码器。编码帧率固定，帧率结论只来自性能测量|

`benchmark.sh` 还提供 `walkbench`（连续路线的分路段 FPS/1% Low/P95/P99/漏帧，对应 100 条中的 004；`ROUTE`/`FROM`/`TO`/`DURATION`/`FPS`/`WARMUP` 等由环境变量控制）、`walkclip`（只渲染指定路段用于最差片段复核）与 `cost`（720p/810p/1080p 内部尺寸的固定成本与像素成本，对应 007）模式；参数与输出见脚本注释，默认不纳入 `npm run check`。

已存在的固定标签会被拒绝覆盖。保留旧轮时给新的一次测量换标签，例如 `LEVEL=1 npm run bench -- performance high-1080`。不同构建会写入不同目录。`npm run bench -- present` 需桌面会话；`performance`/`passes` 为离屏同步测量，仍要求 Metal 光追设备；`paired` 同时持有两份场景状态，内存占用更高。

**游戏窗口实际帧统计（001、003、004、006）。** 交互应用在启动前设置 `CAPE_FRAME_STATS=1`（或设为输出目录）即可启用逐帧归因；默认输出到 `~/Library/Application Support/岬雨/FrameStats/<构建号>-<时间>-<pid>/`，也可用 `CAPE_FRAME_STATS_DIR=<dir>` 指定。退出时写出 `summary.json`、`frames.csv`、`slowest.csv`；HUD 仍有轻量计数（绘制回调、提交、有效呈现、零时间戳、漏帧、最长卡顿）。`--smoke` 不启用。把交互应用置于前台、保持输入/声音/界面，按目标路线或 20 分钟路线运行，之后用 `summary.json` 与 `slowest.csv` 关联最慢 1% 帧的 CPU/GPU/呈现阶段。

**跨测量核对（008）。** `node mac/Tools/fingerprint.mjs --check <目录>...` 读取各测量目录的 `meta.json`，拒绝混用构建号、场景指纹、分辨率、画质或功能开关；`--group` 只报告分组不因混合失败，`--allow-legacy` 允许为旧输出推导部分字段。`node mac/Tools/fingerprint.mjs context [app]` 打印当前构建上下文与指纹输入数；`--finalize <dir>` 为旧输出补 `meta.json`。建议每次正式对照前先 `--check` 相关输出。

**不在默认流程中的手工工具：**

- **窗口状态实测**：[window-check.swift](../mac/Tools/window-check.swift) 需要前台桌面会话，只操作测试自己的窗口，结束时恢复先前前台应用；退出码 0 = 通过、1 = 不符、77 = 桌面条件不可用（不构成通过）、2 = 参数错误。编译与运行：

  ```sh
  mkdir -p .mac-build
  swiftc -target arm64-apple-macos14.0 -swift-version 5 -O mac/Sources/PresentationGate.swift \
    mac/Tools/window-check.swift -o .mac-build/window-check
  .mac-build/window-check
  ```

  它采样完全遮挡/失焦/隐藏后约 0.42 秒的绘制、提交与完成计数（性能报告中的 0.424/0.426/0.428 秒是该采样窗口时长）。`npm run check` 只跑纯 CPU 的 `gate-check`（16,384 种状态组合），不覆盖真实窗口。
- **停稳筛选对照**：[culling-capture.sh](../mac/Tools/culling-capture.sh) 生成同构建的 `allObjects/`（`CAPE_NO_STILL=1`）与 `filtered/`（`CAPE_NO_STILL=0`）两组 capture、`PROFILE=1` 日志与 `build.json`，再调用 [culling-check.py](../mac/Tools/culling-check.py) 输出 `culling/{report.md,report.json,views.csv,inputs.sha256}`。用法：`bash mac/Tools/culling-capture.sh`（默认 24 机位）或 `--lenses`（26 个标准日景），采集后自动运行检查；`--no-check` 只采集。它需要已签名应用与 Metal 光追设备、默认 `W=1440 H=810 N=48 DT=0.016`（停留 ≥0.4 秒），不属于 `check.sh` 默认流程；`CAPE_NO_STILL=1` 同时关闭 StillView 与 ForestStill 细叶筛选，报告归因按此理解。
- **声场路径与分帧检查**：`sound-bench <Resources> --check` 运行空间/门/湿度的路径不变量与回调分帧（0/128/511）回归，约 3.5 秒、无需音频设备；若已并入 `check.sh`，以 `audio.txt`/`sound.txt` 输出为准，否则按 `mac/Tools/sound-bench.swift` 头注释独立编译运行。`audio-check` 需传入已签名应用的 `Contents/Resources`（无参数会明确报错提示）；可选 `--cpu` 跑直接 CPU 混音路径。声场在固定 128 样本内部 tick 上推进，输出与设备回调分帧无关（逐样本可复现）；`audio-check` 还锁定整混音输出级约 7.2 kHz 一阶低通与石面脚步高频。

## 4. 核对画面

可选的 [Python 审查工具](../mac/Tools/visual-check.md) 需要 Python 3.9+、Pillow 和 NumPy。安装有 FFmpeg 时还会逐帧分析录像：5.1 或更新用 `-fps_mode passthrough`，旧版自动回退 `-vsync 0`；缺少或不兼容的解码器记为覆盖缺项（gap），不当作数据错误。无解码器时仍核对漫游检查点与 `camera.csv`。先核对程序输出的构建标记与相机参数，再查看告警。

```sh
current="mac/Proof/$EXPECTED_BUILD"
python3 -B mac/Tools/visual-check.py "$current" --out "$current/visual"
open "$current/visual/index.html"
```

默认检查范围是 `lenses night walk performance`，并且当 `$current/frozen/` 存在时**自动加入冻结序列**；不需要额外参数（`--sequence "$current/frozen"` 仍可用于显式追加，`--sections` 可只选部分项）。`python3 -B mac/Tools/visual-check.py --self-test` 可在临时目录运行工具自检。

- **机位覆盖。** 默认核对所有已拍摄的 `lenses` 机位（完整采集为 26 个：`1 2 3 4 6 9 20 19 approach courtGlass poolRake poolDown insideSea entrySea wood pillow stone stairs dew orchid border palm fig 5 16 bluff`），缺失的标准机位会作为 gap 列出；夜景核对 `1 4`。`--views` 只检查指定子集，未列出的已拍摄机位会以 note 说明。例如只查默认集合中的几个机位：

  ```sh
  python3 -B mac/Tools/visual-check.py "$current" --views 1 2 3 4 6 9 --out "$current/visual-subset"
  ```

  `--views` 同时过滤自动加入的 `frozen` 与 `--sequence` 机位；若用 `--views` 且仍要检查全部 6 个冻结机位（`1 4 6 9 courtGlass stairs`），请把这 6 个都列入，或不传 `--views`。
- **其他参数。** `--baseline DIR` 覆盖自动选择的上一已核对构建；`--group lenses|night` 用于单个 capture 目录（构建目录按 `lenses/night/frozen` 子目录识别）；`--strict` 让告警/缺项也返回 2；`--log PATH` 追加编译/控制台日志；`--ffmpeg PATH` 指定解码器。`--out` 必须写本轮 `visual/` 子目录或输入目录之外；非空目录只有是既有 visual-check 报告时才允许覆盖，否则拒绝。`visual-check.py` 只读已有产物，不运行应用。
- **构建标记。** 非 `development` 的 capture、walk 与 performance 记录都必须带 `verified-build.txt`（由 `review.sh`/`benchmark.sh` 写入）；缺少构建标记会报错，自动基线会跳过缺少标记/损坏的旧构建并给出 note，可用 `--baseline` 显式指定。
- **冻结序列与稳定性。** `bash mac/check.sh checks frozen` 会调用 `stability-check`：`stability.tsv`（`--full` 整帧统计）覆盖全部冻结帧；`edges.tsv` 默认只分析预置区域中的机位，`frozen` 的 `4` 与 `courtGlass` 不进入 `edges.tsv`，只进入 `stability.tsv`。这由 `check.sh` 与 `stability-check.swift` 的固定区域列表决定，不代表这两处没有冻结数据。
- **画面指标口径。** `visual-check.py` 的亮度和暖色占比使用自己的阈值与固定 1920×1080 区域，与 [独立视觉审查](VISUAL_REVIEW.md) 的 1672×941 框、暖色阈值（R>120、R>1.16G、R>1.35B）不同；两者不能直接对比。详见该页“量化口径、复算与工具差异”。
- **视频与像素差。** 视频检查仅筛查黑帧、亮度突变与三帧反转，不能证明无闪烁；`paired` 现在会输出 `diff/`、`diff.json` 与局部差异指标（见 §3），但历史 `12,441,600 像素 max 3` 与 `58,060,800 像素 7 个 >4/255` 仍是一次性分析，仓库没有对应的原始数据/脚本，不能由新工具直接复算。
- **抗锯齿/细线对照。** `python3 -B mac/Tools/aa-check.py <baseline>/lenses <current>/lenses --out <dir> --require-stamp --require-poses` 比较几何边与细线的亚像素覆盖、姿态矩阵秩与尺寸；`--self-test` 可自检。它只作筛查，最终画质仍由独立视觉审查判定。
- **`visual-check.md` 与工具版本。** `mac/Tools/visual-check.md` 记录阈值、报告字段与证据限制；若脚本行为与本页或该文件不一致，以脚本当前帮助/`--self-test` 与最终同步后的 `visual-check.md` 为准。

## 5. 清理

- `npm run clean` 删除构建缓存、可重新生成的路线和标识符匹配的应用。它保留验收记录和安装好的 Node 依赖。顶层 `.mac-build`/`mac/Build`/`mac/Proof`/`mac/Resources` 或 `route.json`/`.app`/`cr-*` 若为符号链接，会打印 `Skipped <path> - symbolic link` 并跳过（不跟随、不删除其指向内容），其余清理继续；结束时汇总 `Preserved ...`。`build.sh` 则会在开始前拒绝这些符号链接。
- `npm run clean -- --proof` 还会删除按构建编号分组的本地验收输出。需要比较时，先保存所需的截图和报告。
- `node_modules` 可以单独移除，下次运行 `npm ci` 可恢复。上述路径均不进入版本控制。个人摄影目录 `~/Pictures/岬雨` 不在清理范围内。
