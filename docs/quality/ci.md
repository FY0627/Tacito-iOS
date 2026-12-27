# CI 测了什么

GitHub Actions 在苹果电脑上跑两条检查（叫「工作流」）：一条编译、打包、跑逻辑测试，推到 GitHub 以后自动跑；一条在模拟器上截图、查字有没有被切掉，只在用户说「检查」时手动跑（12-18 起）。这页说它们什么时候跑、每一步做什么、查得出什么、查不出什么。

结果看 Actions 页面上每次运行的摘要（中文，2026-12-15 起）。摘要里的说法跟这页一样；改了检查、代号或步骤，这页和两个摘要脚本（`ios-swift/ci/build-summary.py`、`ios-swift/ci/ui-snapshots-summary.py`）一起改。

## 两条工作流

| | 打包（iOS Swift Build） | 截图检查（iOS Swift UI Snapshots） |
|---|---|---|
| 什么时候跑 | 推到 `ios-swift`（或旧的 `review/…`）、改了 `ios-swift/` 下面的文件；开 PR、往 PR 的分支推（`plan/`、`fix/` 分支靠这个打包）；在 Actions 页面手动跑 | 只手动跑（用户 12-18 定）：推送不触发。每天开发完用户说「检查」，对话用 `gh workflow run` 跑 `ios-swift` 一次（AGENTS.md「验证」）；也能在 Actions 页面点 Run workflow。原来是改了界面相关的文件就跑，清单见[安全网计划](../plans/app-layer-safety-net.md) R10 |
| 只改文档 | 不跑 | 推送都不跑 |
| 在哪跑 | GitHub 的苹果电脑（macOS 27、Xcode 27，Apple 芯片，3 核） | 同一种，另一台 |
| 一般多久 | 3–7 分钟 | 15–21 分钟 |
| 出什么 | 没签名的 IPA（留 30 天）、诊断包（日志、测试结果，留 14 天）、摘要 | 24 张截图、两张总览图、日志（留 14 天）、摘要 |
| 没过会怎样 | 哪一步失败，这次就标红，没有 IPA | 找到会标红的问题就标红；图照样传上去 |
| 文件 | `.github/workflows/ios-swift-build.yml` | `.github/workflows/ios-swift-ui-snapshots.yml` |

还有两条只能手动跑的：TestFlight（不跑测试，见 [ADR 0023](../decisions/0023-ios-swift-testflight.md)），和编真机测试版的那条（见下面「真机测试」）。

时间不算排队：GitHub 的机器不够时要等，第 15 次截图检查等了 10 分钟才开始。12-16 有一次截图检查跑了 24 分钟，同时排着的打包和真机测试版等了 15 分钟都没分到机器，被 GitHub 取消（「The job was not acquired by Runner」）。

## 打包那条，每一步做什么

1. **看这次改了什么**（`ci/changes.sh`）：只改了 App 界面，就不跑逻辑测试（BKCore 没变，结果不会变）；图标、预览脚本、这条工作流都没改，就不画图标预览。手动跑、开 PR、新分支第一次推送时看不出改了什么，全都跑。
2. **查工具版本**：记下 macOS、Xcode、Swift 的版本，摘要最后能点开看。
3. **源码检查**（`ci/source-checks.sh`，Mac 直接跑，Windows 的 `check-local.sh` 也跑同一段），两项：
   - 依赖方向：App 和两个扩展不能直接用数据库层（`import BKDatabase`），只能通过业务层；
   - 不联网（[质量标准](standard.md) Q3）：App、扩展、BKCore 的源码里不能有网络请求。查不到用 `Data(contentsOf:)` 读网址这种写法。
4. **逻辑测试**：在苹果电脑上跑 BKCore 的全部测试（见下面「逻辑测试」）。模拟器上再跑一遍要在手动运行时勾选，平时不跑（慢）。
5. **编译**：编 Release 版，真机用（arm64），不签名。
6. **打包、校验 IPA**：打成 IPA，再查一遍：Bundle ID、最低 iOS 版本、两个扩展都在、只用了系统库、隐私清单在、快捷指令的动作都在、没签名。
7. **图标预览**：改了图标、预览脚本（`ci/icon-preview.sh`）或这条工作流才跑，把各种外观下的图标画出来放进诊断包。

## 截图那条，每一步做什么

1. **生成演示账本**：用 BKCore 编一份账本，有几个账户和近 60 天的流水，里面故意放了容易挤的：很长的英文商户名、6 位数的金额、外币。数据都是编的。
2. **编译**：编模拟器用的 App 和截图测试。
3. **开模拟器**：iPhone 16 Pro。
4. **装 App**：装上，把演示账本放进 App 里，引导页算看过了。
5. **截图、跑检查**（`BookkeepingUITests/SnapshotTests.swift`）：3 种语言 × 2 档字号，各开一次 App；先在浅色下截首页、统计，再把模拟器切成深色截统计、首页。一共 24 张。截的时候顺便查下面的 C1、C2、C3TAP、C5。
6. **认字**（`ci/ocr-ellipsis.swift`）：在浅色的 12 张图上认字，找被省略号截断的金额（C4b）。
7. **拼图**：每页 12 张拼成一张总览图。
8. **上传**：截图、总览图、日志。平常 3–6 秒；第 15 次卡了 3 分钟，是那天 GitHub 慢，不是图大。
9. **判标不标红、写摘要**。

## 检查代号

摘要的「检查一览」就是这张表，每行后面写这次的结果。

| 代号 | 查什么 | 查哪几张 | 会不会标红 | 抓不到什么 |
|---|---|---|---|---|
| 跑完了没有 | 24 张都截到了，测试和认字都跑完了 | — | 会 | — |
| EXPECT | 截得对不对：语言、字号、深浅色跟要的一样。看统计标签的字（语言）、长商户名那行字有多高（字号）、截图的平均亮度（深浅色） | 24 张 | 会 | — |
| C1 | 字或按钮伸出了屏幕左右边 | 浅色 12 张 | 会 | 整个在屏幕外的（没翻到的页）不算 |
| C2 | 两段字叠在一起 | 浅色 12 张 | 会 | 叠得很少（不到 3 点）的不算 |
| C3TAP | 真点一下「记一笔」，看面板打不打得开（按钮被透明的东西盖住就打不开） | 每种语言、字号点一次，共 6 次 | 会 | 别的按钮不点 |
| C4b | 金额被省略号截断，像「¥10,30…」。在图上认字找 | 浅色 12 张 | 会 | 被裁掉一半、没有省略号的金额；认字只认英文和数字 |
| C5 | 深色下字太淡、看不清（苹果的无障碍检查「对比度」）。白名单在 `ci/ui-snapshots-contrast-allowed.txt`，现在是空的 | 深色 12 张 | 会 | 浅色下的对比度 |
| SETUP | 准备没做好：App 没打开、找不到按钮、切不了深浅色 | — | 会（切深浅色没等到回话的除外，截得对不对由 EXPECT 管） | — |
| C4c | 别的省略号：长商户名、流水下面那行小字。设计上允许，只数 | 浅色 12 张 | 只数 | 中文会被认成乱码，所以摘要里这些字看着怪 |
| C4BAR | 标签栏后面认出来像截断的金额：被玻璃标签栏挡住半截的那行，认字会认错（12-18 把「¥160.40」认成「¥1 fiO.4U」误报过）。认字框碰到截图测试记下的标签栏顶边（`tabbar.json`）就算这个。只数 | 浅色 12 张 | 只数 | 被标签栏挡住、又真被截断的金额 |
| C5BAR | 深色下标签栏后面的字看不清：列表滚到玻璃标签栏底下，上滑就看得到。只数 | 深色 12 张 | 只数 | — |

这些查法是一次一次试出来的，种过错的结果、哪些抓得到，见[截图探针](../evidence/2026-12-13-probe-ui-snapshots.md)。

## 逻辑测试

BKCore 的测试，2026-12-14 第 246 次是 461 个：数据库层 20 个、业务层 441 个，跑了 78 秒（不算编译）。数字会随着加测试变。摘要里能点开看每个测试类有几个。按管什么分：

| 管什么 | 测试类 | 对上质量标准 |
|---|---|---|
| 数据不丢：表结构、升级时的迁移、导出、导入 | `DatabaseTests`、`DataExportTests`、`BackupImportTests` | Q1 |
| 金额算对：读金额、支出 / 收入 / 转帐、按分类统计、换算成主要币种、修改删除、外币扣款 | `AmountParserTests`、`LedgerTypeTests`、`RecordEditTests` | Q2 |
| 自动记账：读银行短信、邮件、App 通知，入账、去重 | `IngestTests`、`ParserSampleTests`、`RealSampleTests`、`MerchantNameTests` | Q1、Q2 |
| 截图记账：读付款页截图、按版面读、截图模板、文字模板、截图样本 | `ScreenshotTests`、`ScreenPageTests`、`ScreenTemplateTests`、`TemplateTests`、`ScreenshotSampleTests` | Q2 |
| 分类：学着归类、按时段学、分类建议体检、模拟消费 | `CategoryLearningTests`、`MealTimeLearningTests`、`CategoryCheckupTests`、`SimulationTests` | — |
| 通知和灵动岛上选分类 | `NotificationPickerTests`、`LiveCategoryPickerTests` | — |
| 演示账本 | `DemoLedgerTests` | — |

样例里的卡号、金额、商户都是编的或换过的。

在哪跑：

- CI：苹果电脑上（macOS），每次改了 BKCore 都跑；
- Mac 在仓库根目录用 `swift test --package-path ios-swift/Packages/BKCore` 跑，带真实样本见 [Mac 安装指南](../guides/mac-setup.md)。
- Windows 用 `bash ios-swift/ci/check-local.sh` 在 Docker（Linux）里跑同一套，有本机截图和导入样本时自动带上。
- 模拟器（iOS）上：手动运行打包工作流时勾选才跑。

## 真机测试

不是推送以后自动跑的：在 Windows 上运行 `ios-swift/ci/device-test.ps1`，它让 CI 编测试版，再装到你的 iPhone 上跑 UI 测试（[ADR 0031](../decisions/0031-ios-swift-device-tests-go-ios.md)，怎么跑见[指南](../guides/ios-swift-device-tests.md)）。用户叫了才跑（AGENTS.md「验证」，用户 12-16 定）：平时改了界面照旧推完就停，截图检查照旧跑，当兜底。用户叫对话改了界面再在手机上测时，先用 `-Push` 把提交推到临时分支 `devtest/<提交号>`，在手机上测（推这种分支不触发打包和截图检查，测试版不用排队），过了再推到 `ios-swift`，提交说明末尾带「[真机测过]」，截图检查看到就跳过。

- **CI 那一半**（`.github/workflows/ios-swift-device-test.yml`，只能手动跑，大约 6 分钟）：生成演示账本；只在 CI 那份拷贝里把 Bundle ID 换成 `com.fy0627.rec.devtest`、名字换成「Tacito 测试」；用开发者账号签开发版；查 Bundle ID；加密以后上传（留 3 天）；这次的开发证书留着（吊销了手机就不让装），吊销上一次真机测试留下的。
- **手机那一半**（`BookkeepingUITests/DeviceTests.swift`，大约 1 分钟）：简体中文、正常字号，浅色、深色 × 首页、资产、统计、我的，一共 8 步；`-Pages` 另加的页（先点标签再按名字点，比如 `我的>分类`）每页浅色、深色各一步，前面写 `[繁体 大号]` 这样的方括号就换语言、字号，还能中途截图、填字、选编的旧账（12-27 起，写法见[指南](../guides/ios-swift-device-tests.md)）。每一步看页面出没出来、多久出来，查 C1、C2（跟截图检查同一套），截图；首页再看深浅色对不对。模拟器上跳过这个测试。跑完测试版和 runner 都卸掉。
- 结果在电脑上的 `C:\Users\<你>\TacitoDeviceTests\<日期-时间>\`：`report.md` 和截图，截图只留在电脑上，不传 GitHub。

## 不测的

- App 在真机上的动画、手感：要在手机上看，方法见[真机清单](../guides/ios-swift-device-checklist.md)；真机测试只截静态的图。快慢不专门测（[ADR 0030](../decisions/0030-ios-swift-supported-iphones.md)）。
- 推送不跑截图检查（12-18 起）：白天改的界面，繁体、英文、大号字要等用户说「检查」那次才查到；真机测试固定的 8 步只看简体中文、正常字号，别的要在 `-Pages` 里写方括号才看。
- 首页和统计以外的页面没有截图检查。资产、我的两页，和 `-Pages` 另加的页，只在真机测试里看，不写方括号就是简体中文、正常字号；卡包开合这类动画没有。
- iPhone 16 Pro 以外的机型。
- 截图里字被裁掉一半、没有省略号；位置不对、间距怪；好不好看。要看图。
- App 层（界面、快捷指令、通知、灵动岛）没有逻辑测试；能挪进 BKCore 的逻辑都挪进去测。
- 快捷指令、通知、灵动岛在真机上真的触发。

## 数字表

每次运行把量到的数字写进 `build-stats.json`，作为附件 `build-stats` 传上去（留 90 天），摘要最后也有一张「数字表」。CHANGELOG 每一节的「数字」从 TestFlight 那次的表抄（[CHANGELOG](../../CHANGELOG.md)「怎么写」）。脚本是 `ios-swift/ci/build-stats.py`（工作区 W7 计划 R10）。

| 项 | 打包 | 截图检查 | TestFlight |
|---|---|---|---|
| IPA、App 解压后多大 | 量 | 不打包 | 量：归档里的 App 照 IPA 的样子打成 zip，跟传上去的只差签名 |
| 逻辑测试几个、没过几个 | 改了 BKCore 才跑 | 不跑 | 每次都跑，没过就不传 |
| 短信、通知样本测试（`ParserSampleTests`、`RealSampleTests`） | 同上 | 不跑 | 同上 |
| 编的截图样本几笔直接记对 | 同上 | 不跑 | 同上 |
| 截图检查标红几样、只数的几处 | 不截图 | 量 | 写这个提交以前最近一次截图检查过没过 |
| 真实截图样本 | 不进仓库，只在本机算。Windows 的 `check-local.sh` 写进工作区根目录的 `screenshot-samples/last-run.txt`，只有几档的笔数 | | |

只放数字，不放样本内容。没有的项写一句「没跑：……」「没量：……」。

## 怎么看结果

1. 打开 GitHub 仓库的 Actions 页面，点进一次运行。
2. 页面中间就是摘要：
   - 打包：结论 → 这次跑了什么（没跑的写为什么）→ 逻辑测试多少个 → 每段几秒 → IPA；
   - 截图检查：结论 → 测了哪些组合、每张截到没有 → 检查一览（几项通过）→ 找到的问题（只数的那些收在「点开看」里）→ 每段几秒 → 查不出来的。
3. 截图在页面最下面 Artifacts 里的 `ui-snapshots-<编号>`，下载是 zip。数字表在 `build-stats` 里。总览图在 `sheets/` 里，一页 12 张。
4. 标红的时候，Artifacts 上面的注释写着是哪几项没过。
