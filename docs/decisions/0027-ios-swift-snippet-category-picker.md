# 0027 iOS Swift 版：摘要卡片上选分类（和灵动岛对比）

- 状态：旧版已放弃（2026-11-14）。主动截图不再使用卡片的决定被[截图摘要卡片 R01–R07](../plans/screenshot-summary-card.md)取代，新版已采纳（2026-12-22）。c0257a3 做出来给用户对比，用户试了觉得难用，代码已删掉，留在 [ADR 0024](0024-ios-swift-dynamic-island-category-picker.md) 的灵动岛
- 日期：2026-11-14

- why：旧版分类翻页和两个退出按钮操作繁琐。新版要让用户留在付款页直接选常用分类。
- reject：不恢复后台输入弹卡片，也不恢复同时显示两种提示。
- revisit when：R01 验证系统不展示、无法选分类、丢失原文字输出或离开付款页时，再审核方案。

## 旧版背景与结论（2026-11）

灵动岛上选分类（ADR 0024）有两件事 App 管不了：App 不在前台时新开启的岛，系统有时自己先展开几秒；系统展开的、提醒展开的，几秒后不管有没有在点都会收回。
用户想要「截完图直接弹出有分类的那种，不要收起来」，并指定用 Apple 的摘要卡片（[HIG：摘要卡片](https://developer.apple.com/cn/design/human-interface-guidelines/snippets)）。

摘要卡片是用户经快捷指令、Siri、聚焦运行动作时，系统在屏幕上方弹出的紧凑视图，分确认和结果两种。iOS 26 起可以交互：卡片上的按钮运行 App 的动作，
系统接着重新运行卡片的 `SnippetIntent` 换上新的样子；卡片一直在，用户点了才收起（[Displaying static and interactive snippets](https://developer.apple.com/documentation/appintents/displaying-static-and-interactive-snippets)）。

## 决定

**开关**（「我的 › 自动记账」，记账结果选「全部」时出现）：「灵动岛选分类」（只在有灵动岛的手机上出现，默认开）和「摘要卡片选分类」（默认关）只开一个，
打开一个另一个自动关；都关时在通知上选（ADR 0020）。关掉灵动岛时岛上正在选的也收起，留在待分类。

**怎么弹**：记账动作（「记录银行动账通知」「记录付款截图」）记上没分类的支出或收入（和灵动岛同样的条件，`LiveCategoryActivity.eligible`），
这一笔不发记账结果通知，动作返回前用 `requestConfirmation(actionName:dialog:showDialogAsPrompt:snippetIntent:)` 弹卡片。
结果卡片（`.result(snippetIntent:)`）要求动作的返回类型固定带卡片，不能只在开关打开时弹，所以用确认卡片：开关关着时动作和以前完全一样，返回值也不变。
确认卡片下面是系统的两个按钮，写成「完成」「稍后」；没选分类时两个一样，这一笔留在待分类。

**卡片上**（`Bookkeeping/UI/Snippet/CategorySnippetView.swift`）：顶上第 1 页商户、账户和金额，第 2、3 页返回和标题；下面和灵动岛一样的三页按钮（`LiveCategoryPicker`），
一行 5 个，分类是主题色的圆，「全部」「更多」是灰色的圆；每页都占两行高，换页时卡片不变高。底是系统给的，跟着浅色、深色。
点分类马上写进账本（`PickSnippetCategoryIntent`），卡片上换成选中的分类；换页（`ShowSnippetPageIntent`）只改内存里的页。
卡片在的时候系统让 App 留在后台、内存不清，所以页和选中的分类放在内存里（`CategorySnippetStore`）；万一没有了，按账本重新算第 1 页。

**几笔、没弹出来**：一次记了几笔要选的，一张一张弹；点「稍后」后面的不再弹，留在待分类。
`requestConfirmation` 不到 1 秒就返回错误时当作没弹出来（人点不了这么快），这一笔和后面的照常发记账结果通知。
「开发与调试 › 摘要卡片」写上次的结果（完成、稍后、没弹出来和错误）。

## 放弃

用户在真机上试了说「好难用」，要回到灵动岛：新开启的岛先放提醒、之后长按选（ADR 0024「开启时先放提醒」）。
摘要卡片的代码、开关、`package-ipa.sh` 的检查和翻译都删掉；`IngestNotifier.post` 回到不返回值。下面是当时还没验证的。

## 当时还不知道

- 自动化（信息、App 通知触发、锁屏时）里能不能弹，还是只有轻点背面这种用户自己运行的快捷指令能弹；
- 卡片在的时候快捷指令一直在运行，屏幕上会不会一直有快捷指令的运行标志；
- 卡片上的按钮在 App 被系统挂起后还有没有反应。

## 影响

- 新文件：`Bookkeeping/App/CategorySnippet.swift`（弹卡片、`CategorySnippetStore`）、`Bookkeeping/Intents/CategorySnippetIntent.swift`（卡片和两个按钮的动作）、
  `Bookkeeping/UI/Snippet/CategorySnippetView.swift`；`IngestNotifier.post` 返回要在卡片上选的几笔，`IngestNotifier.send` 拆出来发一笔的通知。
- `package-ipa.sh` 检查三个动作在 App Intents 元数据里。
- 对比完留下一种：用户选了灵动岛，这份的代码已删掉。

## 修订（2026-12-21）

用户认可[新设计稿](../product/screenshot-summary-card.md)，后来确认改用系统「取消」「完成」的确认型卡片。原先点选即写入、完成只收起的做法被 R03 取代。原因是要允许反复改选。仅主动付款截图可出卡片，后台不弹。真实截图先入账，选分类只改变本次选择，完成才在同一事务核对流水、来源和分类并写回，取消或未选不写。写入抛错可重试，不重复入账。

2026-12-22 用户认可交互，指定在模拟器验收。[验证记录](../evidence/2026-12-21-probe-screenshot-summary-card.md)区分用户侧载截图和模拟器快捷指令。确认请求报错仍用一秒分界，极快关闭可能误判为未展示，系统较晚报错可能漏发普通通知。失败时不再尝试另一种特殊提示。
