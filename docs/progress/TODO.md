# 待办事项

## 先后顺序（2026-12-21 排）

按课程第 7 课排：先看要等谁、改哪些文件，再定 P0、P1。P0 是做完能让别的事开工的。导入余额 12-21 做完合并（PR #6），旧账熟店分类 12-21 做完合并（PR #5），英文短信余额 12-21 修好合并（PR #7），都从表里去掉；截图摘要卡片 R01–R07 已确认，R07 已认可，R01 等用户体验和真机验证。利息收入仍为提议中。做完一件或计划改了依赖，回来改这张表。

**可以同时做**（一件一个对话，各用自己的分支和 worktree）

现在没有：下面几件都在等用户回答。

**要等别的做完**

| 优先 | 事 | 等什么 |
|---|---|---|
| P1 | [截图摘要卡片](../plans/screenshot-summary-card.md) R01–R07 | [R07 第一稿](../product/screenshot-summary-card.md)已认可。[R01 模拟器探针](../evidence/2026-12-21-probe-screenshot-summary-card.md)已演示，等用户体验、真机付款页验证。后续 `RecordPaymentScreenshotIntent.swift` 与利息收入 R02 错开，R01 未过不做 R02–R05 |
| P2 | [利息收入](../plans/interest-income.md) R01–R04 | 三种样本已核对，等审核流水备注、按产品认银行、同一银行多张储蓄卡时的选择和防误读规则、确认编号。确认后 R01 识别、R04 存储可与摘要设计并行；R02 改 `RecordPaymentScreenshotIntent.swift`、`LedgerBackend.swift`，与摘要 R01、R03–R05 错开；R03 写备注等 R02 |

## 2026-12-20　iOS 模拟器上的英文短信余额

- [x] （12-21 `fix/2026-12-21-english-sms-balance` 改了，认标签前给字母中间的冒号补空格；模拟器上改前失败、改后全量通过，PR #7 12-21 合并）单独查 `ParserSampleTests.testDebitAndCreditMarksNextToTheAmount`。iPhone 16 Pro 模拟器（iOS 26.5）把 `Bal:NGN` 后的余额算成第二笔交易，第一笔的 `balanceAfter` 为空。改动前的 `7dd18e5` 单跑也复现，macOS 通过。修后两端都应只读出一笔支出，余额留在这笔的 `balanceAfter`。

## 2026-12-18　导入旧账和截图记账

以下三项已答完，见[理解文档](../intent/import-and-screenshot.md)和三份计划：[导入余额](../plans/import-balance.md)、[截图摘要卡片](../plans/screenshot-summary-card.md)、[旧账熟店分类](../plans/imported-merchant-category.md)。前后两项已合并，摘要卡片待真机验证。

### 1. 导入余额

- [x] （2026-12-21 [import-balance](../plans/import-balance.md) 做完，PR #6）导入时逐个新账户判断。能可靠推算当前余额就自动保存，「整理账户」里可改，跳过也保留。算不出就留空，允许手填或跳过。

验收时用同一份账本覆盖三种情况：有足够信息算出余额、算出的余额恰好为 0、只有部分流水且不知道期初余额。前两种填实际数值，第三种留空。不能把流水净额当余额，也不能覆盖用户已校准的余额。

现状：[千万记账](../../ios-swift/Packages/BKCore/Sources/BKBackend/OtherApps/QianwanReader.swift)已按流水和余额变更推算。[钱迹导出缺少初始余额](../decisions/0032-ios-swift-other-apps-import-export.md)，[整理账户](../../ios-swift/Bookkeeping/UI/Profile/OtherAppImportViews.swift)输入框留空时还会用灰字显示账面金额。待核对反馈涉及的来源、文件是否完整，以及预填结果是否保存。

### 2. 截图记账摘要卡片和提示方式

- [ ] 待分类提示默认关闭。灵动岛（无岛机型为实时活动提醒）和摘要卡片只能选一种，灵动岛保留「仅提醒」和选分类两种模式。选完可在设置里试用，不改账。选摘要卡片后，截图识别成功且需要用户选分类时，直接在屏幕上半部展开大卡片，无需先点灵动岛。选关闭时只按普通通知设置提示。

卡片按行展示金额、收支类型、分类、账户、账户余额、时间和备注，底部放「完成」。待分类时能直接选分类。已自动归类的消费无需再点「完成」，有需要可到流水里改。

验收时分别看两类机型的三项选择和对应演示，确认一笔只提示一次，操作不会重复记账。[现有灵动岛](../decisions/0024-ios-swift-dynamic-island-category-picker.md)初次展开先显示提醒，收起后长按才看到分类按钮。新样式能否在付款页面上直接展开，以及没有灵动岛或关闭实时活动时怎么显示，待真机验证。

### 3. 导入过的商户仍要重新分类

- [x] （2026-12-21 [imported-merchant-category](../plans/imported-merchant-category.md) 做完，PR #5；手机上的 P1–P6 没测）截图记账能认出旧账中的同一家店，并沿用稳定的历史分类。用虚构账本复现「旧账里多次给同一家店选过同一分类，导入后再截图仍要手选」。

验收时对照三种商户：能匹配且历史分类稳定的，自动填分类，不再确认；确实首次消费或无法可靠判断的，按第 2 项提示选择；同一商户经营多种业务的，保留在流水里改分类的入口。

现状：[ADR 0032](../decisions/0032-ios-swift-other-apps-import-export.md)明确排除导入流水参与分类学习，[分类学习代码](../../ios-swift/Packages/BKCore/Sources/BKBackend/CategoryLearner.swift)和[导入测试](../../ios-swift/Packages/BKCore/Tests/BKBackendTests/OtherAppImportTests.swift)也执行这条规则。待核对旧账将店名放在商户字段还是备注、与截图识别出的名称能否对应。仅凭待分类不能断定导入失败。

2026-12-18 用户同意已导入和今后导入的旧账都能为截图提供分类依据，无需重导。完整店名备注可匹配，最近连续三笔同类才自动归，Tacito 内手动选择优先。保留导入流水不与新交易自动合并、不自动配对转账的规则。
