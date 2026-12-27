# 余额对不上时填现在的数，差额记成「没记上」

状态：**已完成**（2026-12-27，[PR #17](https://github.com/FY0627/Tacito-iOS/pull/17) 已合并）。真机没测。用户 2026-12-26 确认 [balance-gap R01–R03](../2026-12-26-balance-gap.md)，跨月每月一笔。

## 结果

在「卡片信息 › 编辑」现有的「校准余额」里填现在实际有多少，保存后余额就是这个数，差额自动记进这个月的「没记上」。同一个账户、币种、月份只有一笔，补记漏的账它自动变小，删掉它余额不变。

## 输入

先读[计划](../2026-12-26-balance-gap.md)和[理解文档](../../intent/missed-records-and-interest.md)问题 10–16、[ADR 0014](../../decisions/0014-ios-swift-entry-types-and-categories.md)「校准余额」。代码以 `ios-swift/` 为起点，后端在 `Packages/BKCore/Sources/`：

- 余额怎么算、怎么存：`BKBackend/LedgerBackend.swift` 的 `balanceSummaries`、`updateAccount`、`setOpeningBalance`、`similarRecords`；`BKDatabase/DAO.swift` 的 `AccountDAO.setOpeningBalance`、`RecordDAO.forBalance`。
- 哪些查询要排除这笔：`DAO.swift` 里写着 `source <> 'import'` 的每一处；`BKBackend/Ingest/IngestEngine.swift` 的 `possibleDuplicate`、`linkTransfer`（只读，排除写在 `DAO.swift` 的查询里）；`BKBackend/CategoryLearner.swift`。
- 表和分类：`BKDatabase/Migrations.swift`（现在到 19）、`BKModel/Categories.swift` 的 `CategoryKey`、`BKModel/Records.swift` 的 `SourceKind`。
- 写事务：`BKDatabase/Database.swift` 的 `write`、`writeSync`。`BKDatabase` 不能依赖 `BKBackend`，提交前要跑的重算由 `LedgerBackend` 交进去（`Database.setBeforeCommit`）。
- 备份：`BKBackend/BackupImport.swift` 的 `tables`、整份恢复和 `merge`。
- 界面：`Bookkeeping/UI/Assets/CardInfoView.swift`、`Bookkeeping/UI/Common/MoneyInput.swift` 的 `BalanceInput`、`OpeningBalanceRow`。后者在添加账户、导入后整理账户里也用，那两处不变。

## 成功标准

- **R01**：计划验收 1–4、8、9 里不涉及自动减的部分，每个数都有测试对上。
- **R02**：验收 5–7，和 9 里「恢复后还会自动减」，每个数都有测试对上；原有 BKCore 测试全过。
- **R03**：编辑页灰字是账上的数，填的数跟上次校准一样也能存，栏下小字没了，三种语言都有译文。验收 10、11 写进真机清单，没测就写没测。

## 约束

- PR #16 合并后，从 `origin/ios-swift` 建 `plan/2026-12-26-balance-gap`，在 worktree 里做。只动计划七问列出的文件，加上计划和本文档。`STATUS.md`、`TODO.md` 不在分支上改，合并以后再补。
- 按 R01、R02、R03 的顺序做，三步在同一个 PR 里合并。R01、R02 共用迁移 20，合并前不发 TestFlight。
- 开工时先看最新迁移还是不是 19；别的改动先占了 20，就往后顺延，在这里记下来。
- 不弹框，不加说明文字，不加新入口，不改点卡面收起详情的手势。
- 不联网，不加第三方依赖，测试只用编的数据。

## 输出

- 每步先写会失败的测试，再改代码，跑 `bash ios-swift/ci/check-local.sh`，过了提交一次，进度写在 PR 正文里。
- 第一次推就开 PR，标题带「balance-gap R01–R03」，正文写做了哪几条、检查了什么、没验证什么。
- 文档：ADR 0014 加修订，`screens.md` 加 S12、S12-A1、L12，真机清单加一节，`INDEX.md` 加新文件。

## 停止条件

- 发现计划没写到的情况，或者要动七问以外的文件，停下来问用户。
- 三步做完、检查过了，问用户合不合并。合并后把计划和本文档标成已完成，写上提交号和没测的项。
