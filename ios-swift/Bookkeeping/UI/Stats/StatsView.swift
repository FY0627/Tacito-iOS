import SwiftUI
import UIKit
import BKModel

/// 首页和统计分开时的统计页（「开发与调试」里的「首页和统计分开」，`HomeLayout`）。和合成之前的统计一样，只是：
/// - 不分账户：看一个账户的收支在资产页的卡片详情里（交易记录换成分类统计），这里永远是全部账户，所有币种换算成「我的」里选的主要币种；
/// - 没有顶部一行：左上角不写「统计」，合计上面不写「本周 · 合计（人民币）」。选时间段的玻璃胶囊放进支出卡片的右上角
///   （全部、本周、本月、上月、今年、自定义，和卡片详情的时间段胶囊一样），卡片的边距照资产页的卡包（`ConvertedTotalsView`）。
///   默认本周（本月的首页上有），记住上次选的，退出 App 再进来不用重选。
/// 卡片下面是支出和收入按分类排（哪一类花得最多，点进去看小类和每一笔，`CategoryStatsView`）。
/// 转帐（自己的账户之间、还信用卡、存取现金）不算在收支里；退款从它所在的分类里减掉。
struct StatsView: View {
    private struct LoadKey: Equatable {
        let period: RecordPeriod
        let revision: Int
    }

    @Environment(LedgerStore.self) private var store
    @AppStorage("stats.period") private var period = RecordPeriod.thisWeek
    @State private var choosingCustom = false
    @State private var stats: MonthStats?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    // 时间段胶囊写在卡片里，什么都没记的时间段也要有卡片（不然换不了时间段）
                    ConvertedTotalsView(
                        total: stats?.converted,
                        buttonsWidth: GlassControls.pillWidth(title: period.title) + 12
                    ) {
                        TitleBar(title: "", menus: [.init(title: period.title) { periodMenu() }])
                    }
                    .listRowInsets(EdgeInsets())
                }
                if let stats {
                    if stats.currencies.isEmpty {
                        empty
                    } else if let total = stats.converted {
                        categorySections(total)
                    }
                }
            }
            .listStyle(.insetGrouped)
            // 卡片离状态栏和资产页的卡包一样近（`PocketGeometry.topGap`）：默认空着的分组标题有三十多点高
            .contentMargins(.top, PocketGeometry.topGap, for: .scrollContent)
            .environment(\.defaultMinListHeaderHeight, 14)
            .navigationTitle("统计")
            // 系统导航栏藏起来（和首页一样）；改成小标题，往下拉、点状态栏回到顶部时不多出大标题那一截
            .navigationBarTitleDisplayMode(.inline)
            .toolbarVisibility(.hidden, for: .navigationBar)
            // 分类明细按值推进；分类明细里点一笔是弹出的流水详情面板（见 CategoryStatsView）
            .navigationDestination(for: CategoryStatsRoute.self) { route in CategoryStatsView(route: route) }
            .sheet(isPresented: $choosingCustom) {
                CustomPeriodSheet(initial: period.customDates) { period = $0 }
            }
            .task(id: LoadKey(period: period, revision: store.revision)) {
                let range = period.range()
                stats = await store.stats(from: range.from, to: range.to, converted: true)
            }
        }
    }

    /// 时间段胶囊的菜单：常用时间段，另起一组「自定义…」（选中时写自定义的日期）
    private func periodMenu() -> [UIMenuElement] {
        let presets: [UIMenuElement] = RecordPeriod.presets.map { option in
            UIAction(title: option.title, state: option == period ? .on : .off) { _ in period = option }
        }
        let custom = UIAction(title: period.isCustom ? period.title : L("自定义…"), state: period.isCustom ? .on : .off) { _ in
            choosingCustom = true
        }
        return presets + [UIMenu(options: .displayInline, children: [custom])]
    }

    private var empty: some View {
        Section {
            // 不要卡片底：只有图标和一行字，选好的时间段直接写进这行字
            ContentUnavailableView("\(period.title)还没有记录", systemImage: "chart.bar")
                .listRowBackground(Color.clear)
        }
    }

    /// 支出、收入按分类排（点进去的每一笔不限币种：金额是换算成主要币种的）
    @ViewBuilder
    private func categorySections(_ total: MonthStats.ConvertedTotals) -> some View {
        if !total.expenseCategories.isEmpty {
            Section("支出分类") {
                categoryRows(total.expenseCategories, type: .expense, currency: total.currency)
            }
        }
        if !total.incomeCategories.isEmpty {
            Section("收入分类") {
                categoryRows(total.incomeCategories, type: .income, currency: total.currency)
            }
        }
    }

    /// 占比在这一组分类之间分，加起来 100%（`CategoryTotal.percentages`）
    private func categoryRows(_ totals: [MonthStats.CategoryTotal], type: EntryType, currency: CurrencyCode) -> some View {
        let range = period.range()
        let maxAmount = max(1, totals.map(\.amountMinor).max() ?? 1)
        let percents = Dictionary(
            zip(totals.map(\.id), MonthStats.CategoryTotal.percentages(totals)), uniquingKeysWith: { first, _ in first }
        )
        return ForEach(totals) { item in
            NavigationLink(value: CategoryStatsRoute(
                item: item, type: type, currency: currency, onlyCurrency: false, accountID: nil,
                from: range.from, to: range.to
            )) {
                CategoryTotalRow(item: item, currency: currency, maxAmount: maxAmount, percent: percents[item.id] ?? nil)
            }
        }
    }
}
