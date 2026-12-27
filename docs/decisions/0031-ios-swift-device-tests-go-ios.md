# 0031 iOS Swift 版：在自己的 iPhone 上跑 UI 测试（go-ios，CI 签的测试版）

- 状态：已采纳（`ios-swift/`）
- 日期：2026-12-16
- why：没有 Mac，模拟器截图检查只在 CI 上跑，真机上的界面只能用户自己点。go-ios 在 Windows 上能把 CI 签好的测试版装到 iPhone 上跑 XCUITest，探针里通了：不要管理员，装、跑、拷回加起来半分钟。测试版换了 Bundle ID，是另一个沙盒，装不成 TestFlight 那个 App，也读不到真实账本。
- reject：
  - 测试版用正式的 Bundle ID `com.fy0627.rec`：会覆盖 TestFlight 那个 App、读到真实账本，用户明确不要；
  - 电脑上签（CI 出不签名的包，Windows 上用 iLoader 之类再签）：多一个签名工具，UI 测试的 runner 也要一起签，iLoader 支不支持不知道；CI 用现有的 API 密钥就签得出来；
  - 平时推送就编测试版：每次都要建、吊销开发证书，CI 也更久；只做手动运行；
  - 测试版的包不加密就上传：包里的描述文件列着登记过的手机 UDID，签名证书上有开发者名字，公开仓库的 artifact 登录 GitHub 的人都能下。
  - 编完马上吊销开发证书（跟 TestFlight 一样）：证书吊销以后 iOS 不让装（`0xe8008018`，12-16 第 2 次运行碰到），改成留到下次编成了再吊销。
- revisit when：go-ios 跟不上新的 iOS（隧道、开发者镜像挂不上）；换了手机或加了第二台；有了 Mac；苹果改了开发者镜像的签名方式；开发证书数量又满了。

## 背景

- 理解文档 [intent/device-tests.md](../intent/device-tests.md)（事实 F1–F17、五个问题），计划 [plans/device-tests.md](../plans/device-tests.md)，探针 [evidence/2026-12-15-probe-go-ios-device-tests.md](../evidence/2026-12-15-probe-go-ios-device-tests.md)。
- 开发只有 Windows 11 和一台 iPhone 16 Pro（iOS 27.0.1）。模拟器截图检查（`ios-swift-ui-snapshots.yml`）在 CI 的 macOS 上跑，真机上没有自动化的检查。
- 账本在 App 自己的容器里，App 没有 App Group、钥匙串共享（F7）：Bundle ID 不一样就读不到。

## 决定

- **工具**：go-ios（v1.3.2，装在 `C:\Users\<你>\tools\go-ios\`，不进仓库）。用户态隧道（`ios tunnel start --userspace`），不用 `wintun.dll`、不要管理员；开发者镜像用 `ios image auto` 下载、挂上；`ios install`、`ios fsync`、`ios runtest`、`ios uninstall`。
- **测试版**：Bundle ID `com.fy0627.rec.devtest`（两个扩展、UI 测试的 runner 跟着在它底下），手机上叫「Tacito 测试」。只在 CI 那份拷贝里换，仓库里的工程不改。装之前 CI 和 Windows 上各查一次 Bundle ID，不是测试版就不装。
- **签名**：CI 手动运行 `ios-swift-device-test.yml`，用 TestFlight 那套 App Store Connect API 密钥让 Xcode 自动签开发版（用户的开发者账号）；跟 TestFlight 共用一个并发组。
- **开发证书留到下次**：编之前记下账号里的开发证书。没编成，吊销多出来的；编成了，这次的留着（吊销了手机就不让装），吊销上一次真机测试留下的。记号是一个空的 artifact，名字里是证书 ID 的 sha256 前 16 位，留 90 天（`asc-dev-certs.py keep-new`）。账号里最多多一张，私钥只在用完就扔的 CI 机器上。
- **加密**：CI 用 openssl（AES-256-CBC、PBKDF2 20 万次）加密以后上传，留 3 天；密码是 Secret `DEVICE_TEST_ZIP_PASSWORD`，电脑上那份用 Windows 的 DPAPI 加密存在 `C:\Users\<你>\TacitoDeviceTests\zip-password.dpapi`，只有这个 Windows 账号解得开。
- **演示数据**：CI 用 DemoFixture 生成账本（跟模拟器截图检查同一份编的数据），一起加密；Windows 上装好测试版，再把账本放进测试版自己的容器。App 代码不改。
- **测试**：`BookkeepingUITests/DeviceTests.swift`，简体中文、正常字号，浅色、深色 × 首页、资产、统计、我的，一共 8 步；另加的页（`-Pages '我的>分类'`，先点标签再按名字点）每页浅色、深色各一步，12-27 起能换语言、字号（`[英文 大号]`），能选编的旧账测「导入数据」。C1、C2 跟模拟器截图检查共用 `LayoutChecks.swift`。模拟器上跳过。
- **Windows 上一条命令**：`ios-swift/ci/device-test.ps1`（加 `device-test.py`），结果放在 `C:\Users\<你>\TacitoDeviceTests\<日期-时间>\`，有中文的 `report.md`。
- **手机上、电脑上都不留**（用户 12-16 定）：每次跑完（没跑完也算）卸掉测试版和 runner，下次再装；安装包装完就删，结果文件夹过了只留报告和截图。两个对话同时跑用锁文件排队。
- **用户叫了才跑，连着就用**（用户 12-16 定，晚上改成叫了才跑）：用户叫对话在手机上跑、测，先 `-Check`，连着就直接在手机上跑，不再问用户；没连告诉用户。平时改了界面不跑，照旧推完就停，模拟器截图检查兜底。原来是「改了界面、手机连着就自己跑」，用户晚上改掉了。写在 AGENTS.md「验证」。
- **先测后推、测过的跳过截图检查**（用户 12-16 定，同意改截图检查的触发）：用户叫对话改了界面再在手机上测时，用 `-Push` 把提交推到临时分支 `devtest/<提交号>` 编、测（推这种分支不触发打包和截图检查），跑完脚本删掉这个分支（用户同意自动删 `devtest/` 开头的）；过了，最后一个提交的说明末尾加「[真机测过]」再推到 `ios-swift`，截图检查看到就跳过。原因：截图检查一次 15–24 分钟，占着 GitHub 的苹果电脑，测试版排在它后面，12-16 还因此等了 15 分钟没分到机器被取消。代价：带标记的推送不查繁体、英文、大号字，等下一次没带标记的界面推送才查。
- **这台电脑信任 Apple Root CA**：挂开发者镜像要找苹果的服务器签名（`gs.apple.com`），那台服务器的证书是苹果自己的根证书签的，Windows 默认不信任它，Go 在 Windows 上只用系统的证书库。只加给当前 Windows 用户（`certutil -user -addstore Root`），用户 12-15 同意。
- **不用 `ios kill <Bundle ID>`**：它按可执行文件名杀进程，测试版、TestFlight 版的可执行文件都叫 `Bookkeeping`，探针里误杀过一个在后台的正式版进程。

## 影响

- 新增：工作流 `ios-swift-device-test.yml`（只能手动运行，新加的触发，用户确认 R02 时同意；`actions: write` 用来删证书记号）、`ci/device-test-build.sh`、`ci/device-test.ps1`、`ci/device-test.py`、`BookkeepingUITests/DeviceTests.swift`、`LayoutChecks.swift`；`asc-dev-certs.py` 加了 `keep-new`；指南 [guides/ios-swift-device-tests.md](../guides/ios-swift-device-tests.md)；[CI 测了什么](../quality/ci.md)「真机测试」一节；AGENTS.md「验证」一条、「推完就停」的例外。
- 开发者账号里多了测试版的几个 App ID 和一份开发描述文件（Xcode 自动建的），平时多一张真机测试的开发证书（下次编成了吊销）。手机已经登记在账号里，没动。
- 每次跑测试：CI 大约 6 分钟（排队另算），3 天内编过、之后 App 没改就不编；手机上大约 1–2 分钟。手机插着的时候用户不用它。
- 截图是真机截的，只留在电脑上，不进仓库；UDID 不打印、不写进日志，探针结束时 CI 日志搜过一遍。
- `SharedShortcuts.swift` 写死了正式版的 Bundle ID：测试版里「添加快捷指令」加的是操作 TestFlight 那个 App 的快捷指令，测试不点它。
- 没验证的：手机重启以后挂镜像顺不顺；繁体、英文、大号字只在模拟器上查。

## 修订（2026-12-18）

- **截图检查改成只手动跑**：用户嫌每次改界面都跑太费时间，模拟器截图检查去掉推送触发，用户说「检查」时对话再跑（AGENTS.md「验证」）。上面「测过的跳过截图检查」没有用了；「[真机测过]」还加，只记下这个提交在手机上测过。

## 备选方案

- **pymobiledevice3**：功能差不多，要装一串 Python 包，没在这台电脑上试过；12-12 的调研推荐 go-ios，用户也点名要 go-ios。
- **Appium / WebDriverAgent**：还要在手机上装 WebDriverAgent、电脑上跑服务，比直接跑 XCUITest 多两层；现在的测试本来就是 XCUITest。
- **只在模拟器上查**：已经有了，但模拟器不是真机（字体渲染、刘海、性能都不一样）。
