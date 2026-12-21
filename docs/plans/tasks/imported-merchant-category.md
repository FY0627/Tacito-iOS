# 旧账熟店分类实施文档

状态：**进行中**（R01–R08 做完，在 `plan/imported-merchant-category`，PR #5，等合并）。用户 2026-12-21 已确认 [imported-merchant-category R01–R08](../imported-merchant-category.md)，连同 R07 的判定线和 R08 的预先选好。

## 结果

以前在别的记账 App 里常去、最近 3 笔分类一样的店，导进来以后，下一次截图直接归类，流水上标「自动」。归不了的，旧账里这家店用过的分类排在候选里，在 Tacito 选过的后面。「分类建议体检」多一段「旧账熟店」，用真的旧账比三餐的甲、乙两种规则。

## 输入

- [计划](../imported-merchant-category.md)（规则以它为准）、[理解文档](../../intent/import-and-screenshot.md)的 F4、F5、L10 和问题 3、[ADR 0032](../../decisions/0032-ios-swift-other-apps-import-export.md)、[ADR 0026](../../decisions/0026-ios-swift-meal-time-learning-and-lexicon.md)、[分类学习](../../features/ios-swift-auto-bookkeeping/categories.md)、[质量标准](../../quality/standard.md)。
- 在 `ios-swift/Packages/BKCore/` 下：
  - `Sources/BKBackend/CategoryLearner.swift`：`learn` 里排除 `source == .imported`，`autoDecision`、`learnedDecision`、`otherMealTimeCategory`、`suggestions`、`learnedCategories`、`usable`；
  - `Sources/BKBackend/MerchantName.swift` 的 `key`（只用，不改）、`Sources/BKBackend/MealTime.swift`（`MealTimes`、`MealSlot.meal(of:)`）；
  - `Sources/BKBackend/Categorizer.swift`（自动归在哪调用、怎么标 `categoryAuto`）、`Sources/BKBackend/Ingest/IngestEngine.swift`（合并、配对不碰导入的规则）；
  - `Sources/BKBackend/OtherApps/OtherAppImport.swift`（导入流水的交易对方、备注、分类怎么写进来，钱迹标签怎么拼在备注后）；
  - `Sources/BKBackend/CategoryCheckupReplay.swift`、`Sources/BKModel/Categories.swift` 的 `CategoryCheckup`；
  - `Tests/BKBackendTests/` 的 `CategoryLearningTests.swift`、`CategoryCheckupTests.swift`、`OtherAppImportTests.swift`、`OtherAppFixtures.swift`。
- App：`ios-swift/Bookkeeping/UI/Profile/CategoryCheckupView.swift`、`ios-swift/Bookkeeping/Localizable.xcstrings`、`ios-swift/Localization/translations.py`、`build_catalog.py`（新字照 [manage-categories-in-picker](../manage-categories-in-picker.md) 的做法先进 `translations.py` 再生成，生成后只多不少）。

## 成功标准

照计划的顺序做：R01 → R02 → R03 → R04 → R08 → R07 → R05 → R06。每条做完跑一次测试、提交一次。

- R01：`CategoryLearningTests` 新用例用 `OtherAppFixtures` 编的千万记账、钱迹文件，导入同一家店三笔同类后截图，改代码前断言失败（预期）。
- R02、R03：计划七问表里每条「怎样算做完」各有一个用例通过。用户在 Tacito 选过一次（`MerchantCategoryDAO` 有 `类型|店名键`）+ 旧账三笔别的分类 → 不自动归、留待选，用户选的排第一、预先选好；连续选够 3 次才自动归到用户选的（用户 12-21「R03 照现在」）。撤销导入后那批不参与。`learn` 照旧不学导入的流水，不往 `MerchantCategoryDAO` 写旧账。
- R04：店名来源三条（交易对方、整条备注的四种排除、`MerchantName.key` 为 nil）、最近 3 笔、隐藏和删掉算不一致，每条一个用例。旧账不看时间，饭点只看截图时间。甲、乙都写成参数（像 `streak`），默认甲。「早餐、午餐、午餐」在饭点：甲留待选、乙归这个饭点的那一餐，各一个用例。
- R08：计划七问表里的四个用例（Tacito 选过 A + 旧账 B → A、B 在前；只有旧账 B → B 第一、预先选好、不出小词库；B 隐藏 → 不出现；旧账午餐早上截图 → 早餐）。
- R07：`CategoryCheckupTests`：同一家店旧账「早餐、午餐、午餐、午餐」（第 4 笔在午饭时间）回放，第 4 笔乙归午餐、甲不归。正好 0 点 0 分 0 秒的不打分、算进跳过。体检前后账本和 `MerchantCategoryDAO` 不变。页面只显示笔数：打分几笔、跳过几笔、甲乙各自动归和归错几笔、候选第 1 个就对的笔数（不加旧账、加旧账两列）。
- R05：自动归的流水 `categoryAuto` 为真，能在流水里改。用例断言没有多出合并、配转账、配退款。普通通知的分类学习结果跟改之前一样。
- 计划的「验收」五条都有用例，升级前已导入、这次新导入各跑一遍。
- 每次提交前跑 `bash ios-swift/ci/check-local.sh`，全过。

## 约束

- 在 `plan/imported-merchant-category` 分支上做，从 `origin/ios-swift` 拉，在 worktree 里做（AGENTS.md「提交和推送」）。
- 只改上面「输入」列的代码文件、它们的测试，加 R06 的文档和 R07 的 evidence。`MerchantName.swift` 不改。改别的文件先停下问。顺手发现的问题记进 `docs/progress/TODO.md`，不在这条分支上改。
- 跟[导入余额](../import-balance.md)不碰同一个文件，可以同时做。[截图摘要卡片](../screenshot-summary-card.md)要等这份做完，两份都碰 `IngestNotifier.swift`：这份原则上不改它，真要改先停下问。
- 测试数据全是编的，不放真实店名、金额、截图（公开仓库）。R07 的 evidence 只写笔数。
- 不联网。App 层不直接 import `BKDatabase`。数据库访问留在现有的串行队列上。
- 不改分类面板、通知的界面和交互，只改候选的顺序和内容，加上体检页的一段。

## 输出

- 代码和测试：R01–R05、R07、R08，每条一个提交，说明带「imported-merchant-category R0x」，比如 `feat(ios-swift): imported-merchant-category R08 旧账用过的分类进候选`。
- ~~R07 的数：用户在自己手机上看体检页，把笔数报回来，照 [evidence/README.md](../../evidence/README.md) 新建一份 `docs/evidence/` 记录。照计划的判定线定甲或乙：两种加起来自动归的不到 20 笔，把数给用户，用户定；不然乙的归错率不超过甲加 2 个百分点用乙，超过用甲。~~ **被取代**（用户 12-21）：三餐基本没记过，不看手机上的数，直接用乙，不写 evidence（见计划 R04「12-21 改」）。甲的自动归代码删了，体检里的对比留着。
- R06 文档：ADR 0032 加修订（只改「旧账不参与截图分类」这一部分）、[分类学习](../../features/ios-swift-auto-bookkeeping/categories.md)的自动归、候选、体检三段、`docs/product/screens.md` 加 L10、真机清单加行、`docs/INDEX.md`、`docs/progress/STATUS.md`、本文件和计划的状态。
- 第一次推送就开 PR：`gh pr create --base ios-swift`，标题带「imported-merchant-category」，正文写做了哪几条、检查了什么、没验证什么（界面、真机、R07 的真实数据）。

## 停止条件

- R01 的新用例改代码前就通过了：说明现状跟 F4、F5 不一样，停下来告诉用户。
- 规则在代码里对不上，比如导入的流水没有交易对方、备注字段跟计划写的不一样，或者撤销导入后流水还在账本里：停下来问，不自己改规则。
- ~~R07 测试过了、PR 推上去以后，停下来请用户在手机上打开「分类建议体检」看数。用户叫了才跑真机测试。等数的时候可以先做 R05。~~
- ~~数回来了，照判定线定。落在「不到 20 笔」就问用户。~~（这两条被用户 12-21 的决定取代：直接用乙）
- 全部做完、`check-local.sh` 过了：照 AGENTS.md 看一次 `gh pr checks`，再问用户合不合并。合并后把本文件和计划都标「已完成」，写上提交号。
