# 实施文档：导入余额（import-balance R01–R05）

状态：**已完成**（PR #6 合并，`d104ea5`；K9、K10 用户在手机上测过）。原状态：R01–R05 在分支上做完（2026-12-21 写，用户当天「确认 R01–R05」）。提交：R01 `e4efb75`、R02 `f23badf`、R03 `1c1b396`、R04 `1ce0f3f`，R05 见 STATUS。计划：[import-balance.md](../import-balance.md)。分支 `plan/import-balance`。

## 1. 结果

从千万记账导入后，能算准的账户余额导入时就存好，跳过「整理账户」也在，等于千万记账里显示的数；钱迹的账户、千万记账里有一笔看不懂的账户空着（灰色「0.00」），用户自己填或跳过。

## 2. 输入

- 计划 [import-balance.md](../import-balance.md)（R01–R05、验收、R04 空框显示）。
- 代码（路径省掉 `ios-swift/Packages/BKCore/`）：
  - `Sources/BKBackend/OtherApps/QianwanReader.swift`（`accounts`：现在把所有没删的流水都加起来，认不出的类型跳过）
  - `Sources/BKBackend/OtherApps/ForeignLedger.swift`（`ForeignAccount.balanceMinor`）
  - `Sources/BKBackend/OtherApps/OtherAppImport.swift`（`ImportAccountResolver` 建账户：初始余额 0，时间是这份账最早一笔前 1 秒）
  - `Sources/BKBackend/OtherApps/LedgerBackend+OtherApps.swift`（`tidyImportedAccount` 用 `AccountDAO.setOpeningBalance(… at: now)` 存校准余额）
  - `Sources/BKBackend/LedgerBackend.swift` `balanceSummaries`：余额 = 校准余额 + 到达时间（导入的是原时间）晚于校准时间的流水
  - `ios-swift/Bookkeeping/UI/Profile/OtherAppImportViews.swift`（`ImportTidyView`）、`DataImportView.swift`（`prefillBalances`、`tidied`）
  - 测试：`QianwanReaderTests`、`OtherAppImportTests`、`QianjiReaderTests`、`OtherAppSampleTests`、`BackupImportTests`

## 3. 成功标准

照计划「验收」，每条一个 BKCore 测试：

1. 甲期初 100、收入 20：导入后不开整理页，余额 120；整理页没改就完成、再算，还是 120；之后再记一笔 5 元支出，115。
2. 乙合计 0 存 0，丙负数存负数；丁（钱迹）、戊（千万记账里有一笔 `type` 不是 1、2、3）没存余额，同一次导入的甲乙丙照样存。
3. 手填（或卡片信息里改）过的账户，重复导入不覆盖。
4. 有一笔晚于导入那一刻的支出：只减一次。
5. 部分勾选（R10 没勾的）、配不上的转账、余额变更不导：余额还是千万记账的合计。
6. 撤销（数据库副本覆盖回去）、备份导出再导入：金额和笔数对。
7. 导入失败（写事务里出错）：什么都没存。
8. 整理页的判断（这个账户有没有存余额、存的是多少）放在 BKBackend，有测试：导入时存了的返回现在的余额；没存的返回 nil。

`bash ios-swift/ci/check-local.sh` 过；PR 上「iOS Swift Build」过。

## 4. 约束

- 只动这些文件：上面「输入」里列的代码和测试；文档只动计划、这份实施文档、ADR 0032、`docs/product/screens.md`（S5-A3、L6）、真机清单 K 组、STATUS、INDEX。
- 不改全局资产合计的口径；钱迹账户照旧从 0 起算（卡上是导入流水的合计），只是整理页不再把它当余额灰字显示。
- 只给这次导入新建的账户存；已有的账户不存、不重置。
- 「导入那一刻」= `OtherAppImport.run` 的 `now`（`LedgerBackend.clock()`）。千万记账的流水留到导入时再按 `now` 加，不在读文件时加（读文件和点「导入」之间可能隔了一会儿）。
- 跟 [旧账熟店分类](../imported-merchant-category.md) 不改同一个文件。
- 不联网；数据库访问照旧在数据库队列上。

## 5. 输出

- R01：`ForeignAccount` 带上每个账户的流水（时间、带正负的金额，认不出的是 nil），`balance(at:)` 只加到那一刻；`QianwanReader.accounts` 改成填流水。测试：晚于那一刻的不算、合计 0 是 0。
- R02：`balance(at:)` 遇到那一刻之前有认不出的一笔返回 nil；钱迹的账户没有流水信息，返回 nil。测试：钱迹、认不出的各一条，同一次的别的账户照样有。
- R03：`OtherAppImport.run` 里新建的账户按 `now` 算余额，在同一个写事务里 `setOpeningBalance(at: now)`；导入建的初始余额时间不晚于 `now` 前 1 秒（只有晚于今天的流水时也成立）。测试：验收 1、4、5、6、7。
- R04：BKBackend 加判断「这个导入新建的账户存了余额没有」（初始余额时间不早于账户建的时间就算存了），整理页用它：存了的黑字显示现在的余额，没存的空着、灰色「0.00」；只提交改了的；去掉 `prefillBalances`。测试：验收 8，验收 1 的「没改就完成」。
- R05：同步 ADR 0032、screens.md、真机清单 K 组、STATUS、INDEX；跑 `check-local.sh`；推、开 PR。
- 每条 R 一个提交，说明写「import-balance R0x」。

## 6. 停止条件

- 停下来问用户：发现要改上面没列的文件或行为（比如要改余额的算法、要改钱迹账户在卡上的数）；测试表明计划的某条跟现有已确认规则冲突。
- 做完：R01–R05 都提交、`check-local.sh` 过、推上去开了 PR。然后照 AGENTS.md「检查都过了才合」看一次检查，问用户合不合。
