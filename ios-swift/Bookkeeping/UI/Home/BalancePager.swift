import SwiftUI
import UIKit
import BKModel

/// 算好的每段时间每根柱子的结余，首页一直留着：翻回看过的那段时马上画出来，不用等查询。
/// 不是 `@Observable`：每一页自己拿着自己的数，这里只是缓存，改了它不重画首页
@MainActor
final class BalanceCache {
    struct Entry {
        var values: [Int64]
        var revision: Int
        var currency: String
    }

    private var entries: [HomePeriod: Entry] = [:]

    /// 有就给（数据变了也先给旧的，查到新的再换）
    func values(_ period: HomePeriod) -> [Int64]? {
        entries[period]?.values
    }

    func isFresh(_ period: HomePeriod, revision: Int, currency: String) -> Bool {
        guard let entry = entries[period] else { return false }
        return entry.revision == revision && entry.currency == currency
    }

    /// 一次查出这段时间每天的结余，再按柱子加起来
    func load(_ period: HomePeriod, store: LedgerStore, revision: Int, currency: String) async -> [Int64]? {
        if isFresh(period, revision: revision, currency: currency) { return entries[period]?.values }
        let bars = period.bars()
        guard let first = bars.first, let last = bars.last else { return nil }
        let days = await store.dailyBalances(from: first.from, to: last.to)
        guard !Task.isCancelled else { return nil }
        var values = Array(repeating: Int64(0), count: bars.count)
        for (day, balance) in days {
            if let index = bars.firstIndex(where: { day >= $0.from && day < $0.to }) { values[index] += balance }
        }
        if entries.count >= 64 { entries.removeAll() }
        entries[period] = Entry(values: values, revision: revision, currency: currency)
        return values
    }
}

/// 首页的结余卡片，左右翻上一段 / 下一段。
/// 翻页用系统的分页滚动（`ScrollView` + `.paging`）：跟手、松手的减速和回弹都是系统做的，翻的时候首页不重新计算；
/// 停稳了才把翻到的那一段交给首页（标题、下面的流水跟着换）。每一页只在快翻到时才建（`LazyHStack`），
/// 一页算好后顺手把它前后各两页也算好放进 `BalanceCache`，翻过去时已经有数，不会滑进来一页空的再长出柱子。
/// 滑的途中两页跟着离中间的远近一起变淡、缩小一点点（`scrollTransition`），两页之间是连着的；
/// 到了最早、最新的那一段再往外拉也有系统的回弹。卡片的高度量一次定下来，滑的时候列表不重新排这一格
struct BalancePager: View {
    @Binding var period: HomePeriod
    @Binding var selection: Int?
    let oldest: Date?
    let revision: Int
    let currency: String
    let cache: BalanceCache

    /// 正在看的这一页（翻的途中就变），停稳后才写回 `period`
    @State private var position: HomePeriod?
    /// 一页有多高（每页一样高）。定下来以后滑的时候这一格的高度不变
    @State private var pageHeight: CGFloat?

    init(period: Binding<HomePeriod>, selection: Binding<Int?>, oldest: Date?, revision: Int, currency: String, cache: BalanceCache) {
        _period = period
        _selection = selection
        self.oldest = oldest
        self.revision = revision
        self.currency = currency
        self.cache = cache
        _position = State(initialValue: period.wrappedValue)
    }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(period.pages(oldest: oldest), id: \.self) { page in
                    BalancePage(
                        period: page, selected: page == period ? selection : nil,
                        revision: revision, currency: currency, cache: cache
                    ) { index in
                        guard page == period else { return }
                        selection = selection == index ? nil : index
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        if pageHeight.map({ abs($0 - height) > 0.5 }) ?? true { pageHeight = height }
                    }
                    .containerRelativeFrame(.horizontal)
                    // 跟着手指连续变：离中间越远越淡、越小（只改透明度和缩放，GPU 做，不重新排版）
                    .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                        content
                            .opacity(1 - min(1, abs(phase.value)) * 0.55)
                            .scaleEffect(1 - min(1, abs(phase.value)) * 0.06)
                    }
                }
            }
            .scrollTargetLayout()
        }
        .frame(height: pageHeight)
        .scrollTargetBehavior(.paging)
        .scrollBounceBehavior(.always, axes: .horizontal)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $position)
        .onScrollPhaseChange { _, phase in
            guard phase == .idle, let position, position != period else { return }
            selection = nil
            period = position
            UISelectionFeedbackGenerator().selectionChanged()
        }
        // 从菜单换了时间段、查到了最早一笔：直接停到正在看的这一段
        .onChange(of: period) { _, period in
            if position != period { position = period }
        }
        .onChange(of: oldest) { _, _ in
            if position != period { position = period }
        }
    }
}

/// 卡片的一页：左上「结余」、右上这段时间是哪几天（选了柱子时是那根柱子的），下面是结余和柱状图
private struct BalancePage: View {
    let period: HomePeriod
    let selected: Int?
    let revision: Int
    let currency: String
    let cache: BalanceCache
    let onTap: @MainActor (Int) -> Void

    @Environment(LedgerStore.self) private var store
    @State private var values: [Int64]?

    private struct LoadKey: Equatable {
        let revision: Int
        let currency: String
    }

    init(
        period: HomePeriod, selected: Int?, revision: Int, currency: String, cache: BalanceCache,
        onTap: @escaping @MainActor (Int) -> Void
    ) {
        self.period = period
        self.selected = selected
        self.revision = revision
        self.currency = currency
        self.cache = cache
        self.onTap = onTap
        // 翻到看过的、或者已经提前算好的那一页时马上有数
        _values = State(initialValue: cache.values(period))
    }

    var body: some View {
        let bars = period.bars()
        let shown = values?.count == bars.count ? values : nil
        let index = selected.flatMap { bars.indices.contains($0) ? $0 : nil }
        let figure: Int64? = shown.map { values in index.map { values[$0] } ?? values.reduce(0, +) }
        let caption = index.map { bars[$0].title } ?? (period.detail == period.title ? "" : period.detail)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text("结余")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(verbatim: caption)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                // 还没算出来时先空着（不画灰块，免得滑进来时一闪）；选柱子时数字滚动着换
                Text(Fmt.money(figure ?? 0, CurrencyCode(currency)))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(figure ?? 0)))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .opacity(figure == nil ? 0 : 1)
                    .animation(.snappy, value: index)
            }
            .accessibilityElement(children: .combine)
            BalanceChart(bars: bars, values: shown, selected: index, weekdayLabels: period.labelsAreWeekdays, onTap: onTap)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .task(id: LoadKey(revision: revision, currency: currency)) {
            if let loaded = await cache.load(period, store: store, revision: revision, currency: currency), loaded != values {
                if values == nil {
                    // 第一次有数：淡入，柱子不从零长出来
                    withAnimation(.easeOut(duration: 0.18)) { values = loaded }
                } else {
                    // 数据变了：柱子平滑地变到新高度
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { values = loaded }
                }
            }
            // 前后各两页先算好，翻过去时不用等
            var older = period, newer = period
            for _ in 0..<2 {
                guard !Task.isCancelled else { return }
                if let next = older.older(oldest: Date.distantPast) {
                    older = next
                    _ = await cache.load(next, store: store, revision: revision, currency: currency)
                }
                if let next = newer.newer() {
                    newer = next
                    _ = await cache.load(next, store: store, revision: revision, currency: currency)
                }
            }
        }
    }
}
