# 在自己的 iPhone 上跑测试

状态：R01 **已完成**（用户 2026-12-15「确认 R01」，当天做完，结论：通了）。R02–R05 **已确认**（用户 2026-12-15「确认 R02–R05」，R03 照推荐跑 8 步，另加两处，见「确认时加的两处」）

> 怎么改状态：用户明确回复「确认」并带上编号（比如「确认 R01」），对应的条目才算已确认；沉默、「嗯」、「看起来不错」都不算。确认之前不改代码；确认之后又有实质修改，退回「提议中」。

理解文档：[intent/device-tests.md](../intent/device-tests.md)，事实 F1–F17、硬门、五个问题都在那边，用户 12-15 都照推荐答了。探针记录：[evidence/2026-12-15-probe-go-ios-device-tests.md](../evidence/2026-12-15-probe-go-ios-device-tests.md)。

## 想要的结果

1. 测试版：另一个 Bundle ID、另一个名字，装不成 TestFlight 那个 App，读不到真实账本，里面只有编的演示数据；
2. CI 手动运行时编测试版和 UI 测试，用你的开发者账号签名，加密后上传；
3. Windows 上一个脚本：下载 → 装 → 跑 → 把每一步的截图、用时、过没过存进一个英文名的文件夹；
4. 要你亲手做、要管理员、要改开发者账号的步骤，事先写清楚。

## 确认时加的两处

用户确认 R02–R05 时加的（原话见 [STATUS](../progress/STATUS.md) 12-15 那条）：

1. R04 跑完把 runner 卸掉；「Tacito 测试」留着，留不留等用户过一两天看它还能不能打开再定（脚本加 `-RemoveApp` 卸它）。
2. 做完以后，用户在 app 里新开一个对话说「在我手机上跑一下 UI 测试」，它要能自己找到这条命令跑起来；照试题那样验一次（工作区根目录的试题加一道）。

## R01 探针：go-ios 在这台电脑和这台手机上通不通 · 已完成

**通了。** 这台 Windows 11 + iPhone 16 Pro（iOS 27.0.1）+ go-ios v1.3.2：

| 要什么 | 结果 |
|---|---|
| 管理员权限 | 不要。用户态隧道就够，不用 `wintun.dll` |
| 开发者模式 | 手机上早就开着 |
| 开发者镜像 | 要让这个 Windows 账号信任苹果的根证书 Apple Root CA（挂镜像要找苹果签名，那台服务器用的是苹果自己的根证书）。用户同意后加了，只加给当前用户 |
| 登记手机 | 不用，账号里本来就有 |
| CI 签开发版 | 用现有的 API 密钥就能签；第一次签新 Bundle ID 时描述文件会晚到，再编一遍就过 |
| 装、跑、拷回来 | 装 9 秒，跑一个最小的 UI 测试 14 秒（测试本身 7 秒），截图拷回来 1 秒 |
| 吊销开发证书以后 | 马上还能打开、还能跑（过一两天还能不能，没测） |

要避开的：`ios kill <Bundle ID>` 会按可执行文件名杀进程，测试版、TestFlight 版的可执行文件同名，探针里杀掉了一个在后台的正式版进程（不动数据，像在多任务界面上划掉）。下面的脚本不用它。

## 每次跑要你做的

R02–R05 做完以后，每次在手机上跑测试：

1. 手机插上电脑、解锁，跑的那一两分钟别动它；
2. 在仓库根目录运行一条命令（R04）；
3. 手机重启过的话，第一次可能要多等一会儿挂开发者镜像（没测过，见 R04）。

Apple Root CA、Secret、go-ios 这三样探针里已经弄好了，以后不用再做。

## R02 CI 编测试版 · 提议中

- 新工作流 `.github/workflows/ios-swift-device-test.yml`，**只能手动运行**（`workflow_dispatch`），推送不触发。这是新加的触发，确认 R02 就算同意它。现有两个工作流的触发不动。
- 照探针的做法：只在 CI 那份拷贝里把 Bundle ID 换成 `com.fy0627.rec.devtest`（两个扩展、UI 测试跟着换）、名字换成「Tacito 测试」，工程不改。编 App 和 UI 测试 runner（Debug），自动签开发版；描述文件晚到就在同一台机器上再编一遍。
- 守门：编完查四个 Bundle ID 都在 `com.fy0627.rec.devtest` 底下，不是就失败。
- 演示数据：CI 用 DemoFixture 生成账本（跟模拟器截图检查同一份编的数据），一起打进加密包；Windows 上装好以后放进测试版自己的容器（R04）。App 代码不改。
- 加密：openssl AES-256，密码是 Secret `DEVICE_TEST_ZIP_PASSWORD`（已经加了），留 3 天。日志只打 Bundle ID、几台手机、到期日。
- 开发证书：跟 TestFlight 一样，编完马上吊销（探针里吊销后马上还能开、能跑；每次跑测试都重新编、重新装）。跟 TestFlight 共用一个并发组，不同时跑。
- 一次大概 6 分钟。

## R03 真机上的 UI 测试 · 提议中

- 新文件 `ios-swift/BookkeepingUITests/DeviceTests.swift`。只在真机上跑，模拟器上跳过（截图检查不受影响）。只开 `com.fy0627.rec.devtest`，Bundle ID 写死。
- **推荐**跑这些：首页、统计、资产、我的四个页面，简体中文、正常字号，浅色和深色各一遍，一共 8 步。每一步截图、记用时、记过没过；过没过 = 页面出来了，再加模拟器上那两项检查（C1 字或按钮超出屏幕、C2 两段字重叠）。估计 1 分钟。
- 其他选项：跟模拟器一样的 12 种组合（三种语言 × 两种字号 × 深浅色，只截首页、统计），估计 3 分钟。
- 换语言、字号、深浅色用 App 认的启动参数（`-AppleLanguages`、`-UIPreferredContentSizeCategoryName`、`-appearance`），真机上没试过，做的时候先试。
- 不点「添加快捷指令」（快捷指令写死了正式版的 Bundle ID）。
- 不回答就照推荐。

## R04 Windows 上一条命令 · 提议中

`ios-swift/ci/device-test.ps1`，在仓库根目录用 PowerShell 运行：

1. 查工具：`gh`、go-ios（`C:\Users\FY\tools\go-ios\`）、Git 带的 openssl、Python（查 Bundle ID 用，这台电脑有）；查手机连着没有、解锁没有；
2. 让 CI 编最新的 `ios-swift`（`gh workflow run`），等它编完（大概 6 分钟）；加 `-SkipBuild` 就用最近一次编好的；
3. 下载、解密（密码用 DPAPI 那份），查 Bundle ID，只认测试版的两个；
4. 隧道没开就在 go-ios 的文件夹里开用户态隧道，用完关掉；开发者镜像没挂就挂；
5. 先卸掉旧的测试版（只卸测试版的两个 ID，每次都是干净的容器），装测试版和 runner，把演示账本放进测试版的容器，跑测试；跑完卸掉 runner，「Tacito 测试」留着；
6. 把截图和结果拷到 `C:\Users\FY\TacitoDeviceTests\<日期-时间>\`，写一份中文的 `report.md`（每一步：截图、用时、过没过；总共几步、过了几步、各段用了几秒），打开这个文件夹。

守则：只对 `com.fy0627.rec.devtest` 和它的 runner 跑 go-ios 命令；不用 `ios kill <Bundle ID>`；装之前查 Bundle ID；`gh` 断了重试。截图是真机截的，只留在电脑上，不进仓库。

## R05 文档和决策 · 提议中

- ADR 0031：真机测试用 go-ios；测试版的 Bundle ID；CI 签开发版、编完吊销；这台电脑信任 Apple Root CA。
- 指南 `docs/guides/ios-swift-device-tests.md`：每次怎么跑，出问题怎么办（手机重启过、隧道断了、证书满了），第一次要做的三样（已经做了）怎么做、怎么撤。
- [CI 测了什么](../quality/ci.md) 加一节「真机测试」；项目画像、INDEX 跟着改；`.gitignore` 加 go-ios 的配对私钥 `selfIdentity.plist`。
- AGENTS.md「验证」加一行：用户叫你在手机上跑 UI 测试时用这条命令；工作区根目录的试题加一道考它。

## 先后

R02、R03 一起做（推上去以后要手动运行一次 R02 的工作流），R04 接着，R05 最后。做完用户在手机上跑一次，结果写进 evidence。

探针留下的：`review/probe-device-tests` 分支（R04 做完问你删不删）；手机上的「Tacito 测试」和 runner（过一两天你点开看一次能不能打开，然后卸掉）。
