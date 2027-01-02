import SwiftUI

/// 「设置截图记账」（ADR 0021）：一个快捷指令「截屏 → 记录付款截图」，设到轻点背面。付完款敲两下背面就记上。
/// TestFlight / App Store 装的：共享的快捷指令「记录付款截图」点一下添加，再一句话说怎么设到轻点背面；
/// 自己侧载的用不了共享链接，照旧列出最少的手动步骤。
/// 从相册补记在「记一笔」里，不用设置
struct ScreenshotSetupGuideView: View {
    var body: some View {
        List { ScreenshotSetupSections() }
            .compactListTop()
            .navigationTitle("设置截图记账")
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// 「设置截图记账」的内容：「我的」里的设置页和新手引导共用
struct ScreenshotSetupSections: View {
    /// 新手引导的大标题已经是「截图记账」，卡片上不再写一遍
    var titled = true
    @Environment(\.openURL) private var openURL

    var body: some View {
        let symbol = titled ? "text.viewfinder" : nil
        if SharedShortcuts.available {
            SetupCard(titled ? "截图记账" : "添加快捷指令", symbol: symbol, button: "添加") {
                openURL(SharedShortcuts.paymentScreenshot)
            } content: {
                Text(Self.sharedLine)
            }
        } else {
            SetupCard("截图记账", symbol: symbol, button: "打开快捷指令") {
                if let url = URL(string: "shortcuts://") { openURL(url) }
            } content: {
                SetupSteps(steps: Self.steps)
            }
        }
    }

    static let sharedLine: LocalizedStringKey = "在 **设置 › 辅助功能 › 触控 › 轻点背面 › 轻点两下** 里选 **记录付款截图**。"

    static let steps: [LocalizedStringKey] = [
        "在快捷指令里点 **+** 新建一个快捷指令，添加 **截屏**，再添加 **记录付款截图**，截图选上一步的 **截屏**。",
        "打开 **设置 › 辅助功能 › 触控 › 轻点背面**，选 **轻点两下**，再选刚才的快捷指令。",
        "付完款停在付款成功或账单详情页，敲两下手机背面。以前的截图在 **记一笔 › 从相册选截图** 里补记。",
    ]
}
