# interest-income R01–R04 实施文档

状态：**已完成**（2026-12-21），见[计划](../interest-income.md)。

提交按顺序为 R01 `96ab5e5`、R04 `901b97c`、R02 `4646cfe`、R03 本提交（`feat(ios-swift): interest-income R03 流水备注显示产品和读数日期`）。

## 结果

主动截图读出累计收益。每个账户、每个产品首次只记起点，以后增加才入账，日期放流水备注。恢复账本后接着算。

## 输入

- [理解文档](../../intent/missed-records-and-interest.md)问题 4–7、9，[计划](../interest-income.md)的三种版式、账户选择、差额规则和验收表。
- BKCore 的 `Parsing/ScreenshotParser.swift`、`Ingest/IngestEngine.swift`、`LedgerBackend.swift`、`BKModel/Ingest.swift`、`BKDatabase/Migrations.swift`、`DAO.swift` 和 `BackupImport.swift`。入口见 `RecordPaymentScreenshotIntent.swift`、`AppDiagnostics.swift`，留图和通知见 `ScreenshotInbox.swift`、`IngestNotifier.swift`。

## 成功标准

1. R01 先验证位置和账户。两个钱包读下方，银行读上方。无标题、广告、遮挡、百分数、多个候选不能取错。只有一张对应储蓄卡自动匹配，无卡和多卡进待处理。
2. R04 迁移旧库，备份替换和合并后按映射的账户读回金额、日期和选卡结果。
3. R02 只让主动图片入口更新起点，保留模板优先。按计划例表只入两笔共 280 分，同数、变小、旧图不推进，失败一起回滚，选卡后用原时间。首次和无增长不报付款失败。
4. R03 备注用产品和两次读数日期，同日只写一天，跨年带年份。修改备注不影响后续差额。按计划验收列表、详情和通知。

## 约束

`plan/interest-income` 只改上述入口、解析和入账、备份和数据库及对应测试、计划、索引和进度。与摘要卡片错开共用文件。只用虚构数据写测试，真实图片和识别结果留在仓库外。沿用原串行事务，不改账户详情和分类流程。

## 输出

按 R01、R04、R02、R03 顺序先写失败用例，每步检查后提交，在同一分支开 PR。测试见 ScreenshotTests、DatabaseTests、BackupImportTests。Mac 跑源码检查和 BKCore 测试，记录未验证项。

Mac 源码检查通过，BKCore 667 项，660 项通过，7 项缺通知回放、导入及截图样本库而跳过。另用 Mac 本机三张图和内存账本核对读数位置、第一次和重复不入账，并在内存里模拟各增长 1 分，分别只入账 1 分。没有在手机上触发快捷指令，未核对通知、列表与详情的多语言和大号字排版。

## 停止条件

遇到已确认规则冲突或要改变范围时先问用户。四步完成且本机检查通过后查看一次 PR 检查，未获同意不合并。Mac 不操作手机。
