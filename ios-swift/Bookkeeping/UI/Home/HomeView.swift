import SwiftUI
import UIKit
import BKModel

/// 首页（原来的首页和统计合成一页）：上面一张结余卡片 + 柱状图，下面是这段时间全部账户的流水（按日期分组，分页加载）。
/// 分组列表，不做下拉刷新（数据变了会自动更新）。
///
/// 左上角的大标题是按什么看（周 / 月 / 季度 / 年 / 自定义，点开换），不分账户：全部账户换算成主要币种；具体哪几天写在卡片右上角。
/// 卡片只写一个数：这段时间的结余（选了柱子时是那根柱子的）。每根柱子是一小段的结余：周看每天，月看每周，季度看每月，年看每季度；
/// 正数黑色，负数灰色挂在零线下面（`BalanceChart`）。
/// 在卡片上左右滑翻上一段 / 下一段（UIKit 的分页滚动，和主屏幕翻页一样，`BalancePager`），翻到现在和最早一笔流水为止。
/// 下面的流水跟着卡片走：翻到哪一段列哪一段的；选中一根柱子时先列那一段的支出分类、收入分类（点进去看小类和每一笔，`CategoryStatsView`），
/// 再列那一段的流水。点一根柱子选中（不震），再点一次取消。
/// 一笔钱只占一行：转帐两边合成一行，合成的一单只占一行，手续费写在那一笔下面；失败、冻结的不在首页（在卡片详情里）。
///
/// 顶部一行（`HomeTopBar`）和资产页一样：左边大标题（时间段），右边「记一笔」和搜索两个圆形玻璃按钮（不用系统导航栏，系统的大标题和按钮不在同一行）。
/// 点搜索按钮展开搜索框，标题的位置变成「全部 / 支出 / 收入 / 转帐」的下拉按钮（不用打字也按它筛选，收起搜索回到全部）。
/// 搜索不管卡片上是哪一段，在全部流水里查；展开搜索时卡片和这段时间的流水收起来，只列搜索结果（还没打字时列全部流水）；
/// 可以按备注、交易对方、分类、金额、卡号尾号、银行查流水，只写整数的金额找差不多的（记不清几毛几分、大概多少）。
/// 查过的条件记住结果，来回切换类型不重新查；数据变了才重新查。
/// 按天分组，每一笔只写时间（日期在分组标题上），完整时间在流水详情里。
/// 一行流水左滑露出「编辑」「删除」（`RecordSwipe.swift`，删除要先确认），流水详情里也能改、能删。
/// 点一笔弹出流水详情面板，和资产页卡片详情里点一笔一样（`RecordDetailSheet`），编辑也一样从详情里再弹出；
/// 待分类的（标题旁标着「待分类」）弹出的是选分类（`RecordSheet`）。
struct HomeView: View {
    let openPending: () -> Void
    @Environment(LedgerStore.self) private var store
    @State private var query = ""
    @State private var scope: SearchScope = .all
    @State private var results: [RecordRow] = []
    @State private var resultsHaveMore = false
    /// 已经查过的条件：结果对应这些条件时才显示「没有结果」
    @State private var searched: SearchKey?
    /// 查过的条件和结果（含翻到的页）；数据变了（`revision` 不同）的丢掉
    @State private var cache: [SearchKey: SearchPage] = [:]
    @State private var loadingMore = false
    @State private var adding = false
    /// 点开的那一笔：弹出流水详情（待分类的是选分类）
    @State private var opened: RecordRow?
    /// 列表滚到了顶部那一行下面：显示磨砂背景
    @State private var scrolledUnderBar = false
    @State private var swipe = RecordSwipeState()
    /// 每天的支出（换算成主要币种），写在首页每天的分组标题右边；搜索结果不写（那是当天全部的，不是搜到的）
    @State private var dayExpenses: [Date: Int64] = [:]
    /// 搜索框展开着
    @State private var searching = false
    /// 卡片下面列的流水：这段时间（选了柱子时是那根柱子的）
    @State private var feed: FeedPage?
    /// 每段时间查过的流水（含翻到的页），翻回去马上有；数据变了的丢掉
    @State private var feedCache: [FeedKey: FeedPage] = [:]
    @State private var feedLoadingMore = false
    @AppStorage(ExchangeRateStore.primaryKey) private var primaryCurrency = CurrencyCode.cny.rawValue

    // MARK: 结余卡片的状态

    /// 正在看的时间段；只记住是周、月、季度、年还是自定义（`HomePeriod.restored`）
    @State private var period = HomePeriod.restored()
    /// 选中的柱子
    @State private var selection: Int?
    @State private var choosingCustom = false
    /// 每段时间算好的每根柱子的结余，翻回看过的那段时马上有数
    @State private var balances = BalanceCache()
    @State private var categories: CategoryPage?
    /// 最早一笔流水：往前翻到这里为止
    @State private var oldest: Date?

    enum SearchScope: Hashable, CaseIterable {
        case all, expense, income, transfer

        var title: String { entryType?.displayName.loc ?? L("全部") }

        /// 搜索没有结果、又没打字时（只选了类型）
        var emptyTitle: LocalizedStringKey {
            switch self {
            case .all: "还没有流水"
            case .expense: "没有支出"
            case .income: "没有收入"
            case .transfer: "没有转帐"
            }
        }

        var entryType: EntryType? {
            switch self {
            case .all: nil
            case .expense: .expense
            case .income: .income
            case .transfer: .transfer
            }
        }
    }

    struct SearchKey: Hashable {
        var text: String
        var scope: SearchScope
        /// 数据变了（删除、修改、新流水）重新查
        var revision: Int
    }

    struct SearchPage {
        var rows: [RecordRow]
        var hasMore: Bool
    }

    struct CategoryKey: Equatable {
        var from: Date
        var to: Date
        var revision: Int
        var currency: String
    }

    struct CategoryPage {
        var key: CategoryKey
        var expense: [MonthStats.CategoryTotal]
        var income: [MonthStats.CategoryTotal]
    }

    /// 卡片下面列哪段时间的流水
    struct FeedKey: Hashable {
        var from: Date
        var to: Date
        /// 数据变了（删除、修改、新流水）重新查
        var revision: Int
    }

    struct FeedPage {
        var key: FeedKey
        var rows: [RecordRow]
        var hasMore: Bool
    }

    /// 每天的支出按这些重新算：换了时间段、数据变了、换了主要币种
    struct DayExpensesKey: Equatable {
        var from: Date
        var to: Date
        var revision: Int
        var currency: String
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// 打了字，或者选了支出 / 收入 / 转帐（只有搜索展开时能选，收起时回到全部）
    private var filtering: Bool { !trimmedQuery.isEmpty || scope != .all }

    var body: some View {
        NavigationStack {
            List {
                // 展开搜索：卡片和这段时间的流水收起来，只列搜索结果
                if searching || filtering {
                    searchResults
                } else {
                    periodFeed
                }
            }
            .listStyle(.insetGrouped)
            // 结余卡片离上面那一排按钮和流水详情里一样近（`RecordDetailView`）：默认空着的分组标题有三十多点高
            .contentMargins(.top, 6, for: .scrollContent)
            .environment(\.defaultMinListHeaderHeight, 14)
            .scrollDismissesKeyboard(.immediately)
            .trackingScrollUnderTopBar($scrolledUnderBar)
            .navigationTitle(period.title)
            // 系统导航栏藏起来了，但默认的大标题模式仍在：往下拉时列表先停在「大标题展开」的位置再弹回，
            // 点状态栏回到顶部时列表停在大标题展开的位置（多出一截空白）。改成小标题就没有这一截
            .navigationBarTitleDisplayMode(.inline)
            .toolbarVisibility(.hidden, for: .navigationBar)
            // 顶部一行固定在上面，列表从它下面滚过时垫一层磨砂背景（搜索展开时也一直在）。
            // 和资产页的标题行一样高、一样的位置：44pt 高，离状态栏 2pt
            .safeAreaBar(edge: .top) {
                HomeTopBar(query: $query, scope: $scope, searching: $searching, title: period.title, periodMenu: { periodMenu() }, add: { adding = true })
                    .frame(height: HomeTopBarView.height)
                    .padding(.horizontal, AppLayout.cardInset)
                    .padding(.top, 2)
                    .padding(.bottom, AppLayout.topBarBottom)
                    .background { TopBarBackdrop(visible: scrolledUnderBar) }
            }
            .sheet(isPresented: $adding) { AddRecordView() }
            .sheet(item: $opened) { row in RecordSheet(row: row) }
            .sheet(isPresented: $choosingCustom) {
                CustomPeriodSheet(initial: customDates) { picked in
                    if case .custom(let from, let to) = picked { select(.custom(from: from, to: to)) }
                }
            }
            // 分类明细按值推进；分类明细里点一笔是弹出的流水详情面板（见 CategoryStatsView）
            .navigationDestination(for: CategoryStatsRoute.self) { route in CategoryStatsView(route: route) }
            .recordSwipeHost($swipe)
            .onChange(of: period) { _, period in
                UserDefaults.standard.set(period.storageValue, forKey: HomePeriod.storageKey)
            }
            .task(id: categoryKey) { await loadCategories(categoryKey) }
            .task(id: store.revision) { oldest = await store.oldestRecordDate() }
            .task(id: SearchKey(text: trimmedQuery, scope: scope, revision: store.revision)) {
                await search(SearchKey(text: trimmedQuery, scope: scope, revision: store.revision))
            }
            .task(id: feedKey) { await loadFeed(feedKey) }
            .task(id: dayExpensesKey) {
                let key = dayExpensesKey
                dayExpenses = await store.dailyExpenses(from: key.from, to: key.to)
            }
        }
    }

    // MARK: 流水

    @ViewBuilder
    private var periodFeed: some View {
        Section {
            // 不留系统的边距：左右翻时整页滑到卡片边上，边距在每一页里面
            BalancePager(
                period: $period, selection: $selection, oldest: oldest,
                revision: store.revision, currency: primaryCurrency, cache: balances
            )
            .listRowInsets(EdgeInsets())
        }
        if store.pendingCount + store.uncategorizedCount + store.screenshotCount > 0 {
            Section { pendingBanner }
        }
        if let index = selectedIndex {
            categorySections(bars[index])
        }
        // 换了时间段、还没查出来时先留着上一段的（一般一下就有），不闪一下空白或「没有流水」
        if let feed {
            if feed.rows.isEmpty {
                Section {} header: { Text("没有流水") }
            } else {
                ForEach(RecordDay.group(feed.rows), id: \.day) { group in
                    Section {
                        ForEach(group.rows) { row in
                            recordLink(row)
                                .onAppear {
                                    if row.id == feed.rows.last?.id { Task { await loadMoreFeed() } }
                                }
                        }
                    } header: {
                        dayHeader(group)
                    }
                }
                if feed.hasMore {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
        }
    }

    /// 卡片下面这段时间：选了柱子时是那根柱子的，否则是卡片上这一段
    private var feedKey: FeedKey {
        if let index = selectedIndex {
            return FeedKey(from: bars[index].from, to: bars[index].to, revision: store.revision)
        }
        let r = period.range()
        return FeedKey(from: r.from, to: r.to, revision: store.revision)
    }

    /// 首页的看法（已入账的，转帐、合成的一单只占一行，手续费合到那一笔下面），只要这段时间的
    private static func feedFilter(_ key: FeedKey) -> RecordFilter {
        var filter = LedgerStore.feedFilter
        filter.from = key.from
        filter.to = key.to
        return filter
    }

    private func loadFeed(_ key: FeedKey) async {
        feedCache = feedCache.filter { $0.key.revision == key.revision }
        if let page = feedCache[key] {
            feed = page
            return
        }
        let rows = await store.records(Self.feedFilter(key), after: nil, limit: LedgerStore.pageSize)
        guard !Task.isCancelled else { return }
        let page = FeedPage(key: key, rows: rows, hasMore: rows.count == LedgerStore.pageSize)
        if feedCache.count >= 24 { feedCache.removeAll() }
        feedCache[key] = page
        feed = page
    }

    private func loadMoreFeed() async {
        guard let current = feed, current.hasMore, !feedLoadingMore, let last = current.rows.last else { return }
        feedLoadingMore = true
        defer { feedLoadingMore = false }
        let more = await store.records(Self.feedFilter(current.key), after: last, limit: LedgerStore.pageSize)
        guard feed?.key == current.key else { return }
        let known = Set(current.rows.map(\.id))
        let page = FeedPage(
            key: current.key, rows: current.rows + more.filter { !known.contains($0.id) }, hasMore: more.count == LedgerStore.pageSize
        )
        feedCache[current.key] = page
        feed = page
    }

    private func recordLink(_ row: RecordRow) -> some View {
        // 列表里默认样式的按钮会把字染成主题色：用 plain，整行（包括中间空白）都能点
        Button { opened = row } label: {
            RecordRowView(row: row, timeOnly: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .recordSwipe(row, state: $swipe)
    }

    /// 每天的分组标题：左边日期，右边当天支出（换算成主要币种，和本月支出一样算；当天没有支出不写）
    private func dayHeader(_ group: RecordDay) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(group.title)
            Spacer(minLength: 8)
            if let expense = dayExpenses[group.day] {
                Text(L("支出 \(Fmt.money(expense, CurrencyCode(primaryCurrency)))"))
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
    }

    private var dayExpensesKey: DayExpensesKey {
        let key = feedKey
        return DayExpensesKey(from: key.from, to: key.to, revision: store.revision, currency: primaryCurrency)
    }

    // MARK: 搜索

    @ViewBuilder
    private var searchResults: some View {
        if !filtering {
            // 刚展开搜索、还没打字也没选类型：列全部流水（不管卡片上是哪一段）
            allRecords
        } else if results.isEmpty {
            if searched?.text == trimmedQuery, searched?.scope == scope {
                if trimmedQuery.isEmpty {
                    ContentUnavailableView(scope.emptyTitle, systemImage: "magnifyingglass")
                } else {
                    ContentUnavailableView.search(text: trimmedQuery)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        } else {
            ForEach(RecordDay.group(results), id: \.day) { group in
                Section(group.title) {
                    ForEach(group.rows) { row in
                        recordLink(row)
                            .onAppear {
                                if row.id == results.last?.id { Task { await loadMoreResults() } }
                            }
                    }
                }
            }
            if resultsHaveMore {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
    }

    /// 全部流水（账本给的首页流水，分页加载）
    @ViewBuilder
    private var allRecords: some View {
        if store.homeRows.isEmpty {
            Section {} header: { Text("还没有流水") }
        } else {
            ForEach(RecordDay.group(store.homeRows), id: \.day) { group in
                Section(group.title) {
                    ForEach(group.rows) { row in
                        recordLink(row)
                            .onAppear {
                                if row.id == store.homeRows.last?.id { Task { await store.loadMoreHome() } }
                            }
                    }
                }
            }
            if store.homeHasMore {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
    }

    private func search(_ key: SearchKey) async {
        // 没在搜索，或者搜索框空着、选的是全部：就是首页本来的流水
        guard !key.text.isEmpty || key.scope != .all else {
            results = []
            resultsHaveMore = false
            searched = nil
            return
        }
        cache = cache.filter { $0.key.revision == key.revision }
        if let page = cache[key] {
            show(page, for: key)
            return
        }
        let sameText = (searched?.text ?? "") == key.text
        if sameText, let type = key.scope.entryType {
            // 只换了类型：先从手上已有的里挑出这一类显示，查回来再换成完整的
            let shown = searched == nil ? store.homeRows : results
            results = shown.filter { $0.entryType == type }
        }
        // 边打字边查：停下来一会儿再查；只换了类型或者数据变了马上查
        if !sameText {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
        }
        let rows = await store.records(Self.searchFilter(key), after: nil, limit: LedgerStore.pageSize)
        guard !Task.isCancelled else { return }
        let page = SearchPage(rows: rows, hasMore: rows.count == LedgerStore.pageSize)
        if cache.count >= 24 { cache.removeAll() }
        cache[key] = page
        show(page, for: key)
    }

    private func show(_ page: SearchPage, for key: SearchKey) {
        results = page.rows
        resultsHaveMore = page.hasMore
        searched = key
    }

    private func loadMoreResults() async {
        guard resultsHaveMore, !loadingMore, let key = searched, let last = results.last else { return }
        loadingMore = true
        defer { loadingMore = false }
        let page = await store.records(Self.searchFilter(key), after: last, limit: LedgerStore.pageSize)
        guard searched == key else { return }
        let known = Set(results.map(\.id))
        results += page.filter { !known.contains($0.id) }
        resultsHaveMore = page.count == LedgerStore.pageSize
        cache[key] = SearchPage(rows: results, hasMore: resultsHaveMore)
    }

    /// 搜索也和首页一样：一笔钱一行
    private static func searchFilter(_ key: SearchKey) -> RecordFilter {
        RecordFilter(text: key.text, entryType: key.scope.entryType, feed: true, mergeFees: true)
    }

    // MARK: 结余卡片

    private var bars: [ChartBar] { period.bars() }

    /// 选中的柱子（时间段换了、柱子少了就不算）
    private var selectedIndex: Int? {
        guard let selection, bars.indices.contains(selection) else { return nil }
        return selection
    }

    /// 从菜单换时间段：卡片直接停到那一段
    private func select(_ next: HomePeriod) {
        guard next != period else { return }
        selection = nil
        period = next
    }

    /// 左上角的菜单：周、月、季度、年，另起一组「自定义…」。选了哪一种就停到现在这一段（往前翻了的再选一次回到现在）
    private func periodMenu() -> [UIMenuElement] {
        let presets: [UIMenuElement] = ChartUnit.allCases.map { unit in
            let option = HomePeriod.unit(unit, offset: 0)
            let shown: Bool
            if case .unit(let current, _) = period { shown = current == unit } else { shown = false }
            return UIAction(title: unit.name, state: shown ? .on : .off) { _ in select(option) }
        }
        let custom = UIAction(title: L("自定义…"), state: period.isCustom ? .on : .off) { _ in
            choosingCustom = true
        }
        return presets + [UIMenu(options: .displayInline, children: [custom])]
    }

    /// 自定义打开时的日期：当前的自定义范围，否则正在看的这段（到今天为止）
    private var customDates: (from: Date, to: Date) {
        if case .custom(let from, let to) = period { return (from, to) }
        let r = period.range()
        let last = Calendar.current.date(byAdding: .day, value: -1, to: r.to) ?? r.from
        return (r.from, max(r.from, min(last, Date())))
    }

    private var categoryKey: CategoryKey? {
        guard let index = selectedIndex else { return nil }
        let bar = bars[index]
        return CategoryKey(from: bar.from, to: bar.to, revision: store.revision, currency: primaryCurrency)
    }

    private func loadCategories(_ key: CategoryKey?) async {
        guard let key else { return }
        let stats = await store.stats(from: key.from, to: key.to, converted: true)
        guard !Task.isCancelled else { return }
        categories = CategoryPage(
            key: key, expense: stats?.converted?.expenseCategories ?? [], income: stats?.converted?.incomeCategories ?? []
        )
    }

    /// 选中一根柱子时代替流水：那一段的支出分类、收入分类（占比在同一组分类之间分，加起来 100%）
    @ViewBuilder
    private func categorySections(_ bar: ChartBar) -> some View {
        if let page = categories, page.key.from == bar.from, page.key.to == bar.to {
            categorySection(page.expense, type: .expense, bar: bar)
            categorySection(page.income, type: .income, bar: bar)
        } else {
            Section("支出分类") {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
    }

    /// 这一段没有这一类：不画白框，只在分组标题的位置写一行「没有支出」「没有收入」
    @ViewBuilder
    private func categorySection(_ totals: [MonthStats.CategoryTotal], type: EntryType, bar: ChartBar) -> some View {
        if totals.isEmpty {
            Section {} header: {
                Text(type == .income ? LocalizedStringKey("没有收入") : LocalizedStringKey("没有支出"))
            }
        } else {
            let currency = CurrencyCode(primaryCurrency)
            let maxAmount = max(1, totals.map(\.amountMinor).max() ?? 1)
            let percents = Dictionary(
                zip(totals.map(\.id), MonthStats.CategoryTotal.percentages(totals)), uniquingKeysWith: { first, _ in first }
            )
            Section {
                ForEach(totals) { item in
                    NavigationLink(value: CategoryStatsRoute(
                        item: item, type: type, currency: currency, onlyCurrency: false, accountID: nil, from: bar.from, to: bar.to
                    )) {
                        CategoryTotalRow(item: item, currency: currency, maxAmount: maxAmount, percent: percents[item.id] ?? nil)
                    }
                }
            } header: {
                Text(type == .income ? LocalizedStringKey("收入分类") : LocalizedStringKey("支出分类"))
            }
        }
    }

    // MARK: 待处理

    private var pendingTitle: String {
        var parts: [String] = []
        if store.uncategorizedCount > 0 { parts.append(L("\(store.uncategorizedCount) 笔待分类")) }
        if store.pendingCount > 0 { parts.append(L("\(store.pendingCount) 条通知待处理")) }
        if store.screenshotCount > 0 { parts.append(L("\(store.screenshotCount) 张截图没认出")) }
        return parts.joined(separator: L("，"))
    }

    private var pendingBanner: some View {
        Button(action: openPending) {
            HStack(spacing: 12) {
                Image(systemName: "tray.full").font(.title3).foregroundStyle(AppTheme.debt)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pendingTitle).font(.headline).foregroundStyle(.primary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
        }
    }
}
