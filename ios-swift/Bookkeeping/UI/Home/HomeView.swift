import SwiftUI
import UIKit
import BKModel

/// 首页（原来的首页和统计合成一页）：上面一张结余卡片 + 柱状图，下面是全部账户的流水（按日期分组，分页加载）。
/// 分组列表，不做下拉刷新（数据变了会自动更新）。
///
/// 左上角的大标题是正在看的时间段（本周 / 本月 / 本季度 / 今年 / 自定义，点开换），不分账户：全部账户换算成主要币种。
/// 卡片只写一个数：这段时间的结余（选了柱子时是那根柱子的）。每根柱子是一小段的结余：周看每天，月看每周，季度看每月，年看每季度；
/// 正数黑色，负数灰色挂在零线下面（`BalanceChart`）。
/// 在卡片上双指捏合换到更粗的时间段（周 → 月 → 季度 → 年），张开换回来；左右滑翻上一段 / 下一段，翻到现在和最早一笔流水为止。
/// 点一根柱子选中，再点一次取消；选中时下面的流水换成那一段的支出分类，点分类进去看小类和每一笔（`CategoryStatsView`）。
/// 一笔钱只占一行：转帐两边合成一行，合成的一单只占一行，手续费写在那一笔下面；失败、冻结的不在首页（在卡片详情里）。
///
/// 顶部一行（`HomeTopBar`）和资产页一样：左边大标题（时间段），右边「记一笔」和搜索两个圆形玻璃按钮（不用系统导航栏，系统的大标题和按钮不在同一行）。
/// 点搜索按钮展开搜索框，标题的位置变成「全部 / 支出 / 收入 / 转帐」的下拉按钮（不用打字也按它筛选，收起搜索回到全部）；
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
    @State private var listInset: CGFloat = 0
    @State private var swipe = RecordSwipeState()
    /// 每天的支出（换算成主要币种），写在首页每天的分组标题右边；搜索结果不写（那是当天全部的，不是搜到的）
    @State private var dayExpenses: [Date: Int64] = [:]
    @AppStorage(ExchangeRateStore.primaryKey) private var primaryCurrency = CurrencyCode.cny.rawValue

    // MARK: 结余卡片的状态

    /// 正在看的时间段；只记住是周、月、季度、年还是自定义（`HomePeriod.restored`）
    @State private var period = HomePeriod.restored()
    /// 选中的柱子
    @State private var selection: Int?
    @State private var choosingCustom = false
    /// 每段时间算好的每根柱子的结余。数据变了重新算，算好之前先显示上次算的
    @State private var series: [HomePeriod: [Int64]] = [:]
    @State private var categories: CategoryPage?
    /// 最早一笔流水：往前翻到这里为止
    @State private var oldest: Date?
    /// 左右滑时卡片跟着手指走
    @State private var dragOffset: CGFloat = 0
    /// 换时间段的方式，决定新旧两段怎么换（左右推、放大缩小、淡入淡出）
    @State private var motion: ChartMotion = .fade
    /// 正在换：先换好动画方式，下一刻再换时间段（旧的那段离开时按新的方式走）
    @State private var moving = false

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

    struct ChartKey: Equatable {
        var period: HomePeriod
        var revision: Int
        var currency: String
    }

    struct CategoryKey: Equatable {
        var from: Date
        var to: Date
        var revision: Int
        var currency: String
    }

    struct CategoryPage {
        var key: CategoryKey
        var totals: [MonthStats.CategoryTotal]
    }

    enum ChartMotion {
        case older, newer, coarser, finer, fade

        var transition: AnyTransition {
            switch self {
            case .older: .push(from: .leading)
            case .newer: .push(from: .trailing)
            // 捏合：旧的缩小成新的一根柱子，新的从大缩到原来大小；张开反过来
            case .coarser: .asymmetric(insertion: .scale(scale: 1.12).combined(with: .opacity), removal: .scale(scale: 0.88).combined(with: .opacity))
            case .finer: .asymmetric(insertion: .scale(scale: 0.88).combined(with: .opacity), removal: .scale(scale: 1.12).combined(with: .opacity))
            case .fade: .opacity
            }
        }
    }

    /// 每天的支出按这些重新算：翻到了更早的一天、数据变了、换了主要币种
    struct DayExpensesKey: Equatable {
        var oldestDay: Date?
        var revision: Int
        var currency: String
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// 打了字，或者选了支出 / 收入 / 转帐（只有搜索展开时能选，收起时回到全部）
    private var filtering: Bool { !trimmedQuery.isEmpty || scope != .all }

    var body: some View {
        NavigationStack {
            List {
                if filtering {
                    searchResults
                } else {
                    feed
                }
            }
            .listStyle(.insetGrouped)
            .scrollDismissesKeyboard(.immediately)
            .trackingScrollUnderTopBar($scrolledUnderBar)
            .trackingListInset($listInset)
            .navigationTitle(period.title)
            // 系统导航栏藏起来了，但默认的大标题模式仍在：往下拉时列表先停在「大标题展开」的位置再弹回，
            // 点状态栏回到顶部时列表停在大标题展开的位置（多出一截空白）。改成小标题就没有这一截
            .navigationBarTitleDisplayMode(.inline)
            .toolbarVisibility(.hidden, for: .navigationBar)
            // 顶部一行固定在上面，列表从它下面滚过时垫一层磨砂背景（搜索展开时也一直在）。
            // 和资产页的标题行一样高、一样的位置：44pt 高，离状态栏 2pt
            .safeAreaBar(edge: .top) {
                HomeTopBar(query: $query, scope: $scope, title: period.title, periodMenu: { periodMenu() }, add: { adding = true })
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
                    if case .custom(let from, let to) = picked { change(to: .custom(from: from, to: to), motion: .fade) }
                }
            }
            // 分类明细按值推进；分类明细里点一笔是弹出的流水详情面板（见 CategoryStatsView）
            .navigationDestination(for: CategoryStatsRoute.self) { route in CategoryStatsView(route: route) }
            .recordSwipeHost($swipe)
            .onChange(of: period) { _, period in
                UserDefaults.standard.set(period.storageValue, forKey: HomePeriod.storageKey)
            }
            .task(id: chartKey) { await loadSeries(chartKey) }
            .task(id: categoryKey) { await loadCategories(categoryKey) }
            .task(id: store.revision) { oldest = await store.oldestRecordDate() }
            .task(id: SearchKey(text: trimmedQuery, scope: scope, revision: store.revision)) {
                await search(SearchKey(text: trimmedQuery, scope: scope, revision: store.revision))
            }
            .task(id: dayExpensesKey) {
                guard let oldest = dayExpensesKey.oldestDay,
                      let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) else {
                    dayExpenses = [:]
                    return
                }
                dayExpenses = await store.dailyExpenses(from: oldest, to: max(end, oldest))
            }
        }
    }

    // MARK: 流水

    @ViewBuilder
    private var feed: some View {
        Section {
            balanceCard
                .background(RowInsetsProbe { insets in
                    if FirstBoxLayout.shared.homeRowInsets != insets { FirstBoxLayout.shared.homeRowInsets = insets }
                })
        } header: {
            Text("结余")
                .background(FirstBoxProbe(listInset: listInset) { position in
                    if FirstBoxLayout.shared.home != position { FirstBoxLayout.shared.home = position }
                })
        }
        if store.pendingCount + store.uncategorizedCount + store.screenshotCount > 0 {
            Section { pendingBanner }
        }
        if let index = selectedIndex {
            categorySection(bars[index])
        } else if store.homeRows.isEmpty {
            Section("流水") { emptyState }
        } else {
            ForEach(RecordDay.group(store.homeRows), id: \.day) { group in
                Section {
                    ForEach(group.rows) { row in
                        recordLink(row)
                            .onAppear {
                                if row.id == store.homeRows.last?.id { Task { await store.loadMoreHome() } }
                            }
                    }
                } header: {
                    dayHeader(group)
                }
            }
            if store.homeHasMore {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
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
        DayExpensesKey(
            oldestDay: store.homeRows.last.map { Calendar.current.startOfDay(for: $0.record.effectiveAt) },
            revision: store.revision, currency: primaryCurrency
        )
    }

    // MARK: 搜索

    @ViewBuilder
    private var searchResults: some View {
        if results.isEmpty {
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

    /// 每根柱子的结余；还没算出来是 nil
    private func chartValues(for bars: [ChartBar]) -> [Int64]? {
        guard let values = series[period], values.count == bars.count else { return nil }
        return values
    }

    private var balanceCard: some View {
        let bars = self.bars
        let values = chartValues(for: bars)
        let selected = selectedIndex
        let figure: Int64? = values.map { values in selected.map { values[$0] } ?? values.reduce(0, +) }
        let caption: String = selected.map { bars[$0].title } ?? (period.detail == period.title ? " " : period.detail)
        let currency = CurrencyCode(primaryCurrency)
        // 外面一层不变：换时间段时只有里面这一段换（列表不把它当成新的一格）
        return ZStack {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Fmt.money(figure ?? 0, currency))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(figure ?? 0)))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .redacted(reason: figure == nil ? .placeholder : [])
                        .animation(.snappy, value: figure)
                    Text(verbatim: caption)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                BalanceChart(bars: bars, values: values, selected: selected, weekdayLabels: period.labelsAreWeekdays) { index in
                    tapBar(index)
                }
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .offset(x: dragOffset)
            .id(period)
            .transition(motion.transition)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .contentShape(Rectangle())
        .gesture(ChartSwipeGesture(changed: swipeChanged, ended: swipeEnded))
        .gesture(ChartPinchGesture(step: pinchStep))
        .accessibilityAction(named: "上一段") { if let older = period.older(oldest: oldest) { change(to: older, motion: .older) } }
        .accessibilityAction(named: "下一段") { if let newer = period.newer() { change(to: newer, motion: .newer) } }
    }

    private func tapBar(_ index: Int) {
        selection = selection == index ? nil : index
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func swipeChanged(_ x: CGFloat) {
        let allowed = x < 0 ? period.newer() != nil : period.older(oldest: oldest) != nil
        // 翻不过去时只挪一点点，松手弹回来
        dragOffset = allowed ? x : x * 0.2
    }

    private func swipeEnded(_ x: CGFloat, _ velocity: CGFloat) {
        let toNewer = x < -60 || (velocity < -500 && x < -12)
        let toOlder = x > 60 || (velocity > 500 && x > 12)
        if toNewer, let newer = period.newer() {
            change(to: newer, motion: .newer)
        } else if toOlder, let older = period.older(oldest: oldest) {
            change(to: older, motion: .older)
        } else {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { dragOffset = 0 }
        }
    }

    /// 捏合一下换一次；返回换成了没有（换到头了、正在换时不换）
    private func pinchStep(_ coarser: Bool) -> Bool {
        guard !moving else { return false }
        let anchor = selectedIndex.map { bars[$0].from }
        guard let next = period.zoomed(coarser: coarser, anchor: anchor) else { return false }
        change(to: next, motion: coarser ? .coarser : .finer)
        return true
    }

    private func change(to next: HomePeriod, motion: ChartMotion) {
        guard next != period else {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { dragOffset = 0 }
            return
        }
        moving = true
        self.motion = motion
        selection = nil
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        // 旧的那段离开时用的是它上一次画出来时的换法：先把换法改好，下一刻再换时间段
        DispatchQueue.main.async {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.9)) {
                period = next
                dragOffset = 0
            }
            moving = false
        }
    }

    /// 左上角的菜单：本周、本月、本季度、今年，另起一组「自定义…」（选中时写自定义的日期）
    private func periodMenu() -> [UIMenuElement] {
        let presets: [UIMenuElement] = ChartUnit.allCases.map { unit in
            let option = HomePeriod.unit(unit, offset: 0)
            return UIAction(title: unit.currentTitle, state: option == period ? .on : .off) { _ in change(to: option, motion: .fade) }
        }
        let custom = UIAction(title: period.isCustom ? period.title : L("自定义…"), state: period.isCustom ? .on : .off) { _ in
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

    private var chartKey: ChartKey {
        ChartKey(period: period, revision: store.revision, currency: primaryCurrency)
    }

    /// 一次查出这段时间每天的结余，再按柱子加起来
    private func loadSeries(_ key: ChartKey) async {
        let bars = key.period.bars()
        guard let first = bars.first, let last = bars.last else { return }
        let days = await store.dailyBalances(from: first.from, to: last.to)
        guard !Task.isCancelled else { return }
        var values = Array(repeating: Int64(0), count: bars.count)
        for (day, balance) in days {
            if let index = bars.firstIndex(where: { day >= $0.from && day < $0.to }) { values[index] += balance }
        }
        if series.count >= 24 { series.removeAll() }
        series[key.period] = values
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
        categories = CategoryPage(key: key, totals: stats?.converted?.expenseCategories ?? [])
    }

    /// 选中一根柱子时代替流水：那一段的支出分类（占比在这几类之间分，加起来 100%）
    @ViewBuilder
    private func categorySection(_ bar: ChartBar) -> some View {
        let currency = CurrencyCode(primaryCurrency)
        Section {
            if let page = categories, page.key.from == bar.from, page.key.to == bar.to {
                if page.totals.isEmpty {
                    Text("没有支出")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                } else {
                    let maxAmount = max(1, page.totals.map(\.amountMinor).max() ?? 1)
                    let percents = Dictionary(
                        zip(page.totals.map(\.id), MonthStats.CategoryTotal.percentages(page.totals)), uniquingKeysWith: { first, _ in first }
                    )
                    ForEach(page.totals) { item in
                        NavigationLink(value: CategoryStatsRoute(
                            item: item, type: .expense, currency: currency, onlyCurrency: false, accountID: nil, from: bar.from, to: bar.to
                        )) {
                            CategoryTotalRow(item: item, currency: currency, maxAmount: maxAmount, percent: percents[item.id] ?? nil)
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        } header: {
            Text("支出分类")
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

    private var emptyState: some View {
        ContentUnavailableView("还没有流水", systemImage: "list.bullet.rectangle")
    }
}
