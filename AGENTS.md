# AGENTS.md

AI 编程助手的入口文件。Claude Code 通过 `CLAUDE.md` 引用本文件，其他工具直接读取本文件。

## 项目

本地优先的记账 App。默认分支 `ios-swift` 是 iOS 原生 Swift 版。

- **没有服务器**：数据保存在手机本地的 SQLite 里。现在没有多设备同步，换手机靠导出、导入（[ADR 0019](docs/decisions/0019-ios-swift-export-and-import.md)）；「扫码配对 + 局域网直传」是 Flutter 旧版的设计（[ADR 0004](docs/decisions/0004-sync-qr-lan.md)）。
- **低端机优先**：目标设备包括 2020 年左右的 60Hz 手机，性能、资源占用和稳定性优先于视觉效果。
- **其他分支**：这个仓库只有 `ios-swift`。早期的 Flutter 骨架和前端原型（见 [ADR 0015](docs/decisions/0015-ios-swift-default-branch.md)）留在私有的旧仓库。

## 先查索引

定位问题前先在 [docs/INDEX.md](docs/INDEX.md) 里搜关键词，只打开匹配行指向的文档和目录，不要通读整个仓库。超过 300 行的文件先搜标题或关键词，只读需要的那一段。

## 结构

| 目录 | 内容 | 模块 |
|---|---|---|
| `ios-swift/Bookkeeping/` | App target：SwiftUI 界面、App Intents、性能诊断 | `Bookkeeping` |
| `ios-swift/NotificationContent/` | 通知内容扩展：长按记账结果通知选分类（ADR 0020），只链接 `BKModel` | `NotificationContent` |
| `ios-swift/CategoryActivity/` | 小组件扩展：灵动岛上选分类的实时活动（ADR 0024），只链接 `BKModel` | `CategoryActivity` |
| `ios-swift/Shared/` | App 和 `CategoryActivity` 都编译的文件：实时活动的内容、岛上按钮的动作 | — |
| `ios-swift/Packages/BKCore/` | 纯 Swift 业务核心（见 ADR 0006–0009） | `BKModel` / `BKDatabase` / `BKBackend` |
| `ios-swift/ci/` | GitHub Actions 调用的测试、构建、打包、校验脚本 | — |
| `ios-swift/Localization/` | 界面文字的翻译表（台湾繁体、英文），生成 `Bookkeeping/Localizable.xcstrings`（ADR 0022） | — |
| `docs/` | 文档 | — |

详细说明见 [ios-swift/README.md](ios-swift/README.md)。

## 命令

```sh
# BKCore 测试：Windows 上用 Docker，镜像构建方法见 ios-swift/README.md
docker run --rm -v "<仓库>/ios-swift/Packages/BKCore:/pkg" -w /pkg bk-swift swift test
```

App target 和 IPA 由 GitHub Actions 构建，见 `.github/workflows/ios-swift-build.yml`。

## 质量标准

App 承诺用户的五件事（数据不丢、金额算对、不联网、旧手机流畅、字不被切掉），每件怎么查，见 [docs/quality/standard.md](docs/quality/standard.md)。改动碰到哪件，就带上守住它的检查；说完成时，说出这次没查哪几件。

## 硬性规则

1. **依赖方向是单向的**：`App → BKBackend → BKDatabase → BKModel`。
   - App 不能直接 import `BKDatabase`（CI 检查）。
   - `BKCore` 不能依赖 SwiftUI / UIKit。
2. **主线程不做重活**：数据库访问和解析在专用串行队列上执行，不要假设 `async` 会自动离开 MainActor。
3. **性能改动**在真机上测量，一次只改一个变量，改动前后各录屏对照，方法见 [docs/guides/ios-swift-device-checklist.md](docs/guides/ios-swift-device-checklist.md)。
4. **引入新的第三方依赖、改变架构或技术选型**时，在 `docs/decisions/` 新增一份 ADR。
5. **新增、移动或删除模块 / 文档 / 决策后**，同步更新 [docs/INDEX.md](docs/INDEX.md)。
6. **包名是临时的**：`BK*` 和 `com.example` 会在项目改名时统一替换，不要再引入新的命名前缀。
7. **做完一块工作**，在 [docs/progress/STATUS.md](docs/progress/STATUS.md) 顶上加一条：做了什么、哪几个提交、没验证什么、下一步。项目进度写在仓库里，不只记在 AI 工具自己的记忆里。
8. **[docs/plans/](docs/plans/) 里的计划**顶上写状态：提议中 → 已确认 → 已完成。用户明确说「确认」并带上编号（比如「确认 R01–R03」）才算已确认；确认之前不改代码，确认后又有实质修改就退回提议中。
9. **提交都带前缀**：`feat`、`fix`、`docs`、`refactor`、`test`、`ci`、`chore`，照现在的写法，比如 `feat(ios-swift): …`。`fix` 只用在「原来能用，现在坏了」；界面调整、换个做法都用 `feat`。
10. **App 层出了逻辑 bug**，能挪进 BKBackend 的就挪进去，先写一个会失败的测试，再修。同一类问题出了第二次，就在这里加一条最小的规则；如果碰到[质量标准](docs/quality/standard.md)里的承诺，就给那一条补上检查。
