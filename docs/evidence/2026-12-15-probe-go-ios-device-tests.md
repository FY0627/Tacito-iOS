# 探针：go-ios 在这台 Windows 电脑和这台手机现在的 iOS 版本上，能不能装上测试版、跑起 UI 测试？

- 结论：**通了**（2026-12-15，用户「确认 R01」当天做完）。这台 Windows 11 电脑 + iPhone 16 Pro（iOS 27.0.1）上，go-ios v1.3.2 不用管理员就能建隧道、挂开发者镜像，装上 CI 签的测试版（`com.fy0627.rec.devtest`）和它的 UI 测试 runner，跑起 UI 测试（7 秒），截图拷回电脑。要用户亲手做的：插上手机、同意把 Apple Root CA 加进当前用户的受信任根证书、运行一条加 Secret 的命令。照结果改写了[计划](../plans/device-tests.md) R02–R05
- 代码：`review/probe-device-tests` 分支的 `.github/probe/`（不合并）
- 关系到：[计划](../plans/device-tests.md) R01、硬门 G10

## 证据契约（动手前写）

### 查到的事实

见[理解文档](../intent/device-tests.md) F1–F17。最要紧的几条：电脑上有苹果的驱动、没有 go-ios 和 `wintun.dll`，Claude 的命令没有管理员权限；go-ios 在 iOS 26 和 Windows 隧道上有还没修的问题；测试版的包里带着 UDID 和开发者名字。

### 假设

用一台 Windows 11 电脑、USB 线和这台 iPhone 16 Pro（现在的 iOS 版本）：

1. go-ios v1.3.2 认得手机，隧道建得起来，开发者镜像挂得上；
2. CI 用现有的 API 密钥能签出测试版（`com.fy0627.rec.devtest`）和它的 UI 测试 runner；
3. go-ios 能把两样都装上，跑起一个最小的 UI 测试，拿到过没过和用时；
4. 测试写下的截图能拷回电脑。

### 分两段做

第一段不碰开发者账号，也不用测试版；第二段要改账号（理解文档问题 2）。第一段不通，第二段不做。

**第一段：go-ios 和手机连不连得上**（预计半小时）

| # | 做什么 | 谁做 | 要管理员 | 先问你 | 记什么 |
|---|---|---|---|---|---|
| 1 | 下载 go-ios v1.3.2 Windows 版，放 `C:\Users\<你>\tools\go-ios\` | 我 | 不要 | 要（文件名、来源、大小） | 版本 |
| 2 | 插上 iPhone，解锁，点「信任此电脑」，输手机密码 | **你** | 不要 | — | — |
| 3 | `ios list`、`ios info`：认不认得手机，读 iOS 版本 | 我 | 不要 | — | iOS 版本、机型（UDID 只在本机，不写下来） |
| 4 | 看开发者模式开没开（`ios devmode`）。没开：设置 › 隐私与安全性 › 开发者模式，打开，手机重启，再点「打开」、输密码。这一项要装过开发版才会出现的话，第二段装完再开 | **你** | 不要 | — | 开关在不在、要不要先装开发版 |
| 5 | 建隧道：先试用户态 `ios tunnel start --userspace`，不要管理员 | 我 | 不要 | — | 通没通、报错原文 |
| 6 | 第 5 步不通：下载 `wintun.dll`（wintun 官网），放进 `C:\Windows\System32`，在管理员 PowerShell 里 `ios tunnel start` | 下载我来；放文件、开管理员窗口**你** | **要** | 要（下载） | 通没通 |
| 7 | `ios image auto`：下载、挂开发者镜像 | 我 | 不要 | 要（它会从第三方下载镜像） | 通没通；对上 issue #875 没有 |

**第二段：装测试版、跑 UI 测试**（要你答完问题 1、2、5）

| # | 做什么 | 谁做 | 要管理员 | 先问你 | 记什么 |
|---|---|---|---|---|---|
| 8 | 在 developer.apple.com 登记这台手机（我告诉你 UDID 在哪看） | **你** | — | — | — |
| 9 | 在 GitHub 加 Secret `DEVICE_TEST_ZIP_PASSWORD`；电脑上存一份到 Windows 凭据管理器 | **你** | — | — | — |
| 10 | 在别的文件夹开 git worktree，拉 `review/probe-device-tests`。改的：测试版的 Bundle ID 和名字；一个只在推到这个分支时跑的工作流（编 App 和 UI 测试 runner，自动签开发版，查 Bundle ID 不是 `com.fy0627.rec`，加密后上传，留 3 天，这次不吊销开发证书）；一个最小的 UI 测试（打开 App，截首页，点统计，截一张，看到标签栏算过；截图写进 runner 自己的容器）；原来的截图测试在这个分支上跳过 | 我 | — | 要（加工作流、推送；推送也会触发打包、截图检查各一次） | CI 签没签成、哪一步要什么 |
| 11 | 下载、解密，查 Bundle ID，`ios install` 装测试版和 runner | 我 | 不要 | — | 装没装上、手机上是不是出现了「Tacito 测试」、TestFlight 那个还在不在、照旧能打开 |
| 12 | `ios runtest` 跑那个最小的测试 | 我 | 不要 | — | 跑没跑起来、过没过、用了几秒、JSON 结果长什么样 |
| 13 | `ios fsync --app=<runner>` 把截图拷回电脑 `C:\Users\<你>\TacitoDeviceTests\probe\` | 我 | 不要 | — | 拷没拷到。拷不到就试测试把截图打成文字输出 |
| 14 | 吊销第 10 步建的开发证书，再在手机上打开测试版 | 吊销我来（CI 或 API）；打开**你** | — | 要（改账号） | 还能不能打开（U5） |
| 15 | 收尾：`ios uninstall` 测试版和 runner（只卸这两个 ID）；下载 CI 日志搜 UDID，确认没有 | 我 | 不要 | — | 日志里有没有 UDID |

开发者模式、`wintun.dll`、go-ios 都可以留着，下次用；不想留，探针结束告诉我，我写清怎么关、怎么删。

### 安全措施（整个探针都守）

- 装之前读包里的 Bundle ID，只认 `com.fy0627.rec.devtest` 和 `com.fy0627.rec.devtest.UITests.xctrunner`，别的一律不装；
- 不对 `com.fy0627.rec` 跑任何 go-ios 命令（装、卸、拷文件、开、关都不）；
- 测试版有自己的沙盒，读不到 `com.fy0627.rec` 的账本（理解文档 F7）；探针里的测试版不放数据，打开是空账本；
- 测试不点「添加快捷指令」（理解文档 F12）；
- UDID、手机名字不写进仓库、不进 CI 日志。

### 看什么、怎么记

每一步记：通没通、花了几分钟、要你做了什么、要不要管理员、报错原文（去掉 UDID）。另外记：go-ios 版本、iOS 版本、机型、Windows 版本。

### 结果是什么就怎么办

| 结果 | 怎么办 |
|---|---|
| 1–15 都通 | 写正式计划的 R02–R05：测试版工作流、真机 UI 测试、Windows 脚本、指南和 ADR |
| 第一段卡在隧道或开发者镜像（iOS 版本不支持、对上还没修的 issue） | 停。记下卡在哪、对上哪个 issue；查 pymobiledevice3 能不能替代，回来问你 |
| 装得上，跑不起 UI 测试 | 回来问你：先只做「装测试版、手动看」，还是等 go-ios 修 |
| CI 签不出开发版 | 记下要账号里加什么，回来问你 |
| 证书吊销后测试版打不开 | 正式计划里签名改成留一张长期的开发证书（存成 Secret），回来问你 |

### 停止条件

- 第一段最多 1 小时；第二段 CI 最多跑 3 次。
- 工具或环境出故障（GitHub 没排到机器、USB 线松了）那次不算，重来。

### 区分度自检

结果不同，决定就不同：全通就做正式计划；卡在第一段就换工具或停；卡在签名就改账号或换签名办法。做。

## 结果

环境：Windows 11 Home China 10.0.26300，iTunes 12.13.11.1、Apple Mobile Device Support 20.0.0.35；go-ios v1.3.2；iPhone 16 Pro（iPhone17,1），iOS 27.0.1（24A446），USB 线连着。

### 第一段：通了（2026-12-15 22:10–22:25）

| # | 结果 | 用时 | 要用户做的 | 要管理员 |
|---|---|---|---|---|
| 1 | go-ios v1.3.2 Windows 版（`go-ios-win.zip`，8.8 MB，sha256 `939c6bca…`）解开就能用 | 1 分钟 | 没有 | 不要 |
| 2 | 手机早就信任这台电脑了 | — | 插上、解锁 | 不要 |
| 3 | `ios list`、`ios info` 认得手机，读出机型和 iOS 版本 | 几秒 | 没有 | 不要 |
| 4 | `ios devmode get`：开发者模式**已经开着**（以前用 iLoader 装开发版时开的），不用动 | 几秒 | 没有 | 不要 |
| 5 | `ios tunnel start --userspace`：**用户态隧道通了，不要管理员，不要 `wintun.dll`**（第 6 步没做）。下载镜像时隧道断过一次（`framedIPv6Reader: failed to read IPv6 header: EOF`），2 秒后自己重建 | 1 秒 | 没有 | 不要 |
| 7 | `ios image auto`：镜像从 deviceboxhq.com 下载（`ddi-17E5179g.zip`，11.5 MB，Xcode 15.4 带的那个通用镜像，73 秒）。挂载要找苹果的 `gs.apple.com` 签名，**第一次失败**：`x509: certificate signed by unknown authority`。那台服务器的证书是苹果自己的根证书「Apple Root CA」签的，这台 Windows 的证书库里没有（Mac 默认有），go-ios 在 Windows 上只认系统证书库。用户同意后把 Apple Root CA（SHA-256 `B0B1730E…01F024`，从服务器发来的证书链里取的，跟苹果公布的一致）加进**当前用户**的受信任根证书，再挂 4 秒成功；testmanagerd 出现在服务列表里 | 4 秒（下载另算） | 同意加根证书 | 不要 |

另外查到的：

- 第一次挂失败还有一个原因：下载中途手机在 USB 上掉线又回来，go-ios 用了旧的连接（`Lockdown connection failed with error code:2`），重跑就好。
- `ios tunnel start` 在**当前文件夹**写一个 `selfIdentity.plist`（配对用的私钥）。探针第一次是在仓库文件夹里开的隧道，文件挪到了 `C:\Users\FY\tools\go-ios\`，以后都在那里开；`.git/info/exclude` 加了一行。正式的脚本要在 go-ios 的文件夹里开隧道。
- 镜像挂上以后，重开隧道不用重挂（手机重启以后要不要再找苹果签名，没试）。
- 手机上有两个 Tacito：TestFlight 的 `com.fy0627.rec`（361）和 iLoader 装的 `com.fy0627.rec.<团队 ID>`（327，用户说是测试版本，不用管）。探针只碰 `com.fy0627.rec.devtest` 和它的 runner。

### 第二段：通了（22:27–22:50）

| # | 结果 | 用时 | 要用户做的 |
|---|---|---|---|
| 8 | **不用登记**：账号里已经登记了 4 台设备（TestFlight 归档本来就要），描述文件里有这台手机（在电脑上解开对的，只看「有 / 没有」） | — | 没有 |
| 9 | 用户运行一条 PowerShell 命令：生成随机密码，存进 Secret `DEVICE_TEST_ZIP_PASSWORD`，电脑上用 Windows 的 DPAPI 加密存一份（`C:\Users\FY\TacitoDeviceTests\zip-password.dpapi`，只有这个 Windows 账号解得开；原计划的凭据管理器读起来要多写代码，改成这个） | 1 分钟 | 运行命令 |
| 10 | CI 签开发版：**通了，第 4 次运行**。用现有的 API 密钥，`-allowProvisioningUpdates` 自动签名，App 和 runner 用的都是团队的通配描述文件（`<team>.*`），4 台设备，到期 2027-12-15，`get-task-allow` 是 true。每次第一遍都在 NotificationContent 上失败：`Build input file cannot be found: …/Provisioning Profiles/<UUID>.mobileprovision`（描述文件刚建好还没下载到），同一台机器上再编一遍就过（110 秒 + 84 秒）。加密包 23 MB | 编 3 分钟，整次 5 分钟 | 没有 |
| 11 | 下载、解密 100 秒（这台电脑连 GitHub 慢、偶尔断，要重试）；查 Bundle ID 四个都是测试版；`ios install` 装 App 7 秒、runner 2 秒。手机上多了「Tacito 测试」，TestFlight 的 Tacito（361）还在 | 2 分钟 | 没有 |
| 12 | `ios runtest --test-to-run=BookkeepingUITests.DeviceProbeTests/testHomeAndStats`：**过了**，测试 7.2 秒，整条命令 14 秒；「打开 App」2.47 秒、「点统计」4.23 秒。结果 JSON 打在屏幕上（类名、方法名、过没过、用时）。日志里有两行 `Unknown application: 'com.fy0627.rec.devtest'`，不影响 | 14 秒 | 手机解锁着 |
| 13 | `ios fsync --app=<runner> pull`：从 runner 容器的 `Documents/probe/` 拷回两张截图（1206×2622，手机原尺寸）和 `steps.json`；截图是空账本（¥0.00、「还没有流水」），读的是测试版自己的数据 | 1 秒 | 没有 |
| 14 | 吊销这次新建的开发证书（22:49），马上 `ios launch` 测试版能打开，再跑一遍 `runtest` 也过（9 秒）。账号里开发证书回到 5 张 | 2 分钟 | — |
| 15 | 6 次 CI 的日志都下载下来搜过：没有 UDID，没有证书上的名字。测试版和 runner **还没卸**：留着过一两天再打开一次看（见「没测的」） | — | — |

CI 一共跑了 6 次：第 1 次提交正文里写到了吊销标记，跑成了吊销（什么也没动）；第 2 次就是上面第 10 步说的描述文件没下载到，那次新建的证书第 3 次运行（只吊销）吊销掉了；第 4 次编成；第 5 次吊销时把两个证书 ID 拼成了一串，没吊销成；第 6 次吊销成了。

### 出过的问题（正式做时要避开）

- **`ios kill <Bundle ID>` 会杀错 App**：go-ios 先把 Bundle ID 换成可执行文件名，再杀所有同名的进程。测试版、TestFlight 版、iLoader 装的版本可执行文件都叫 `Bookkeeping`，第 14 步用它关测试版时，杀掉了一个在后台的 `Bookkeeping`（是在测试版第一次打开之前就在的，所以是 TestFlight 版或 iLoader 版）。效果跟在多任务界面上划掉一样，不动数据，但违反了「不碰正式版」。以后只按确认过的 pid 杀，或者不杀（`runtest` 结束时自己会关）。
- `ios tunnel start` 把配对私钥 `selfIdentity.plist` 写在当前文件夹：第一次是在仓库文件夹里开的，挪到了 `C:\Users\FY\tools\go-ios\`。
- macOS 的 bash 3.2 把变量后面紧跟的全角字符读进变量名（`$STATUS）` → `STATUS\xef`），加上 `set -u` 脚本就停了，失败还被当成成功：变量都要写成 `${STATUS}`。
- 工作流靠提交说明里的标记分「编」和「吊销」：标记写在正文里也会命中，改成只认开头。
- 第一次挂镜像时手机在 USB 上掉线又回来，go-ios 用了旧连接（`Lockdown connection failed with error code:2`），重跑就好。

## 没测的

- **吊销证书以后过一段时间还能不能打开**：吊销后马上能打开、能跑测试，可能是手机缓存了证书状态。测试版和 runner 留在手机上，过一两天让用户点开看一次；打不开也不要紧，正式做法每次跑测试前都重新编、重新装。
- **手机重启以后**：开发者镜像要重挂，要不要再找苹果签名、Apple Root CA 那一步还要不要，没试。
- **用户手点打开测试版**：只用 `ios launch` 和 UI 测试打开过。
- **演示数据**：探针里的测试版是空账本。用 `ios fsync --app=com.fy0627.rec.devtest push` 把 DemoFixture 生成的账本放进测试版容器，没试。
- **换语言、字号、深浅色**：没试。App 认 `-AppleLanguages`、`-UIPreferredContentSizeCategoryName`、`-appearance` 这几个启动参数，模拟器上的截图检查就是这么切语言和字号的。
- **无线、拔掉 USB**、**跑得久的测试**、**多个测试一起跑**：都没试。
