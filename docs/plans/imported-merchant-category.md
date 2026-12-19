# 已导入的熟店也能给新截图自动归类

状态：**提议中**（2026-12-18 写，12-19 把 R03、R04 改成能直接判断的规则）。从原来合在一起的计划 `import-and-screenshot.md`（12-18 删了，内容见 git 历史 18daed4）的 R03 拆出来；12-18 那次「确认 R01–R03」是按旧编号确认的，作废，这份要重新确认。[理解文档](../intent/import-and-screenshot.md)问题 3 已答（同意，已导入的也生效），依据 F4、F5，流程 L10。

## 用户会看到什么

以前在别的记账 App 里常去、分类一直一样的店，导进来以后，下一次截图直接归类，不用重新导入。拿不准的照旧待分类。

## 范围

只调整 [ADR 0032](../decisions/0032-ios-swift-other-apps-import-export.md) 里「旧账不参与截图分类」这一部分。代码上是 `BKBackend/CategoryLearner.swift` 把 `source == .imported` 的流水排除在外。

### R01 先复现

用两家编的文件，从读取一直走到截图入账，复现 F4（店名只在备注里，钱迹还拼着标签）、F5（导入流水不参与学习）。

### R02 哪些旧账能当依据

已导入和今后导入的流水都可以，不用重新导入。只看还在账本里的有效记录，保留原备注和原分类。撤销导入后，那批记录不再参与。

### R03 Tacito 自己的选择优先

先走现有的交易性质规则。然后看这家店（同一收支方向、同一个店名键，见 R04）在 Tacito 里有没有用户选过分类（`MerchantCategoryDAO` 里有这个键的记录）：有过一次就只看 Tacito 的，不看旧账，就算还不够连续 3 次自动归类也一样。一次都没有，才看导入的记录。不把旧账写进 `MerchantCategoryDAO`。

### R04 怎么认是同一家店

按收支方向分开比。两边都用截图学分类现在用的 `MerchantName.key` 算出店名键，**键完全一样**才算同一家店；不做包含、近似、拼音或去掉分店名的匹配。

旧账这一笔的店名从哪来：

1. 有交易对方，用交易对方。
2. 没有，用备注，但整条备注要能当店名，下面几种都不用：备注里有「·」（钱迹的标签接在备注后面就用它，分不出哪段是店名）；有「，。、；！？」这类句子里的标点；跟任何一个分类名一样（「午饭」「超市」是泛称，不是店）。
3. `MerchantName.key` 认为不是商户的（打码账号、纯数字、只有支付渠道、收款码），不用。

同一个键、同一收支方向下，按交易时间取最近的 3 笔导入流水，看它们导入时映射成的分类：3 笔都一样、这个分类没隐藏没删，才自动归，饭点照[现有规则](../features/ios-swift-auto-bookkeeping/categories.md)。不到 3 笔或者 3 笔不一样，留待选。名字一样的两家不同的店认不出来，靠「3 笔一致」挡住大部分。

### R05 归类以后

标成自动归类，可以在流水里改。旧账仍不跟新交易自动合并、配转账、配退款；普通通知的分类学习范围不变。

### R06 文档和检查

ADR 0032 加一段修订（只改这一部分）、同步[分类学习](../features/ios-swift-auto-bookkeeping/categories.md)、screens.md 加 L10、真机清单、STATUS、INDEX。跑 `bash ios-swift/ci/check-local.sh`。

## 每一步的七问

12-20 照 [plans/README.md](README.md) 补的（工作区 W8 R02），只是把上面几条换成七问，没加要求。共 6 条，超过 5 条：最后一条只是文档收尾，前 5 条是同一件事的连续几步，不拆成两份。文件路径省掉了 `ios-swift/Packages/BKCore/Sources/`、`ios-swift/Packages/BKCore/Tests/`，开工前对着代码再核一遍。

| R | 现在到哪 | 要等谁 | 改哪些文件 | 改什么 | 怎样算做完 | 用什么检查 | 能不能同时做 |
|---|---|---|---|---|---|---|---|
| R01 | 未开始 | 无 | `BKBackendTests/CategoryLearningTests.swift`（新加复现用例，用 `OtherAppFixtures.swift` 编的两家文件） | 复现 F4、F5 | 改代码前新用例是红的：导入同一家店三笔同类以后截图，还是待分类 | 新用例在 `check-local.sh` 里失败（预期） | 第一步 |
| R02 | 未开始 | R01 | `BKBackend/CategoryLearner.swift`（不再一律排除 `source == .imported`） | 旧账能当依据，只看还在账本里的 | 已导入和新导入的旧账都参与；撤销导入后那批不再参与 | CategoryLearningTests 新用例 | R03、R04 都改这个文件，按顺序做 |
| R03 | 未开始 | R02 | `CategoryLearner.swift`（只读 `MerchantCategoryDAO`，不往里写旧账） | Tacito 选过就只看 Tacito | 用户在 Tacito 选过一次的店，旧账怎么样都不影响；没选过才看旧账 | 测试：选过一次 + 旧账三笔别的分类，归到用户选的 | 同上 |
| R04 | 未开始 | R02 | `CategoryLearner.swift`（用现成的 `BKBackend/MerchantName.swift` 的 `key`，不改它） | 怎么认同一家店、取最近 3 笔 | 验收的「直接归类」和「留待选」各条，每条一个用例都对 | CategoryLearningTests | 同上 |
| R05 | 未开始 | R04 | `CategoryLearner.swift` 或 `BKBackend/Ingest/IngestEngine.swift`（标自动归类） | 归类以后标记，不合并不配对 | 自动归的流水标「自动归类」、能在流水里改；没有多出合并、配转账、配退款 | 测试；验收「不误合并、不重复记账」 | 排在 R04 后 |
| R06 | 未开始 | R01–R05 | ADR 0032 修订、`docs/features/ios-swift-auto-bookkeeping/categories.md`、screens.md（L10）、真机清单、STATUS、INDEX | 文档跟代码对上 | 文档写的跟代码做的一样 | `bash ios-swift/ci/check-local.sh`；PR 上的打包过了 | 最后做 |

整份计划跟[导入余额](import-balance.md)不碰同一个文件，可以同时做；[截图摘要卡片](screenshot-summary-card.md)要等它做完。

## 验收

升级前已导入、这次新导入的各跑一遍：

- 连续三笔同类的熟店，新截图直接归类。
- 两笔、最近三笔有分歧、同名不同店、分类已隐藏、收入支出混在一起、饭点变化：都留待选。
- 用户改过分类的，以用户为准。
- 旧账撤销或删除后再截一次，不再用它归类。
- 不误合并、不重复记账、原账不变。

## 界面和状态

| 状态 | 什么时候出现 | 用户看到什么 | 怎么验收 |
|---|---|---|---|
| 正常 | 熟店 | 直接归类，标自动归类 | L10 |
| 空 | 没有旧账 | 跟现在一样待分类 | 空账本截图 |
| 这一段没有 | 旧账里没有能匹配的 | 待分类 | 不匹配的备注 |
| 出错 | 截图认不出 | 不归类、原账不变 | 构造失败 |

其他几种状态（字长、大字号、深色、读得慢、系统不给）这条不新增界面，沿用现有的待分类和通知。

## 执行和验证

- 先写能复现现状的测试，再改代码；验证结果出来前不标已完成。
- 和[导入就保存余额](import-balance.md)改的文件不重叠，可以两个对话同时做。[截图摘要卡片](screenshot-summary-card.md)要等这份做完（它要看自动归完还剩不剩待分类，两份都碰 `IngestNotifier.swift`）。
- 确认后写一份实施文档，见 [tasks/](tasks/README.md)。
