import SwiftUI
import UIKit
import BKModel

/// 一个分类的合计：图标、名称、占比、金额和一条比例条
struct CategoryTotalRow: View {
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

/// 打开分类明细（`CategoryStatsView`）时带的值：首页按值推进，卡片详情的分类统计弹出面板
struct CategoryStatsRoute: Hashable {
    let item: MonthStats.CategoryTotal
    let type: EntryType
    let currency: CurrencyCode
    let onlyCurrency: Bool
    let accountID: String?
    let from: Date?
    let to: Date?
    /// 卡片详情里点进来的：只看从卡里这个币种扣款（入账）的（`RecordFilter.currency`，和详情里的流水、分类统计一样）
    var chargedCurrency: CurrencyCode? = nil
}

/// 一个分类这段时间的明细：大类下面的小类，和这段时间记在这个分类上的每一笔。
/// 金额是 `currency`；每一笔只看这个币种（`onlyCurrency`，全部账户的换算金额不限）、这个账户（`accountID`）。
/// 首页是推进来的（左上角返回）；卡片详情没有导航栈，弹出面板（`inSheet`，左上角关闭）
struct CategoryStatsView: View {
    let route: CategoryStatsRoute
    var inSheet = false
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
                            // 一张卡里的：和卡片详情一样只写这张卡那一边，金额带正负号
                            RecordRowView(row: row, showAccount: accountID == nil, timeOnly: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .recordSwipe(row, state: $swipe)
                    }
                }
            }
        }
        // 「合计」离返回按钮和「记一笔」一样近；顶部一行在按钮下面已经留了 `topBarBottom`
        .contentMargins(.top, ListTop.gap - AppLayout.topBarBottom, for: .scrollContent)
        .environment(\.defaultMinListHeaderHeight, 14)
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
                        Image(systemName: inSheet ? "xmark" : "chevron.left")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color.primary)
                            .frame(width: GlassControls.size, height: GlassControls.size)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel(inSheet ? LocalizedStringKey("关闭") : LocalizedStringKey("返回"))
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
            // 一张卡里的不用首页的看法：合成一单的几笔在首页只留一行，留的可能是别的卡上的那一笔；
            // 分类统计只算已入账的，这里也只列已入账的
            let inAccount = accountID != nil
            let filter = RecordFilter(
                accountID: accountID, currency: route.chargedCurrency, from: from, to: to, entryType: type,
                categoryID: item.categoryID ?? RecordFilter.uncategorized, feed: !inAccount, mergeFees: true
            )
            rows = await store.records(filter, after: nil, limit: 200).filter {
                (!onlyCurrency || $0.record.currency == currency) && (!inAccount || $0.record.status == .posted)
            }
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
