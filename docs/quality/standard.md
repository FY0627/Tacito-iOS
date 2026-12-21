# 质量标准

状态：已确认（2026-12-03，[计划](../plans/app-layer-safety-net.md) R01）

这份写 Tacito 承诺用户的几件事，每件现在怎么查、还缺什么。

- **不设测试覆盖率指标。** 改动碰到哪条承诺，就带上守住这条承诺的检查。
- **加一条承诺，要同时写清楚怎么查。** 查不了的就写「靠人看」，并写出缺什么。
- **说完成时，要说出这次没查哪几条**（AGENTS.md「验证」）。
- CI 每一步做什么、每个检查代号查什么、查不出什么，见 [CI 测了什么](ci.md)。

## 承诺

| 编号 | 承诺 | 场景 | 怎么查 | 还缺什么 |
|---|---|---|---|---|
| Q1 | 数据不丢 | 升级 App（数据库迁移）、导出再导入以后，账本里一笔不少 | BKCore 的 `DatabaseTests`（每个版本的迁移都有测试）、`DataExportTests`、`BackupImportTests`。改了 BKCore 时 CI 跑。本机按 [AGENTS.md「验证」](../../AGENTS.md) 跑同一套测试，Mac 用原生 Swift，Windows 用 Docker | — |
| Q2 | 金额算对 | 识别金额、外币按汇率换算、各种合计 | BKCore 的 `AmountParserTests`、`RecordEditTests`、`LedgerTypeTests`、`IngestTests` 等，同上 | — |
| Q3 | 不联网 | App 和两个扩展不发网络请求，账本不离开手机。汇率由快捷指令下载后导入（[ADR 0011](../decisions/0011-ios-swift-multi-currency-and-rates.md)）；反馈和添加快捷指令只是在 Safari 里打开链接 | `ios-swift/ci/source-checks.sh` 每次都查（Mac 直接跑，Windows 的 `check-local.sh` 和 CI 的 `test.sh` 都调用它）：源码里出现 `URLSession`、`NSURLConnection`、`NWConnection` 这类，或者 `import Network`、`MultipeerConnectivity`、`WebKit`，CI 就失败 | 查不到用 `Data(contentsOf:)` 读网址这种写法 |
| Q4 | 已删（2026-12-15，[ADR 0030](../decisions/0030-ios-swift-supported-iphones.md)）：原来是「旧手机也流畅：2020 年左右的 60Hz 手机上滑动不掉帧」 | — | — | — |
| Q5 | 字不被切掉 | 简体、繁体、英文，正常和大号字，首页、统计、灵动岛的字都完整显示。分类名、商户名一行放不下时用省略号截断算允许（[P19](../product/home-and-wallet.md)），金额不能截断 | 首页、统计：用户说「检查」时手动跑，CI 在模拟器上截 24 张图（简繁英 × 正常和大号字 × 深浅色），出屏幕、叠字、金额被省略号截断、按钮被盖住就标红（`.github/workflows/ios-swift-ui-snapshots.yml`，[探针](../evidence/2026-12-13-probe-ui-snapshots.md)）。推送不触发（用户 12-18 定，AGENTS.md「验证」）。灵动岛靠人眼看 | 推送不跑，白天改的界面要等用户说「检查」那次才查到。字被裁掉一半、没有省略号的查不出来；商户名、分类名被省略号截断只数不标红。这两样要看拼图。灵动岛、其他页面没有截图 |

## 不算承诺的

- 动画、灵动岛好不好看：这是口味问题，靠人看。
- 快慢、流畅：只在 iPhone 16 Pro 上看，不专门测，也不承诺旧机型（[ADR 0030](../decisions/0030-ios-swift-supported-iphones.md)）。量了才写数字，没量写「没量」。

## 什么时候重看

- 加新功能、新扩展时，看看要不要加一条承诺。
- 同一条承诺第二次出问题，就给它补检查（AGENTS.md「维护」）。
