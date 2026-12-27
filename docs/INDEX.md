# 文档与代码索引

按关键词找该读的文档和该看的目录。函数名直接搜代码，这里不列。新增、移动或删除模块、文档、决策时同步更新本文件；目录职责和 docs 下各文件夹放什么，见[项目画像](agents/project-profile.md)。

代码路径：`App/`、`UI/`、`Intents/` 在 `ios-swift/Bookkeeping/` 下；`BKModel/`、`BKDatabase/`、`BKBackend/` 在 `ios-swift/Packages/BKCore/Sources/` 下。自动记账文档在 [features/ios-swift-auto-bookkeeping/](features/ios-swift-auto-bookkeeping/README.md)（下表简写 `自动记账/`）。

| 关键词 | 文档 | 代码 |
|---|---|---|
| 现在做到哪、下一步、还没验证什么 | [progress/STATUS.md](progress/STATUS.md) | — |
| 导入余额自动保存、截图摘要卡片、待分类提示方式三选一、交互演示、灵动岛默认关闭、导入商户分类 | [待办](progress/TODO.md)、[理解文档](intent/import-and-screenshot.md)、三份计划：[导入余额](plans/import-balance.md)（已完成，[实施文档](plans/tasks/import-balance.md)）、[截图摘要卡片](plans/screenshot-summary-card.md)（已完成，[通知说明](features/ios-swift-auto-bookkeeping/notifications.md)、[S10/S11/L11](product/screens.md)、[真机清单 Q](guides/ios-swift-device-checklist.md)、[0024](decisions/0024-ios-swift-dynamic-island-category-picker.md)、[0027](decisions/0027-ios-swift-snippet-category-picker.md)，[实施文档](plans/tasks/screenshot-summary-card.md)、[R07 设计稿已认可](product/screenshot-summary-card.md)、[R01 模拟器探针](evidence/2026-12-21-probe-screenshot-summary-card.md)）、[旧账熟店分类](plans/imported-merchant-category.md)（已完成，[实施文档](plans/tasks/imported-merchant-category.md)，[0032 修订 2026-12-21](decisions/0032-ios-swift-other-apps-import-export.md)、[screens.md](product/screens.md) L10、[真机清单](guides/ios-swift-device-checklist.md) P） | `UI/Snippet/CategorySnippetView.swift`、`Intents/RecordPaymentScreenshotIntent.swift`、`BKBackend/LedgerBackend+ScreenshotCard.swift`、`ScreenshotCardTests.swift` |
| 质量标准：App 承诺的四件事（数据不丢、金额算对、不联网、字不被切掉；Q4 旧手机流畅 12-15 删了），每件怎么查；用户说「检查」时 CI 截首页、统计查字被切掉、标红（推送不触发），哪些文件算界面、对比度白名单 | [quality/standard.md](quality/standard.md)、[探针](evidence/2026-12-13-probe-ui-snapshots.md)、[安全网计划](plans/app-layer-safety-net.md) R10 | `ios-swift/ci/{source-checks,test}.sh`、`.github/workflows/ios-swift-ui-snapshots.yml`、`ios-swift/ci/ui-snapshots*`、`ios-swift/BookkeepingUITests/`、`BKCore/Sources/DemoFixture/` |
| 本机检查（Mac 原生 Swift、Windows Docker）、改完怎么验证、它不覆盖什么 | [agents/project-profile.md](agents/project-profile.md)「命令」「验证基线」、[AGENTS.md](../AGENTS.md)「验证」 | `ios-swift/ci/source-checks.sh`、`ios-swift/ci/check-local.sh` |
| 项目画像：是什么、技术栈、目录、命令、文档放哪 | [agents/project-profile.md](agents/project-profile.md) | — |
| 产品承诺「少记账，多省心」、不做清单（N1–N7） | [product/promise.md](product/promise.md) | — |
| 比方案、定要不要做：硬门（G1–G10）、打分权重、敏感性分析、盖字测试 | [product/choosing.md](product/choosing.md) | — |
| 首页、统计、卡包的设计规则（用户定的；首页的编了 P1–P18） | [product/home-and-wallet.md](product/home-and-wallet.md) | `UI/{Home,Stats,Assets}/` |
| 界面、动作、流程的编号（S、A、L），界面状态表的标准行 | [product/screens.md](product/screens.md) | `UI/` |
| 理解文档（动手前写清想要什么；要写哪几节见 README） | [intent/](intent/README.md) | — |
| 没有流水但有余额的账户、零余额空账户、只有余额变更 | [理解文档](intent/import-balance-only-accounts.md)（已答完）、[import-balance-only-accounts R01–R03](plans/2026-12-22-import-balance-only-accounts.md)（已完成，[实施文档](plans/tasks/2026-12-22-import-balance-only-accounts.md)，仅余额账户隐藏不导、删后重建） | `QianwanReader.swift`、`OtherAppImport.swift`、`LedgerBackend+OtherApps.swift`、`DataImportView.swift`、`OtherAppImportViews.swift` |
| 删除账户和流水后重新导入、从原文件补回删过的旧账、导入去重 | [补回流水理解文档](intent/reimport-deleted-records.md)、[reimport-deleted-records 计划](plans/2026-12-22-reimport-deleted-records.md)（已完成，[实施文档](plans/tasks/2026-12-22-reimport-deleted-records.md)）、[0032](decisions/0032-ios-swift-other-apps-import-export.md) | `BKBackend/OtherApps/OtherAppImport.swift`、`BKBackend/BackupImport.swift`、`BKDatabase/DAO.swift`、`UI/Profile/OtherAppImportViews.swift`、`BKBackendTests/OtherAppRecoveryTests.swift`、[真机清单 K11–K14](guides/ios-swift-device-checklist.md) |
| App 内的诊断日志（W7 R11，一次输入算一条，最近 500 条，在「开发与调试」查看和单独分享） | [理解文档](intent/diagnostic-log.md)、[计划](plans/diagnostic-log.md) | `UI/Profile/DiagnosticLogView.swift`、`App/AppDiagnostics.swift`、`BKModel/Diagnostics.swift`、`BKBackend/Diagnostic{Log,Files}.swift`、`BKDatabase/DiagnosticDatabase.swift`、`Tests/BKBackendTests/DiagnosticLogTests.swift` |
| 从别的记账 App 搬过来、导出给别的记账 App（新用户搬旧账；导入先做千万记账的 .db、钱迹导出的 xlsx，两家的表结构；导出给钱迹；各家评分人数，一个入口自动认；计划 R01–R10 做完了，原型在 artifacts 里）；要用户导出的样本：哪几家、记哪 15 笔、放哪 | [intent/other-apps-import-export.md](intent/other-apps-import-export.md)、[计划](plans/other-apps-import-export.md)、[0032](decisions/0032-ios-swift-other-apps-import-export.md)、[guides/other-apps-samples.md](guides/other-apps-samples.md)、[screens.md](product/screens.md) S5、S6、L6、L7、[真机清单](guides/ios-swift-device-checklist.md) K | `BKBackend/OtherApps/`（`ForeignFile` 认文件开头、`SheetReaders` 读 CSV/xlsx/xls、`Inflate` 解压、`OtherAppFile` 认是哪一家、`QianwanReader` 读千万记账、`QianjiReader` 读钱迹、`ForeignLedger` 两家共用的一笔账、`OtherAppImport` 写进账本、`OtherAppCategories` 分类对照表、`LedgerBackend+OtherApps` 选了文件先看、整理账户、`OtherAppLater` 开始用 Tacito 以后的几笔、`QianjiExport` 导出给钱迹）、`UI/Profile/DataImportView.swift` 和 `OtherAppImportViews.swift`（导入页、不能导入的几笔、开始用 Tacito 以后的几笔、整理账户）、`DataExportView.swift`（「给哪个 App」）、`Tests/BKBackendTests/{ForeignFile,OtherAppFile,OtherAppImport,OtherAppInspect,OtherAppLater,QianwanReader,QianjiReader,QianjiExport}Tests.swift`、`OtherAppFixtures.swift`（编的两家文件）、`OtherAppSampleTests.swift`（本机 `import-samples/` 的真样本，`check-local.sh` 有就挂） |
| 漏记账（少漏、差额记一笔、导入微信支付宝账单表格补漏）、余额宝 / 零钱通 / 银行卡活期理财的收益（理解文档，已答完）；余额对不上、校准余额、差额记成「没记上」 | [理解文档](intent/missed-records-and-interest.md)、[balance-gap R01–R03](plans/2026-12-26-balance-gap.md)（已确认，[实施文档](plans/tasks/2026-12-26-balance-gap.md)，[真机清单 X](guides/ios-swift-device-checklist.md)）、[利息收入计划](plans/interest-income.md)（已完成，[真机清单 U](guides/ios-swift-device-checklist.md)，[实施文档](plans/tasks/interest-income.md)，累计收益截图、流水备注） | `BKBackend/BalanceGap.swift`、`BKBackendTests/BalanceGapTests.swift`、`UI/Assets/CardInfoView.swift`；`BKBackend/Parsing/InterestPage.swift`、`BKBackend/Ingest/InterestIncome.swift`、`BKBackendTests/InterestIncomeTests.swift` |
| 截图记账 App 自己认为主、模板兜底（模板优先）：样本库和识别率、按版面读、入账时存位置、截图和通知自动合成转帐、选过一次就记住（理解文档，12-14 改了方向） | [intent/screenshot-recognition.md](intent/screenshot-recognition.md)、[计划](plans/screenshot-recognition.md)、[实施文档（R06 悬浮按钮和帧率）](plans/tasks/screenshot-recognition.md)、[探针：存位置的量](evidence/2026-12-14-probe-screenshot-positions.md)、[识别率底数](evidence/2026-12-14-screenshot-recognition-baseline.md)、[R03 以后](evidence/2026-12-14-screenshot-recognition-r03.md)、[R07 以后](evidence/2026-12-15-screenshot-recognition-r07.md)、[R05 以后](evidence/2026-12-17-screenshot-recognition-r05.md)、[真机清单](guides/ios-swift-device-checklist.md) O | `Tests/BKBackendTests/ScreenshotSampleTests.swift`、`ScreenPageTests.swift`（真实样本在工作区根目录的 `screenshot-samples/`，不进仓库） |
| CI 测了什么：两条工作流什么时候跑、每一步做什么、检查代号（C1、C4b……）查什么和查不出什么、逻辑测试管什么；Actions 页面上的中文摘要；每个构建的数字表（`build-stats.json`）；截图上传慢查过（那天 GitHub 慢） | [quality/ci.md](quality/ci.md)、[理解文档](intent/ci-report.md)、[计划](plans/ci-report.md) | `.github/workflows/ios-swift-{build,ui-snapshots,testflight,device-test}.yml`、`ios-swift/ci/{build-summary,ui-snapshots-summary,build-stats}.py` |
| 在手机上跑 UI 测试、真机测试、真机自动化、手机连没连、在手机上看界面、真机截图、用户叫了才跑：测试版（`com.fy0627.rec.devtest`「Tacito 测试」）、CI 签开发版、Windows 上用 go-ios 装和跑、另加页、结果和截图拷回电脑、跑完卸掉、开发证书留到下次；先测后推（`-Push`、临时分支 `devtest/`）、「[真机测过]」跳过截图检查 | [指南](guides/ios-swift-device-tests.md)、[0031](decisions/0031-ios-swift-device-tests-go-ios.md)、[计划](plans/device-tests.md)、[intent/device-tests.md](intent/device-tests.md)、[探针](evidence/2026-12-15-probe-go-ios-device-tests.md)、[第一次跑通](evidence/2026-12-16-device-tests-first-runs.md) | `ios-swift/ci/device-test.ps1`、`ios-swift/ci/device-test.py`、`ios-swift/ci/device-test-build.sh`、`.github/workflows/ios-swift-device-test.yml`、`ios-swift/BookkeepingUITests/DeviceTests.swift` |
| 项目规范：产品承诺和不做清单、硬门、打分和敏感性分析、编号前缀、界面状态表、ADR / 探针 / 理解文档模板（理解文档，已答完，写成了计划） | [intent/project-norms.md](intent/project-norms.md) | — |
| 验证记录（真机检查、截图对比）、探针（拿不准时的小实验）怎么写 | [evidence/](evidence/README.md) | — |
| 计划怎么写：新计划文件名带日期、编号不改不重用、对外写「计划名 R0x」、每一步答七问（现在到哪、等谁、改哪些文件、改什么、怎样算做完、用什么检查、能否同时做）、撞上旧决定先停；一份计划一条 `plan/` 分支、开 PR（工作区 W8，课程第七课） | [plans/README.md](plans/README.md) | — |
| 实施文档：计划确认后一份计划一份，六节（结果、输入、成功标准、约束、输出、停止条件） | [plans/tasks/](plans/tasks/README.md) | — |
| 计划（提议中 / 已确认）：首页分开还是合成一页（定了分开，12-15 做完）、App 层的安全网（质量标准和界面检查）、截图记账 App 自己认为主、活期理财的收益、项目规范（承诺、硬门、打分）、CI 的中文摘要、在自己的 iPhone 上跑测试、只支持能装 iOS 27 的 iPhone（性能不专门测）、一笔账从几个渠道进来认成一笔、从别的记账 App 搬过来和导出给钱迹 | [plans/](plans/) | — |
| 整体结构、分层、构建、App 图标、卡片信息与卡面 | [ios-swift/README.md](../ios-swift/README.md)、[0006](decisions/0006-ios-native-swift.md) | `ios-swift/` |
| 短信 / 邮件 / App 通知解析、哪些记成交易、Apple 钱包通知 | [自动记账/parsing](features/ios-swift-auto-bookkeeping/parsing.md)、[0008](decisions/0008-ios-swift-shortcuts-app-intent.md) | `Intents/`、`BKBackend/Parsing/`、`BKBackend/Ingest/` |
| 文字通知在待处理选一次账户，下次自动匹配，改流水记住新账户，有歧义再选 | [账户匹配](features/ios-swift-auto-bookkeeping/accounts.md)、[理解文档](intent/message-account-choice.md)、[计划](plans/message-account-choice.md)、[真机清单 N](guides/ios-swift-device-checklist.md) | `BKBackend/Ingest/{MessageAccountChoice,IngestEngine}.swift`、`BKBackend/LedgerBackend.swift`、`BKDatabase/DAO.swift`（MessageChoiceDAO）、`Tests/BKBackendTests/MessageAccountChoiceTests.swift` |
| 账户匹配、电子钱包、去重、待处理；一笔账从短信、银行推送、钱包通知几个渠道进来认成一笔、认出冻结 | [自动记账/accounts](features/ios-swift-auto-bookkeeping/accounts.md)、[intent/multi-channel-orders.md](intent/multi-channel-orders.md)、[计划](plans/multi-channel-orders.md)、[真实通知重放](evidence/2026-12-17-multi-channel-replay.md) | `BKBackend/Ingest/`、`UI/Pending/`；`Tests/BKBackendTests/MultiChannelTests.swift`、`MessageReplayTests.swift`（真实输入不进仓库） |
| 识别模板、「不记」、朝朝宝 | [自动记账/templates](features/ios-swift-auto-bookkeeping/templates.md) | `UI/Pending/Template*.swift`、`BKBackend/Parsing/MessageTemplates.swift` |
| 冻结、完成扣款、内部转账 / 还款 / 退款、余额 | [自动记账/holds-transfers-balance](features/ios-swift-auto-bookkeeping/holds-transfers-balance.md) | `BKBackend/Ingest/IngestEngine.swift`、`BKBackend/LedgerBackend.swift` |
| 截图模板、没认出的截图留着、在截图上点金额、大字金额、带 ¥ 的一位小数 | [0028](decisions/0028-ios-swift-screenshot-templates.md)、[自动记账/templates](features/ios-swift-auto-bookkeeping/templates.md)、[R04 验证](evidence/2026-12-17-screenshot-recognition-r04.md) | `App/ScreenshotInbox.swift`、`UI/Pending/ScreenTemplateEditorView.swift`、`BKModel/ScreenTemplates.swift`、`BKBackend/Parsing/ScreenTemplates.swift`、`ScreenTemplateTests.swift` |
| 微信、支付宝付款页截图 | [自动记账/screenshots](features/ios-swift-auto-bookkeeping/screenshots.md)、[0021](decisions/0021-ios-swift-payment-screenshots.md) | `Intents/RecordPaymentScreenshotIntent.swift`、`App/ScreenshotReader.swift`、`BKBackend/Parsing/ScreenshotParser.swift`、`ScreenPage.swift`（按版面读、银行 App 页面）、`ScreenLines.swift`（存位置）、`ScreenshotIcon.swift`（对勾颜色）、`ScreenKind.swift`（哪一种页面，改一次就记住） |
| 学习分类、饭点、小词库、分类建议体检、模拟消费、旧账熟店（导入的旧账给截图归类、进候选） | [自动记账/categories](features/ios-swift-auto-bookkeeping/categories.md)、[0017](decisions/0017-ios-swift-learned-categories.md)、[0026](decisions/0026-ios-swift-meal-time-learning-and-lexicon.md)、[探针：别的饭点学会的一餐](evidence/2026-12-19-probe-meal-other-slot.md) | `BKBackend/{CategoryLearner,MealTime,CategoryLexicon,Categorizer,CategoryCheckupReplay,Simulation}.swift`（`CategoryLearner.swift` 里的 `ImportedHistory` 读旧账）、`Tests/BKBackendTests/CategoryLearningTests.swift`（`ImportedMerchantCategoryTests`） |
| 记账结果通知、通知扩展选分类 | [自动记账/notifications](features/ios-swift-auto-bookkeeping/notifications.md)、[0020](decisions/0020-ios-swift-notification-category-picker.md) | `App/IngestNotifier.swift`、`ios-swift/NotificationContent/` |
| 灵动岛选分类（实时活动） | [0024](decisions/0024-ios-swift-dynamic-island-category-picker.md)、[无岛机型取消实时活动提醒，暂未实施](decisions/0024-ios-swift-dynamic-island-category-picker.md#无岛机型取消实时活动提醒2026-12-22) | `ios-swift/CategoryActivity/`、`ios-swift/Shared/`、`BKModel/LiveCategoryPicker.swift`、`App/LiveCategoryActivity.swift` |
| 支出 / 收入 / 转帐、分类管理、合成转帐、统计、首页、校准余额 | [0014](decisions/0014-ios-swift-entry-types-and-categories.md) | `BKModel/{Categories,Records}.swift`、`UI/{Common,Home}/`、`UI/Profile/CategoryManagerView.swift` |
| 在选分类的地方（待分类、记一笔、编辑流水）直接加分类、改名称和图标、删除，点「整理」排顺序，「我的 › 分类」留着（理解文档、计划都已完成） | [intent/manage-categories-in-picker.md](intent/manage-categories-in-picker.md)、[plans/manage-categories-in-picker.md](plans/manage-categories-in-picker.md) | `UI/Common/CategoryGrid.swift`、`UI/Profile/CategoryManagerView.swift` |
| 首页和统计（两个标签）、支出卡片里的按钮、首页搜索、分类统计（合成一页那套 2026-12-14 删了，[计划](plans/home-layout.md)） | [ios-swift/README.md](../ios-swift/README.md) | `UI/Home/{ClassicHomeView,HomeSearchDock,HomeTopBar,CategoryStats}.swift`、`UI/Stats/StatsView.swift`、`UI/Common/ConvertedTotalsView.swift`、`UI/Shell/RootView.swift` |
| 修改 / 删除 / 搜索流水、外币扣款、按天存汇率、添加账户（名称联想类型：`UI/Assets/AccountSuggestions.swift`、`BKModel/AccountNameHints.swift`） | [0013](decisions/0013-ios-swift-record-editing-and-foreign-charges.md) | `UI/Common/{RecordRowView,RecordEditor,RecordSwipe}.swift`、`BKBackend/ChargeCalculator.swift` |
| 多币种账户、主要币种、汇率导入 | [0011](decisions/0011-ios-swift-multi-currency-and-rates.md) | `App/ExchangeRateStore.swift`、`Intents/ImportExchangeRatesIntent.swift` |
| 扣款币种、卡包换算成主要币种 | [0018](decisions/0018-ios-swift-charge-currency-and-converted-cards.md) | `BKModel/Records.swift`、`UI/Assets/` |
| 卡包、卡号、卡面、管理账户 | [0010](decisions/0010-ios-swift-card-number-and-face.md) | `UI/{Assets,Shell}/`、`BKModel/BankCatalog.swift` |
| 卡包转场卡顿、玻璃按钮（UIKit + Core Animation） | [0012](decisions/0012-ios-swift-wallet-core-animation.md) | `UI/Assets/{WalletController,CardMotion}.swift`、`UI/Common/GlassControls.swift` |
| 卡包口袋、塞卡进卡包、塞卡震动、净资产、资产负债条 | [0012](decisions/0012-ios-swift-wallet-core-animation.md)（2026-11-29 补充） | `UI/Assets/{WalletPocket,WalletController,WalletTopBar}.swift` |
| 表结构、迁移、事务、并发 | [0007](decisions/0007-ios-swift-sqlite.md) | `BKDatabase/` |
| 导出（勾选导出哪几样）、导入 | [0019](decisions/0019-ios-swift-export-and-import.md) | `BKBackend/{DataExport,BackupImport,BackupExtras,ZipStore}.swift`、`UI/Profile/Data*View.swift` |
| 导入账单对账（已撤回） | [0029](decisions/0029-ios-swift-statement-import.md) | — |
| 演示数据 | [0025](decisions/0025-ios-swift-demo-ledger.md) | `App/DemoMode.swift`、`BKBackend/DemoLedger.swift` |
| 「我的」页、快捷指令页、通知页、语言、主题色、反馈、新手引导 | [ios-swift/README.md](../ios-swift/README.md) | `UI/Profile/`（`ShortcutsView`、`NotificationSettingsView`）、`UI/Shell/OnboardingView.swift` |
| 语言、翻译表 | [0022](decisions/0022-ios-swift-languages.md) | `App/AppLanguage.swift`、`ios-swift/Localization/` |
| 两台电脑（Windows 主力、Mac 只做 app）、Mac 第一次怎么装、Mac 上哪些步骤不一样 | [guides/mac-setup.md](guides/mac-setup.md)、[AGENTS.md](../AGENTS.md)「两台电脑」 | — |
| 真机验收、性能改动怎么测、性能记录怎么写 | [guides/ios-swift-device-checklist.md](guides/ios-swift-device-checklist.md)、[evidence/](evidence/README.md)「性能记录」 | — |
| 更新日志：每个 TestFlight 构建改了什么、对应哪个提交；tag `testflight/<构建号>`；版本号什么时候改 | [CHANGELOG.md](../CHANGELOG.md) | `.github/workflows/ios-swift-testflight.yml` |
| CI、IPA、iLoader 安装与续签 | [guides/ios-swift-windows-iloader.md](guides/ios-swift-windows-iloader.md)、[0009](decisions/0009-ios-swift-ci-sideloadly.md)、[0016](decisions/0016-ios-swift-iloader.md) | `.github/workflows/ios-swift-build.yml`、`ios-swift/ci/` |
| TestFlight、Bundle ID、隐私清单；不点手机自动安装（探针，没测） | [0023](decisions/0023-ios-swift-testflight.md)、[探针](evidence/2026-12-13-probe-auto-install.md) | `.github/workflows/ios-swift-testflight.yml`、`ios-swift/ci/archive-upload.sh` |
| 支持哪些 iPhone、部署目标、性能测不测 | [0030](decisions/0030-ios-swift-supported-iphones.md) | `ios-swift/Bookkeeping.xcodeproj/project.pbxproj`（`IPHONEOS_DEPLOYMENT_TARGET`） |
| 为什么选 X 不选 Y；写 ADR 的模板（why / reject / revisit when） | [decisions/](decisions/README.md)（文件名就是标题） | — |
| Flutter 旧版：架构、同步、截图记账、开发环境（只留着查历史） | [archive/flutter/](archive/flutter/) | 私有旧仓库（[0015](decisions/0015-ios-swift-default-branch.md)） |

## 编号前缀

在文档里看到不认识的编号，按前缀找。编号不重用；删掉的条目留着编号，写「已删」。新前缀不补零（S1、G1），R 照旧写 R01。

| 前缀 | 是什么 | 范围 | 在哪 |
|---|---|---|---|
| R | 计划条目、待定问题 | 每份计划各自从 R01 起，不改不重用，对外写「计划名 R0x」 | [plans/README.md](plans/README.md) |
| F | 查到的事实 | 每份计划、理解文档各自从 F1 起 | [plans/](plans/)、[intent/](intent/) |
| Q | 质量承诺 | 全局 | [quality/standard.md](quality/standard.md) |
| N | 不做什么 | 全局 | [product/promise.md](product/promise.md) |
| G | 硬门 | 全局 | [product/choosing.md](product/choosing.md) |
| P | 用户定的产品和设计规则 | 全局 | [product/](product/) 下各文件 |
| S | 界面 | 全局 | [product/screens.md](product/screens.md) |
| A | 界面上的动作 | 每个界面从 A1 起，别处引用写 S1-A2 | [product/screens.md](product/screens.md) |
| L | 用户感知得到的流程（课上叫 F，跟事实撞了） | 全局 | [product/screens.md](product/screens.md) |
| W、T | 工作区的计划、AGENTS.md 的试题 | 工作区根目录 | 不在这个仓库 |
| 0001… | ADR | 全局 | [decisions/](decisions/) |
