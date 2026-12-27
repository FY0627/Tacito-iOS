# 待办事项

## 先后顺序（2026-12-27 核对）

按课程第 7 课排：先看要等谁、改哪些文件，再定 P0、P1。P0 是做完能让别的事开工的。最近发出去的是构建 411（12-22，`testflight/411`，`0c62d7d`），含补回流水（PR #10）和仅余额账户（PR #13）。利息截图（[PR #14](https://github.com/FY0627/Tacito-iOS/pull/14)）、微信充值配对（[PR #15](https://github.com/FY0627/Tacito-iOS/pull/15)）和微信退款（[PR #16](https://github.com/FY0627/Tacito-iOS/pull/16)）12-26 已合并，校准余额差额记成「没记上」（[balance-gap](../plans/2026-12-26-balance-gap.md)，[PR #17](https://github.com/FY0627/Tacito-iOS/pull/17)）和三处漏掉的翻译（[PR #18](https://github.com/FY0627/Tacito-iOS/pull/18)）12-27 已合并，还没发。做完一件或计划改了依赖，回来改这张表。

**可以同时做**（一件一个对话，各用自己的分支和 worktree）

| 优先 | 事 | 主要文件 | 等什么 |
|---|---|---|---|
| P1 | 真机复核：晚餐自动归类 D4、演示数据 F4–F5、利息收入 U1–U4、旧账熟店 P1–P6、摘要卡片 Q1–Q4 的真机部分、关于页 I4、补回流水 K11–K14、仅余额账户 K15–K17 | [真机清单](../guides/ios-swift-device-checklist.md) | 用户自己测，手机要装构建 411（K11–K17 在 401 上没有）。手机只有一台，一项一项来。 |
| P2 | 翻译检查脚本认不出 `${…}` 的键，动作那句话一直误报，真漏了也看不出来（见下面「翻译表」） | `Localization/build_catalog.py` | 不用等。 |

**要等别的做完**（发布、验收和待定事项）

| 优先 | 事 | 主要文件 | 等什么 |
|---|---|---|---|
| P1 | 发下一个 TestFlight 构建，含 PR #14–#18 | [CHANGELOG](../../CHANGELOG.md)、[真机清单](../guides/ios-swift-device-checklist.md) | 代码都已合并，用户 12-27 说自己去开。 |
| P1 | 补构建 411 的收尾：更新日志加一节、K11–K17 标构建号；官网更新日志也没有 411，用户说了再改 | [CHANGELOG](../../CHANGELOG.md)、[真机清单](../guides/ios-swift-device-checklist.md)、工作区的 `website/assets/changelog.js` | 等下一个 TestFlight 跑完，和新构建的更新日志一起写（用户 12-27 定）。官网只在 Windows 上改。 |
| P1 | 微信充值、提现配对 V1–V2 和微信退款 W1–W3、校准余额差额 X1–X7、卡片和快捷指令的繁体英文 Q5 真机验收 | [真机清单 Q、V、W、X](../guides/ios-swift-device-checklist.md) | 等装上含 PR #15–#18 的构建，411 不含。 |
| 暂缓 | [无岛机型取消实时活动提醒](../decisions/0024-ios-swift-dynamic-island-category-picker.md#无岛机型取消实时活动提醒2026-12-22) | `CategorySnippetView.swift`、`IngestNotifier.swift`、`LiveCategoryActivity.swift` | 12-22 用户只要求记录，暂不改代码。实施前确认已选实时活动的旧设置如何迁移。 |

**其他已确认、等待开发的任务**

| 优先 | 事 | 等什么 |
|---|---|---|
| — | 暂无 | — |

## 2026-12-22　Mac 本机编译

- 不做（用户 12-26：现在没有 Mac 了）。原来要查 Xcode 26.6 编译 `Bookkeeping/App/ScreenshotReader.swift:53` 的诊断失败，补回流水和仅余额账户两条分支都遇到过。打包照旧走 GitHub 的 CI。

## 2026-12-22　翻译表

- [x] 摘要卡片和待分类提示共 11 条已按原目录补入 `Localization/translations.py`。重新生成后，`Bookkeeping/Localizable.xcstrings` 未变。
- [x] （12-27 核对完，[PR #18](https://github.com/FY0627/Tacito-iOS/pull/18)）`build_catalog.py --check` 的 17 处里补了 3 处：「记录付款截图」动作那句话、演示店名、参数名「操作」。另修了脚本查不出的一处：摘要卡片的账户名没跟着语言。剩 15 处不用补：语言名称 2、繁体币种 4、内部文件名 2、Siri 短语 4（[ADR 0022](../decisions/0022-ios-swift-languages.md) 定了不翻译）、误报 3。
- [ ] `--check` 把 `${content}` 这类键当成 `%@`，动作那句话补没补都报没翻译。让它认得 `${…}`，这 3 处就只在真漏时才报。未排期。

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
