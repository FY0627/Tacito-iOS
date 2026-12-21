# 项目画像

核对日期：2026-12-21。每条后面括号里是出处。跟代码对不上时以代码为准，顺手改这里，并更新核对日期。

规矩写在 [AGENTS.md](../../AGENTS.md)，这里只记项目是什么样的。

## 是什么

- 本地优先的记账 App，叫 Tacito（2026-11-19 改名，图标是卷饼）。iOS 原生 Swift，默认分支 `ios-swift`，公开仓库。（工作区根目录的 AGENTS.md、`git remote`）
- **没有服务器**：数据存在手机本地的 SQLite 里。现在没有多设备同步，换手机靠导出、导入。「扫码配对 + 局域网直传」是 Flutter 旧版的设计。（[ADR 0019](../decisions/0019-ios-swift-export-and-import.md)、[ADR 0004](../decisions/0004-sync-qr-lan.md)）
- **机型**：只支持能装 iOS 27 的 iPhone（iPhone 11、SE 第二代起，跟 iOS 26 一样），部署目标 iOS 26.0。开发只有一台 iPhone 16 Pro，性能不专门测。（[ADR 0030](../decisions/0030-ios-swift-supported-iphones.md)、`project.pbxproj`）
- 主线是 `ios-swift`，只放检查过的东西：改代码的在 `plan/<计划文件名>`、`fix/<日期>-<短名>` 分支上做，开 PR，用户同意再合（2026-12-19 起，工作区 W8；以前的 `review/` 不再用）。只改文档的直接提交到 `ios-swift`。早期的 Flutter 骨架和前端原型留在私有的旧仓库。（[ADR 0015](../decisions/0015-ios-swift-default-branch.md)、AGENTS.md「提交和推送」）
- worktree 放在 `.claude/worktrees/`；`.build` 里有 Docker 留下的链接、路径太长，删 worktree 要照 AGENTS.md「worktree 用完怎么删」。仓库设了 `core.longpaths=true`（2026-12-20）。

## 技术栈

- 界面：SwiftUI；卡包和玻璃按钮用 UIKit + Core Animation。（[ADR 0006](../decisions/0006-ios-native-swift.md)、[ADR 0012](../decisions/0012-ios-swift-wallet-core-animation.md)）
- 自动记账靠快捷指令调用 App Intents。（[ADR 0008](../decisions/0008-ios-swift-shortcuts-app-intent.md)）
- 业务核心是纯 Swift 包 `BKCore`，分 `BKModel`、`BKDatabase`、`BKBackend` 三层，用系统自带的 SQLite。（[ADR 0007](../decisions/0007-ios-swift-sqlite.md)、`ios-swift/Packages/BKCore/Package.swift`）
- 没有第三方依赖。（`Package.swift` 里没有 `.package(...)`）
- 界面文字有简体中文、台湾繁体、英文三种。（[ADR 0022](../decisions/0022-ios-swift-languages.md)）

## 目录

| 目录 | 内容 | 模块 |
|---|---|---|
| `ios-swift/Bookkeeping/` | App target：SwiftUI 界面、App Intents、性能诊断 | `Bookkeeping` |
| `ios-swift/NotificationContent/` | 通知内容扩展：长按记账结果通知选分类（ADR 0020），只链接 `BKModel` | `NotificationContent` |
| `ios-swift/CategoryActivity/` | 小组件扩展：灵动岛上选分类的实时活动（ADR 0024），只链接 `BKModel` | `CategoryActivity` |
| `ios-swift/Shared/` | App 和 `CategoryActivity` 都编译的文件：实时活动的内容、岛上按钮的动作 | — |
| `ios-swift/Packages/BKCore/` | 纯 Swift 业务核心（ADR 0006–0009）；`DemoFixture` 只给截图生成演示账本，不进 App | `BKModel` / `BKDatabase` / `BKBackend` |
| `ios-swift/BookkeepingUITests/` | 首页、统计截图的 UI 测试，只在 CI 的模拟器上跑 | `BookkeepingUITests` |
| `ios-swift/ci/` | GitHub Actions 调用的测试、构建、打包、校验、写中文摘要的脚本，还有 Windows 本机总检查 `check-local.sh` | — |
| `ios-swift/Localization/` | 界面文字的翻译表，生成 `Bookkeeping/Localizable.xcstrings`（ADR 0022） | — |
| `docs/` | 文档，各文件夹放什么见下面「文件放哪」 | — |

更细的说明见 [ios-swift/README.md](../../ios-swift/README.md)。

## 命令

在仓库根目录运行。Mac 和 Windows 各跑对应的本机检查。真机测试只在 Windows 上跑。

| 做什么 | 命令 |
|---|---|
| Mac 本机检查（[安装和真实样本](../guides/mac-setup.md)） | `bash ios-swift/ci/source-checks.sh && swift test --package-path ios-swift/Packages/BKCore` |
| Windows 本机检查 | `bash ios-swift/ci/check-local.sh` |
| 只跑依赖方向和「不联网」两项检查 | `bash ios-swift/ci/source-checks.sh` |
| Windows 只跑 BKCore 测试（Docker，镜像构建方法见 `ios-swift/README.md`） | `docker run --rm -v "<仓库>/ios-swift/Packages/BKCore:/pkg" -w /pkg bk-swift swift test` |
| 改了界面文字后生成翻译目录；`--check` 列出还没翻译的中文 | `python ios-swift/Localization/build_catalog.py` |
| 看手机连没连（几秒） | `.\ios-swift\ci\device-test.ps1 -Check` |
| 在用户的 iPhone 上跑 UI 测试（PowerShell；测 GitHub 上的 `ios-swift`，CI 要编的话约 10 分钟，编过的约 3 分钟；另加页用 `-Pages '我的>分类'`） | `.\ios-swift\ci\device-test.ps1`，见[指南](../guides/ios-swift-device-tests.md) |
| 用户叫你改了界面再在手机上测（平时不跑）：推之前先测这个提交（推到临时分支 `devtest/…` 编、测，跑完删掉），过了提交说明加「[真机测过]」再推 | `.\ios-swift\ci\device-test.ps1 -Push -Pages '<改了的页>'` |

App 和两个扩展的编译、IPA 打包只在 GitHub Actions 上跑，这台 Windows 电脑编译不了。（`.github/workflows/ios-swift-build.yml`）真机测试也是 CI 编测试版，这台电脑用 go-ios 装、跑（[ADR 0031](../decisions/0031-ios-swift-device-tests-go-ios.md)）。

## 验证基线

- 2026-12-14 的 BKCore 有 461 个测试：`BKDatabaseTests` 20 个、`BKBackendTests` 441 个（2026-12-14 CI 打包第 246 次的 `swift-test.xml`）。在 Docker（Linux）里全部通过，`check-local.sh` 整个跑完约 41 秒（2026-12-03 跑了一次）。
- 推到 `ios-swift`（或旧的 `review/**`）、开 PR 或往 PR 的分支推，而且改了 `ios-swift/**` 或工作流文件时，CI 依次跑：看改了什么 → 依赖方向和「不联网」检查 → macOS 上的 `swift test`（只改了界面时跳过）→ 编译 Release → 打包并校验 IPA → 检查 App 图标、出预览图。（`ios-swift-build.yml`、`ci/test.sh`、`ci/changes.sh`）
- 模拟器测试默认不跑，只在手动运行工作流时勾选才跑。（`ci/test.sh`）
- 用户说「检查」时（一般一天开发完），对话手动跑另一个工作流，在模拟器上截首页、统计 24 张图，查出屏幕、叠字、金额被截断等，有问题就标红；推送不触发（用户 12-18 定）。整个 job 15–21 分钟。（`ios-swift-ui-snapshots.yml`、`ci/ui-snapshots.sh`、`ci/ui-snapshots-summary.py`）
- 两个工作流跑完，Actions 页面上有中文摘要（`ci/build-summary.py`、`ci/ui-snapshots-summary.py`）。每一步、每个检查代号写给人看的说明在 [quality/ci.md](../quality/ci.md)。（2026-12-15）
- 界面靠真机看，方法见[真机验收清单](../guides/ios-swift-device-checklist.md)，查完没有留记录；性能不专门测（ADR 0030）；首页、统计的字有上面的截图检查。（[质量标准](../quality/standard.md) Q5、[ADR 0030](../decisions/0030-ios-swift-supported-iphones.md)）

## 文件放哪

| 放什么 | 位置 |
|---|---|
| 理解文档：动手前先写清想要什么、为什么 | [docs/intent/](../intent/) |
| 产品和设计规则：承诺和不做清单、怎么比方案、界面编号和状态表 | [docs/product/](../product/) |
| 计划（提议中 → 已确认 → 已完成）；写法、文件名、编号、七问见 README | [docs/plans/](../plans/README.md) |
| 实施文档：计划确认后一份计划一份，交给一个对话做完 | [docs/plans/tasks/](../plans/tasks/) |
| 决策（ADR），文件名就是标题 | [docs/decisions/](../decisions/) |
| 功能说明 | [docs/features/](../features/) |
| 操作指南（真机验收、安装） | [docs/guides/](../guides/) |
| 质量标准 | [docs/quality/](../quality/) |
| 验证记录：试跑、真机检查、截图对比的结果，探针的结论 | [docs/evidence/](../evidence/) |
| 进度 | [docs/progress/STATUS.md](../progress/STATUS.md) |
| 更新日志：每个 TestFlight 构建改了什么、对应哪个提交，版本号什么时候改 | [CHANGELOG.md](../../CHANGELOG.md) |
| 给 AI 助手看的：本文件 | [docs/agents/](./) |
| 旧版（Flutter）文档，只查历史 | [docs/archive/](../archive/) |
| 文档里用的图片 | [docs/assets/](../assets/) |

找具体的文档，先搜 [docs/INDEX.md](../INDEX.md)。

## 交付

- 推到 `ios-swift`、开 PR 后 CI 打出未签名的 IPA，用 iLoader 装到手机上。（[安装指南](../guides/ios-swift-windows-iloader.md)、[ADR 0016](../decisions/0016-ios-swift-iloader.md)）
- TestFlight 有单独的工作流，只能手动运行。先跑逻辑测试，没过就不传；上传成功后写一张数字表（附件 `build-stats`），再自动在那个提交上打 tag `testflight/<构建号>`，11–351 已经补上。版本号一直是 0.1.0。（`.github/workflows/ios-swift-testflight.yml`、[ADR 0023](../decisions/0023-ios-swift-testflight.md)、[CHANGELOG](../../CHANGELOG.md)）
- 这台电脑装了 `gh`，已登录。连 GitHub 常断，推不上去就再推一次。（2026-12-14 `gh auth status`）

## 还不知道或还没做的

- 模块名 `BK*` 还没换成 Tacito 的。Bundle ID 已经是 `com.fy0627.rec`，在 App Store Connect 注册过，不能再改，代码里已经没有 `com.example`。（[ADR 0023](../decisions/0023-ios-swift-testflight.md)、2026-12-03 搜代码）
- 首页定了分开，合成一页那套 12-14 删了；分开那套还没在真机上看。（[plans/home-layout.md](../plans/home-layout.md)、[STATUS](../progress/STATUS.md)）
- 「不联网」检查查不到用 `Data(contentsOf:)` 读网址的写法。（[质量标准](../quality/standard.md) Q3）
