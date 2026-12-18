# R01 导入就保存余额，跳过整理也保留

状态：**待做**（2026-12-18 写）。来自[计划](../import-and-screenshot.md) R01（已确认）、[理解文档](../../intent/import-and-screenshot.md)问题 1、F1–F3。

## 结果

从千万记账、钱迹导入后，新建账户里能可靠算出的余额，在导入时就存好；点「跳过」也保留。算不出的账户，整理页的余额框留空，不拿 0 或灰色净额占位。

## 输入

先读：

- 计划 R01 的四步和验收；理解文档 F1–F3、问题 1 的回答（选 A）。
- [界面编号](../../product/screens.md) S5-A2 至 A5、L6。
- [ADR 0032](../../decisions/0032-ios-swift-other-apps-import-export.md)、[搬旧账计划](../other-apps-import-export.md) R07。

要改的代码（`ios-swift/` 下）：

- `Packages/BKCore/Sources/BKBackend/OtherApps/`：`QianwanReader.swift`（按账户合计）、`QianjiReader.swift`（缺期初）、`OtherAppImport.swift`（写进账本、新账户从 0 起算）、`LedgerBackend+OtherApps.swift`（部分勾选、整理账户）。
- `Bookkeeping/UI/Profile/DataImportView.swift`、`OtherAppImportViews.swift`（整理账户的预填、「完成」「跳过」）。
- 测试：`Packages/BKCore/Tests/BKBackendTests/OtherAppImportTests.swift`、`OtherAppFixtures.swift`（编的两家文件）。

## 成功标准

先写会失败的测试，再改代码。下面这几条在 BKCore 测试里都要有：

1. 甲：期初 100 元、收入 20 元。导入后直接退出、点「跳过」、点「完成」后再打开，都是 120 元。
2. 整理期间甲又多一笔 5 元支出，没改余额就是 115 元。
3. 乙余额为 0，显示 0；丙为负数，显示负数；丁缺期初（钱迹），余额框空白，账面统计口径不变。
4. 手填过余额以后再导一次，不覆盖；已有账户不写推算值。
5. 部分勾选、未知类型、转账（两边和手续费各算一次）、未来流水、撤销导入、备份恢复：金额和笔数都对得上。
6. 预览不落账；导入失败整体回滚。
7. 金额用整数最小单位。

`bash ios-swift/ci/check-local.sh` 全过。

## 约束

- 只处理这次导入新建的账户。不改全局资产合计的口径。
- 算不准就留空，不猜；拿不准算不算「可靠」时停下来问。
- 数据库访问和计算放在专用串行队列上；依赖方向 `App → BKBackend → BKDatabase → BKModel` 不变。
- 公开仓库，测试数据全部用编的。
- 和 R03 不改同一批文件，可以两个对话同时做；和 R02 无关。

## 输出

- 代码和测试，一到两个 `feat(ios-swift): …` 提交，正文写「导入余额和截图摘要计划 R01」。
- 同步：ADR 0032（导入时存余额）、`docs/product/screens.md` 的 S5-A3 和 L6、[真机清单](../../guides/ios-swift-device-checklist.md) K 组补一行、`docs/progress/STATUS.md`、`docs/INDEX.md` 对应行。
- 本文件和计划里 R01 标「已完成」，写上提交号。
- 照 AGENTS.md 推到 `ios-swift`，推完就停。

## 停止条件

- 做完：上面七条测试都有且通过，`check-local.sh` 过，文档已同步、已推。说完成时说清没查的：App 编译（CI 才跑）、整理页在真机上的样子。
- 停下来问用户：要改数据库结构；发现某家的文件里看不出余额可不可靠，计划没说怎么办；要动已有账户或全局合计。
