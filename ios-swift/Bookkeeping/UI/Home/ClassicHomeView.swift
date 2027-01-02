import SwiftUI
import BKModel

/// 首页（统计是另一个标签，`StatsView`）。2026-12-14 定下只留这一套，合成一页的那套删了（docs/plans/home-layout.md）。
/// 本月概览（支出、收入、结余，换算成「我的」里选的主要币种）+ 全部账户的流水（按日期分组，分页加载）。
/// 分组列表，不做下拉刷新（数据变了会自动更新）。
/// 一笔钱只占一行：转帐两边合成一行，合成的一单只占一行，手续费写在那一笔下面；失败、冻结的不在首页（在卡片详情里）。
///
/// 没有顶部一行：左上角不写「首页」，合计上面不写月份。「记一笔」和搜索两个圆形玻璃按钮放进卡片的右上角
/// （`HomeCardButtons`，和顶部一行同一套玻璃和动画），卡片的大数是结余，排法照资产页的卡包（`ConvertedTotalsView`）。
/// 点搜索：两个按钮先平移到原来顶部一行搜索按钮的位置（像资产页打开卡片时那样），再展开：「+」并进右边的圆，
/// 搜索框从圆里向左分出来，最左边分出「全部 / 支出 / 收入 / 转帐」的下拉按钮；卡片同时淡出（`HomeSearchDock`）。
/// 打了字或者选了支出 / 收入 / 转帐时，下面的流水换成搜索结果。关闭搜索时倒过来：收回圆里，卡片回来，按钮平移回卡片。
/// 可以按备注、交易对方、分类、金额、卡号尾号、银行查流水，只写整数的金额找差不多的（记不清几毛几分、大概多少）。
/// 查过的条件记住结果，来回切换类型不重新查；数据变了才重新查。
/// 按天分组，每一笔只写时间（日期在分组标题上），完整时间在流水详情里。
/// 一行流水左滑露出「编辑」「删除」（`RecordSwipe.swift`，删除要先确认），流水详情里也能改、能删。
/// 点一笔弹出流水详情面板（`RecordDetailSheet`），待分类的（标题旁标着「待分类」）弹出的是选分类（`RecordSheet`）。
struct ClassicHomeView: View {
    let openPending: () -> Void
    @Environment(LedgerStore.self) private var store
    @State private var query = ""
    @State private var scope: SearchScope = .all
    /// 搜索框展开着：卡片淡出，空出顶部一行给搜索框
    @State private var searching = false
    /// 「+」和搜索的两份（卡片里、顶部一行）之间的交接
    @State private var dock = HomeSearchDock()
    /// 搜索时列表滚到了搜索框下面：垫上磨砂背景
    @State private var scrolledUnderBar = false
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
    @State private var swipe = RecordSwipeState()
    /// 每天的结余（换算成主要币种），写在每天的分组标题右边；搜索结果不写（那是当天全部的，不是搜到的）
    @State private var dayBalances: [Date: Int64] = [:]
    @AppStorage(ExchangeRateStore.primaryKey) private var primaryCurrency = CurrencyCode.cny.rawValue

    /// 搜索框左边的「全部 / 支出 / 收入 / 转帐」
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

    /// 每天的结余按这些重新算：翻到了更早的一天、数据变了、换了主要币种
    struct DayBalancesKey: Equatable {
        var oldestDay: Date?
        var revision: Int
        var currency: String
    }

    /// 空白下面到那天的日期文字顶端，系统自己留的（分组之间的间距加分组标题上面的边距，iPhone 16 Pro 上量的）
    private static let dayTitleTop: CGFloat = 30
    /// 搜索时卡片换成的空白有多高：搜索框（离状态栏 2pt、44pt 高）下面 `ListTop.gap` 就是第一天的日期，
    /// 减去列表顶上本来就留的和空白下面系统留的
    private static var searchBarSpace: CGFloat { 2 + GlassControls.size + ListTop.gap - PocketGeometry.topGap - dayTitleTop }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// 打了字，或者选了支出 / 收入 / 转帐（只有搜索展开时能选，收起时回到全部）
    private var filtering: Bool { !trimmedQuery.isEmpty || scope != .all }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if searching {
                        // 卡片淡出，空出顶部一行（搜索框在上面，`HomeFloatingSearchBar`）
                        Color.clear
                            .frame(height: Self.searchBarSpace)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                            .accessibilityHidden(true)
                    } else {
                        ConvertedTotalsView(
                            total: store.monthStats?.converted,
                            // 「+」和搜索两个圆，中间隔开 `GlassControls.gap`，再和大数空开一点
                            buttonsWidth: 2 * GlassControls.size + GlassControls.gap + 12
                        ) {
                            HomeCardButtons(dock: dock, add: { adding = true })
                        }
                        .listRowInsets(EdgeInsets())
                    }
                }
                if filtering {
                    searchResults
                } else {
                    feed
                }
            }
            .listStyle(.insetGrouped)
            // 卡片离状态栏和资产页的卡包一样近（卡包离状态栏 `PocketGeometry.topGap`）：默认空着的分组标题有三十多点高
            .contentMargins(.top, PocketGeometry.topGap, for: .scrollContent)
            .environment(\.defaultMinListHeaderHeight, 14)
            // 搜索时那一行空白比系统规定的最小行高矮；别的行都比它高，不受影响
            .environment(\.defaultMinListRowHeight, 0)
            .scrollDismissesKeyboard(.immediately)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 1
            } action: { _, value in
                scrolledUnderBar = value
            }
            // 搜索时顶上有自己的磨砂背景（`TopBarBackdrop`），不要系统的上边缘效果，免得画两层
            .scrollEdgeEffectHidden(searching, for: .top)
            // 搜索框在原来顶部一行的位置（44pt 高，离状态栏 2pt）；平时藏着，按钮在卡片里
            .overlay(alignment: .top) {
                HomeFloatingSearchBar(query: $query, scope: $scope, searching: $searching, dock: dock, add: { adding = true })
                    .frame(height: HomeTopBarView.height)
                    .padding(.horizontal, AppLayout.cardInset)
                    .padding(.top, 2)
                    .padding(.bottom, AppLayout.topBarBottom)
                    .background { TopBarBackdrop(visible: searching && scrolledUnderBar) }
            }
            .navigationTitle("首页")
            // 系统导航栏藏起来了，但默认的大标题模式仍在：往下拉时列表先停在「大标题展开」的位置再弹回，
            // 点状态栏回到顶部时列表停在大标题展开的位置（多出一截空白）。改成小标题就没有这一截
            .navigationBarTitleDisplayMode(.inline)
            .toolbarVisibility(.hidden, for: .navigationBar)
            .sheet(isPresented: $adding) { AddRecordView() }
            .sheet(item: $opened) { row in RecordSheet(row: row) }
            .recordSwipeHost($swipe)
            .task(id: SearchKey(text: trimmedQuery, scope: scope, revision: store.revision)) {
                await search(SearchKey(text: trimmedQuery, scope: scope, revision: store.revision))
            }
            .task(id: dayBalancesKey) {
                guard let oldest = dayBalancesKey.oldestDay,
                      let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) else {
                    dayBalances = [:]
                    return
                }
                dayBalances = await store.dailyBalances(from: oldest, to: max(end, oldest))
            }
        }
    }

    // MARK: 流水

    @ViewBuilder
    private var feed: some View {
        if store.pendingCount + store.uncategorizedCount + store.screenshotCount > 0 {
            Section { pendingBanner }
        }
        if store.homeRows.isEmpty {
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

    /// 每天的分组标题：左边日期，右边当天结余（换算成主要币种，和卡片的结余一样算；颜色和日期一样是分组标题的灰色；
    /// 当天只有转帐、没有收支的不写）。用户 12-18 从「支出」换成「结余」
    /// 大号字、金额长，一行放不下时金额不截断，日期换短的写法（`Fmt.dayVariants`）；最短的还放不下，才截日期，不换行
    @ViewBuilder
    private func dayHeader(_ group: RecordDay) -> some View {
        if let balance = dayBalances[group.day] {
            let amount = L("结余 \(Fmt.money(balance, CurrencyCode(primaryCurrency)))")
            // 从长到短挑第一种放得下的；都放不下时 ViewThatFits 用最后一种（最短的），日期被截
            ViewThatFits(in: .horizontal) {
                ForEach(Fmt.dayVariants(group.day), id: \.self) { date in
                    dayHeaderRow(date, amount)
                }
            }
        } else {
            dayHeaderRow(group.title, nil)
        }
    }

    private func dayHeaderRow(_ date: String, _ amount: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(date).lineLimit(1)
            Spacer(minLength: 8)
            if let amount {
                Text(amount)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    private var dayBalancesKey: DayBalancesKey {
        DayBalancesKey(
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
