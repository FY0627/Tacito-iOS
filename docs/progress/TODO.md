# 待办事项

## 先后顺序（2026-12-27 核对）

按课程第 7 课排：先看要等谁、改哪些文件，再定 P0、P1。P0 是做完能让别的事开工的。最近发出去的是构建 421（12-27，`testflight/421`，`b975cf9`），`ios-swift` 上的功能都在里面，见[更新日志](../../CHANGELOG.md)。做完一件或计划改了依赖，回来改这张表。

**可以同时做**（一件一个对话，各用自己的分支和 worktree）

| 优先 | 事 | 主要文件 | 等什么 |
|---|---|---|---|
| P1 | 待处理页两处：忽略过的通知下次还来；同一张截图列两遍。见[下面](#2027-01-02待处理页忽略过的还来截图列两遍) | `UI/Pending/PendingView.swift`、`App/ScreenshotInbox.swift`、`App/LedgerStore.swift`、`BKBackend/LedgerBackend.swift`、`BKBackend/Parsing/MessageTemplates.swift` | 不用等。两处改同一个文件，按顺序做，不同时做。用户另开对话做。 |
| P1 | 删一笔转帐要删两次。见[下面](#2027-01-03转帐手续费没地方填删转帐要删两次) | `BKDatabase/DAO.swift`（`RecordDAO.delete`）、`BKBackend/LedgerBackend.swift`、`UI/Common/RecordRowView.swift`、`UI/Common/RecordSwipe.swift` | 不用等（流水详情改样式的 PR #21 已合并）。动手前先问下面那几条。用户另开对话做。 |
| P2 | 手续费没有填的地方。见[下面](#2027-01-03转帐手续费没地方填删转帐要删两次) | `UI/Home/AddRecordView.swift`、`UI/Common/RecordEditor.swift`、`UI/Common/TransferSideFields.swift`、`BKBackend/LedgerBackend.swift` | 不用等，但跟删转帐都改 `LedgerBackend.swift`，不同时做；先写理解文档问用户。用户另开对话做。 |
| P1 | 真机复核剩下的：利息收入 U1–U4、全额退款 W2 | [真机清单](../guides/ios-swift-device-checklist.md) | 都等用户有这样的页、账单可截。其余 12-27 用户定算过，有问题再反馈，哪些真机上没看写在清单里。 |

**要等别的做完**（发布、验收和待定事项）

| 优先 | 事 | 主要文件 | 等什么 |
|---|---|---|---|
| 暂缓 | 官网更新日志补 411、421 | 工作区的 `website/assets/changelog.js` | 官网要重新做，先不改（用户 12-27 定），重做时一起补。官网只在 Windows 上改。 |
| 暂缓 | [无岛机型取消实时活动提醒](../decisions/0024-ios-swift-dynamic-island-category-picker.md#无岛机型取消实时活动提醒2026-12-22) | `CategorySnippetView.swift`、`IngestNotifier.swift`、`LiveCategoryActivity.swift` | 12-22 用户只要求记录，暂不改代码。实施前确认已选实时活动的旧设置如何迁移。 |

**其他已确认、等待开发的任务**

| 优先 | 事 | 等什么 |
|---|---|---|
| — | 暂无 | — |

## 2027-01-03　转帐：手续费没地方填、删转帐要删两次

用户 2027-01-03 看流水详情的设计稿时提的，先记下，另开对话做。下面的原因是照代码查的，没在手机上复现。

### 1. 删一笔转帐要删两次

- [ ] **用户说的**：删除一笔转帐要删两次，要修。
- **原因**：转帐在账本里是两笔（转出、转入，同一个 `transferGroupID`），首页合成一行。删除（`LedgerBackend.deleteRecord` → `RecordDAO.delete`）只删点的那一笔，另一笔留着，变回单独一行，要再删一次。流水详情右上角、列表左滑、资产页卡片详情走的都是它。
- **动手前问用户**：手动记的转帐两边一起删应该没有疑问；两条银行通知自动配成的、用户手动「合并」成的转帐，也是一起删，还是只删一边；在一张卡的详情里删，另一张卡的那笔要不要也没了（两边余额都会变）。「不记」（`skipRecord`）也只删一笔，要不要一样。
- **要注意**：手动「合并」成的转帐，现在故意只删点的那一笔，另一笔变回原来的支出或收入（测试 `testBreakingUpAMergedTransferNeverDeletesEitherSide`）。要改成一起删，就是推翻这一条，先问。
- **要带的测试**：BKCore 里删转帐以后两边余额对、不留孤零零的一笔；同一条通知再来不重新记上。

### 2. 手续费没有填的地方

- [ ] **用户说的**：现在没有输入手续费的地方。
- **现状**：记一笔、编辑流水里的转帐只能填「到账金额」，比转出少的部分算成手续费（`RecordRow.transferFeeMinor`），没有写着「手续费」的框。支出的手续费只有通知里写明的才有（`feeMinor`），手动记的、编辑的都填不了。
- **撞上的旧决定**：[ADR 0014](../decisions/0014-ios-swift-entry-types-and-categories.md)「差额不算支出」：转帐的手续费只体现在余额上，不进统计。如果要算支出，先问用户，改了要在 ADR 里写明。
- **动手前问用户**：只有转帐要填，还是支出也要；转帐填了手续费，到账金额是不是自动算出来（转出 − 手续费）；手续费算不算支出。

## 2027-01-02　待处理页：忽略过的还来、截图列两遍

用户 2027-01-02 提的，先记下，另开对话做。下面的原因是照代码查的，没在手机上复现。

### 1. 忽略过的通知，下次还会出现

- [ ] **用户说的**：点了「忽略」，下次同样的通知还会弹出来。「不记」应该用在这里：通知认错了、要忽略的时候。
- **原因**：「忽略」（`LedgerBackend.ignorePending`）只把这一条标成已处理，不记写法，所以下次同样的通知从头再认一遍，又进待处理。会记住写法的是「不记」（`LedgerBackend.skipRecord`），现在只放在已经记上账的流水详情里，没记上账的通知用不到。
- **能接着用的**：「不记」的写法存成 `MessageTemplate.isSkip`，识别时最先看（`MessageTemplates.firstSkip`）。做写法的 `MessageTemplates.skipPieces` 要先知道这一笔在哪一句；整条没认出的（`unrecognized`）没有 `draft`，得另定取哪一段。
- **要注意**：「可能与已有流水重复」那条的按钮是「是重复」，点了会并进原来那笔，不能变成以后都不记。真消费只是缺账户的（`noMatchingAccount`、`missingCardTail` 等）如果也记住，通知里没写店名时，以后同样写法的消费会全漏记，还没有提示。
- **动手前问用户**：在「忽略」旁边另加「以后这种通知都不记」，还是让「忽略」直接记住；哪几种原因的通知放这个按钮；流水详情里的「不记」留不留。

### 2. 同一张截图在「通知」和「没认出的截图」里各列一遍

- [ ] **用户要的**：通知来的只进「通知待处理」，截图来的只进「没认出的截图」。
- **原因**：去重只管整条没认出的（`ScreenshotInbox.covers` 只认 `reason == .unrecognized`）。认出了一部分、还缺东西的截图（没有对得上的账户、金额有歧义、看不出收支、可能重复），通知那块列一条，截图那块又列一张。首页横条也各算一次（`LedgerStore.coveredByScreenshots` 用的是同一个判断）。
- **撞上的旧决定**：[ADR 0028](../decisions/0028-ios-swift-screenshot-templates.md) 定的就是这种截图两边都列、截图那张写为什么等着。照用户这次说的改，要在 ADR 里写明推翻了这一条。
- **要注意**：「记上」「选账户」「记支出」「记收入」「是重复」「忽略」只在通知那条上有，截图那块只有「做成识别模板」「删除」。只藏掉通知那条，这些截图就没法记入了，按钮要一起挪过去。一张截图可能有好几条待处理。从卡片详情进来的待处理没有截图那一块。截图图片没留下来、只有文字的，也要定放哪。

## 2026-12-27　真机截图里看到的小问题

- [ ] 摘要卡片：英文、大号字时「Public Transit」显示成「Public Tra…」，正常字号是完整的。用户还没说要不要改。
- [ ] 真机测试脚本点「撤销上次导入」，菜单没弹出来，没查清是点的位置还是别的原因。用户 12-18 手动点是好的，所以先当脚本的问题；下次要用脚本测撤销导入时再查。

## 2026-12-22　Mac 本机编译

- 不做（用户 12-26：现在没有 Mac 了）。原来要查 Xcode 26.6 编译 `Bookkeeping/App/ScreenshotReader.swift:53` 的诊断失败，补回流水和仅余额账户两条分支都遇到过。打包照旧走 GitHub 的 CI。

## 2026-12-22　翻译表

- [x] 摘要卡片和待分类提示共 11 条已按原目录补入 `Localization/translations.py`。重新生成后，`Bookkeeping/Localizable.xcstrings` 未变。
- [x] （12-27 核对完，[PR #18](https://github.com/FY0627/Tacito-iOS/pull/18)）`build_catalog.py --check` 的 17 处里补了 3 处：「记录付款截图」动作那句话、演示店名、参数名「操作」。另修了脚本查不出的一处：摘要卡片的账户名没跟着语言。剩 15 处不用补：语言名称 2、繁体币种 4、内部文件名 2、Siri 短语 4（[ADR 0022](../decisions/0022-ios-swift-languages.md) 定了不翻译）、误报 3。
- [x] （12-27，[PR #19](https://github.com/FY0627/Tacito-iOS/pull/19)）`--check` 原来把 `${content}` 这类键当成 `%@`，动作那句话补没补都报没翻译。现在认得 `${…}`，只在真漏时才报，剩 12 处都不用补。

## 2026-12-22　重新导入银行卡

- [x] 用虚构的千万记账和钱迹文件对照构建 401 和 PR #10 合并后的代码。首次导入只有收入或转入也会建卡。删完再导，只有微信有新增时默认只建微信，新版勾选补回旧账能重建两张卡。PR #13 更新后的规则是只有账户资料不建卡，只有余额变更且余额非零、未隐藏时建卡。有流水即使结余为零也照常导入。见 [OtherAppInspectTests](../../ios-swift/Packages/BKCore/Tests/BKBackendTests/OtherAppInspectTests.swift)。

## 2026-12-20　iOS 模拟器上的英文短信余额

- [x] （12-21 `fix/2026-12-21-english-sms-balance` 改了，认标签前给字母中间的冒号补空格；模拟器上改前失败、改后全量通过，PR #7 12-21 合并）单独查 `ParserSampleTests.testDebitAndCreditMarksNextToTheAmount`。iPhone 16 Pro 模拟器（iOS 26.5）把 `Bal:NGN` 后的余额算成第二笔交易，第一笔的 `balanceAfter` 为空。改动前的 `7dd18e5` 单跑也复现，macOS 通过。修后两端都应只读出一笔支出，余额留在这笔的 `balanceAfter`。

## 2026-12-18　导入旧账和截图记账

以下三项已答完，见[理解文档](../intent/import-and-screenshot.md)和三份计划：[导入余额](../plans/import-balance.md)、[截图摘要卡片](../plans/screenshot-summary-card.md)、[旧账熟店分类](../plans/imported-merchant-category.md)。三项都已合并，摘要卡片已按用户指定的模拟器验收，真机未测项见清单 Q。

### 1. 导入余额

- [x] （2026-12-21 [import-balance](../plans/import-balance.md) 做完，PR #6）导入时逐个新账户判断。能可靠推算当前余额就自动保存，「整理账户」里可改，跳过也保留。算不出就留空，允许手填或跳过。

验收时用同一份账本覆盖三种情况：有足够信息算出余额、算出的余额恰好为 0、只有部分流水且不知道期初余额。前两种填实际数值，第三种留空。不能把流水净额当余额，也不能覆盖用户已校准的余额。

现状：[千万记账](../../ios-swift/Packages/BKCore/Sources/BKBackend/OtherApps/QianwanReader.swift)已按流水和余额变更推算。[钱迹导出缺少初始余额](../decisions/0032-ios-swift-other-apps-import-export.md)，[整理账户](../../ios-swift/Bookkeeping/UI/Profile/OtherAppImportViews.swift)输入框留空时还会用灰字显示账面金额。待核对反馈涉及的来源、文件是否完整，以及预填结果是否保存。

### 2. 截图记账摘要卡片和提示方式

- [x] （PR #9）待分类提示默认关闭。灵动岛（无岛机型为实时活动提醒）和摘要卡片只能选一种，灵动岛保留「仅提醒」和选分类两种模式。选完可在设置里试用，不改账。选摘要卡片后，截图识别成功且需要用户选分类时，直接在屏幕上半部展开大卡片，无需先点灵动岛。选关闭时只按普通通知设置提示。

卡片按行展示金额、收支类型、分类、账户、账户余额、时间和备注，底部放「完成」。待分类时能直接选分类。已自动归类的消费无需再点「完成」，有需要可到流水里改。

验收时分别看两类机型的三项选择和对应演示，确认一笔只提示一次，操作不会重复记账。[现有灵动岛](../decisions/0024-ios-swift-dynamic-island-category-picker.md)初次展开先显示提醒，收起后长按才看到分类按钮。用户侧载截图确认可在付款页面上直接展开。无岛和关闭实时活动的真机表现待查。

### 3. 导入过的商户仍要重新分类

- [x] （2026-12-21 [imported-merchant-category](../plans/imported-merchant-category.md) 做完，PR #5；手机上的 P1–P6 没测）截图记账能认出旧账中的同一家店，并沿用稳定的历史分类。用虚构账本复现「旧账里多次给同一家店选过同一分类，导入后再截图仍要手选」。

验收时对照三种商户：能匹配且历史分类稳定的，自动填分类，不再确认；确实首次消费或无法可靠判断的，按第 2 项提示选择；同一商户经营多种业务的，保留在流水里改分类的入口。

现状：[ADR 0032](../decisions/0032-ios-swift-other-apps-import-export.md)明确排除导入流水参与分类学习，[分类学习代码](../../ios-swift/Packages/BKCore/Sources/BKBackend/CategoryLearner.swift)和[导入测试](../../ios-swift/Packages/BKCore/Tests/BKBackendTests/OtherAppImportTests.swift)也执行这条规则。待核对旧账将店名放在商户字段还是备注、与截图识别出的名称能否对应。仅凭待分类不能断定导入失败。

2026-12-18 用户同意已导入和今后导入的旧账都能为截图提供分类依据，无需重导。完整店名备注可匹配，最近连续三笔同类才自动归，Tacito 内手动选择优先。保留导入流水不与新交易自动合并、不自动配对转账的规则。
