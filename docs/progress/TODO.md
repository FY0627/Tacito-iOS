# 待办事项

## 先后顺序（2026-12-21 排）

按课程第 7 课排：先看要等谁、改哪些文件，再定 P0、P1。P0 是做完能让别的事开工的。四份计划都还是提议中，开工前要用户说「确认 R0x」。做完一件或计划改了依赖，回来改这张表。

**可以同时做**（一件一个对话，各用自己的分支和 worktree）

| 优先 | 事 | 主要改的文件 | 为什么排这里 |
|---|---|---|---|
| P0 | [旧账熟店分类](../plans/imported-merchant-category.md) R01–R08 | `CategoryLearner.swift`；R05 可能改 `IngestEngine.swift`；R07 改体检和 `Localizable.xcstrings` | 截图摘要卡片 R01 等它做完；R07 要用户在手机上看数 |
| P0 | [导入余额](../plans/import-balance.md) R01–R05 | `QianwanReader.swift`、`OtherAppImport.swift`、`OtherAppImportViews.swift` | 摘要卡片 R03 等它的 R02；计划写了跟熟店分类不改同一个文件 |
| P2 | 下面「英文短信余额」 | 短信解析和 `ParserSampleTests` | 跟上面两件不碰同一个文件；只在 iOS 模拟器上出错，要靠 CI 验 |

**要等别的做完**

| 优先 | 事 | 等什么 |
|---|---|---|
| P1 | [截图摘要卡片](../plans/screenshot-summary-card.md) R01–R06 | 熟店分类做完；用户答完计划里「开工前要用户回答的」四问；R01 要真机，手机同一时间只给一个对话用（熟店分类 R07 也要用）。R01 不过就停 |
| P2 | [利息收入](../plans/interest-income.md) R01–R04 | 用户答 Q1、Q2；熟店分类合并以后（两边都可能改 `IngestEngine.swift`） |

## 2026-12-20　iOS 模拟器上的英文短信余额

- [ ] 单独查 `ParserSampleTests.testDebitAndCreditMarksNextToTheAmount`。iPhone 16 Pro 模拟器（iOS 26.5）把 `Bal:NGN` 后的余额算成第二笔交易，第一笔的 `balanceAfter` 为空。改动前的 `7dd18e5` 单跑也复现，macOS 通过。修后两端都应只读出一笔支出，余额留在这笔的 `balanceAfter`。

## 2026-12-18　导入旧账和截图记账

以下三项已答完，见[理解文档](../intent/import-and-screenshot.md)和三份提议中的计划：[导入余额](../plans/import-balance.md)、[截图摘要卡片](../plans/screenshot-summary-card.md)、[旧账熟店分类](../plans/imported-merchant-category.md)。尚未改代码或真机验证。

### 1. 导入余额

- [ ] 导入时逐个新账户判断。能可靠推算当前余额就自动保存，「整理账户」里可改，跳过也保留。算不出就留空，允许手填或跳过。

验收时用同一份账本覆盖三种情况：有足够信息算出余额、算出的余额恰好为 0、只有部分流水且不知道期初余额。前两种填实际数值，第三种留空。不能把流水净额当余额，也不能覆盖用户已校准的余额。

现状：[千万记账](../../ios-swift/Packages/BKCore/Sources/BKBackend/OtherApps/QianwanReader.swift)已按流水和余额变更推算。[钱迹导出缺少初始余额](../decisions/0032-ios-swift-other-apps-import-export.md)，[整理账户](../../ios-swift/Bookkeeping/UI/Profile/OtherAppImportViews.swift)输入框留空时还会用灰字显示账面金额。待核对反馈涉及的来源、文件是否完整，以及预填结果是否保存。

### 2. 截图记账摘要卡片和开关

- [ ] 截图摘要卡片和灵动岛默认都关，由用户分别选择。开启卡片后，截图识别成功且需要用户选分类时，直接在屏幕上半部展开大卡片，无需先点灵动岛。关闭后按用户的通知和灵动岛设置提示。

卡片按行展示金额、收支类型、分类、账户、账户余额、时间和备注，底部放「完成」。待分类时能直接选分类。已自动归类的消费无需再点「完成」，有需要可到流水里改。

验收时分别看开关两种状态，确认操作不会重复记账。[现有灵动岛](../decisions/0024-ios-swift-dynamic-island-category-picker.md)初次展开先显示提醒，收起后长按才看到分类按钮。新样式能否在付款页面上直接展开，以及没有灵动岛或关闭实时活动时怎么显示，待真机验证。

### 3. 导入过的商户仍要重新分类

- [ ] 截图记账能认出旧账中的同一家店，并沿用稳定的历史分类。用虚构账本复现「旧账里多次给同一家店选过同一分类，导入后再截图仍要手选」。

验收时对照三种商户：能匹配且历史分类稳定的，自动填分类，不再确认；确实首次消费或无法可靠判断的，按第 2 项提示选择；同一商户经营多种业务的，保留在流水里改分类的入口。

现状：[ADR 0032](../decisions/0032-ios-swift-other-apps-import-export.md)明确排除导入流水参与分类学习，[分类学习代码](../../ios-swift/Packages/BKCore/Sources/BKBackend/CategoryLearner.swift)和[导入测试](../../ios-swift/Packages/BKCore/Tests/BKBackendTests/OtherAppImportTests.swift)也执行这条规则。待核对旧账将店名放在商户字段还是备注、与截图识别出的名称能否对应。仅凭待分类不能断定导入失败。

2026-12-18 用户同意已导入和今后导入的旧账都能为截图提供分类依据，无需重导。完整店名备注可匹配，最近连续三笔同类才自动归，Tacito 内手动选择优先。保留导入流水不与新交易自动合并、不自动配对转账的规则。
