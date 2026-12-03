# 0023 iOS Swift 版：付费开发者账号签名，经 TestFlight 分发

- 状态：已采纳（`ios-swift/`；安装方式取代 [ADR 0016](0016-ios-swift-iloader.md) 的 iLoader 侧载，未签名 IPA 的构建流程不变）
- 日期：2026-11-09

## 背景

- 以前用免费 Apple ID 加 iLoader 侧载：要电脑，每 7 天续签一次。大陆的朋友内测时最难的是安装和续签（mainland beta）。
- 2026-11-09 付费开发者账号批下来了。TestFlight 装的 App 正式签名，不用电脑、不用续签，每个构建 90 天有效。
- 原来的 Bundle ID `com.example.bookkeepingApp.swift` 是示例前缀，Apple 不让注册。

## 决定

**Bundle ID 改成 `com.fy0627.rec`**，通知扩展 `com.fy0627.rec.NotificationContent`。
在 App Store Connect 建好 App 以后就不能再改。`BK*` 模块名不在这次改（AGENTS.md「代码边界」里说的改名另做）。

**上传**：工作流 [`.github/workflows/ios-swift-testflight.yml`](../../.github/workflows/ios-swift-testflight.yml)，
只能手动触发（Actions › iOS Swift TestFlight › Run workflow），脚本是 [`ios-swift/ci/archive-upload.sh`](../../ios-swift/ci/archive-upload.sh)：

1. `xcodebuild archive`，自动签名，`-allowProvisioningUpdates` 加 App Store Connect API 密钥：
   证书和描述文件由 Xcode 在线创建、下载（分发证书由 Apple 云端管理），仓库和 Secrets 里没有证书、没有描述文件；
2. `xcodebuild -exportArchive`，`method = app-store-connect`、`destination = upload`：签名导出后直接上传，不另用 altool / Transporter。
3. 构建号 = 这个工作流的运行次数 × 10 + 重跑次数，重跑不会和已上传的重复。版本号仍是 `MARKETING_VERSION`。
4. 结束时吊销这次新建的开发证书（[`ios-swift/ci/asc-dev-certs.py`](../../ios-swift/ci/asc-dev-certs.py)，修订 2026-11-12）：
   归档要用「Apple Development」证书签名，新机器的钥匙串里没有私钥，Xcode 每次都新建一张；第 11 次运行时证书攒到上限，归档失败
   （「Your account has reached the maximum number of certificates」）。现在归档前用同一个 API 密钥记下账号里已有的开发证书，
   结束时（成功、失败都算）再查一次，吊销多出来的那张（上传一次只跑一个，这期间多出来的就是这次建的）；
   只动开发证书，分发证书和原有的不碰；归档前没查到列表就不吊销；结果写在运行页面的 Annotations 里，失败只打警告。
   第一版按钥匙串找新证书，第 12 次运行没找到，那张留下了，所以改成按账号里的列表对比。
   以前攒下的要在 Certificates, Identifiers & Profiles › Certificates 里手动吊销一次。

需要的仓库 Secrets：`ASC_KEY_ID`、`ASC_ISSUER_ID`、`ASC_KEY_P8`（.p8 文件全文）、`APPLE_TEAM_ID`。
API 密钥的角色要「管理」（Admin）：创建云端管理的分发证书需要这个权限。
自动签名归档时要生成开发描述文件，开发者账号里至少要登记一台设备。

**隐私清单**：`ios-swift/Bookkeeping/PrivacyInfo.xcprivacy`，App Store Connect 收上传时检查。
不跟踪、不收集数据；用到的「需要说明理由的 API」只有 `UserDefaults`（`CA92.1`，只在 App 自己里读写）。
以后用到文件时间、开机时间、磁盘空间、键盘列表这几类 API 时要加进去。

**推送照旧**：`ios-swift-build.yml` 每次推送仍测试、出未签名 IPA，校验 Bundle ID 是新的。

## 没有选的

- **每次推送都上传**：用户推得勤，TestFlight 里会堆很多版，测试的人一直收到更新；需要时手动点一下。以后想改，在工作流里加 `push` 触发即可。
- **手动管理证书**（把 .p12 和描述文件放进 Secrets）：要自己续证书、导出、编码，过期还要换 Secrets；自动签名加 API 密钥一个密钥就够了。
- **fastlane**：多一个 Ruby 依赖，这里两条 `xcodebuild` 命令就能完成。

## 影响

- Bundle ID 变了：iOS 当成另一个 App。侧载的旧 App 和 TestFlight 装的新 App 可以同时在手机上；
  账本用「我的 › 数据 › 导出数据」从旧 App 导出、在新 App 里导入（ADR 0019）。快捷指令自动化要指向新 App 重新建。
- 共享的快捷指令按 App 标识找动作（ADR 0011）。2026-11-10 用 TestFlight 装的 App 重新做了链接（`SharedShortcuts`）：
  快捷指令自己带触发条件，链接里一起带过去，不用另建自动化。「自动记账」分两个：iOS 27 带 App 通知触发（银行 App 由用户选，短信也走通知），
  iOS 26 的只有动作（iOS 26 打不开 iOS 27 做的链接，自动化和快捷指令分开、带不过去），设置页列 4 步：添加，
  再一个触发建一个自动化（iOS 26 一个自动化只有一个触发，「信息」条件不能空）：「信息包含」空格、「。」、「，」、「】」，
  「电子邮件」主题包含空格、「你」、「您」，都选「立即运行」、运行「自动记账」；侧载的 iOS 26 也按这样列手动步骤；
  「汇率导入」带每天定时；「记录付款截图」靠轻点背面。
  标识是 `com.fy0627.rec` 时设置页只放「添加快捷指令」，iOS 27 自动记账多一句「选银行 App、银行 App 打开通知」，截图记账一句轻点背面；
  自己侧载的（标识带团队后缀）照旧列步骤。
- 外部测试员（不在 App Store Connect 团队里的朋友）第一次要等 Apple 审核这个测试版；内部测试员（团队成员，最多 100 人）不用审。
- 构建 90 天后过期，要再跑一次工作流。
- iLoader 侧载仍然能用（CI 照旧出未签名 IPA），只是 Bundle ID 变成了新的。
