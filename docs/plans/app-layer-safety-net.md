# App 层的安全网：质量标准和界面检查

状态：R01–R06、R10 **已完成**（R04 是做的先后：R03 等首页定了再做，照这样做完了）；R07、R08 **定了不做**，R09 **定了不改**，没有要做的事（用户 2026-12-03 回复「确认 R01、R02、R04–R09」，2026-12-13 回复「确认 R03」，2026-12-14 回复「确认 R10」并改了范围）

> 怎么改状态：用户明确回复「确认」并带上编号（比如「确认 R01、R02」），对应的条目才算已确认；沉默、「嗯」、「看起来不错」都不算。确认之前不改代码；确认之后又有实质修改，退回「提议中」。

## 为什么改写

这份计划 2026-12-03 改了三次：

1. **第一版**：拿 `LedgerStore` 试点，把逻辑挪进 BKBackend 再补测试。复查后发现前提不对：App 层的 fix 提交大多是界面调整，`LedgerStore` 也不是出错多的地方。
2. **缩小版**：只加两条规则（提交前缀、逻辑 bug 先写测试），再定一个复查日期。
3. **这一版**：跟参考项目 isola、ftop 对照后发现，缩小版补不上最大的两处差距：
   - 没有写下来的质量标准；
   - 界面上的承诺（字不被切掉）没有任何检查。

   用户选了改写成「质量标准 + 界面检查」。

前两版的编号作废，以这一版为准。

## 想要的结果

- 有一页质量标准：写清楚 Tacito 承诺用户的几件事，每件现在怎么检查、还缺什么。
- 能用代码查的承诺，比如「不联网」，交给 CI 每次查。
- 弄清楚能不能在 CI 里把关键页面画成预览图。能就做，不能就记下原因。
- 提交前缀、逻辑 bug 的处理办法，各写成一句规则。

## 参考项目怎么做

| 做法 | 出处 |
|---|---|
| 质量标准排出 Q1–Q8 八条承诺，每条写场景和检查办法；明说不设覆盖率指标，改动的代码只带上守住承诺的测试 | isola `docs/quality/standard.md` |
| 「不联网」交给构建检查：依赖里一出现联网权限，构建就失败 | isola 同一份文件的 Q4 |
| 「任何窗口大小下字都不被切掉、不重叠」写成测试，7 种机型 × 8 种模块组合都查 | ftop `Tests/FtopUITests/FitSweepTests.swift` |
| 不开屏幕也能把面板画成参考图，界面改动后重新画、人看一遍 | ftop `Tests/FtopUITests/RenderTests.swift` |
| AGENTS.md 末尾写着：反复出的问题，变成一条最小的固定规则 | isola、ftop 的 AGENTS.md |

## 已查明的事实

| 编号 | 事实 | 出处 |
|---|---|---|
| F1 | App 层（`Bookkeeping/`、两个扩展、`Shared/`）20,642 行，没有测试；BKCore 有 460 个测试方法 | `wc -l`、`grep 'func test'` |
| F2 | 只改 App 层的 fix 提交有 73 个：约 54 个是界面调整，15 个是真坏了（约 12 件事），3 个是修 CI 编译，1 个是删调试代码 | 按提交标题分类，没逐个看改动 |
| F3 | 那 12 件真坏了的事里，单元测试能拦住的纯逻辑问题最多 1–3 件（`e97597c`、`1be3ff5`、`a0d5027`）；字被切掉、挤得换行的约 2 件（`a60110e` 和 `d428328` 是同一件，还有 `cd9e553`） | 同上 |
| F4 | 提交前缀：本仓库 238 个提交里 211 个带前缀，fix 有 110 个（46%）；isola 117 个里 fix 10 个，ftop 72 个里 fix 10 个 | `git log` |
| F5 | 「不联网」是真的：代码里没有 `URLSession`、`NWConnection`；汇率是快捷指令下载后导入的（[ADR 0011](../decisions/0011-ios-swift-multi-currency-and-rates.md)）；反馈和快捷指令只是在 Safari 里打开链接。但 **CI 不查这一条**，以后有人加一行网络请求，没有东西拦得住 | `grep`、[ios-swift/README.md](../../ios-swift/README.md) |
| F6 | CI 已经会画图标预览（`ios-swift/ci/icon-preview.sh`），缩略图直接输出在运行结果里；App 没有测试 target；模拟器上的测试只在手动触发时跑，因为慢 | `.github/workflows/ios-swift-build.yml` |
| F7 | 演示账本只有账户、初始余额和汇率，流水要照剧本一笔一笔记（[ADR 0025](../decisions/0025-ios-swift-demo-ledger.md)）。画预览图要用的样例流水，现在没有现成的 | ADR 0025 |
| F8 | ftop 能用代码查「有没有被切掉」，是因为它的面板不用 SwiftUI，而是从一份几何数据画出来的。Tacito 用 SwiftUI，代码不容易算出字有没有被切掉，最接近的办法是画成图、人来看 | ftop 的 AGENTS.md |
| F9 | 界面代码里有 83 处 `lineLimit`、`minimumScaleFactor`、`dynamicTypeSize`，字放不下的情况一直在处理 | `grep` |

## 待定问题

### R01 写质量标准（开放选择）· 已完成

- **推荐**：写一页 `docs/quality/standard.md`。
  - 列出下面五条承诺，每条写场景、现在怎么查、还缺什么。
  - 不设覆盖率指标。
  - 以后加一条承诺，要同时写清楚怎么查。
  - AGENTS.md 和 INDEX 指向它。
- 草稿：

  | 编号 | 承诺 | 场景 | 现在怎么查 | 还缺什么 |
  |---|---|---|---|---|
  | Q1 | 数据不丢 | 升级 App、导出再导入以后，账本里一笔不少 | `DatabaseTests` 每个版本的迁移都有测试；`DataExportTests`、`BackupImportTests` | 基本够 |
  | Q2 | 金额算对 | 外币、按汇率换算、合计 | `AmountParserTests`、`RecordEditTests`、`LedgerTypeTests` 等 | 基本够 |
  | Q3 | 不联网 | 账本不离开手机，App 不发网络请求 | README 写着；代码里确实没有（F5） | CI 不查，见 R02 |
  | Q4 | 旧手机也流畅 | 60Hz 的旧手机上滑动不掉帧 | [真机验收清单](../guides/ios-swift-device-checklist.md)，靠人查 | 查完没有留下记录；这次不处理 |
  | Q5 | 字不被切掉 | 简体、繁体、英文，大字号，首页、统计、灵动岛的字都完整显示 | 靠人眼看 | 没有检查，见 R03 |

  灵动岛的动画好不好看是口味问题，不算承诺，还是靠人看。
- 理由：现在承诺散在 README、ADR 和 AGENTS.md 里，没有一处说清楚哪条有检查、哪条没有。写下来以后，补检查有先后：先补没检查的 Q3、Q5。
- 其他选项：不写。
- 默认值：不写。

### R02 CI 检查「不联网」（开放选择）· 已完成

- **推荐**：在 `ios-swift/ci/test.sh` 里加一条检查，写法跟现在查「App 不能 import BKDatabase」一样：在 App、扩展和 BKCore 的源码里一搜到 `URLSession`、`NWConnection` 或 `import Network`，CI 就失败。
  - 在 Safari 里打开链接（`Link`、`openURL`）不算联网，放行。
  - 对应 isola 的 Q4。
- 代价：十几行脚本，每次 CI 多几秒。
- 其他选项：不加。
- 默认值：不加。

### R03 界面检查：先调研（要先调研）· 已完成（2026-12-14），结论见[探针](../evidence/2026-12-13-probe-ui-snapshots.md)

- 结果：能截，24 张每次都对；出屏幕、叠字、按钮被盖住、金额被省略号截断程序抓得到，裁掉一半、没有省略号的要看图；整个 job 15–18 分钟，比现在的构建多等 8–13 分钟。照契约在下面加了 R10。

- 2026-12-13 用户确认，没等 W4，范围按[探针的证据契约](../evidence/2026-12-13-probe-ui-snapshots.md)缩小：只截首页和统计，三种语言 × 正常和大号字（不开「更大字体」时最大的一档）× 浅色和深色；哪些问题让程序判断、哪些靠看图；CI 每次多花多久。下面原来的问题 1 里的「记一笔」、问题 2 的灵动岛这次不答，问题 3 的样例流水在探针里用 BKBackend 生成。

原来的写法：


- **推荐**：先花半天到一天调研，只回答四个问题：
  1. 在 CI 的模拟器上，能不能把首页、统计、记一笔画成图？比如用 SwiftUI 的 `ImageRenderer`，或者另建一个 UI 测试 target 来截图。
  2. 灵动岛的视图能不能这样画？
  3. 样例流水从哪来（F7）？
  4. 画一次（三种语言 × 正常和大号字）CI 要多花多久？
- 调研结果写进 `docs/evidence/`，再决定做不做、怎么做，到时候在这份计划里加条目。
- 预览图放在 CI 的诊断产物里，跟图标预览一样，不放进仓库。
- 其他选项：
  - 直接引入第三方截图对比测试库。这要加第三方依赖，按硬性规则 4 要写 ADR，参考图还得存进仓库。
  - 不做。
- 默认值：不调研。

### R04 什么时候做（开放选择）· 已完成

- **推荐**：R01、R02、R05、R06 现在就能做，都不碰首页。R03 等 W4（[首页分开还是合成一页](home-layout.md)）定了再做，不然首页要画两套。
- 默认值：同推荐。

### R05 提交前缀（开放选择）· 已完成

- **推荐**：
  - 每个提交都带前缀。
  - `fix` 只用在「原来能用，现在坏了」。
  - 界面调整用 `feat`。
  - 写进 AGENTS.md。
- 理由：分清以后，一条命令就能数出真 bug 有几个、出在哪一层，不用逐条读标题（F2 就是逐条读出来的）。提交说明本来就是 AI 写的，用户不用改习惯。
- 默认值：不改。

### R06 逻辑 bug 和反复出的问题（开放选择）· 已完成

- **推荐**：在 AGENTS.md 里写两句。
  - App 层出了逻辑 bug，能挪进 BKBackend 的就挪进去，先写一个会失败的测试，再修。
  - 同一类问题出了第二次，就在 AGENTS.md 加一条最小的规则（参考项目的做法）。
- 默认值：不写。

### R07 第一版的 `LedgerStore` 方案（开放选择）· 已确认：不做

- **推荐**：不做。理由见「为什么改写」。
- 默认值：不做。

### R08 动画改动前后录屏（开放选择）· 已确认：不做

- **推荐**：不做。
  - 每次都要用户拿真机录两段。
  - 灵动岛那 30 个提交是在摸索想要什么样子，录屏不会让次数变少。能让次数变少的是 W4 的 R05：先写清楚想要什么。
- 默认值：不做。

### R09 CI 编译错误（开放选择）· 已确认：不改

- **推荐**：不改。11 天里出了 4 次，CI 每次都报出来了，修起来也快。
- 默认值：不改。

### R10 改了界面文件时 CI 截图、跑检查（开放选择）· 已完成（2026-12-14，范围照用户改的）

用户 2026-12-14 回复「确认 R10」，范围改成：只有改了界面相关的文件才截图、跑检查，其他改动照旧只走原来那套、不开模拟器；留一个手动按钮；推 `ios-swift` 还是 `review/` 都按这个规则。

12-16 用户又加了一条（「这个 CI 触发的改动我同意」）：推送的最后一个提交说明带「[真机测过]」就跳过截图检查，这次改动已经在用户的 iPhone 上测过（[ADR 0031](../decisions/0031-ios-swift-device-tests-go-ios.md)）。手机没连、没带标记的照旧跑。

12-18 用户改成只手动跑（「以后这种 CI 检查每天的开发结束之后，我说检查再检查，不要每次有 UI 改动都跑一次检查，太浪费时间了」）：工作流去掉推送触发，只留手动；上面「界面相关」的文件清单不再用来触发，「[真机测过]」也不再跳过什么。用户说「检查」时对话跑一次（AGENTS.md「验证」）。

- 做法：把探针分支上的东西搬进 `ios-swift`，加一个工作流 `ios-swift-ui-snapshots.yml`，跟现在的构建同时跑，各占一台机器。
  - 搬进来的：UI 测试 target `BookkeepingUITests`、BKCore 里生成演示账本的 `DemoFixture`（不进 App），`ios-swift/ci/` 下的截图（`ui-snapshots.sh`）、文字识别（`ocr-ellipsis.swift`）、拼图（`contact-sheet.swift`）、判标红（`ui-snapshots-summary.py`）。
  - 出 24 张图和两张拼图，放进运行的诊断产物，留 14 天。
  - 标红：C1 出屏幕、C2 重叠、C3TAP 真点「记一笔」打不开、C4b 金额被省略号截断、截得不对（语言、字号、深浅色跟要的不一样），有一处就算。
  - C5 深色对比度：不在 `ios-swift/ci/ui-snapshots-contrast-allowed.txt` 里的标红。白名单按一类字写，不按具体的字（演示流水按今天往前排，日期、露在屏幕上的是哪几笔每天都变）。
    - 第 11 次（12-14）看图：真深色截图里报的全是滚到玻璃标签栏后面、被盖住一半的字。碰到标签栏的改成单独记 C5BAR，只数，不标红。用户 12-14 看了红框图：被标签栏挡住的字正常，上滑就看到了。白名单留空，只有标签栏以外的字对比度不够才标红。
  - C4c 其他省略号（商户名、流水小字、分类名）：只数，不标红，要看拼图。
  - 每张图都按亮度核对深浅色；切完深浅色，等屏幕真的变过来再截（第 11 次两组深色截成了浅色）。
  - 都过了，你看一眼拼图，再推 TestFlight。
- 先修了：英文大号字下首页、统计卡片底下的支出、收入被截断。一行放不下时分成上下两行（`UI/Common/ConvertedTotalsView.swift`）。
- 手动跑：GitHub 上 Actions → iOS Swift UI Snapshots → Run workflow，选分支。
- 「界面相关」的文件，就是工作流里的 `paths`，改一边要同步改另一边。路径都在 `ios-swift/` 下。原来拿不准的三项，用户 12-14 定了：工程设置算，App 图标、灵动岛和通知不算。

| 算不算 | 文件 | 为什么 |
|---|---|---|
| 算 | `Bookkeeping/UI/**` | 界面代码。首页、统计用到 `Common`、`Theme`、`Shell`，卡片上的支出收入条在 `Assets/WalletPocket.swift`，按子目录分不干净，整个 `UI` 都算 |
| 算 | `Bookkeeping/App/BookkeepingApp.swift`、`Bookkeeping/App/AppLanguage.swift` | 根视图、深浅色、主题色、换语言 |
| 算 | `Bookkeeping/Localizable.xcstrings`、`Localization/**` | 翻译，和生成翻译表的脚本 |
| 算 | `Bookkeeping/Assets.xcassets/**` | 颜色和图片 |
| 算（用户定的） | `Bookkeeping.xcodeproj/**`、`Config/Info.plist` | 工程设置、App 支持哪些语言。工程按文件夹同步，加文件不改它，到现在一共改过 8 次 |
| 算 | `BookkeepingUITests/**`、`Packages/BKCore/Sources/DemoFixture/**`、`ci/ui-snapshots*`、`ci/ocr-ellipsis.swift`、`ci/contact-sheet.swift`、`ci/pick-simulator.sh`，还有这个工作流 | 截图和检查本身，改了要跑一次看还好不好用 |
| 不算（用户定的） | `Bookkeeping/*.icon`（App 图标） | 首页、统计的截图里看不到；图标有自己的预览（`ci/icon-preview.sh`） |
| 不算（用户定的） | `CategoryActivity/**`、`NotificationContent/**`、`Shared/**`（灵动岛、通知） | 是界面，可这套只截首页、统计，跑了也看不到 |
| 不算 | `Bookkeeping/App/` 里其他的（`LedgerStore`、导入、汇率等）、`Bookkeeping/Intents/**`、`Packages/BKCore` 里其他的 | 逻辑，BKCore 测试管 |
| 不算 | 文档、其他 CI 脚本 | 跟界面无关 |

## 确认以后怎么验收

- R01：有 `docs/quality/standard.md`，[INDEX](../INDEX.md) 里有一行，[AGENTS.md](../../AGENTS.md) 指向它。
  - 结果：已完成，见 [quality/standard.md](../quality/standard.md)。
- R02：
  - 在一个 `review/**` 分支上故意加一行 `URLSession`，CI 失败；
  - 正常的提交照常通过。
  - 结果：检查改成在本机做，没有专门让 CI 失败一次。
    - 用同一段脚本查现在的代码：通过。
    - 往代码副本里分别加 `URLSession`、`@preconcurrency import Network`、`import NetworkExtension`、`NWConnection` 四种写法：都被拦住。
    - 加一个用 `Link` 打开的网址：放行。
    - 本机用的是 GNU grep；CI 上是 macOS 的 grep，推送后会跑一遍，但没有去看结果。
- R03：`docs/evidence/` 有一份调研记录，回答上面四个问题，附上 CI 运行的链接。
  - 结果：已完成，见[探针](../evidence/2026-12-13-probe-ui-snapshots.md)：答了首页、统计和样例流水、耗时三样；「记一笔」和灵动岛按缩小的范围没答。
- R10：
  - 改一个界面文件推上去，这个工作流跑，24 张图都在、没有标红；英文大号字下卡片的支出、收入不再报 C4b。
  - 只改文档推上去，它不跑。
  - Actions 页面上能手动跑。
  - 结果：[第 12 次](https://github.com/FY0627/Tacito-iOS/actions/runs/49196689518)通过，24 张图，没有标红（碰到标签栏的对比度 18 处只数），整个 job 18 分 53 秒。「只改文档不跑」「手动按钮」照 `paths` 和 `workflow_dispatch` 写的，没专门试。深色对比度白名单等用户看图定。
- R05、R06：AGENTS.md 各多一句。
  - 结果：已完成，是 [AGENTS.md](../../AGENTS.md) 硬性规则 9、10。
- 2026-12-17 前后数一次 fix 提交：真 bug 有几个、出在哪一层，记进 [STATUS](../progress/STATUS.md)。两周里 App 层出现 3 个以上单元测试能拦住的逻辑 bug，就另写一份补测试的计划；少于 3 个，就维持现状。
