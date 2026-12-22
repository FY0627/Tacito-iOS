# 截图摘要卡片 R01–R07 实施文档

状态：**已确认，R07、R01 已完成，R02–R06 已实施，待 PR #9 合并**（2026-12-21）。同日用户确认修改 R03，以下按「完成才保存」执行。[计划](../screenshot-summary-card.md) R01–R07 已确认。用户认可第一稿（`772ac59`），已按 [R01 探针](../../evidence/2026-12-21-probe-screenshot-summary-card.md)验证。

## 结果

「我的 › 通知」可在关闭、灵动岛（无岛为实时活动提醒）、摘要卡片中选一种并试用。主动付款截图已记账但还要分类时，选用卡片的人可留在付款页给原流水选分类，普通通知独立控制。

## 输入

- 读[计划](../screenshot-summary-card.md)的 R02 迁移表、R04 触发表、验收和状态表，[理解文档](../../intent/import-and-screenshot.md) F6–F10、L11，[ADR 0024](../../decisions/0024-ios-swift-dynamic-island-category-picker.md)、[ADR 0027](../../decisions/0027-ios-swift-snippet-category-picker.md)。R01 参考 `c0257a3` 的 `CategorySnippet.swift`、`CategorySnippetIntent.swift`，布局以用户认可的 R07 为准。
- 以下 App 路径相对 `ios-swift/Bookkeeping/`。读 `Intents/RecordPaymentScreenshotIntent.swift` 的 `perform()`、`App/IngestNotifier.swift` 的 `post` 和 `islandMode`、`App/LiveCategoryActivity.swift` 的 `show` 和 `reconcile`。核对系统动作原有的文字输出、按笔通知和已有活动。
- 设置读 `UI/Profile/NotificationSettingsView.swift`、`UI/Profile/IslandPreview.swift`、`App/AppSettingsBackup.swift`。核心包读 `ios-swift/Packages/BKCore/Sources/` 下的 `BKModel/Categories.swift`、`BKModel/LiveCategoryPicker.swift`、`BKBackend/LedgerBackend.swift` 和 `Tests/BKBackendTests/LiveCategoryPickerTests.swift`（测试相对 BKCore 根目录）。

## 成功标准

1. **R07** 先交设置和卡片两处的稿。用户能看见不同机型和模式的演示、分类路径及点按次数、保存和收起、失败重试。用户认可设计稿才算过。
2. **R01** 用原截图快捷指令，先在 Mac 模拟器验证确认型卡片弹出、改选、取消、未选完成、完成后分类写回、收起、文字输出，按用户复审决定，原地显示已由用户侧载截图确认，其余用模拟器实际运行快捷指令。逐项记下结果，模拟演示不能代替真实动作。
3. **R02** 先读合法新值，否则按计划 R02 逐行迁移，缺键不能取旧默认值。分别测 `notify.islandMode` 的 `reminder/all/off`、老布尔键、缺键和非法值。普通通知三档各走一遍。验新装默认关、关闭时仍保留岛内模式、切换收起旧活动、旧备份不覆盖、新备份往返、撤销及换机。试用岛和横幅不改账。
4. **R03** 按认可稿让 S10 示例和 S11 使用相同布局，设置示例和灵动岛按同一规则读取当前账本支出分类，核对增删、改名、排序后「全部」里的大类和小类与账本一致，已隐藏或锁定的分类不显示。两处共用暂选规则。两处都用 10、11、20、25、26 个大类核对推荐页等高、全部每页最多两行。末页有 1–5 个大类时小类在第二行，有 6–10 个时在第三行。用 4、5、7 个小类核对名称完整可读。翻页不改变暂选，末页可回第一页，换大类重置小类页码。核对「医疗 → 衣着」只高亮衣着大类，直接完成存衣着，反向切换只选医疗。选午餐后折叠再展开饮食仍选午餐。无计时重置或已保存页。示例点「取消」或「完成」自动循环。真实卡片用本次调用的临时选择，点「完成」才按 R05 写最后一项并关闭，取消、关闭或未选不写分类，原流水保留。对照卡包查余额，只有 `openingBalances` 为空且有 `source == .imported` 流水显示「—」，填过 0 就显示 0。对照六组语言和字号、深浅色、长店名、大金额。
5. **R04** 按计划表逐格查提示次数。主动截图独立于普通通知，后台不出卡片。按合并后最终流水判断，重复、转账、退款、失败、已归类不额外弹卡。卡片调用报错小于 1 秒按未显示处理，其余按关闭处理，R01 记录误判。未显示只允许退到获准的普通通知，已显示不再发成功通知。
6. **R05** 用 BKBackend 测试核对删除、已分类、合并后的旧卡片均不能写回，失败可重试。连截两笔、重复刷新、重复点击、未选关闭时核对流水编号、笔数、余额、分类。示例不改分类学习。
7. **R06** 对照计划验收 1–4、L11 和真机清单核对实现与文档。未测项单列，不能凭设置演示判定系统能弹。

## 约束

- R07 仅交设计文档和虚构示例。代码阶段从最新 `origin/ios-swift` 在独立 worktree 建 `plan/screenshot-summary-card`，先查远端是否已有人做。限计划七问表列出的文件及对应测试、文档。与利息收入 R02 错开 `RecordPaymentScreenshotIntent.swift`、`LedgerBackend.swift`。同一时间只一个对话用手机。
- 不改数据库结构，不重新入账，不加网络请求或锁屏余额、备注。示例不调真实保存和活动入口。数据库访问在后端串行队列，App 不直接依赖 BKDatabase。
- Mac 跑 `bash ios-swift/ci/source-checks.sh && swift test --package-path ios-swift/Packages/BKCore`，Windows 跑 `bash ios-swift/ci/check-local.sh`。实际手机验证按用户要求在 Windows 做。模拟器由用户在 Mac 看。

## 输出

R01 `ace2ebf`、R02 `d34f917`、R03 `0c82d75`、R04 `0ab42e8`、R05 `960cb93`。R06 和剩余真机验证项见 PR #9 与清单 Q。

- 先交[设计稿](../../product/screenshot-summary-card.md)。R01 的结论放 `docs/evidence/`。R02–R05 按计划交设置、演示、交互式摘要、按笔通知、写回保护、三语文案和对应测试。
- R06 同步 ADR 0024、0027、`docs/features/ios-swift-auto-bookkeeping/notifications.md`、`docs/product/screens.md`、`docs/guides/ios-swift-device-checklist.md`、索引、进度、待办。代码阶段逐条检查提交，首次推分支就开 PR，记明哪些未验。

## 停止条件

R07 已认可。R01 按用户指定的模拟器结果验收，缺少的真机结论单列，系统做不到就记录限制、保留现状并停下，不做 R02–R05。若须改数据库、改已定流程或加计划外要求，先问用户。全部验收、检查和 PR 按仓库规矩完成后，计划与本文标已完成，补提交号。
