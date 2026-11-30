# Tacito · iOS 原生 Swift 版

独立于 Flutter 的 iOS 版本（[ADR 0006](../docs/decisions/0006-ios-native-swift.md)）。只依赖用户自己的 iPhone：
账户、流水、解析规则和设置保存在本机 SQLite；没有服务器、云数据库、远程解析或账号系统。
App 不联网；净资产换算用的汇率由快捷指令下载后导入（[ADR 0011](../docs/decisions/0011-ios-swift-multi-currency-and-rates.md)）。

## 目录

```
ios-swift/
├── Bookkeeping.xcodeproj/         手写工程（objectVersion 77），含共享 scheme「Bookkeeping」
├── Config/                        Info.plist（App）、NotificationContent-Info.plist（通知扩展）、CategoryActivity-Info.plist（灵动岛扩展）
├── NotificationContent/           通知内容扩展：长按记账结果通知时换按钮选分类（ADR 0020，文件夹同步，只链接 BKModel）
├── CategoryActivity/              小组件扩展：灵动岛和锁屏上选分类的实时活动（ADR 0024，文件夹同步，只链接 BKModel）
├── Shared/                        App 和 CategoryActivity 都编译：实时活动的内容、岛上按钮的动作（LiveActivityIntent）
├── Bookkeeping/                   App target（文件夹同步，新增 .swift 文件无需改工程）
│   ├── App/                       入口、共享服务 AppServices、界面状态 LedgerStore
│   ├── Intents/                   App Intent「记录银行动账通知」「记录付款截图」、AccountEntity、AppShortcuts
│   ├── UI/                        Shell（系统 TabView）、Home、Assets（卡包与已停用卡包、详情转场、卡片信息、卡面编辑、管理账户）、Stats、Profile、Pending
│   ├── AppIcon*.icon/             App 图标和「我的 › 图标」里选的两个备用图标（Icon Composer 格式：分层、Liquid Glass，见下面「App 图标」）
│   └── Assets.xcassets
├── Packages/BKCore/               纯 Swift 业务核心（无 UI 依赖）
│   ├── Sources/BKModel/           值类型：账户、流水、金额（整数最小单位）
│   ├── Sources/BKDatabase/        SQLite3 封装、迁移、DAO
│   ├── Sources/BKBackend/         解析、匹配、去重、入账、统计（LedgerBackend）
│   └── Tests/                     单元测试（脱敏构造样例）
└── ci/                            GitHub Actions 调用的脚本
```

依赖方向：`App → BKBackend → BKDatabase → BKModel`，App 不 import `BKDatabase`（CI 检查）。

## 构建（GitHub Actions）

工作流 [`.github/workflows/ios-swift-build.yml`](../.github/workflows/ios-swift-build.yml) 在 `xcode-27` runner 上：

1. 打印并校验工具链（Xcode、Swift、iOS SDK、部署目标 ≤ iOS 27.0.1）；
2. `swift test`（macOS 主机）运行 BKCore 测试；这次推送没改 BKCore、测试脚本和工作流（只改 App 界面）时跳过（[`ci/changes.sh`](ci/changes.sh)）。
   iOS 模拟器上那一遍（`xcodebuild test`）最慢，只有手动触发时勾选「simulator_tests」才跑。模拟器按目标设备选择：优先 iPhone 16 Pro，其次其他 iPhone Pro，不使用双屏机型（[`ci/pick-simulator.sh`](ci/pick-simulator.sh)）；
   App 图标没改时不渲染图标预览（第 6 步）。不加缓存：没有第三方依赖可缓存，Xcode 和 SwiftPM 按文件修改时间判断要不要重编，每次检出的文件都是新的，缓存了也会全部重编；
3. 构建 Release / iphoneos / arm64、不签名的 `Bookkeeping.app`；
4. 校验可执行文件、Mach-O 平台、Info.plist、依赖、资源、App Intents 元数据、通知扩展 `PlugIns/NotificationContent.appex` 和灵动岛扩展 `PlugIns/CategoryActivity.appex`，打包为 `Payload/Bookkeeping.app` 的 IPA；
5. 上传 IPA（含 SHA-256 与 build-info）和诊断产物；
6. 检查 App 图标和两个备用图标编进了 App，用 Xcode 自带的 `ictool` 按默认、深色、着色渲染预览（[`ci/icon-preview.sh`](ci/icon-preview.sh)，
   预览图在诊断产物里，32×32 缩略图在运行页面的注释里），不影响打包。

推送 `ios-swift` 分支或在 Actions 页面手动运行（可选指定 Xcode 路径）。

上传到 TestFlight 是另一个工作流 [`.github/workflows/ios-swift-testflight.yml`](../.github/workflows/ios-swift-testflight.yml)，只能手动运行：
用 App Store Connect API 密钥自动签名、归档，直接上传（[`ci/archive-upload.sh`](ci/archive-upload.sh)，ADR 0023）。

## 本地（Windows）运行核心测试

没有 Mac 也可以用 Docker 在 Linux 上跑 `BKCore` 的全部测试（SwiftUI 部分只能在 CI 编译）：

```sh
# 一次性：带 SQLite 头文件的 Swift 镜像
printf 'FROM swift:latest\nRUN apt-get update && apt-get install -y libsqlite3-dev\n' | docker build -t bk-swift -
# 运行测试（PowerShell / Git Bash 均可，路径换成你的仓库位置）
docker run --rm -v "<仓库>/ios-swift/Packages/BKCore:/pkg" -w /pkg bk-swift swift test
```

查类型检查慢的表达式（旧版本的 Xcode 会在这些地方报「表达式太复杂」，CI 用的新版本不报）：

```sh
docker run --rm -v "<仓库>/ios-swift/Packages/BKCore:/pkg:ro" bk-swift bash -lc 'swift build --package-path /pkg --scratch-path /tmp/slow --build-tests -Xswiftc -Xfrontend -Xswiftc -warn-long-expression-type-checking=100 2>&1 | grep type-check'
```

## 在 Mac 的 Xcode 里运行

- 要 Xcode 26 或更新（部署目标 iOS 26）。打开 `ios-swift/Bookkeeping.xcodeproj`，scheme 选 `Bookkeeping`。
- 模拟器：目标选一台 iPhone 模拟器（看灵动岛选 iPhone 15 Pro 及以后的机型），不用选开发团队。
- 真机：`Bookkeeping`、`NotificationContent`、`CategoryActivity` 三个 target 的 Signing & Capabilities 里都选自己的 Team，Bundle ID 换成自己的
  （`com.fy0627.rec` 登记在作者的开发者账号下；两个扩展的 Bundle ID 要以 App 的为前缀，例如 `com.你的前缀.rec.NotificationContent`）。这些改动不要提交。
- 工程里没有写开发团队：CI 构建不签名（iLoader 签名），上传 TestFlight 时由工作流传入（ADR 0023）。

## 卡包与详情转场

和 Apple 钱包一样用 UIKit + Core Animation（[ADR 0012](../docs/decisions/0012-ios-swift-wallet-core-animation.md)）：
动画交给系统渲染进程播放，主线程读流水、生成列表行都不影响。选中卡上面的卡缩小收到它后面，下面的卡向下落出屏幕，
详情内容从屏幕底下整块升起；返回时内容整块退到屏幕底下。

- `UI/Assets/WalletPocket.swift`：最上面的卡包（口袋）：衬里、正面（上面写净资产，下面贴着拱顶是资产加负债的一整条 `BalanceBar`）、塞卡的进度（`PocketTuck`）。
  往上滑外面的卡一张一张塞进去，最后一张留在外面；卡进出卡包的那一刻震一下、卡包弹一下（「开发与调试」里能关）；塞进去的卡放在卡包视图里，打开详情时整个卡包一起淡出。
- `UI/Assets/WalletController.swift`：卡包、卡片位置和转场、手势。每张卡一个视图，在两个滚动区上层按滚动距离摆放；
  打开 / 关闭时改模型位置并加叠加动画，动画途中滚动、再点都从当前位置平滑转向。状态栏高度从窗口读取。
- `UI/Assets/WalletDetailList.swift`：详情列表（`UITableView`，用系统的滑动按钮）。余额区 `AccountDetailSummary`
  和每行流水仍由 SwiftUI 画，放在关掉安全区的 `UIHostingController` 里；行高事先量好，不做自适应高度。
- `UI/Assets/CardMotion.swift`：弹簧和曲线参数（与 SwiftUI 的 `spring(response:dampingFraction:)` 换算一致），
  收到后面的卡的缩放比例 `behindScale`。卡片不做 3D 倾斜（会让卡片之间的上下层错乱）。
- `UI/Assets/WalletTopBar.swift`：顶部按钮，UIKit 液态玻璃（同一个玻璃容器里的三块玻璃，共用部分在 `UI/Common/GlassControls.swift`）。
  卡包里「+」和「更多」合成一个胶囊，在卡包正面的右上角；打开详情时「+」那一半像水滴一样分出来、冲过一点再弹回，变成选时间段的胶囊，左边凝结出返回按钮；
  返回时沿原路并回去，并好后整个胶囊鼓一下再弹回。移动途中两块玻璃之间拉出水滴一样的细颈，停下时正好断开（融合距离和停下的间距差不多大）。
- 屏幕外的卡隐藏起来不画；打开 / 关闭详情时只有起点或终点在屏幕上的卡做动画（`WalletController.cullCards`）。
- `UI/Assets/AssetsView.swift`：SwiftUI 外壳，标签栏显隐、弹出页面、净资产明细。
- 卡面仍是 SwiftUI 的 `WalletCardView`，阴影只画在一个圆角矩形上；转场时卡面不重新计算，只是整张移动。

## 多币种与汇率

- 账户有一个主币种，多币种账户另有其他币种；余额按「卡 × 币种」分别推算，流水始终是原币种。
  卡包里的卡都换算成主要币种显示（≈，多币种的卡是合计），打开详情显示原币种、正在看的币种的余额（[ADR 0018](../docs/decisions/0018-ios-swift-charge-currency-and-converted-cards.md)）。
- 卡里没有的币种的交易按主币种扣款，计入主币种余额：用户在流水编辑里填的实际扣款优先，
  否则按交易当天的汇率估算（那天没有用记录当天的，再没有用最近的一天；`BKBackend/ChargeCalculator.swift`，[ADR 0013](../docs/decisions/0013-ios-swift-record-editing-and-foreign-charges.md)）。
- 多币种账户这个币种的可用余额不够这笔消费时，整笔从主币种扣（恒生的规则）；扣款币种存在流水上，记一笔、编辑时可以改
  （`LedgerRecord.chargeCurrency`，[ADR 0018](../docs/decisions/0018-ios-swift-charge-currency-and-converted-cards.md)）。
- 币种从汇率数据源支持的全部 160 多个币种里选（`UI/Common/CurrencyPicker.swift`，按拼音首字母分组、侧边 A–Z 索引，搜索框在最下面）。
- 「我的 › 记账 › 主要币种」选择主要币种；有汇率时资产页净资产按主要币种换算合计（`App/ExchangeRateStore.swift`）。
- 汇率来源：共享的快捷指令「导入汇率」（「获取 URL 内容」→ App 动作「导入汇率」，`Intents/ImportExchangeRatesIntent.swift`），
  「我的 › 快捷指令 › 更新汇率」点「添加快捷指令」打开 iCloud 链接添加，用户再建一个「打开 Tacito 时」运行它的自动化（`UI/Profile/ExchangeRateGuideView.swift`）。
  链接只认做链接时那个 App 的标识（含签名团队后缀）；别人自己侧载的 App 标识不同，页面改成自己搭的 4 步。
  导入成功后发一条本机通知（没有通知权限就不发；设置说明里点按钮离开 App 前先要权限）。
  数据源每天更新一次，在 UTC 0 点刚过（北京时间早上 8 点左右）。
  完整的汇率表原样保存：最新一份在本机缓存，另外按天存进账本（`RateDAO`），以前的日期都保留。

## 流水

参考 MOZE 的基础记账（[ADR 0014](../docs/decisions/0014-ios-swift-entry-types-and-categories.md)）：只看支出 / 收入 / 转帐三种类型，每笔有分类和备注。

- 首页一笔钱只占一行：转帐两边合成「招行 → 工行」，同一条通知拆出的手续费写在那一笔下面，合成的一单只占一行；失败、冻结只在卡片详情里。
  标题按「备注 → 交易对方 → 分类名」，图标是分类图标（`UI/Common/{RecordRowView,RecordDisplay}.swift`）。
  首页按收到那天分组，每天的标题右边写当天支出（换算成主要币种，和本月支出一样算：减退款、不算转帐，`LedgerBackend.dailyExpenses`；搜索结果不写），每一笔只写时间（`Fmt.recordClock`）；通知写的交易日期不是那天时才写上日期。完整时间在流水详情里。
- 分类在「我的 › 分类」里自己管（`UI/Profile/CategoryManagerView.swift`），选分类的格子在 `UI/Common/CategoryGrid.swift`；
  分类页用同一个格子（`CategoryGrid` 的 `arrangement`），两行最后一格是「添加」；长按拖动排顺序、把小类拖到别的大类上，存进账本（`reorderCategories`、`moveCategory`）；不弹菜单：拖起能删的分类时屏幕下方出现一个删除图标（`CategoryDeleteZone`，一个圆形玻璃按钮里是垃圾桶，不描边），拖到上面变红，松手就删，删掉时震一下碎掉的感觉（`ShatterHaptic`，Core Haptics）。不用系统的 `contextMenu`：放在列表里时它把整行格子一起浮起来、一起拖走。
  删除不动原来的流水：分类只标成删除（`hidden` 列），流水列表、统计照样显示它，选分类、建议、自动归类、灵动岛和通知上不再出现。误删了再加一个名字、图标都一样的（同一种类型、同一个大类下面）就找回原来那个接着用，原来的流水又归到它下面（删掉的小类不跟着回来，要一个一个加回来）。分类不能隐藏（迁移 13 把以前隐藏的都显示出来）；点开分类只改名称和图标
  （放在列表的分组里：点有小类的大类先选上它，小类在下一行展开，分组的框往下变大，大类那一行不动；只会有一个选中）。
  自动记账把手续费、扣息、工资、利息和退款归类；同一个商户连续 3 次选同一个分类后，下一笔自动归类，标题旁写「自动」
  （在本机学习，[ADR 0017](../docs/decisions/0017-ios-swift-learned-categories.md)）。
  其余是「待分类」，流水行的标题旁标着「待分类」，点这一笔直接选分类、点「确定」（「待处理」里也列着）：最可能的几个分类排在面板上面，这个商户选过的预先选好。
  记账结果通知选「全部」时，通知上也能直接选分类，不用打开 App。
- 首页右上角「+」手动记一笔（`UI/Home/AddRecordView.swift`）：现金、电子钱包，或通知还没接上的消费。
  先选币种（任何一种，默认主要币种；选币种页面和添加账户时一样，最上面先列自己的账户里有的币种）再选账户；账户没有这个币种时按它的主币种扣款（入账），
  空着按当天汇率估算（提示大概多少），银行实际扣了多少可以直接填。编辑流水也一样。
  转帐还要选到账的币种、填到账多少（`UI/Common/TransferSideFields.swift`）：币种相同时空着就是一样多，币种不同必须填；
  多币种账户可以转给自己的另一个币种（换汇）。到账比转出少的部分只体现在余额上，不算支出，首页写「HK$100.00 → ¥91.00」。
- 首页和统计合成一页（2026-11-29，标签栏只剩首页、资产、我的）。左上角大标题是按什么看（周 / 月 / 季度 / 年 / 自定义，
  点开换；往前翻了也不变，选同一种回到现在这一段），记住上次选的是哪一种（`HomePeriod`）。不分账户，全部换算成主要币种
  （外币交易有实际扣款用实际扣款，否则按当天汇率；没有汇率的不算进去）。
  最上面的卡片只写一个数：结余（左上角写「结余」，右上角总是写哪几天到哪几天，例如「11月22日至28日」；选了柱子时是那根柱子的），
  下面是柱状图（`UI/Home/BalanceChart.swift`）：每根柱子是一小段的结余，周看每天，月看每周（第一周、最后一周只算这个月里的几天），
  季度看每月，年看每季度；自定义按天数挑一种（两周以内每天，50 天以内每周，一年以内每月，再长每年；不用季度，跨年的季度分不清是哪年的；
  前后翻一样长的几段柱子不变）。正数黑色，负数灰色挂在零线下面，选中的那根后面垫浅底、字加粗，别的不变淡。
  柱子下面的字一张图只用一种写法（`ChartBar.axisLabels`）：周几；几号（「25日」）；一周写哪几天（「1日 2–8日 9–15日」，跨月的图每根都带月份「10/26–11/1 11/2–8」）；
  几月；第几季度；哪一年。哪年哪月看右上角的日期。每天的结余一次查出来再按柱子加（`LedgerBackend.dailyBalances`）。
  左右滑翻上一段 / 下一段（`UI/Home/BalancePager.swift`）：UIKit 的分页滚动（`isPagingEnabled`，和主屏幕翻页是同一种），跟手、松手接着速度滑到下一页、
  两头的回弹都是系统做的，竖着拖照样滚列表。每一页是 `UIHostingController` 里的 SwiftUI，只摆这一页和左右各一页，都先建好，滑的途中 SwiftUI 什么都不算；
  停稳了才换标题和下面的流水，同一刻把三页挪回中间（位置不变），再建再往外的那一页；滑的途中按住又拖也先挪好，可以接着往同一边翻。
  卡片高度由一页看不见的 SwiftUI 内容排出来，滚动区盖在上面。试过自己写的跟手拖动加弹簧（用户看不出滑的过程），不用。
  翻到现在这一段和最早一笔流水（`LedgerBackend.oldestRecordDate`）为止。算好的每一段放在 `BalanceCache` 里，一页算好时顺手算好前后各两页（滑进来的一页已经有数，不会先空着再长出柱子），
  柱状图整张画成一层（`drawingGroup`）。没有捏合（试过，不好用）。卡片离顶上那一排按钮和流水详情里一样近（列表顶上留 6 点）。
  点柱子选中，再点一次取消（翻页、点柱子都不震）。下面的流水跟着卡片走：翻到哪一段列哪一段的（`RecordFilter` 带上时间，分页加载，查过的段记住）；
  选中柱子时只列那一段的支出分类和收入分类（点进去看小类和每一笔，`UI/Home/CategoryStats.swift`），不列流水。
  没有的那一类、没有流水时不画白框，只在分组标题的位置写一行「没有支出」「没有收入」「没有流水」。
  搜索不受卡片上的时间段限制，在全部流水里查；展开搜索框时卡片和这段时间的流水收起来，只列搜索结果，还没打字时列全部流水。
- 首页、统计和资产页卡片详情里点一笔，都弹出同一个流水详情面板（`RecordDetailSheet`，左上角关闭），编辑从详情里再弹出（`RecordEditor`），两处看起来、用起来一样；
  首页、统计里待分类的那笔弹出选分类面板（`RecordSheet`）。
- 流水详情不写标题；备注直接写；一单用了几张卡时可以「合并」成一单（右上角，能合并时才有），「拆开」时选拆出去哪几笔（也在右上角，和合并同一个图标、箭头朝左）。
  「合并」里换到「转帐」：一笔支出和另一个账户的一笔收入（微信提现到银行卡）合成转帐，不算收支，「拆开」回到原来的两笔。
  「不记」只有文字、靠左（`ActionLabel`，分类管理里的删除也一样）。
- 点流水详情上面那一组里的金额、类型、分类、账户、时间、交易对方，弹出编辑（`UI/Common/RecordEditor.swift`），没有单独的「编辑」按钮：支出 / 收入 / 转帐、退款、金额、币种、分类、账户、交易对方、时间、备注、实际扣款；
  转帐还能选另一边是哪个账户和到账多少（那边有对得上的一笔就配成一对，没有就补记一笔；手动补记的那笔跟着这一笔改）。
  来源和通知原文不能改。详情右上角「删除」（垃圾桶，在「合并」旁边），点了在按钮下面弹出小菜单确认。右上角两个按钮是系统的，在同一块胶囊玻璃里，图标用文字颜色（浅色外观黑色），合并的箭头朝右；
  同一条通知、同一张截图再交一遍照样记上。首页金额太长时缩小一点，不换行。余额从校准余额那一刻算起，比它早的流水换账户不影响余额（编辑页会写明）。
- 首页搜索（`UI/Home/HomeTopBar.swift`，和资产页顶部按钮同一种 UIKit 液态玻璃，共用 `UI/Common/GlassControls.swift`）：
  标题右边是「+」（记一笔）和圆形搜索按钮，点搜索后「+」先像水滴一样并进圆里，搜索框紧接着从圆里向左分出来，
  标题的位置再分出「全部 / 支出 / 收入 / 转帐」的下拉按钮，圆留在原地变成关闭按钮；关闭时把展开动画倒过来播放，
  快缩完时「+」从圆里分出来、冲过一点再弹回。圆不用系统的交互玻璃（按住时它浮在上层、不和分出来的玻璃融合），按下的反馈自己做；
  列表滚到标题行下面时垫一层磨砂背景（`UI/Common/TitleBar.swift` 的 `TopBarBackdrop`，搜索展开时也一直在）；
  交易对方、备注、分类、账户、银行、尾号、类型、金额都能搜（空格分开的几个词都要对上）。金额是模糊的：只写整数时找差不多的，
  上下差 10%、至少差 1（38 找 34.20～41.80），按主币种的实际扣款也算；写了小数的按原样找（`RecordDAO.amountRanges`）。
  下拉按钮选支出 / 收入 / 转帐时不用打字也只列这一类，选全部就是全部；收起搜索回到全部。
  查过的条件记住结果（`HomeView` 的 `cache`，按数据版本作废），来回切换类型不重新查；只换类型时先从已有的结果里挑出这一类显示，
  查回来再换成完整的。只有打字时停一下再查。首页不用系统导航栏，标题和按钮在同一行，和资产页一样；不做下拉刷新。
- 卡片详情：多币种的卡按币种分开看流水（币种在「交易记录」那一行的右边选），时间段在右上角的胶囊里选；余额在卡片上，校准余额在卡片信息里。
  「交易记录」这个标题本身是下拉按钮，换成「分类统计」时下面不列流水，列这张卡的支出分类、收入分类（和首页选中柱子时一样，
  没有的只写一行「没有支出」「没有收入」）。算的和流水是同一些——这张卡、这个币种（卡里没有的币种按主币种扣的也算在主币种里）、
  这段时间，金额是这个币种的：记下了实际扣款用它，否则按汇率换算（`LedgerBackend.accountCategoryStats`）。点一个分类弹出面板
  看小类和每一笔（`CategoryStatsView`，资产页没有导航栈，所以是面板、左上角关闭）。换卡时看法不变，方便一张张卡对着看。
  待处理、待分类只在首页提醒：卡片详情里没有待处理那一条和「更多」里的入口，流水不标「待分类」，点开是流水详情。
- 原来的统计页（右上角选账户、币种和时间段）已经并进首页；一个账户的流水和分类统计在资产页的卡片详情里看。
- 首页和统计分开（2026-11-30 起在试，「开发与调试」里的「首页和统计分开」切换，默认分开，`HomeLayout`）：标签栏是首页、资产、统计、我的，
  首页（`UI/Home/ClassicHomeView.swift`）和统计（`UI/Stats/StatsView.swift`）回到合成之前的样子，但没有顶部一行：左上角不写「首页」「统计」，
  合计上面不写月份、「本周 · 合计（人民币）」。页面的玻璃按钮放进支出卡片的右上角（`UI/Common/ConvertedTotalsView.swift`）：
  首页是「+」和搜索（`HomeCardButtons`，和顶部一行同一个 `HomeTopBarView`，只是没有标题），统计是时间段胶囊（全部、本周、本月、上月、今年、自定义，记住上次选的）。
  首页点搜索：两个按钮先平移到原来顶部一行搜索按钮的位置（像资产页打开卡片时那样），再展开搜索框，卡片同时淡出；关闭时倒过来，收回圆里后平移回卡片，
  卡片不在屏幕上就地消散。做法是两份按钮交接：顶部一行的位置藏着一份（`HomeFloatingSearchBar`），先摆到卡片那份的位置换下它再平移（`UI/Home/HomeSearchDock.swift`）。
  卡片照资产页卡包的正面排：按钮离上边、右边 16 点，大数是结余（不写「结余」两个字），中心对着按钮中心、离左边和上边一样远，
  下面和卡包正面的资产、负债一个样子：一整条（主题色是支出，淡的是收入），条下面左边「● 支出 ¥…」、右边「● 收入 ¥…」，同样大（`BalanceLegendItem`），
  条和大数之间空开一大段。统计不分账户（看一个账户在卡片详情里）。
  卡片离状态栏和卡包一样近（6 点）。合成一页的那套（`HomeView`）照旧留着，选定以后删掉另一套。
- 「我的」的标题行也和资产页一样高，滚动时的磨砂背景和首页一样。推进二级页面时标签栏滑出、回来时滑入（`ProfileView` 外层管标签栏，列表和导航栈在 `ProfileList`）。系统导航栏在「我的」首屏也留着、里面是空的，首屏不让出它的位置（`ignoresSafeArea`），从屏幕顶端排：藏起来的话，从二级页面返回时系统要把导航栏收走，顶上的东西会往中间收再往上消失。列表和首页、统计是同一种（`.insetGrouped`），第一个白框和灰字自然一样；资产页最上面是卡包，不跟着排。
- 「我的」分组，常用的在前、设一次的在后：自动记账（快捷指令、识别模板、通知）、记账（分类、主要币种）、数据（导出、导入、原始通知保留天数）、显示（语言、外观、主题色、图标）、关于（版本、反馈、汇率数据源链接）、开发与调试（分类建议体检、模拟消费、演示数据（ADR 0025，换成只有账户的演示账本给官网录屏）、卡包弹一下、首页和统计分开、新手引导、灵动岛开启结果和画圈打勾时长；平时藏着，连点 7 次版本号在最下面显示，再连点 7 次藏起来）。
- **快捷指令**（`UI/Profile/ShortcutsView.swift`）：App 用到的三个快捷指令放在一页，一个一组——自动记账、截图记账、更新汇率。跳过新手引导、后来想加的都在这里找。
  最上面是分段选择（和记账页选支出、收入的一样）选看哪一个，分段选择固定放在第一组的标题位置（贴着导航栏，下面空固定的一段；换段时只换组里的行，分段选择不重建，系统的玻璃滑块才会弹一下），下面直接是那个快捷指令的设置，不用再点进别的页面（内容和新手引导共用 `*SetupSections`）：TestFlight / App Store 装的点「添加快捷指令」导入共享的快捷指令，下面一句添加后要做的；自己侧载的用不了共享链接（链接里的动作按 App 标识找 App），直接列出手动的步骤。不写状态。
- **通知**（`UI/Profile/NotificationSettingsView.swift`）：导入汇率和记账结果（全部 / 仅失败 / 关闭）两种放在一页，记账结果选「全部」时最下面多一个灵动岛菜单：全部（先提醒、再在岛上选分类）/ 仅提醒（岛上只有待分类的提醒，单点打开 App 选）/ 关闭（在通知上长按选），没有灵动岛的手机是「实时活动提醒」开关；打开的那种下面显示一条演示通知（灵动岛是一个能点的岛，`IslandPreview.swift`：岛从摄像头弹开成「刚刚记了一笔 / 待分类」的提醒，3 秒后收成小岛（照真机截图：宽约 180、在正中，左边一个标签图标，镜头在中心右边约 52），长按展开成按钮，「全部」、小类、返回都能点，换页整页上下滚；点到分类按钮淡出、选好的一行上来、画圆圈和对勾，再滚到下一笔或收回；一轮 1 笔、一轮 2 笔交替着重来，选「仅提醒」时小岛长按展开的还是提醒、圆环里一直是 1；动画照真的岛，整个岛压成一层交给 Metal 画（`drawingGroup`），不记账；深色模式下岛换成深灰；记账结果选「全部」时演示的通知可以长按，照系统的样子就在这条通知那里浮起来、下面弹出一块玻璃的选项（图标在左、字在右，照真机截图量的），按钮和真的通知一样，翻页、点大类换小类都能点，`NotificationLongPressDemo.swift`）（和真的通知同一套写法，卡号、金额是假的；左边是 App 图标，和「显示 › 图标」选的一样，跟随系统时按现在的外观画），关了就收起；打开时要通知权限，被拒绝就关回去。「我的」那一行右边不写开了哪几种。
- **语言**：「显示 › 语言」是菜单，直接选跟随系统、简体中文、繁體中文、English（ADR 0022），每种语言用它自己的文字写。
  换语言时只有首页、资产、统计按新语言重建（`RootView`），「我的」不重建、原地换字，列表不动，选错了马上能改回来：`Text` 跟着根视图的 `locale` 换，自己算的文字（`L`）跟着列表重画，UIKit 画的标题和菜单行按语言换 `id`。
- 「关于 › 版本」只写版本号和构建号；反馈问卷里预先填的还带 CI 构建的提交（`BuildInfo`）。
- **导出数据、导入数据**（[ADR 0019](../docs/decisions/0019-ios-swift-export-and-import.md)；`UI/Profile/{DataExportView,DataImportView}.swift`，`BKBackend/{DataExport,BackupImport,ZipStore}.swift`）：
  导出先勾选要哪几样（默认全选）：账本（导入用的数据库副本，写着几笔流水、几个账户、多大）、表格（CSV）、卡面图片（几张、多大，没有就不列）、设置；点「导出」打成一个 zip，马上弹出分享菜单存到「文件」或发出去，分享菜单关了下面还有这个文件可以再分享，改了勾选就作废。表格是每种数据一个 CSV——流水、账户（含完整卡号、账号）、余额（每个币种的初始余额、推算余额、冻结、可用）、分类、学到的分类、识别模板、汇率、待处理、原始通知（含原文）、通知里的余额。CSV 金额按币种小数位、不加千位分隔，流水流入为正、流出为负；开头带 BOM 让 Excel 认出中文；几个文件之间用编号对上。
  导入选这个 zip，先看里面有几笔流水、几个账户（导出时没勾账本的只有卡面图片、设置可以导入），再选增量（现在的数据不动，只加没有的；同一张卡、同一条通知不重复）或覆盖（在按钮弹出的小菜单里再点一下）。导入前自动存一份现在的数据，可以撤销上次导入。
- **主题色**（`ThemeColor`，`UI/Theme/AppTheme.swift`；弹窗 `UI/Profile/ThemeColorSheet.swift`）：默认黄色（#FCC700，系统色盘「网格」里那一格，和卷饼图标搭；`ThemeColor.defaultValue`），没选过的都是它。点「显示 › 主题色」弹出和记一笔一样的弹窗，点现成的色块（每块是它自己的颜色，黄色排第一），或者用系统色盘（`ColorPicker`）自己调，存成 `#RRGGBB`。选的时候只有弹窗里跟着变，右上角确定才换到整个 App，取消不变。根视图 `.tint`，UIKit 部分跟窗口的 `tintColor`；代码里用 `.tint`，不写 `Color.accentColor`。流水里进账的金额也用主题色。菜单样式的选择行（外观、语言等）右边的文字换了主题色不会马上重画，这几行按主题色重建（`.id`）；`themeColor` 在「我的」里比 App 那层的 `.tint` 先变，所以列表上自己也 `.tint` 一次，否则重建时拿到的是上一个颜色。
- 选币种页面的搜索框在最下面（`UI/Common/GlassSearchBar.swift`）：点进去时关闭按钮像水滴一样从搜索框里分出来，退出时并回去（`GlassEffectContainer` + `glassEffectID`）。列表不跟着键盘变矮（收起键盘时搜索框后面不会露出一块）。

## 卡片信息与卡面

- **添加账户**：不先选银行卡、现金还是电子钱包，只有一栏名称。输入时下面联想（`UI/Assets/AccountSuggestions.swift`）：
  银行（`BKModel/BankCatalog.swift`，约 180 家，中英文、繁体、拼音首字母、日文、韩文都能搜）、电子钱包（支付宝、微信支付、AlipayHK、LINE Pay……，
  名录以外的和币种俗称在 `BKModel/AccountNameHints.swift`）、现金（写「人民币」「日元」「美金」联想那个币种的现金，写了「现金」只联想现金）。
  没点联想时按名称猜（名称里包含某家银行、某个钱包的也算），名称一栏右边写认出来的类型，认错了点它改；什么都认不出的算电子钱包。
  认出银行、钱包时币种按所在地区先填好、卡面用它的配色（自己选过的不动）。银行卡才有「卡号后四位（选填）」和卡类型，现金、电子钱包没有这一组。
  没填卡号的卡尾号存占位 `0000`、不显示尾号（`Account.hasTail`），不按尾号匹配通知；这家银行只添加了这一张卡时，没写卡号的通知照样记到它。
  列表里没有的银行用输入的名称；每个币种的初始余额紧跟在选好的币种下面（下拉选余额或欠款，再填金额；不填从 0 开始）。
  点输入框以外的地方收起键盘（整个 App 都是，`UI/Common/KeyboardDismissal.swift`），键盘上方不加按钮。
  卡面先问「用自己的照片」（默认不用）：不用就列出配色；用就从相册选一张，保存账户后换上（和卡面编辑同一套裁剪、存图）。
- **现金、电子钱包**：添加账户时认出来是现金或电子钱包的，只填名称、币种和初始余额。没有卡号（尾号存占位 `0000`），不参与尾号匹配。
  现金用「记一笔」手动记；电子钱包认出是哪个钱包（支付宝、微信支付……），它发来的、没写银行卡号的通知自动记到这里，
  同一个钱包有几个账户时进待处理让你选。
- **卡片信息**：左上角返回；右上角「编辑」，编辑时换成勾（保存），这时返回是回到查看、不保存。
- **卡片信息 › 编辑**：账户名称、卡类型、主币种、其他币种、各币种的校准余额（就是初始余额：余额对不上时填现在实际有多少）、卡号、账号；
  银行和尾号不能改。校准余额的输入框空着，原来的金额灰色显示在框里，不填就不变。
- **卡号**：自动记账只用后四位匹配。完整卡号是选填的，在卡片详情 › 卡片信息里填写，只保存在本机 SQLite，默认遮住显示。
- **卡面图片**：选图时用 ImageIO 一次性按卡片比例居中裁剪、缩小到卡片的屏幕像素（最大 1200px 宽）存成 JPEG，
  放在 `Application Support/Ledger/CardFaces/`，数据库只存文件标识。显示时后台画成卡片屏幕像素大小、带圆角的位图并缓存（`CardFaceImages`），
  卡面不再加圆角遮罩，卡包滚动和详情转场只绘制这张位图。金额和描边也合成一张小位图。换图、移除或取消编辑时删除不再使用的文件。
  用图片时卡面上只有金额（默认白字黑边、在右上角），编辑页不显示配色；编辑页的卡片固定在最上面，改金额颜色、描边颜色、大小时实时看到变化。
  金额位置可以在卡片上拖动，或用滑杆微调，按比例保存（0–1），金额变长、屏幕大小不同都不会跑出卡片（迁移 10）。
- **停用**：资产页「更多 › 管理账户」里左滑一行点灰色「停用」（停用的是主题色「启用」；`accounts.archived`），这一行变灰、写「已停用」。停用的卡不参与自动记账匹配和净资产，
  流水保留，在资产页最下方以灰色卡包显示，可以点开详情，也可以重新启用。
- **删除**：「管理账户」里左滑一行点最右边红色「删除」，从这个按钮弹出确认菜单（和首页删流水一样），确认后删除，不能恢复；使用中的卡也能直接删，不用先停用。不能一划到底直接删（`allowsFullSwipe: false`）。卡片信息里不再放停用、删除。只做标记（`accounts.deleted_at`，`AccountDAO.markDeleted`）：
  卡不再出现在资产页、账户列表、净资产和自动记账里，卡面图片删除；**流水都留着**，首页、详情、统计里账户名称后面写「（已删除）」，
  转帐两边照样配对。同银行同尾号的卡可以重新添加，之后的通知记到新卡上。
- **排序**：「管理账户」里按住一行上下拖动，用系统列表的 `.onMove`（不用进编辑模式）：按住的行浮在上层，其他行自动让开、补位。
  顺序存在 `accounts.sort_order`，资产页的卡包跟着变，新卡排在最后。拖动的回调里要同步改好界面上的顺序（`LedgerStore.reorderAccounts`），否则松手时行会先弹回去再跳过来。
- **滑动操作流水**：首页、搜索结果、统计的明细、卡片详情都是左滑露出「编辑」「删除」两个系统的滑动按钮，删除要在系统的下拉菜单里再确认一次（`UI/Common/RecordSwipe.swift`）。
  卡片详情里右滑仍是返回卡包。转帐在首页合成一行，但删除只删这一笔，所以确认时写明另一边还留着。
- 再点一次标签栏的「资产」，卡包滚回顶部：卡包是 UIKit 的滚动区，系统不会替它滚，由 `RootView` 记下再点一次，交给 `WalletController`。

## App 图标

`Bookkeeping/AppIcon.icon` 是 Icon Composer 格式的分层图标（iOS 26 起的 Liquid Glass 图标），替代原来资源目录里的 `AppIcon.appiconset`；
构建设置 `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon` 对应它的文件名。按苹果的做法准备：

- 画布 1024×1024，每种颜色一个 SVG 图层（`Assets/`，编号从后往前），图层里不带背景、阴影、透明度和圆角遮罩；
  背景色、深色和着色外观的颜色写在 `icon.json` 的 `fill-specializations` 里，高光、阴影、半透明和裁切由系统按 Liquid Glass 画。
- 三组：最后面是背景上三横三竖的网格线（不做玻璃、没有阴影），中间是小票（纸和分隔线），
  前面是票面元素（¥、标题条、三个分类色块、三条横线、对勾）。`icon.json` 里排在前面的组和图层在上层。
- 图形和颜色取自设计稿（Apple 蓝单色玻璃 + 柔和的网格，线宽 5.2）的白天、晚上、色调三版。设计稿里小票 88% 不透明，
  所以小票组的半透明设成 12%，透出一点后面的网格；分隔线在设计稿里以 78% 叠在纸上，这里直接写成混合后的颜色。
  色调版里 ¥ 和对勾、分类块、标题条的灰度不同，所以分成不同图层。
- 没有 Mac 也能看效果：CI 用 Xcode 自带的 `ictool` 渲染各个外观（见上面「构建」第 6 步）。

### 自己选图标

系统只能让所有 App 的图标一起变深色。「我的 › 图标」和界面的「外观」分开选；选浅色或深色时，App 用 `setAlternateIconName`
换成备用图标，这样可以只让这个 App 的图标变深色（或保持浅色），其他 App 不受影响：

| 「我的 › 图标」 | 桌面图标 |
|---|---|
| 跟随系统 | `AppIcon`：白天浅色、晚上深色，跟系统一起变 |
| 浅色 | `AppIconLight`：深色外观也用浅色的颜色 |
| 深色 | `AppIconDark`：默认外观也用深色的颜色 |

- 三个 `.icon` 的图层一样，只有 `icon.json` 里的颜色不同；改图形或颜色时三个一起改。着色外观三个都一样。
- 「我的 › 图标」不写浅色、深色的文字菜单，三个图标直接排出来点选，不写名字（`UI/Profile/AppIconPicker.swift`；跟随系统的左上半浅色、右下半深色）。
  系统不给读备用图标的图，预览用资源目录 `Assets.xcassets/IconLayers` 里同一套 SVG 图层按 `icon.json` 的颜色画平面版；改图形或颜色时这里也一起改。
- 构建设置 `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES = "AppIconLight AppIconDark"` 让 actool 把两个备用图标编进去，
  写进 Info.plist 的 `CFBundleAlternateIcons`（CI 第 6 步检查）。
- 每次换图标系统都会弹一个「已更改图标」的提示，这是系统行为，去不掉；所以图标已经对了就不再调用。
  跟随系统时系统自己换主图标的深浅，不弹提示。重装后系统可能换回主图标，打开 App 时按选的再换一次；
  还没选过（从图标跟着外观换的版本升上来）就记下现在的图标，不去动它（`AppearanceMode.applyIcon`）。

## 安装到 iPhone

用 TestFlight 安装（ADR 0023）；不用付费账号时见 [Windows + iLoader 安装指南](../docs/guides/ios-swift-windows-iloader.md)。验收见 [真机验收清单](../docs/guides/ios-swift-device-checklist.md)。

## 自动记账

见 [docs/features/ios-swift-auto-bookkeeping/](../docs/features/ios-swift-auto-bookkeeping/README.md)。
