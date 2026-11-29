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

/// 首页的结余卡片，左右翻上一段 / 下一段。翻页是 UIKit 的分页滚动（`UIScrollView.isPagingEnabled`，主屏幕左右翻页也是它）：
/// 跟手、松手后接着手指的速度滑到下一页、两头的回弹都是系统做的；横着拖才翻，竖着拖照样滚列表（两个滚动区系统自己分）。
/// 每一页是 `UIHostingController` 里的 SwiftUI（`BalancePage`）。只摆这一页和左右各一页，都先建好：滑的途中 SwiftUI 什么都不算、不新建页面。
/// 停稳了才把翻到的那一段交给首页（标题、下面的流水跟着换），同一刻把三页挪回「中间是正在看的这一页」（滚动位置一起挪，看不出来），
/// 这时才建再往外的那一页。滑的途中按住又拖，也先这样挪好，可以接着往同一个方向翻。
/// 卡片的高度由一页看不见的 SwiftUI 内容排出来（和每一页一样高），滚动区盖在上面
struct BalancePager: View {
    @Binding var period: HomePeriod
    @Binding var selection: Int?
    let oldest: Date?
    let revision: Int
    let currency: String
    let cache: BalanceCache
    @Environment(LedgerStore.self) private var store

    init(period: Binding<HomePeriod>, selection: Binding<Int?>, oldest: Date?, revision: Int, currency: String, cache: BalanceCache) {
        _period = period
        _selection = selection
        self.oldest = oldest
        self.revision = revision
        self.currency = currency
        self.cache = cache
    }

    var body: some View {
        BalancePage(period: period, selected: nil, revision: revision, currency: currency, cache: cache) { _ in }
            .hidden()
            .overlay { BalancePagerScroll(config: config) }
    }

    private var config: BalancePagerScroll.Config {
        let oldest = oldest
        return BalancePagerScroll.Config(
            current: period, selection: selection, revision: revision, currency: currency, cache: cache, store: store,
            around: { page in [page.older(oldest: oldest), page, page.newer()].compactMap { $0 } },
            onTurn: { page in
                selection = nil
                period = page
                UISelectionFeedbackGenerator().selectionChanged()
            },
            // 点柱子不震
            onTap: { index in selection = selection == index ? nil : index }
        )
    }
}

private struct BalancePagerScroll: UIViewControllerRepresentable {
    struct Config {
        let current: HomePeriod
        let selection: Int?
        let revision: Int
        let currency: String
        let cache: BalanceCache
        let store: LedgerStore
        /// 这一段和左右两段（有才有），早的在左边
        let around: (HomePeriod) -> [HomePeriod]
        let onTurn: (HomePeriod) -> Void
        let onTap: (Int) -> Void
    }

    let config: Config

    func makeUIViewController(context: Context) -> BalancePagerController {
        BalancePagerController(config: config)
    }

    func updateUIViewController(_ controller: BalancePagerController, context: Context) {
        controller.update(config)
    }
}

private final class BalancePagerController: UIViewController, UIScrollViewDelegate {
    private var config: BalancePagerScroll.Config
    private let scroll = UIScrollView()
    /// 正在看的这一段
    private var current: HomePeriod
    /// 摆着的几页，从左到右
    private var pages: [HomePeriod] = []
    private var hosts: [HomePeriod: UIHostingController<AnyView>] = [:]
    private var laidOutSize: CGSize = .zero

    init(config: BalancePagerScroll.Config) {
        self.config = config
        current = config.current
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let view = UIView()
        view.backgroundColor = .clear
        scroll.isPagingEnabled = true
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        scroll.alwaysBounceVertical = false
        scroll.isDirectionalLockEnabled = true
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.scrollsToTop = false
        // 点柱子马上有反应；一拖起来系统会取消这次点
        scroll.delaysContentTouches = false
        scroll.clipsToBounds = true
        scroll.backgroundColor = .clear
        scroll.delegate = self
        view.addSubview(scroll)
        self.view = view
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        place(config.around(current), offsetInPage: 0)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard view.bounds.size != laidOutSize else { return }
        laidOutSize = view.bounds.size
        scroll.frame = view.bounds
        place(pages, offsetInPage: 0)
    }

    func update(_ config: BalancePagerScroll.Config) {
        loadViewIfNeeded()
        self.config = config
        if config.current != current {
            // 从菜单换了时间段：停下来，直接摆到那一段
            current = config.current
            scroll.setContentOffset(scroll.contentOffset, animated: false)
            place(config.around(current), offsetInPage: 0)
        } else if !scroll.isDragging, !scroll.isDecelerating {
            // 查到了最早一笔、过了零点：左右多了或少了一页
            let around = config.around(current)
            if around != pages { place(around, offsetInPage: 0) }
        }
        refresh()
    }

    /// 每一页的内容（选中、数据版本、币种）；页面按这些比较，没变的不重画
    private func refresh() {
        for (page, host) in hosts { host.rootView = content(page) }
    }

    /// 按 `around` 摆好每一页，停在正在看的那一页（再往右 `offsetInPage`）。已经有的页面只挪位置，不重建
    private func place(_ around: [HomePeriod], offsetInPage: CGFloat) {
        pages = around.contains(current) ? around : [current]
        for (page, host) in hosts where !pages.contains(page) {
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
            hosts[page] = nil
        }
        let size = view.bounds.size
        for (index, page) in pages.enumerated() {
            let host = hosts[page] ?? makeHost(page)
            host.view.frame = CGRect(x: CGFloat(index) * size.width, y: 0, width: size.width, height: size.height)
        }
        scroll.contentSize = CGSize(width: CGFloat(pages.count) * size.width, height: size.height)
        let index = pages.firstIndex(of: current) ?? 0
        scroll.contentOffset = CGPoint(x: CGFloat(index) * size.width + offsetInPage, y: 0)
    }

    private func makeHost(_ page: HomePeriod) -> UIHostingController<AnyView> {
        let host = UIHostingController(rootView: content(page))
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        addChild(host)
        scroll.addSubview(host.view)
        host.didMove(toParent: self)
        hosts[page] = host
        return host
    }

    private func content(_ page: HomePeriod) -> AnyView {
        AnyView(
            BalancePage(
                // 刚翻过去、首页还没换过来时不带上一页选中的柱子
                period: page, selected: page == current && page == config.current ? config.selection : nil,
                revision: config.revision, currency: config.currency, cache: config.cache
            ) { [weak self] index in self?.tapped(index, on: page) }
            .equatable()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environment(config.store)
            .appLocale()
        )
    }

    private func tapped(_ index: Int, on page: HomePeriod) {
        guard page == current, page == config.current, !scroll.isDragging, !scroll.isDecelerating else { return }
        config.onTap(index)
    }

    // MARK: 翻页

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        settle()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { settle() }
    }

    /// 滑的途中按住又拖：先换到离得最近的那一页，接着往同一个方向翻也有下一页
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        settle()
    }

    /// 换到离得最近的那一页：三页一起挪、滚动位置跟着挪，看起来不动；再告诉首页
    private func settle() {
        let width = scroll.bounds.width
        guard width > 0 else { return }
        let index = Int((scroll.contentOffset.x / width).rounded())
        guard pages.indices.contains(index), pages[index] != current else { return }
        let offsetInPage = scroll.contentOffset.x - CGFloat(index) * width
        current = pages[index]
        place(config.around(current), offsetInPage: offsetInPage)
        refresh()
        config.onTurn(current)
    }
}

/// 卡片的一页：左上「结余」、右上这段时间是哪几天（选了柱子时是那根柱子的），下面是结余和柱状图。
/// 按时间段、选中的柱子、数据版本、币种比较（`.equatable()`）：左右拖的时候只挪位置，页面不重画
private struct BalancePage: View, Equatable {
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

    /// 点柱子的回调不比较：它每次都按当时的时间段和选中去改
    nonisolated static func == (a: BalancePage, b: BalancePage) -> Bool {
        a.period == b.period && a.selected == b.selected && a.revision == b.revision && a.currency == b.currency
            && a.cache === b.cache
    }

    var body: some View {
        let bars = period.bars()
        let shown = values?.count == bars.count ? values : nil
        let index = selected.flatMap { bars.indices.contains($0) ? $0 : nil }
        let figure: Int64? = shown.map { values in index.map { values[$0] } ?? values.reduce(0, +) }
        // 右上角总是写哪几天：这一段的，选了柱子时是那根柱子的
        let caption = index.map { bars[$0].title } ?? period.detail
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
            BalanceChart(
                bars: bars, values: shown, selected: index,
                labels: ChartBar.axisLabels(bars, weekdays: period.labelsAreWeekdays), onTap: onTap
            )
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
