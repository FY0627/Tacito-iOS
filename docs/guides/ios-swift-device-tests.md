# 在自己的 iPhone 上跑 UI 测试

适用：这台 Windows 11 电脑 + 你的 iPhone 16 Pro。为什么这样做见 [ADR 0031](../decisions/0031-ios-swift-device-tests-go-ios.md)，计划见 [plans/device-tests.md](../plans/device-tests.md)。

装到手机上的是**测试版**：Bundle ID `com.fy0627.rec.devtest`，桌面上叫「Tacito 测试」，账本是 CI 编的演示数据。它是另一个 App，装不成 TestFlight 那个 Tacito，也读不到你的真实账本。

## 谁来跑、什么时候跑

用户 2026-12-16 定的（[计划](../plans/device-tests.md)「用法」，晚上改成用户叫了才跑）：

- 用户叫了才跑。平时改了界面也不在手机上跑：照常推完就停，不加「[真机测过]」。模拟器截图检查也不自动跑，用户说「检查」才跑（12-18 起）。
- 用户叫对话在手机上跑（比如在新对话里说「在我手机上跑一下 UI 测试」）：对话照 AGENTS.md「验证」找到这条命令，先 `-Check` 看手机连没连，连着就直接用，不再问用户（手机插在电脑上时用户不用它）；没连就告诉用户。
- 用户叫对话改了界面再在手机上测：提交以后、推到 `ios-swift` 之前，用 `-Push` 在手机上跑（带上改了的页）、看截图，有问题改了再跑；过了，最后一个提交的说明末尾加「[真机测过]」再推，说做完时说出结论和截图文件夹。
- 「[真机测过]」原来让模拟器截图检查跳过（用户 12-16 定）；12-18 起截图检查推送都不跑，这个标记只记下这个提交在手机上测过。

## 怎么跑

在仓库根目录打开 PowerShell：

```powershell
.\ios-swift\ci\device-test.ps1
```

不带选项时它测的是 GitHub 上最新的 `ios-swift`（自己改的还没推，用 `-Push`，见下面）：3 天内编过、之后 App 和测试都没改（只改了文档这类），直接用编好的，大约 3 分钟；否则先让 CI 编（6 分钟左右，CI 上有别的在跑要排队），一共大约 10 分钟。在手机上跑的那一两分钟里屏幕会自己点来点去。跑完打开结果文件夹 `C:\Users\<你>\TacitoDeviceTests\<日期-时间>\`。

| 选项 | 做什么 |
|---|---|
| `-Check` | 只看手机连没连，几秒：连着退出码 0，打出型号和 iOS 版本；没连 1 |
| `-Push` | 测这个文件夹现在的提交（还没推到 `ios-swift` 的），见下面「先测后推」 |
| `-Pages '我的>分类','首页>…'` | 固定的 8 步之外，另加改了的页，见下面 |
| `-Rebuild` | 编过也让 CI 重编 |
| `-SkipBuild` | 不编，用最近一次编好的，不管是哪个提交 |
| `-Ref <分支>` | 测别的分支（默认 `ios-swift`），比如 `plan/…`、`fix/…` |
| `-NoOpen` | 跑完不打开文件夹 |
| `-RemoveApp` | 只卸掉手机上的「Tacito 测试」和 runner（跑到一半被打断、没卸掉时用） |

### 先测后推（`-Push` 和「[真机测过]」）

用户叫你改了界面再在手机上测、手机连着时这样走：

1. 照常提交（说明先不加标记），fetch、rebase 到 `origin/ios-swift`。
2. `.\ios-swift\ci\device-test.ps1 -Push -Pages '<改了的页>'`。脚本把这个提交推到临时分支 `devtest/<提交号前 12 位>`，让 CI 编它（推这种分支不触发打包和截图检查），装到手机上测，跑完删掉这个临时分支（没跑完也删）。最后打出「从推到临时分支到出报告：x 分钟」，报告里也有。
3. 没过：改、提交，再 `-Push` 跑。过了：`git commit --amend` 在最后一个提交的说明末尾加「[真机测过]」，比如 `feat(ios-swift): 删除确认只留一行 [真机测过]`，再照常推到 `ios-swift`。推上去以后打包照常跑（截图检查推送不跑，12-18 起）。没测过的提交说明里别处也别写「[真机测过]」这几个字（说起这个标记时写「真机标记」）。
4. 只改了提交说明，下次测 `ios-swift` 时脚本用本地的 git 比出来 App 没变，不重编。

脚本被强行停掉（没走到最后）时临时分支可能留在 GitHub 上：`git push origin --delete devtest/<…>` 删掉就行，用户同意过自动删 `devtest/` 开头的。

### 另加的页怎么写

一页写成一串要点的名字，用 `>` 隔开：先写标签（首页、资产、统计、我的），再一个个写要点的东西上的字（按钮、列表行、卡片）。比如：

- `我的>分类`：点「我的」标签，再点「分类」那一行；
- `我的>外观`、`资产>管理账户`；
- `资产>管理账户>左滑:现金>删除`：名字前写 `左滑:`、`右滑:`、`长按:` 就不是点，是在那一行上滑、在那个东西上按 1 秒。左滑露出来的按钮、点了以后弹出的确认菜单都截得到。

按名字找的时候先找字完全一样的，再找开头一样的（卡片上的字是「微信支付，¥…」，写「微信支付」就行），最后找含着它的。每页浅色、深色各跑一步，每步都重开 App 再点，截图、查 C1 C2。点不到会报「没点到」，看截图上那一页有什么字。账本是演示数据，要先有某张卡、某笔流水才出来的页，写演示账本里有的。

一行前面可以加方括号，换这一页的语言、字号（12-27 起）。标签名照写简体，后面的名字写屏幕上看到的字：

- `[英文 大号]我的>Notifications`：语言写 `繁体`、`英文`，字号写 `大号`（不开「更大字体」时最大的一档），不写就是简体、正常字号；
- `[英文 notify.pendingDelivery=summary]我的>Notifications`：`键=值` 临时改一项 App 自己的设置，只管这一页。

除了点和滑，还有这几个动作：

| 写法 | 做什么 |
|---|---|
| `截图` | 走到一半也截一张、查 C1 C2，另算一步；最后一定再截一张 |
| `等:将新增账户` | 等这几个字出来，最多 15 秒 |
| `上滑`、`下滑` | 翻一屏 |
| `填:校准余额=600` | 点这个输入框，打字 |
| `点左:撤销上次导入` | 点这一行靠左、有字的地方（平时点正中间） |
| `文件:TacitoImportTest.db` | 在系统的选文件页里选这个文件。脚本看到有 `文件:`，会编两份千万记账的旧账放进测试版自己的文件夹（另一份 `TacitoImportEmpty.db` 里没有东西可导） |

要点的名字不在屏幕上，会自己往下翻几屏找。选文件页上有你手机里的文件名，所以那一页不截图，没选到只报停在哪一步；只点名字对得上的（`TacitoImport` 开头的文件、「我的 iPhone」、「Tacito 测试」文件夹、「浏览」），`logs\runtest.log` 也只留步骤和结果。12-27 第一版写成「名字里含有就点」，「最近使用」里每个文件后面都带着「我的iPhone」，点到了用户的一份备份：测试版读出来停在预览，没有导入，跑完卸掉了。

截图前看有没有通知横幅，有就等它收起来再截：里面是你自己的消息。一直有消息进来，等大约 2 分钟还在就不截这张，算没过；跑之前最好开勿扰。

翻动过的页，内容从标题栏底下过去是正常的，标题栏里的字和下面的字不算重叠。

### 手机锁着

手机锁着时，隧道、开发者镜像、装、放账本都能做，但测试开不了 App（2026-12-16 试过：iOS 拒绝打开，「The request was denied by service delegate (SBMainWorkspace)」）。所以：

- 跑测试之前脚本看一眼手机锁没锁（lockdown 的 `PasswordProtected`：锁上是 True，解锁是 False）。锁着就打出「请解锁手机」，每 3 秒看一次，解锁了自动接着跑，最多等 30 分钟；
- 对话看到「请解锁手机」就提醒用户。`-Check` 也会说锁没锁；
- 跑的时候锁上了（开 App 被拒），等解锁以后重跑一次（这条没碰到过，没试）。

### 两个对话都要用手机

手机只有一台，两个对话同时跑会互相卸掉对方装的测试版。脚本用手机之前先占一个锁文件 `%USERPROFILE%\TacitoDeviceTests\device-test.lock`（里面是它的进程号）；锁被别人占着、那个 PowerShell 进程还在，就不跑、不排队，打出「另一个对话在用手机（PowerShell 进程 …，几点开始跑的），这次没跑」退出（退出码 1）；`-Check` 也会多说一行。进程已经没了的锁当作没人用，直接删掉（`device-test.ps1` 的 `Get-PhoneOwner`、`Lock-Phone`）。对话看到这句就停下来告诉用户，等用户说再跑，不去停别的对话的脚本（AGENTS.md「验证」）。12-20 以前是排队等，最多 60 分钟；用户 12-20 改成停下来说。

### 测了什么

固定的 8 步：简体中文、正常字号，浅色、深色各开一次，看首页、资产、统计、我的四页（`ios-swift/BookkeepingUITests/DeviceTests.swift`）。每一步：

- **用时**：点标签（首页是开 App）到这一页认得出的字出来；另加的页是第一下到最后一下点完；
- **过没过**：这一页出来了（另加的页：每一下都点到了），再查两样，跟模拟器截图检查同一套判法：
  - C1：字或按钮超出屏幕左右；
  - C2：两段字重叠。

  首页那步还看截图的亮度，深浅色对不对；
- **截图**：每一步一张。C1 C2 查不出的（颜色、对齐、字被省略号截掉），要打开截图看。

固定的 8 步不跑繁体、英文、大号字，模拟器截图检查查首页和统计（[CI 测了什么](../quality/ci.md)）；别的页用上面的方括号另加。

### 跑完留下什么

| 在哪 | 留什么 |
|---|---|
| 手机 | 什么都不留：跑完（没跑完也算）把「Tacito 测试」和 runner 都卸掉，下次跑再装 |
| 电脑 | 结果文件夹里只有 `report.md`（结论、每一步、问题明细、各段用时、截图）和 `screenshots\`（文件名英文，`01-light-home.png`…）。下载的安装包装完就删 |
| 电脑，没过的那次 | 另留 `logs\`（go-ios、gh、测试的日志，手机的 UDID 换成了 `<UDID>`；`public.txt` 是 CI 写的测试版信息）、`steps.json`、`timings.json`，好查原因 |
| 开发者账号 | 最近一次编成的那张开发证书留着（吊销了手机就不让装），下次编成了吊销它，见下面 |

截图是真机截的，只留在这台电脑上，不进仓库、不发到 GitHub。

### 开发证书

CI 每次编都要一张新的「Apple Development」证书（CI 的机器上没有私钥，Xcode 用 API 密钥建）。证书一吊销，iOS 就不让装用它签的 App（装好的还能开），所以：

- 编成了：这张留着，同时吊销上一次真机测试留下的那张。记号是运行页面上一个空的 artifact，名字是 `device-test-cert-<证书 ID 的哈希>`，留 90 天；
- 没编成：这次建的马上吊销；
- TestFlight 照旧编完马上吊销。

所以账号里平时最多多一张真机测试的开发证书。它的私钥只在用完就扔的 CI 机器上，签不了别的东西。90 天没跑过真机测试，记号过期了，那张证书就要自己到 developer.apple.com › Certificates 里吊销（「Created via API」的「Apple Development」，分发证书别动）。

### 两个对话同时跑

都要用这台手机，后来的那个会等前面的跑完（锁文件 `C:\Users\<你>\TacitoDeviceTests\device-test.lock`，最多等 60 分钟）。前面那个被强行关掉、锁文件留下了也没关系：它会看锁文件里的进程还在不在。

## 出问题怎么办

脚本出错时会在最后一行写原因，`report.md` 的「出了什么事」里也有。

| 看到的 | 怎么办 |
|---|---|
| 没找到手机 | 插上数据线；第一次连这台电脑时手机上要解锁、点「信任」 |
| 连着好几台苹果设备 | 只留要测的那台 iPhone |
| 没开开发者模式 | 手机上：设置 › 隐私与安全性 › 开发者模式，打开，手机会重启 |
| 隧道开不起来、等了 30 秒没通 | 拔下数据线重插，解锁，再跑。还不行，看那次结果文件夹里的 `logs\tunnel.log` |
| 开发者镜像挂不上 | 手机要解锁；手机重启过的话再跑一次。日志里有 `certificate signed by unknown authority`，就是 Apple Root CA 没信任（见下面「第一次要做的」） |
| CI 没编成 | 打开脚本打出来的运行链接看。「maximum number of certificates」：开发证书满了，到 developer.apple.com › Certificates 把以前 CI 建的「Apple Development」吊销掉（分发证书别动）。描述文件晚到（`Build input file cannot be found … mobileprovision`）脚本会自己再编一次 |
| CI 没编成，运行页面上写「The job was not acquired by Runner of type hosted」 | GitHub 那边没分到苹果电脑（12-16 碰到两次，排了 15 分钟被取消，一步都没跑）。脚本打出「GitHub 没分到苹果电脑…再让 CI 编一次」，自己再编一次；两次都没分到就报错，过一会儿再跑 |
| 解不开加密包 | GitHub 上的 Secret 和电脑上存的密码对不上，照下面「加密包的密码」重设一次 |
| 这台手机不在描述文件里 | 换了手机：见下面「换了手机」 |
| 装不上：签名证书已经吊销了（`0xe8008018`、`no longer valid`） | 用的是以前编的包，证书被后来编的换掉了。脚本会自己让 CI 重编一次；刚编的也装不上，看 CI 运行页面 Annotations 里「开发证书」那几条 |
| 某一步没过 | 看 `report.md` 的「问题明细」和那一步的截图。「页面没出来」先看截图上是不是弹了别的东西；「没点到」看截图上那一页有什么字，改 `-Pages` 里写的名字 |
| 所有步骤都没跑、XCTest 报错 | 跑的时候被点了，或者手机锁着（见上面「手机锁着」）。再跑一次（编过的不会重编）|
| 跑到一半被打断，手机上还有「Tacito 测试」 | `.\ios-swift\ci\device-test.ps1 -RemoveApp`，或者下次跑时它会先卸掉 |

**守则**：go-ios 的命令只对测试版和它的 runner 用。不要用 `ios kill <Bundle ID>`：它按可执行文件名杀进程，测试版和 TestFlight 版同名（`Bookkeeping`），会把 TestFlight 那个也杀掉（探针里出过一次，不动数据）。

## 第一次要做的（这台电脑都已经做了）

下面三样 2026-12-15 探针里做过，换电脑或者重装系统时才要再做。

### go-ios

- 从 [go-ios 的 Releases](https://github.com/danielpaulus/go-ios/releases) 下 Windows 版 `go-ios-win.zip`（v1.3.2，8.8 MB），解压到 `C:\Users\<你>\tools\go-ios\`，里面有 `ios.exe`。
- 第一次挂开发者镜像时它会自己下载镜像（11.5 MB），存在那个文件夹的 `ddi\` 里；隧道的配对私钥 `selfIdentity.plist` 也写在那个文件夹里。都不进仓库。
- 不用管理员，不用 `wintun.dll`：脚本用的是用户态隧道。
- 撤掉：删掉 `C:\Users\<你>\tools\go-ios\` 整个文件夹。

### Apple Root CA

挂开发者镜像时 go-ios 要找苹果的服务器 `gs.apple.com` 签名。那台服务器的证书是苹果自己的根证书「Apple Root CA」签的，Windows 默认不信任它（Mac 默认信任）。只加给当前 Windows 用户，不要管理员：

1. 从苹果的 [证书颁发机构页面](https://www.apple.com/certificateauthority/) 下「Apple Inc. Root」那个证书（`AppleIncRootCertificate.cer`）。
2. 核对指纹，SHA-1 应该是 `611E5B662C593A08FF58D14AE22452D198DF6C60`：

   ```powershell
   certutil -hashfile .\AppleIncRootCertificate.cer SHA1
   ```

3. 加进当前用户的受信任根证书。Windows 会弹一个确认框，点「是」：

   ```powershell
   certutil -user -addstore Root .\AppleIncRootCertificate.cer
   ```

撤掉：

```powershell
certutil -user -delstore Root 611E5B662C593A08FF58D14AE22452D198DF6C60
```

### 加密包的密码

CI 把测试版加密以后才上传（包里有登记过的手机 UDID 和开发者名字）。密码存两份：GitHub 的 Secret `DEVICE_TEST_ZIP_PASSWORD`，和这台电脑上用 Windows DPAPI 加密的 `C:\Users\<你>\TacitoDeviceTests\zip-password.dpapi`（只有这个 Windows 账号解得开）。

设、重设都是这一条，要先用 `gh auth login` 登录过 GitHub。它生成一个随机密码，不显示在屏幕上，两份一起换：

```powershell
$dir = "$env:USERPROFILE\TacitoDeviceTests"; New-Item -ItemType Directory -Force $dir | Out-Null; $b = New-Object byte[] 24; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b); $pw = [Convert]::ToBase64String($b); & "C:\Program Files\GitHub CLI\gh.exe" secret set DEVICE_TEST_ZIP_PASSWORD --repo FY0627/Tacito-iOS --body $pw; ConvertTo-SecureString $pw -AsPlainText -Force | ConvertFrom-SecureString | Set-Content "$dir\zip-password.dpapi"; Remove-Variable pw, b; "Done"
```

重设以后，之前编好的包解不开了：下一次加 `-Rebuild` 跑。

## 换了手机

测试版是开发版，只能装在开发者账号里登记过的手机上。换了手机：

1. 读新手机的 UDID：插上电脑，`C:\Users\<你>\tools\go-ios\ios.exe list`。UDID 不要发到聊天、仓库或 GitHub 上。
2. 你自己在 developer.apple.com › Certificates, IDs & Profiles › Devices 里加上它。
3. 加 `-Rebuild` 跑一次：CI 重编时 Xcode 会把新手机加进描述文件。
