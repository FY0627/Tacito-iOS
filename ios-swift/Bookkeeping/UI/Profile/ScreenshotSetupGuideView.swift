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
    /// 「我的 › 快捷指令」把第一组拆出来，自己包一层带分段选择的分组（`SetupPart`）
    var part: SetupPart = .all
    @Environment(\.openURL) private var openURL

    var body: some View {
        switch part {
        case .all:
            Section { firstRows }
            rest
        case .firstRows: firstRows
        case .rest: rest
        }
    }

    @ViewBuilder private var firstRows: some View {
        if SharedShortcuts.available {
            Button("添加快捷指令", systemImage: "plus.square.on.square") { openURL(SharedShortcuts.paymentScreenshot) }
        } else {
            Button("打开快捷指令", systemImage: "arrow.up.forward.app") {
                if let url = URL(string: "shortcuts://") { openURL(url) }
            }
        }
    }

    @ViewBuilder private var rest: some View {
        if SharedShortcuts.available {
            Section {
                Text(Self.sharedLine)
            }
        } else {
            Section {
                ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                    StepRow(number: index + 1, text: step)
                }
            } header: {
                Text("3 步完成")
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
