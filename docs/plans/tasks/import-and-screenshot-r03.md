# R03 已导入的熟店也能给新截图自动归类

状态：**待做**（2026-12-18 写）。来自[计划](../import-and-screenshot.md) R03（已确认）、[理解文档](../../intent/import-and-screenshot.md)问题 3、F4、F5、L10。

## 结果

以前在别家记账 App 里常去、分类一直一样的店，导进来以后，下一次截图直接归到那个分类，不用重新导入。拿不准的照旧待分类。

## 输入

先读：

- 计划 R03 的四步和验收；理解文档 F4、F5、问题 3 的回答（同意，已导入的也生效）、L10。
- [ADR 0032](../../decisions/0032-ios-swift-other-apps-import-export.md)（这次只改「旧账不参与分类」这一部分）、[分类学习](../../features/ios-swift-auto-bookkeeping/categories.md)（连续 3 次、饭点规则）。

要改的代码（`ios-swift/` 下）：

- `Packages/BKCore/Sources/BKBackend/CategoryLearner.swift`：第 54、61 行用 `record.source != .imported` 把导入流水排除在外。
- 只读参考：`OtherApps/QianwanReader.swift`、`QianjiReader.swift`、`OtherAppImport.swift`（店名只在备注里，钱迹还会拼上标签）。
- 测试：`Packages/BKCore/Tests/BKBackendTests/` 里分类学习的测试、`OtherAppImportTests.swift`、`OtherAppFixtures.swift`。

## 成功标准

先用两家编的文件，从读取一直走到截图入账，复现 F4、F5（现在不归类）；再改。BKCore 测试要覆盖：

1. 升级前已导入、这次新导入的各跑一遍：连续三笔同类的熟店，新截图直接归类，标成自动归类。
2. 只有两笔、最近三笔有分歧、同名不同店、分类已隐藏、收入支出混在一起、饭点变化：都留待选。
3. 用户在 Tacito 里手动选过或改过分类，以用户的为准，旧账不覆盖。
4. 备注里混了标签、打码账号、泛称、自由描述：不猜。
5. 撤销或删除那批旧账后再截一次：不再用它归类。
6. 旧账不跟新交易合并、不配转账、不配退款；原账不变；没有重复记账。普通通知的学习范围不变。

`bash ios-swift/ci/check-local.sh` 全过。

## 约束

- 只在 Tacito 本地没有依据时才看旧账；不把旧账批量写成用户的手动选择，不改写历史分类。
- 按收支方向分开比；先认明确的交易对方，没有才接受「整条备注就是店名」且和截图商户可靠匹配的。
- 和 R01 不改同一批文件，可以同时做。R02 要在本条做完后再做（R02 要看这里自动归完还剩不剩待分类）。
- 公开仓库，样本全部用编的。

## 输出

- 代码和测试，一到两个 `feat(ios-swift): …` 提交，正文写「导入余额和截图摘要计划 R03」。
- 同步：ADR 0032 加一段修订（旧账可作分类依据，只改这一部分）、`docs/features/ios-swift-auto-bookkeeping/categories.md`、`docs/product/screens.md` 加 L10（去掉「提议中」）、真机清单补一行、`STATUS.md`、`INDEX.md`。
- 本文件和计划里 R03 标「已完成」，写上提交号。
- 照 AGENTS.md 推到 `ios-swift`，推完就停。

## 停止条件

- 做完：六条测试都有且通过，`check-local.sh` 过，文档已同步、已推。说完成时说清没查的：App 编译、真机上截图的实际表现。
- 停下来问用户：店名匹配规则要比计划写的放宽；需要给导入流水加新字段（改数据库结构）；发现会影响普通通知的分类学习。
