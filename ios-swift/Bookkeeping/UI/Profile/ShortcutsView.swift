import SwiftUI

/// 「我的 › 快捷指令」：App 用到的三个快捷指令——自动记账、截图记账、更新汇率，一个一张卡片，都在这一页
/// （2027-01-03 用户定：以前用分段选择换着看，按钮和说明分在两个框里，换一段像换了个页面）。
/// TestFlight / App Store 装的点「添加」导入共享的快捷指令，下面一句添加后要做的；
/// 自己侧载的用不了共享链接（链接里的动作按 App 标识找 App），卡片里列出手动的步骤。内容和新手引导共用（`*SetupSections`）
struct ShortcutsView: View {
    var body: some View {
        List {
            AutoSetupSections()
            ScreenshotSetupSections()
            ExchangeRateSetupSections()
        }
        .listSectionSpacing(20)
        .compactListTop()
        .navigationTitle("快捷指令")
        .navigationBarTitleDisplayMode(.inline)
    }
}
