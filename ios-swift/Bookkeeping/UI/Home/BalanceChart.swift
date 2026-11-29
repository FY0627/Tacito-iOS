import SwiftUI
import UIKit

/// 首页卡片里的柱状图：每根柱子是一段时间的结余，正数黑色（深色模式白色）在零线上面，负数灰色挂在零线下面。
/// 选中的那一根后面垫一层浅底、下面的字加粗；别的柱子不变淡（变淡的黑色看起来像灰色，和负数分不清）。
/// 点一根选中，再点一次取消（`onTap`）。`values` 还没算出来时只画零线，算出来后柱子长出来
struct BalanceChart: View {
    let bars: [ChartBar]
    let values: [Int64]?
    let selected: Int?
    let weekdayLabels: Bool
    let onTap: @MainActor (Int) -> Void
    @Environment(\.displayScale) private var displayScale

    static let plotHeight: CGFloat = 132
    private static let labelHeight: CGFloat = 18
    private static let labelGap: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            let count = max(1, bars.count)
            let columnWidth = proxy.size.width / CGFloat(count)
            let barWidth = min(28, max(4, columnWidth * 0.56))
            let scale = Scale(values: values ?? [])
            ZStack(alignment: .topLeading) {
                // 零线
                Rectangle()
                    .fill(Color(.separator))
                    .frame(width: proxy.size.width, height: 1 / displayScale)
                    .offset(y: scale.zeroY * Self.plotHeight)
                ForEach(Array(bars.enumerated()), id: \.element.id) { index, bar in
                    let value = values.flatMap { $0.indices.contains(index) ? $0[index] : nil } ?? 0
                    column(bar: bar, index: index, value: value, scale: scale, barWidth: barWidth)
                        .frame(width: columnWidth, height: Self.plotHeight + Self.labelGap + Self.labelHeight)
                        .offset(x: CGFloat(index) * columnWidth)
                }
            }
        }
        .frame(height: Self.plotHeight + Self.labelGap + Self.labelHeight)
        // 整张图画成一层交给 GPU（Metal）：左右翻时只是挪这一层，不用一根一根柱子重新合成
        .drawingGroup()
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: values)
    }

    private func column(bar: ChartBar, index: Int, value: Int64, scale: Scale, barWidth: CGFloat) -> some View {
        let isSelected = selected == index
        let height = scale.height(value) * Self.plotHeight
        let zero = scale.zeroY * Self.plotHeight
        return ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(.tertiarySystemFill))
                .padding(.horizontal, 2)
                .padding(.top, -6)
                .opacity(isSelected ? 1 : 0)
            RoundedRectangle(cornerRadius: min(4, barWidth / 2), style: .continuous)
                .fill(value >= 0 ? Color.primary : Color(.systemGray2))
                .frame(width: barWidth, height: height)
                .offset(y: value >= 0 ? zero - height : zero)
                .frame(maxHeight: .infinity, alignment: .top)
            Text(verbatim: bar.label(inWeek: weekdayLabels))
                .font(.caption2.weight(isSelected ? .bold : .regular))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(height: Self.labelHeight)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .animation(.easeOut(duration: 0.18), value: isSelected)
        .contentShape(Rectangle())
        .onTapGesture { onTap(index) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(bar.title)
        .accessibilityValue(values == nil ? "" : L("结余 \(Fmt.money(value, ExchangeRateStore.primaryCurrency))"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// 柱子多高：正数和负数分开按各自最大的那根排，零线放在它们中间按比例分的位置
    private struct Scale {
        let maxPositive: Double
        let maxNegative: Double

        init(values: [Int64]) {
            maxPositive = Double(values.filter { $0 > 0 }.max() ?? 0)
            maxNegative = Double(-(values.filter { $0 < 0 }.min() ?? 0))
        }

        private var total: Double { max(1, maxPositive + maxNegative) }

        /// 零线离顶上多远（占图高的比例）；全是 0 或没有数据时在底下
        var zeroY: CGFloat {
            if maxPositive + maxNegative == 0 { return 1 }
            return CGFloat(maxPositive / total)
        }

        /// 不是 0 的至少露出一点
        func height(_ value: Int64) -> CGFloat {
            guard value != 0 else { return 0 }
            return max(3 / BalanceChart.plotHeight, CGFloat(abs(Double(value)) / total))
        }
    }
}

