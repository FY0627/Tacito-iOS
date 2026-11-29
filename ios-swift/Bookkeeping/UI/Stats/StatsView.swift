import SwiftUI
import UIKit
import BKModel

/// 统计看哪些数据：全部账户（换算成主要币种）、一个账户、一个币种。存成文字，记住上次选的
enum StatsScope: Hashable, RawRepresentable {
    case all
    case account(String)
    case currency(CurrencyCode)

    init?(rawValue: String) {
        if rawValue == "all" {
            self = .all
        } else if rawValue.hasPrefix("account:") {
            self = .account(String(rawValue.dropFirst("account:".count)))
        } else if rawValue.hasPrefix("currency:") {
            self = .currency(CurrencyCode(String(rawValue.dropFirst("currency:".count))))
        } else {
            return nil
        }
    }

    var rawValue: String {
        switch self {
        case .all: "all"
        case .account(let id): "account:\(id)"
        case .currency(let code): "currency:\(code.rawValue)"
        }
    }

    var accountID: String? {
        if case .account(let id) = self { id } else { nil }
    }
}

/// 统计：右上角两个玻璃胶囊，左边选看哪些数据（全部账户、一个账户、一个币种），右边选时间段
/// （和卡片详情一样：全部、本周、本月、上月、今年、自定义），默认本周（本月的首页上有）；两边都记住上次选的，退出 App 再进来不用重选。
/// 三种看法一个样子：上面是这段时间的支出、收入、结余，下面是支出和收入按分类排（哪一类花得最多，点进去看小类和每一笔）。
/// 全部账户：所有币种换算成「我的」里选的主要币种（和首页的本月合计一样算）；
/// 一个账户、一个币种：不换算，账户用了几个币种就分开几组。
/// 转帐（自己的账户之间、还信用卡、存取现金）不算在收支里；退款从它所在的分类里减掉。
/// 顶部一行和首页、资产页一样：左边大标题「统计」。
struct StatsView: View {
    private struct LoadKey: Equatable {
        let period: RecordPeriod
        let revision: Int
    }

    private struct AccountKey: Equatable {
        let period: RecordPeriod
        let accountID: String?
        let revision: Int
    }

    /// 只算一个账户的统计，和它是哪个账户（换账户时不显示上一个账户的）
    private struct AccountStats {
        let accountID: String
        let stats: MonthStats
    }

    @Environment(LedgerStore.self) private var store
    @AppStorage("stats.scope") private var scope = StatsScope.all
    @AppStorage("stats.period") private var period = RecordPeriod.thisWeek
    @State private var choosingCustom = false
    /// 所有账户：全部账户、一个币种用它
    @State private var stats: MonthStats?
    @State private var accountStats: AccountStats?
    @State private var scrolledUnderBar = false

    var body: some View {
        NavigationStack {
            List {
                switch current {
                case .all:
                    if let stats { allSections(stats) }
                case .currency(let code):
                    if let stats {
                        if let totals = stats.currencies.first(where: { $0.currency == code }) {
                            currencySections(totals, accountID: nil)
                        } else {
                            empty
                        }
                    }
                case .account(let id):
                    if let loaded = accountStats, loaded.accountID == id {
                        if loaded.stats.currencies.isEmpty { empty }
                        ForEach(loaded.stats.currencies, id: \.currency) { totals in
                            currencySections(totals, accountID: id)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .trackingScrollUnderTopBar($scrolledUnderBar)
            .navigationTitle("统计")
            // 系统导航栏的大标题在按钮下面一行；藏起来，自己放一行（和资产页的标题行一样高、一样的位置）
            .navigationBarTitleDisplayMode(.inline)
            .toolbarVisibility(.hidden, for: .navigationBar)
            .safeAreaBar(edge: .top) {
                TitleBar(title: "统计", menus: [
                    .init(title: scopeTitle) { scopeMenu() },
                    .init(title: period.title) { periodMenu() },
                ])
                .frame(height: GlassControls.size)
                .padding(.horizontal, AppLayout.cardInset)
                .padding(.top, 2)
                .padding(.bottom, AppLayout.topBarBottom)
                .background { TopBarBackdrop(visible: scrolledUnderBar) }
            }
            // 分类明细按值推进；分类明细里点一笔是弹出的流水详情面板（见 CategoryStatsView）
            .navigationDestination(for: CategoryStatsRoute.self) { route in CategoryStatsView(route: route) }
            .sheet(isPresented: $choosingCustom) {
                CustomPeriodSheet(initial: period.customDates) { period = $0 }
            }
            .task(id: LoadKey(period: period, revision: store.revision)) {
                let range = period.range()
                stats = await store.stats(from: range.from, to: range.to, converted: true)
            }
            .task(id: AccountKey(period: period, accountID: current.accountID, revision: store.revision)) {
                guard let id = current.accountID else { return }
                let range = period.range()
                if let loaded = await store.stats(from: range.from, to: range.to, accountID: id) {
                    accountStats = AccountStats(accountID: id, stats: loaded)
                }
            }
        }
    }

    /// 选的账户删掉了就看全部账户
    private var current: StatsScope {
        if let id = scope.accountID, store.account(id: id)?.deleted != false { return .all }
        return scope
    }

    private var scopeTitle: String {
        switch current {
        case .all: L("全部账户")
        case .account(let id): store.account(id: id).map(menuName) ?? L("全部账户")
        case .currency(let code): code.localizedName
        }
    }

    /// 看哪些数据的菜单：全部账户，另起两组「账户」「币种」
    private func scopeMenu() -> [UIMenuElement] {
        let selected = current
        let all = UIAction(title: L("全部账户"), state: selected == .all ? .on : .off) { _ in scope = .all }
        let accounts = (store.accounts + store.archivedAccounts).map { account in
            UIAction(title: menuName(account), state: selected == .account(account.id) ? .on : .off) { _ in scope = .account(account.id) }
        }
        let currencies = menuCurrencies.map { code in
            UIAction(title: code.localizedName, state: selected == .currency(code) ? .on : .off) { _ in scope = .currency(code) }
        }
        var items: [UIMenuElement] = [all]
        if !accounts.isEmpty { items.append(UIMenu(title: L("账户"), options: .displayInline, children: accounts)) }
        items.append(UIMenu(title: L("币种"), options: .displayInline, children: currencies))
        return items
    }

    /// 菜单和胶囊上写账户名称（「招商银行信用卡」），不写尾号；同名的几个账户才加尾号分开
    private func menuName(_ account: Account) -> String {
        let name = account.localizedName
        let sameName = (store.accounts + store.archivedAccounts).contains { $0.id != account.id && $0.localizedName == name }
        return sameName && account.hasTail ? "\(name) ·\(account.last4)" : name
    }

    /// 主要币种、这段时间用过的币种、账户里有的币种
    private var menuCurrencies: [CurrencyCode] {
        var seen: Set<CurrencyCode> = []
        let codes = [ExchangeRateStore.primaryCurrency] + (stats?.currencies.map(\.currency) ?? []) + store.accounts.flatMap(\.currencies)
        return codes.filter { seen.insert($0).inserted }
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

    /// 这段时间的范围（按收到通知的时间）
    private var range: (from: Date?, to: Date?) { period.range() }

    private var empty: some View {
        Section {
            // 不要卡片底：只有图标和一行字，选好的时间段直接写进这行字
            ContentUnavailableView("\(period.title)还没有记录", systemImage: "chart.bar")
                .listRowBackground(Color.clear)
        }
    }

    /// 全部账户：换算成主要币种的合计，再按分类排（点进去的每一笔不限币种）
    @ViewBuilder
    private func allSections(_ stats: MonthStats) -> some View {
        if stats.currencies.isEmpty {
            empty
        } else {
            let total = stats.converted
            let currency = total?.currency ?? ExchangeRateStore.primaryCurrency
            Section {
                ConvertedTotalsView(total: total)
            } header: {
                Text("\(period.title) · 合计（\(currency.localizedName)）")
            }
            if let total {
                categorySections(Breakdown(
                    currency: currency, expense: total.expenseCategories, income: total.incomeCategories,
                    onlyCurrency: false
                ))
            }
        }
    }

    /// 一个币种（只看一个账户时是这个账户的这个币种）：支出、收入、结余和全部账户一个样子，再按分类排
    @ViewBuilder
    private func currencySections(_ t: MonthStats.CurrencyTotals, accountID: String?) -> some View {
        Section {
            ConvertedTotalsView(total: MonthStats.ConvertedTotals(
                currency: t.currency, expenseMinor: t.netExpenseMinor, incomeMinor: t.incomeMinor, unconverted: []
            ))
        } header: {
            Text("\(period.title) · \(t.currency.localizedName)")
        }
        categorySections(Breakdown(
            currency: t.currency, expense: t.expenseCategories, income: t.incomeCategories,
            accountID: accountID
        ))
    }

    /// 下面按分类排的部分。`accountID`、`onlyCurrency`：点进去看每一笔时只看这个账户、这个币种
    private struct Breakdown {
        let currency: CurrencyCode
        let expense: [MonthStats.CategoryTotal]
        let income: [MonthStats.CategoryTotal]
        var accountID: String?
        var onlyCurrency = true
    }

    @ViewBuilder
    private func categorySections(_ b: Breakdown) -> some View {
        if !b.expense.isEmpty {
            Section("支出分类") {
                categoryRows(b.expense, type: .expense, b)
            }
        }
        if !b.income.isEmpty {
            Section("收入分类") {
                categoryRows(b.income, type: .income, b)
            }
        }
    }

    /// 占比在这一组分类之间分，加起来 100%（`CategoryTotal.percentages`）
    private func categoryRows(_ totals: [MonthStats.CategoryTotal], type: EntryType, _ b: Breakdown) -> some View {
        let maxAmount = max(1, totals.map(\.amountMinor).max() ?? 1)
        let percents = Dictionary(zip(totals.map(\.id), MonthStats.CategoryTotal.percentages(totals)), uniquingKeysWith: { first, _ in first })
        return ForEach(totals) { item in
            NavigationLink(value: CategoryStatsRoute(
                item: item, type: type, currency: b.currency, onlyCurrency: b.onlyCurrency, accountID: b.accountID,
                from: range.from, to: range.to
            )) {
                CategoryTotalRow(item: item, currency: b.currency, maxAmount: maxAmount, percent: percents[item.id] ?? nil)
            }
        }
    }
}

/// 一个分类的合计：图标、名称、占比、金额和一条比例条
private struct CategoryTotalRow: View {
    let item: MonthStats.CategoryTotal
    let currency: CurrencyCode
    let maxAmount: Int64
    /// 在同一组分类里占多少（整数百分比）；退款比支出多、金额不大于 0 的没有
    let percent: Int?

    var body: some View {
        HStack(spacing: 12) {
            CategoryIcon(symbol: item.symbol)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(item.name.loc).lineLimit(1)
                    if let percent {
                        Text(verbatim: percent == 0 ? "<1%" : "\(percent)%").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer()
                    Text(Fmt.money(item.amountMinor, currency)).monospacedDigit()
                }
                GeometryReader { proxy in
                    Capsule().fill(TintShapeStyle().opacity(0.35))
                        .frame(width: max(6, proxy.size.width * CGFloat(max(0, Double(item.amountMinor)) / Double(maxAmount))), height: 6)
                }
                .frame(height: 6)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// 推进分类明细（`CategoryStatsView`）时带的值：统计页按值推进
private struct CategoryStatsRoute: Hashable {
    let item: MonthStats.CategoryTotal
    let type: EntryType
    let currency: CurrencyCode
    let onlyCurrency: Bool
    let accountID: String?
    let from: Date?
    let to: Date?
}

/// 一个分类这段时间的明细：大类下面的小类，和这段时间记在这个分类上的每一笔。
/// 金额是 `currency`；每一笔只看这个币种（`onlyCurrency`，全部账户的换算金额不限）、这个账户（`accountID`）
private struct CategoryStatsView: View {
    let route: CategoryStatsRoute
    private var item: MonthStats.CategoryTotal { route.item }
    private var type: EntryType { route.type }
    private var currency: CurrencyCode { route.currency }
    private var onlyCurrency: Bool { route.onlyCurrency }
    private var accountID: String? { route.accountID }
    private var from: Date? { route.from }
    private var to: Date? { route.to }

    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [RecordRow] = []
    @State private var swipe = RecordSwipeState()
    @State private var scrolledUnderBar = false
    /// 点开的那一笔
    @State private var opened: RecordRow?

    var body: some View {
        List {
            Section {
                LabeledContent("合计", value: Fmt.money(item.amountMinor, currency))
                LabeledContent("笔数", value: L("\(item.count) 笔"))
            }
            if item.children.count > 1 || (item.children.first.map { $0.categoryID != item.categoryID } ?? false) {
                Section("小类") {
                    let maxAmount = max(1, item.children.map(\.amountMinor).max() ?? 1)
                    let percents = MonthStats.CategoryTotal.percentages(item.children)
                    ForEach(Array(item.children.enumerated()), id: \.element.id) { index, child in
                        CategoryTotalRow(
                            item: child.categoryID == item.categoryID ? MonthStats.CategoryTotal(
                                categoryID: child.categoryID, name: L("不细分"), symbol: child.symbol, amountMinor: child.amountMinor, count: child.count
                            ) : child,
                            currency: currency, maxAmount: maxAmount, percent: percents[index]
                        )
                    }
                }
            }
            // 每一笔和首页一样按天分组，行里只写时间
            ForEach(RecordDay.group(rows), id: \.day) { day in
                Section(day.title) {
                    // 点一笔和首页一样弹出流水详情面板（待分类的是选分类）
                    ForEach(day.rows) { row in
                        Button { opened = row } label: {
                            RecordRowView(row: row, timeOnly: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .recordSwipe(row, state: $swipe)
                    }
                }
            }
        }
        .trackingScrollUnderTopBar($scrolledUnderBar)
        .navigationTitle(item.name.loc)
        .navigationBarTitleDisplayMode(.inline)
        // 系统导航栏藏起来，自己放返回和标题（和首页一样）。原来点进一笔是推进来的流水详情：导航栏整条跟着页面推进来，
        // 右上角的合并、删除也跟着一起进来。系统导航栏留着的话，前后两页共用一条导航栏，
        // 新页面的玻璃按钮会在导航栏里单独冒出来
        .toolbarVisibility(.hidden, for: .navigationBar)
        // 导航栏藏起来以后系统不让侧滑返回（屏幕边上的、页面上随便一个地方的都不让），找回来
        .background(SwipeBackEnabler())
        .safeAreaBar(edge: .top) {
            ZStack {
                Text(item.name.loc)
                    .font(.headline)
                    .lineLimit(1)
                    .padding(.horizontal, GlassControls.size + 8)
                    .accessibilityAddTraits(.isHeader)
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color.primary)
                            .frame(width: GlassControls.size, height: GlassControls.size)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("返回")
                    Spacer()
                }
            }
            .frame(height: GlassControls.size)
            .padding(.horizontal, AppLayout.cardInset)
            .padding(.top, 2)
            .padding(.bottom, AppLayout.topBarBottom)
            .background { TopBarBackdrop(visible: scrolledUnderBar) }
        }
        .sheet(item: $opened) { row in RecordSheet(row: row) }
        .recordSwipeHost($swipe)
        .task(id: store.revision) {
            let filter = RecordFilter(
                accountID: accountID, from: from, to: to, entryType: type, categoryID: item.categoryID ?? RecordFilter.uncategorized,
                feed: true, mergeFees: true
            )
            rows = await store.records(filter, after: nil, limit: 200).filter { !onlyCurrency || $0.record.currency == currency }
        }
    }
}

/// 藏起系统导航栏的页面，系统不让侧滑返回（返回手势原来的代理只在导航栏显示时放行）。
/// 放在这种页面的背景里：把所在导航栈的两个返回手势——屏幕边上的、和 iOS 26 起页面上随便一个地方右滑的
/// （`interactiveContentPopGestureRecognizer`）——都交给 `SwipeBackDelegate`，和别的页面一样随便一个地方右滑都能返回
private struct SwipeBackEnabler: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: Probe, context: Context) {}

    final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, let navigation = SwipeBackDelegate.navigationController(from: self) else { return }
            SwipeBackDelegate.install(on: navigation)
        }
    }
}

/// 返回手势的代理，替掉系统原来的（原来的在导航栏藏起来时什么都不放行，转给它的话屏幕边上也滑不回去）。
/// 有上一页、而且没在推进或返回的过程中就放行（过程中放行会卡住页面）。
/// 页面上随便一个地方的那个手势只在往右、横着滑时开始；页面上别的拖动（列表滚动、流水的左滑）先等它不成立再动：
/// 往右滑时它先开始，把这次触摸从列表上取消，不会被当成点了这一笔；竖着滑、往左滑它不开始，列表照常滚、照常露出编辑删除
@MainActor
private final class SwipeBackDelegate: NSObject, UIGestureRecognizerDelegate {
    /// 代理是 weak 的，装上的放在这里留着
    private static let edgeDelegate = SwipeBackDelegate(anywhere: false)
    private static let contentDelegate = SwipeBackDelegate(anywhere: true)

    private let anywhere: Bool

    private init(anywhere: Bool) {
        self.anywhere = anywhere
    }

    static func install(on navigation: UINavigationController) {
        navigation.interactivePopGestureRecognizer?.delegate = edgeDelegate
        navigation.interactiveContentPopGestureRecognizer?.delegate = contentDelegate
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let navigation = Self.navigationController(from: gestureRecognizer.view),
              navigation.viewControllers.count > 1, navigation.transitionCoordinator == nil else { return false }
        guard anywhere else { return true }
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
        let velocity = pan.velocity(in: pan.view)
        return velocity.x > 0 && velocity.x > abs(velocity.y)
    }

    /// 页面里的拖动等这个手势先定下来；屏幕边上那个和导航栈自己的手势不管
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard anywhere, otherGestureRecognizer is UIPanGestureRecognizer,
              let view = gestureRecognizer.view, let other = otherGestureRecognizer.view, other !== view else { return false }
        return other.isDescendant(of: view)
    }

    static func navigationController(from responder: UIResponder?) -> UINavigationController? {
        var current = responder
        while let next = current, !(next is UINavigationController) { current = next.next }
        return current as? UINavigationController
    }
}
