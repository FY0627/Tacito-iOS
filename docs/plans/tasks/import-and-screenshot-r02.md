# R02 截图摘要卡片和灵动岛各自默认关闭

状态：**待做**（2026-12-18 写）。来自[计划](../import-and-screenshot.md) R02（已确认）、[理解文档](../../intent/import-and-screenshot.md)问题 2、F6–F9、S10、S11、L11。**等 R03 做完再开始。**

## 结果

「我的 › 通知」多一个「显示截图摘要卡片」。打开以后，在付款页截图、记好账但还要选分类时，屏幕上半部直接出现一张卡片，点分类就保存，点「完成」收起，不用先点灵动岛。卡片和灵动岛都默认关，用户自己开。

## 输入

先读：

- 计划 R02 的五步和验收；理解文档 F6–F9、问题 2 的回答、S10、S11、L11。
- [ADR 0024](../../decisions/0024-ios-swift-dynamic-island-category-picker.md)、[ADR 0027](../../decisions/0027-ios-swift-snippet-category-picker.md)、[通知说明](../../features/ios-swift-auto-bookkeeping/notifications.md)。
- 苹果文档：[交互式摘要](https://developer.apple.com/documentation/appintents/displaying-static-and-interactive-snippets)。

要改的代码（`ios-swift/` 下）：

- `Bookkeeping/Intents/RecordPaymentScreenshotIntent.swift`（返回摘要，原来的文字输出不变）。
- `Bookkeeping/App/IngestNotifier.swift`（默认值、同一笔只提示一次、卡片和岛谁优先）、`LiveCategoryActivity.swift`。
- `Bookkeeping/UI/Profile/NotificationSettingsView.swift`（新开关）。
- 分类保存放进 BKBackend，按流水编号核对当前状态，配测试。

## 成功标准

分两步，第一步不过就不做第二步：

1. **先验证能不能做**（计划 R02 第 1 步）：用现有「截屏 → 记录付款截图」快捷指令，在真机上确认卡片能留在付款页、上半屏直接出现、能点分类、能收起，原来的文字输出不变。结论按支持、反对、还不知道写进 `docs/evidence/`。这一步要在手机上看，先请用户说一声再跑真机测试。
2. **再做功能**，BKCore 测试覆盖：
   - 新用户和没选过的人，卡片、灵动岛都关；打开普通通知不连带开灵动岛；升级保留用户明确选过的设置。
   - 两项都开时，符合条件的截图只出卡片，不同时弹岛或成功通知；卡片关或不可用时沿用原来的提示设置。
   - 已归类（含 R03 自动归的）不弹卡片；重复输入、识别失败、转账、退款不额外弹；短信等其他来源不变。
   - 连截两笔、同一笔合并、重复回调、选完再点、关闭没选：流水笔数、分类、余额、提示次数都对。
   - 旧卡片对应的流水已删除、已分类、已合并：不能改错账；保存失败能重试。

`bash ios-swift/ci/check-local.sh` 全过。

## 约束

- 卡片只在主动截图、已记账、还要选分类时出现。锁屏不新增余额和备注。余额不确定显示「—」。
- 摘要刷新只读，不重新入账。
- 界面不放长的说明小字；三种语言、两档字号、深色模式下字不被切掉。
- 和 R03 都碰 `IngestNotifier.swift`，不要同时做。

## 输出

- 第 1 步：一份 `docs/evidence/` 记录。
- 第 2 步：代码和测试，`feat(ios-swift): …` 提交，正文写「导入余额和截图摘要计划 R02」。
- 同步：ADR 0024（灵动岛默认关）、通知说明（顺带改掉「灵动岛展开写得太肯定」那处）、`docs/product/screens.md` 加 S10、S11、L11（去掉「提议中」）、真机清单补一行、`STATUS.md`、`INDEX.md`。
- 本文件和计划里 R02 标「已完成」，写上提交号。
- 照 AGENTS.md 推到 `ios-swift`，推完就停。

## 停止条件

- 第 1 步验证结果是「反对」或「还不知道」：保留现有流程，写好 evidence，停下来把限制和调整办法交给用户确认（计划要退回提议中）。
- 做完：测试都有且通过，`check-local.sh` 过，文档已同步、已推。说完成时说清没查的：App 编译、卡片在真机上的样子（用户叫了才在手机上测，说「检查」才跑截图检查）。
- 停下来问用户：要动锁屏内容、要改短信等其他来源的提示、要在界面上加说明文字。
