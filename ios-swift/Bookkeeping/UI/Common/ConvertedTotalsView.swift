import SwiftUI
import UIKit
import BKModel

/// 一段时间的结余、支出（减去退款）、收入，所有币种换算成主要币种（首页和统计分开时，首页的本月合计、统计页的总览）。
/// 外币交易有实际扣款的用实际扣款，否则按当天的汇率；还没有汇率的币种不算进去，只有这时多一行小字。
///
/// 和资产页卡包的正面（`WalletPocketFace`）一个样子：
/// - 页面自己的玻璃按钮在右上角（`buttons`：首页是「+」和搜索，统计是时间段胶囊），离卡片上边、右边 `PocketGeometry.buttonMargin`；
/// - 结余的大数在左上角，不写「结余」两个字（读屏会念），中心和按钮的中心在同一条水平线上，离左边和离上边一样远（上边按数字的顶端算）；
/// - 下面是一整条「支出 + 收入」（`BalanceBar`：主题色是支出，淡的主题色是收入），条下面左边「● 支出 ¥…」、右边「● 收入 ¥…」
///   （`BalanceLegendItem`，和卡包正面的资产、负债同样大），左右、下边也离边这么远；大数和条之间空开一大段。
/// 放进列表时不要系统的边距（`.listRowInsets(EdgeInsets())`），边距都在这里面。
struct ConvertedTotalsView<Buttons: View>: View {
    let total: MonthStats.ConvertedTotals?
    /// 右上角按钮的宽度加上和大数之间空开的：大数写在按钮左边，写不下时缩小
    let buttonsWidth: CGFloat
    /// 铺满卡片的宽度、44pt 高，按钮自己靠右排
    @ViewBuilder let buttons: Buttons

    @AppStorage(ThemeColor.key) private var themeColor = ThemeColor.defaultValue

    var body: some View {
        let metrics = WalletPocketFace.figureMetrics()
        let margin = PocketGeometry.buttonMargin
        // 数字顶端离上边多远（也是离左边多远）：数字的中心对着按钮的中心，和卡包正面一样
        let inset = margin + GlassControls.size / 2 - metrics.capHeight / 2
        figures(inset: inset)
            .padding(.horizontal, inset)
            .padding(.top, max(0, inset - metrics.capInset))
            // 下边按最后一行字的基线算：减掉基线下面留的那一截
            .padding(.bottom, max(0, inset + UIFont.preferredFont(forTextStyle: .subheadline).descender))
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .overlay(alignment: .top) {
                buttons
                    .frame(height: GlassControls.size)
                    .padding(.horizontal, margin)
                    .padding(.top, margin)
            }
    }

    private func figures(inset: CGFloat) -> some View {
        // 按钮离右边 `buttonMargin`，这一列离右边 `inset`：大数写到按钮左边为止
        let besideButtons = max(0, buttonsWidth + PocketGeometry.buttonMargin - inset)
        let tint = ThemeColor.color(stored: themeColor)
        let expense = total.map { Fmt.money($0.expenseMinor, $0.currency) } ?? "—"
        let income = total.map { Fmt.money($0.incomeMinor, $0.currency) } ?? "—"
        return VStack(alignment: .leading, spacing: 0) {
            Group {
                if let total {
                    let balance = Fmt.money(total.balanceMinor, total.currency)
                    Text(balance).accessibilityLabel(L("结余 \(balance)"))
                } else {
                    Text("—").foregroundStyle(.secondary)
                }
            }
            .font(.system(.largeTitle, design: .rounded).weight(.bold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.trailing, besideButtons)
            // 还没算出来时是一条灰色的空条、两个「—」，算出来时卡片不跳
            BalanceBar(assets: total?.expenseMinor ?? 0, liabilities: total?.incomeMinor ?? 0, tint: tint)
                .accessibilityHidden(true)
                .padding(.top, TotalsSpacing.bar)
            // 一行放不下就分成两行：英文、大号字下金额上 10 万时，缩到 0.7 倍还放不下，被截成「¥10,30…」
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    BalanceLegendItem(title: "支出", value: expense, color: tint)
                    Spacer(minLength: 0)
                    BalanceLegendItem(title: "收入", value: income, color: tint.opacity(BalanceBar.liabilityOpacity))
                }
                VStack(alignment: .leading, spacing: 4) {
                    BalanceLegendItem(title: "支出", value: expense, color: tint)
                    BalanceLegendItem(title: "收入", value: income, color: tint.opacity(BalanceBar.liabilityOpacity))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.top, 8)
            if let total, !total.unconverted.isEmpty {
                Text(L("\(total.unconverted.map(\.localizedName).joined(separator: L("、")))没有汇率"))
                    .font(.footnote).foregroundStyle(.secondary).padding(.top, 8)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// `ConvertedTotalsView` 里的距离（泛型类型里不能放静态存储属性，放在外面）
private enum TotalsSpacing {
    /// 支出、收入的条离大数多远：空开一大段，卡片高一些（和卡包正面一样，数在上、条在下）
    static let bar: CGFloat = 40
}
