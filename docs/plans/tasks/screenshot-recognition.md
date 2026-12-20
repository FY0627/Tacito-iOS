# 截图识别实施文档

状态：**已完成**（2026-12-20，提交 `98724cc`，见[本机验证结果](../../progress/STATUS.md)）。用户 2026-12-14 已确认 [screenshot-recognition R01–R07](../screenshot-recognition.md)，本次收尾 R06。

## 结果

付款截图边上的悬浮按钮和帧率显示不再混进商户、金额等字段。原文和位置照常保留。

## 输入

- [理解文档](../../intent/screenshot-recognition.md)、[计划](../screenshot-recognition.md)、[付款页截图](../../features/ios-swift-auto-bookkeeping/screenshots.md)、[质量标准](../../quality/standard.md)。
- 在 `ios-swift/Packages/BKCore/` 下看 `Sources/BKModel/ScreenText.swift` 的坐标、`Sources/BKBackend/Parsing/` 的 `ScreenPage.swift`、`ScreenshotParser.swift`、`ScreenKind.swift`，以及 `Tests/BKBackendTests/` 的 `ScreenPageTests.swift`、`ScreenshotSampleTests.swift`。

## 成功标准

- 先加失败测试。给同一张编的付款页加贴边的按钮和帧率，核对按版面排出的文字、金额、方向和商户与干净页面一致。覆盖帧率数字和单位分段的情况。
- 贴边的交易字段、只有数字的段、正文里包含按钮字样的段保留。只有文字的截图照旧读，入账后原文和位置仍含悬浮内容。
- 跑 `bash ios-swift/ci/check-local.sh`。本机有 `screenshot-samples/samples.json` 时设置 `SCREENSHOT_SAMPLES_DIR` 跑样本，认对名单不能退步。没有时跑仓库里的编造样本，注明没测真实识别率。
- 用户 12-20 要求只在本机测，并跑模拟器。在 macOS 跑 `swift test`，在 iPhone 16 Pro 模拟器跑 `xcodebuild test -scheme BKCore-Package`。

## 约束

在 `plan/screenshot-recognition` 的 worktree 做。R02、R03、R07、R01、R05、R04 已完成。R06 只补第一条剩余部分，第二条样本未复现，第三条已跟 R07 做完。R08 不做。只改 `ScreenPage.swift`、`ScreenPageTests.swift` 和下列文档。另在 `docs/progress/TODO.md` 记录模拟器上复现的旧问题。不改模板优先级、模板坐标、存储、界面、转帐配对。只用编造数据。

## 输出

提交 screenshot-recognition R06 的过滤和测试，同步本文件、计划、付款页截图说明、`docs/INDEX.md`、`docs/progress/STATUS.md`。推送计划分支。开 PR 会自动触发远端测试，本次只在本机测，暂不开 PR。

## 停止条件

已有样本退步先修到通过。需要改变已确认规则时停下问用户。完成上述检查后记录提交和没验证的项目，PR 合并前等用户同意。
