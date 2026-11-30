import SwiftUI
import UIKit
import BKModel

/// 一段时间的结余、支出（减去退款）、收入，所有币种换算成主要币种（首页和统计分开时，首页的本月合计、统计页的总览）。
/// 外币交易有实际扣款的用实际扣款，否则按当天的汇率；还没有汇率的币种不算进去，只有这时多一行小字。
///
/// 页面自己的玻璃按钮放在卡片右上角（`buttons`：首页是「+」和搜索，统计是时间段胶囊），排法照资产页卡包的正面（`WalletPocketFace`）：
/// 按钮离卡片上边、右边 `PocketGeometry.buttonMargin`；结余的大数在左上角，不写「结余」两个字（读屏会念），
/// 中心和按钮的中心在同一条水平线上，离左边和离上边一样远（上边按数字的顶端算）；
/// 最下面一行左边支出、右边收入，左右、下边也离边这么远，和大数之间空开一大段（卡片和卡包正面差不多高）。
/// 放进列表时不要系统的边距（`.listRowInsets(EdgeInsets())`），边距都在这里面。
struct ConvertedTotalsView<Buttons: View>: View {
    let total: MonthStats.ConvertedTotals?
    var expenseTitle: LocalizedStringKey = "支出"
    var incomeTitle: LocalizedStringKey = "收入"
    /// 右上角按钮的宽度加上和大数之间空开的：大数写在按钮左边，写不下时缩小
    let buttonsWidth: CGFloat
    /// 铺满卡片的宽度、44pt 高，按钮自己靠右排
    @ViewBuilder let buttons: Buttons

    var body: some View {
        let metrics = WalletPocketFace.figureMetrics()
        let margin = PocketGeometry.buttonMargin
        // 数字顶端离上边多远（也是离左边多远）：数字的中心对着按钮的中心，和卡包正面一样
        let inset = margin + GlassControls.size / 2 - metrics.capHeight / 2
        figures(inset: inset)
            .padding(.horizontal, inset)
            .padding(.top, max(0, inset - metrics.capInset))
            // 下边按最后一行字的基线算：减掉基线下面留的那一截
            .padding(.bottom, max(0, inset + UIFont.preferredFont(forTextStyle: .headline).descender))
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
            if let total {
                HStack(alignment: .top, spacing: 12) {
                    stat(expenseTitle, Fmt.money(total.expenseMinor, total.currency), alignment: .leading)
                    Spacer(minLength: 0)
                    stat(incomeTitle, Fmt.money(total.incomeMinor, total.currency), alignment: .trailing)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.top, TotalsSpacing.legend)
                if !total.unconverted.isEmpty {
                    Text(L("\(total.unconverted.map(\.localizedName).joined(separator: L("、")))没有汇率"))
                        .font(.footnote).foregroundStyle(.secondary).padding(.top, 8)
                }
            } else {
                // 还没算出来：占着一样的高度，算出来时卡片不跳
                stat("", " ", alignment: .leading).padding(.top, TotalsSpacing.legend).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// 支出、收入：标题在上、数在下，比卡包正面的「资产」「负债」大一号（标题 15pt、数 17pt 半粗）。
    /// 上下两行而不是写在一行：「本月支出 ¥…」「本月收入 ¥…」写一行放不下，会被缩小
    private func stat(_ title: LocalizedStringKey, _ value: String, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(verbatim: value).font(.headline).monospacedDigit()
        }
    }
}

/// `ConvertedTotalsView` 里几行字之间的距离（泛型类型里不能放静态存储属性，放在外面）
private enum TotalsSpacing {
    /// 支出、收入离大数多远：空开一大段，卡片高一些（和卡包正面一样，数在上、支出收入在下）。
    /// 支出、收入是两行字，空开的比一行字时少一些，卡片还是差不多高
    static let legend: CGFloat = 36
}
