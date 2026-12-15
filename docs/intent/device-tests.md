# 在自己的 iPhone 上跑测试（理解文档）

- 状态：已答完（2026-12-15）。用户：「五个问题都照推荐。我的手机是 iOS 27.0.1。确认 R01。」探针当天做完，通了，见[探针记录](../evidence/2026-12-15-probe-go-ios-device-tests.md)；[计划](../plans/device-tests.md) R02–R05 照结果改写，提议中
- 涉及：`ios-swift/BookkeepingUITests/`、`ios-swift/Bookkeeping.xcodeproj`、CI 工作流、[ADR 0016](../decisions/0016-ios-swift-iloader.md)（iLoader）、[ADR 0023](../decisions/0023-ios-swift-testflight.md)（TestFlight、Bundle ID）、[质量标准](../quality/standard.md) Q4、Q5

## 想要什么

用户 2026-12-15 的原话：

> 我真正想要的是在自己的 iPhone 16 Pro 上跑测试脚本。先写理解文档和计划，带一个探针，不要直接动手：
> - CI 的 Mac 编一个「测试版」：跟 TestFlight 版不是同一个 App（不同的 bundle ID），用演示数据，带上 UI 测试，用我的开发者账号签名，打包上传；
> - 我在 Windows 上下载，用 go-ios 装到手机上、跑测试，结果（每一步的截图、用时、过没过）存到电脑上一个英文名的文件夹；
> - 绝对不能装成 TestFlight 那个 App，也不能碰我手机里的真实账本；
> - 探针先回答：go-ios 在我这台电脑和我手机现在的 iOS 版本上，能不能装上测试版、跑起 UI 测试。要开发者模式、要建隧道、要管理员权限的地方都写清楚，要我亲手做的告诉我。之前的调研在「iPhone投屏到Windows可行性」那个对话里，结论是 go-ios。

理解成（待确认）：

1. 测试版是另一个 App：Bundle ID 不一样（推荐 `com.fy0627.rec.devtest`），名字不一样（推荐「Tacito 测试」），手机上跟 TestFlight 那个并排装着，互不影响；
2. 测试版里是编的演示数据，UI 测试在真机上把页面走一遍，每一步截图、计时、记过没过；
3. CI 只在手动运行时编测试版，平时推送不编；
4. Windows 上一个脚本：下载最新的测试版 → 装到手机 → 跑测试 → 把结果拉回电脑的英文名文件夹；
5. 先做探针，只回答「这台电脑 + 这台手机现在的 iOS，go-ios 能不能装上、跑起来」，通了再定后面怎么做。

## 为什么

- 现在的截图检查在 CI 的模拟器上跑，看不到真机上的样子和快慢（Q4 靠人看，没有记录）。
- 没有 Mac，Xcode 连不了手机；装一次要等 CI 打包、再用 iLoader 或 TestFlight，测完一个改动很慢。
- 在真机上自动走一遍，能补上模拟器测不到的那部分，结果留在电脑上能回头看。

## 查到的事实

| 编号 | 事实 | 出处 |
|---|---|---|
| F1 | 这台电脑：Windows 11（10.0.26300），iTunes 12.13.11.1、Apple Mobile Device Support 20.0.0.35（服务在跑）、Bonjour 都装了；go-ios 没装；有 Node.js（go-ios 能用 npm 装）；`C:\Windows\System32` 里没有 `wintun.dll` | 2026-12-15 查注册表、服务、文件 |
| F2 | 你的 Windows 账号是管理员，但 Claude 跑的命令没有提权（UAC）：要管理员权限的步骤得你自己点「是」或开管理员窗口 | `whoami /groups` |
| F3 | 手机是 iPhone 16 Pro（iPhone17,1），iOS 27.0.1（24A446），用户 12-15 回答，探针插上读到的一样。App 最低支持 iOS 26.0 | 用户回答；`ios info` |
| F4 | go-ios 最新 v1.3.2（2026-08）。README：iOS 17 以上要先 `ios tunnel start`（写的是 `sudo`）；Windows 上要把 `wintun.dll` 放进 `C:/Windows/system32`。另有「用户态」隧道（`--userspace`、`--userspace-port`），README 没说它能不能免管理员；v1.2.0 说用户态隧道的一种传输方式要 iOS 18.2 以上 | go-ios README、Releases |
| F5 | go-ios 有这些命令：`install`（.ipa 或 .app）、`uninstall`、`runtest`（跑 XCUITest）、`runxctest`（按 .xctestrun 跑），v1.2.0 起测试结果以 JSON 打到屏幕上；`devmode`（开发者模式）；`image auto`（自动下载、挂开发者镜像，镜像从第三方下载，PR 标题写的是 Deviceboxhq）；`fsync --app`、`file pull`（从 App 的容器里拷文件） | 同上 |
| F6 | go-ios 还开着的问题：#875「iOS 26.7.1 上 `ios image auto` 失败」（2026-10）；#779「Windows 上 iOS 26.3 的 Wi-Fi 隧道卡住，拔 USB 会崩」；#881「iPhone 18 上挂不上开发者镜像」；#902「用户态隧道断了不会重建」（2026-12）。#785「iOS 27 beta 在 Windows 上 `image auto` 报 TSS 94」已关 | go-ios Issues |
| F7 | 账本在 App 自己的容器里：`Application Support/Ledger/ledger.sqlite`；演示数据另放 `Application Support/Demo/`。App 没有 entitlements 文件，没有 App Group、钥匙串共享：**Bundle ID 不一样，就是另一个沙盒，读不到真实账本** | `AppServices.swift`、`DemoMode.swift`、`project.pbxproj` |
| F8 | 现在的 Bundle ID：App `com.fy0627.rec`（Debug、Release 一样），两个扩展 `.NotificationContent`、`.CategoryActivity`，UI 测试 `com.fy0627.rec.UITests`；都是自动签名 | `project.pbxproj` |
| F9 | 签名：TestFlight 工作流用 App Store Connect 的 API 密钥（Secrets 里的 `ASC_KEY_ID` 等四个）让 Xcode 自动建证书和描述文件。每次在新机器上建一张开发证书，传完就吊销，免得证书攒满（`asc-dev-certs.py`）。仓库和 Secrets 里没有证书文件 | `archive-upload.sh`、`asc-dev-certs.py` |
| F10 | 开发版要装到手机上，开发者账号里要：登记这台手机（UDID）、每个 Bundle ID 一个 App ID（App、两个扩展、UI 测试的 runner）、一份包含这台手机的开发描述文件。账号里现在有没有登记这台手机，不知道 | 苹果的签名规则；没查账号 |
| F11 | 开发证书吊销以后，用它签的开发版在手机上还能不能打开，没查到确定的说法。CI 现在每次都吊销，测试版要是因此打不开，签名办法就得换 | 推断，要在探针里试 |
| F12 | `SharedShortcuts.swift` 把快捷指令链接里的 App 写死成 `com.fy0627.rec`：测试版里点「添加快捷指令」，加的是操作 TestFlight 那个 App 的快捷指令 | `SharedShortcuts.swift:10` |
| F13 | 现在的 UI 测试（`SnapshotTests`）靠模拟器：截图写到电脑上的文件夹、深浅色靠 `simctl` 切、演示账本由 `simctl` 拷进容器。这三样在真机上都不能照搬 | `SnapshotTests.swift`、`ui-snapshots.sh` |
| F14 | GitHub 只让默认分支上的工作流手动运行（`workflow_dispatch`）。探针分支上新加的工作流只能靠推送触发 | GitHub 的规矩（推断，没在这个仓库试） |
| F15 | 12-12 的调研（「iPhone投屏到Windows可行性」那个对话）：推荐 go-ios + 苹果的 XCUITest；iOS 17 以后要建隧道；没实际试过；拔掉 USB 以后能不能接着跑不知道 | 那个对话的记录 |
| F16 | 开发版的包里有 `embedded.mobileprovision`：里面列着登记过的手机 UDID 和开发者账号的名字，签名证书里也有开发者的名字。**公开仓库的 artifact，登录 GitHub 的人都能下；运行日志谁都能看** | 苹果描述文件的格式；GitHub 公开仓库的规矩 |
| F17 | 这台电脑有 Git 带的 OpenSSL 3.2.1（`C:\Program Files\Git\usr\bin\openssl.exe`），能解开 CI 用 openssl 加密的文件 | `openssl version` |

## 需求分三类

**承诺**：

- 测试版装不成 TestFlight 那个 App，碰不到真实账本；
- 测试版里只有编的演示数据；
- 每一步的截图、用时、过没过都存到电脑上一个英文名的文件夹；
- 要你亲手做、要管理员、要改开发者账号的步骤，事先写清楚，做之前问你。

**设计手段**（可以换）：

- Bundle ID、App 名字跟正式版分开；CI 打完包查一遍 Bundle ID，Windows 脚本装之前再查一遍，只认测试版的那两个 ID；
- 测试版的包加密以后再上传，密码只在 GitHub Secrets 和你的电脑上（F16、F17）；
- CI 用现有的 API 密钥自动签开发版；
- go-ios：装、跑测试、从测试版的容器里把截图拷回来；
- 演示数据在测试版第一次打开时自己建，或者 CI 打包时放进去（探针之后再定）。

**这次不做**：投屏、在电脑上点手机（WebDriverAgent）；拔掉 USB 用 Wi-Fi 跑；性能计时（Q4，以后可以加）；改 TestFlight 工作流。

## 不做什么

| 不做 | 理由 |
|---|---|
| 测试版用 `com.fy0627.rec` | 会覆盖 TestFlight 那个 App、读到真实账本（用户的硬要求） |
| 测试版上 TestFlight | TestFlight 那个 App 的 Bundle ID 已经定了（ADR 0023）；用户要的是电脑上直接装 |
| 平时推送就编测试版 | 编一次要签名、建证书，CI 也更久；用户说「改 CI 的触发条件之前先问我」，只做手动运行 |
| UDID、手机名字进仓库或 CI 日志 | 公开仓库不放真实数据（AGENTS.md） |
| 投屏、遥控、无线 | 不在这次的要求里；go-ios 在 Windows 上的 Wi-Fi 隧道有已知问题（F6 #779） |

N 清单（[promise.md](../product/promise.md)）：不碰。App 的源码照样不联网；go-ios 联网（下载开发者镜像、找苹果做镜像签名）发生在你的电脑上，不在 App 里。

## 碰到的硬门

App 不改功能，G3、G4、G7、G9 不涉及。

| 硬门 | go-ios + CI 签开发版 | 依据 |
|---|---|---|
| G1 | 过 | 用户点名要 go-ios |
| G2 | 过 | 不碰 N |
| G5 | 过：App 源码不加网络请求，`source-checks.sh` 照查 | F7 |
| G6 | 过，有条件：UDID、手机名、真机截图都不进仓库；截图里只有演示数据；测试版的包里有 UDID 和开发者名字（F16），上传前要加密（问题 5） | AGENTS.md、F16 |
| G8 | 过，有条件：改开发者账号（登记手机、建 App ID、描述文件）、加新工作流都要先问你（AGENTS.md「先问的事」）；go-ios 是新工具，定下来要写 ADR | AGENTS.md |
| G10 | **不知道**：这台 Windows + 这个 iOS 版本上隧道、开发者镜像、装 App、跑 XCUITest 能不能通（F4、F6）；CI 能不能签出开发版；证书吊销后测试版还能不能打开（F11） | 探针 |

## 方案比较

签名有两种做法：

- **CI 签**：CI 用现有的 API 密钥自动签开发版，Windows 上直接装。
- **电脑上签**：CI 出不签名的包，Windows 上再签（iLoader 或别的签名工具）。

「电脑上签」要多一个签名工具，UI 测试的 runner 也要一起签，iLoader 支不支持不知道（G10 不知道），还要新写 ADR。「CI 签」用的是已经有的密钥。两个都有「不知道」，查法不一样，先试「CI 签」；它在 F11 上卡住再回来比。

## 界面和状态

无（App 的界面不改）。

## 不确定点

| 编号 | 不确定什么 | 类别 |
|---|---|---|
| U1 | 手机现在的 iOS 版本 | 要你回答（问题 3），插上以后也能读 |
| U2 | 这台电脑 + 这个 iOS 版本：认手机、开发者模式、隧道（要不要管理员）、开发者镜像、装 App、跑 XCUITest | 要研究（探针） |
| U3 | 开发者账号里登记没登记这台手机 | 要你拍板（问题 2） |
| U4 | CI 能不能用现在的 API 密钥签出开发版（App、两个扩展、UI 测试 runner），自动建 App ID | 要研究（探针） |
| U5 | 开发证书吊销后，测试版还能不能打开 | 要研究（探针） |
| U6 | 测试版容器里的截图能不能拷回电脑 | 要研究（探针） |
| U7 | 演示数据怎么进测试版 | 暂缓：探针以后再问 |
| U8 | 真机上怎么切深浅色、字号、语言（模拟器靠 `simctl`，真机没有） | 暂缓：探针以后再研究 |
| U9 | 跑哪些页面、哪些步骤 | 暂缓：探针以后再问 |

## 要用户回答的问题

### 问题 1：测试版叫什么？

**用户 12-15 答：照推荐**（`com.fy0627.rec.devtest`，「Tacito 测试」）。

- **推荐**：Bundle ID `com.fy0627.rec.devtest`，手机上的名字「Tacito 测试」。UI 测试的 runner 跟着是 `com.fy0627.rec.devtest.UITests.xctrunner`，两个扩展是 `com.fy0627.rec.devtest.NotificationContent`、`.CategoryActivity`。
- 其他选项：换一个后缀（比如 `.test`）、换个名字。
- 选了会改变什么：这几个 ID 会在开发者账号里建成 App ID，建了不好删，定了别改。
- 不回答：照推荐。

### 问题 2：探针要改开发者账号，怎么改？

**用户 12-15 答：照推荐。** 探针里发现手机本来就登记在账号里，不用再登记；App ID 由 CI 的 Xcode 自动建（用的是团队的通配描述文件）。

探针的第二段要在开发者账号里加这几样（[计划](../plans/device-tests.md) R01 第二段）：

1. 登记这台手机的 UDID；
2. 上面 4 个 Bundle ID 的 App ID；
3. 一份开发描述文件（包含这台手机）；
4. 一张开发证书，探针做完吊销。

- **推荐**：1 你自己在 developer.apple.com 的「Certificates, IDs & Profiles › Devices」里加（只加一次，UDID 不经过 GitHub，我会告诉你在哪看 UDID）；2–4 让 CI 上的 Xcode 用现有的 API 密钥自动建。
- 其他选项：UDID 存成 GitHub 的 Secret，让 CI 用 API 登记。
- 选了会改变什么：选其他，多一个 Secret，UDID 存在 GitHub 上。
- 不回答：不改账号，探针只做第一段（不用测试版，只看 go-ios 认不认手机、隧道和开发者镜像通不通）。

### 问题 3：手机现在是 iOS 几？

**用户 12-15 答：iOS 27.0.1。**

设置 › 通用 › 关于本机 › iOS 版本。go-ios 在 iOS 26 上有还没修的问题（F6），版本决定先试哪种隧道。

- 不回答：探针第一步插上手机自己读。

### 问题 4：探针要下载的东西，同意吗？

**用户 12-15 答：照推荐。** 下了 go-ios（8.8 MB）和开发者镜像（11.5 MB）；`wintun.dll` 没用上。另外挂镜像要信任 Apple Root CA，用户说「如果有需要的话，就直接加就行了」，加给了当前用户。

- go-ios v1.3.2 的 Windows 版：从 GitHub 上的官方发布页下（几十 MB，具体大小下之前告诉你），放在 `C:\Users\<你>\tools\go-ios\`，不进仓库；
- 开发者镜像：`ios image auto` 自己从第三方下载（F5），挂到手机上，跑开发版要用；
- `wintun.dll`：只有用户态隧道不通时才要，从 wintun 官网下，要你用管理员权限放进 `C:\Windows\System32`。
- **推荐**：都同意，下之前我再报一次文件名、来源、大小。
- 不回答：不下载，探针做不了。

### 问题 5：测试版的包怎么传？

**用户 12-15 答：照推荐。** 用户运行一条命令生成随机密码、存进 Secret；电脑上那份改用 Windows 的 DPAPI 加密存文件（读凭据管理器要多写代码），只有这个 Windows 账号解得开。

测试版的包里带着这台手机的 UDID 和你开发者账号的名字（F16），公开仓库的 artifact 登录 GitHub 的人都能下。

- **推荐**：CI 用 openssl 加密以后再上传，留 3 天。密码你自己定，存成仓库的 Secret（`DEVICE_TEST_ZIP_PASSWORD`），电脑上也存一份（Windows 凭据管理器），脚本用 Git 带的 openssl 解开（F17）。日志里不打 UDID，探针结束时我下载日志搜一遍。
- 其他选项：不加密，只留 1 天。
- 选了会改变什么：推荐的做法要你在 GitHub 上加一个 Secret（Settings › Secrets and variables › Actions），这一步只能你做。
- 不回答：照推荐；你加好 Secret 之前，探针只做第一段。

## 顺带发现

- `SharedShortcuts.swift` 写死正式版的 Bundle ID（F12）：测试版里的「添加快捷指令」会加到正式版上。测试不去点它；以后测试版要是给人用，再改。
