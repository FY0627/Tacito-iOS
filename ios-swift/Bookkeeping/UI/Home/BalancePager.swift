import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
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

/// 首页的结余卡片，左右翻上一段 / 下一段，和主屏幕左右翻页一样：
/// 手指拖着这一页和旁边那一页一起走；松手后接着手指的速度滑到一整页停下（临界阻尼的弹簧：不回弹，中途不突然加速、不突然停住），
/// 快甩一下就翻，慢慢拖要过一半才翻；两头没有页了往外拉越拉越紧，松手弹回。滑的途中按住，停在手指下面接着拖。
/// 只摆着这一页和左右各一页（早的在左边），都是先建好的：滑的途中不新建页面、不重新排版，只挪位置（`offset`）；
/// 停稳了才把翻到的那一段交给首页（标题、下面的流水跟着换），这时才建再往外的那一页。
/// 一页算好后顺手把它前后各两页也算好放进 `BalanceCache`，翻过去时已经有数。
/// 横着拖才翻（`PagerPan`），竖着拖照样滚列表
struct BalancePager: View {
    @Binding var period: HomePeriod
    @Binding var selection: Int?
    let oldest: Date?
    let revision: Int
    let currency: String
    let cache: BalanceCache

    /// 这一页往右挪了多少：往左拖是负的，露出右边更新的一段
    @State private var offset: CGFloat = 0
    /// 一页多宽
    @State private var width: CGFloat = 0
    /// 开始拖时 `offset` 在哪（去掉两头的阻力以后）
    @State private var dragStart: CGFloat = 0
    /// 松手后正在滑的那一下；滑的途中又按住时据此算出这一刻停在哪
    @State private var glide: PagerGlide?

    private struct Slot: Hashable {
        let page: HomePeriod
        /// -1 左边（早一段），0 中间，1 右边（新一段）
        let position: Int
    }

    init(period: Binding<HomePeriod>, selection: Binding<Int?>, oldest: Date?, revision: Int, currency: String, cache: BalanceCache) {
        _period = period
        _selection = selection
        self.oldest = oldest
        self.revision = revision
        self.currency = currency
        self.cache = cache
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(slots, id: \.page) { slot in
                // 拖的时候每一下都会重新算这里；页面本身只按时间段、选中、数据比较，没变就不重画
                BalancePage(
                    period: slot.page, selected: slot.position == 0 ? selection : nil,
                    revision: revision, currency: currency, cache: cache
                ) { index in tap(index, on: slot.page) }
                .equatable()
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .offset(x: CGFloat(slot.position) * width + offset)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .clipped()
        .contentShape(Rectangle())
        .gesture(PagerPan { event in drag(event) })
        .accessibilityScrollAction { edge in
            switch edge {
            case .leading: if let older = period.older(oldest: oldest) { withoutAnimation { turn(to: older) } }
            case .trailing: if let newer = period.newer() { withoutAnimation { turn(to: newer) } }
            default: break
            }
        }
        // 从菜单换了时间段（正好还在滑）：直接停在那一段
        .onChange(of: period) { _, period in
            guard let glide, glide.origin != period else { return }
            self.glide = nil
            withoutAnimation { offset = 0 }
        }
    }

    /// 这一页和左右各一页；宽度量出来之前只有这一页
    private var slots: [Slot] {
        var slots = [Slot(page: period, position: 0)]
        guard width > 0 else { return slots }
        if let older = period.older(oldest: oldest) { slots.append(Slot(page: older, position: -1)) }
        if let newer = period.newer() { slots.append(Slot(page: newer, position: 1)) }
        return slots
    }

    private func tap(_ index: Int, on page: HomePeriod) {
        guard page == period, glide == nil else { return }
        selection = selection == index ? nil : index
        UISelectionFeedbackGenerator().selectionChanged()
    }

    // MARK: 拖动

    private func drag(_ event: PagerPan.Event) {
        guard width > 0 else { return }
        switch event {
        case .began:
            var current = offset
            if let glide {
                // 滑的途中按住：停在这一刻滑到的地方
                current = glide.value(at: CACurrentMediaTime())
                self.glide = nil
            }
            withoutAnimation {
                // 已经滑过一半了：先算成翻过去了（换成那一段、位置跟着挪一整页），看起来不动
                if current < -width / 2, let newer = period.newer() {
                    current += width
                    turn(to: newer)
                } else if current > width / 2, let older = period.older(oldest: oldest) {
                    current -= width
                    turn(to: older)
                }
                offset = current
            }
            dragStart = unresisted(current)
        case .changed(let translation):
            withoutAnimation { offset = resisted(dragStart + translation) }
        case .ended(let translation, let velocity):
            release(at: resisted(dragStart + translation), velocity: velocity)
        }
    }

    /// 松手：快甩一下就往甩的方向翻一页，慢慢放开就停到近的那一页；两头没有页了弹回来
    private func release(at x: CGFloat, velocity: CGFloat) {
        let position = -x / width
        var landing: CGFloat
        if abs(velocity) > 300 {
            landing = velocity < 0 ? position.rounded(.down) + 1 : position.rounded(.up) - 1
        } else {
            landing = position.rounded()
        }
        let limits = self.limits
        landing = min(-limits.low / width, max(-limits.high / width, landing))
        let target = -landing * width
        let step = Int(landing)
        let origin = period
        guard abs(target - x) > 0.5 else {
            withoutAnimation { offset = target }
            land(step, from: origin)
            return
        }
        let glide = PagerGlide(origin: origin, from: x, to: target, velocity: velocity, start: CACurrentMediaTime())
        self.glide = glide
        withAnimation(glide.animation, completionCriteria: .logicallyComplete) {
            offset = target
        } completion: {
            guard self.glide == glide else { return }
            self.glide = nil
            land(step, from: origin)
        }
    }

    /// 滑到了：换成那一段。`offset` 回到 0、每一页往旁边挪一格，每一页实际的位置不变，还没走完的那一点照样走完
    private func land(_ step: Int, from origin: HomePeriod) {
        withoutAnimation {
            offset = 0
            guard period == origin else { return }
            if step > 0, let newer = period.newer() {
                turn(to: newer)
            } else if step < 0, let older = period.older(oldest: oldest) {
                turn(to: older)
            }
        }
    }

    private func turn(to page: HomePeriod) {
        selection = nil
        period = page
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// 能拖到哪：往右露出早一段，往左露出新一段；没有那一段就是 0
    private var limits: (low: CGFloat, high: CGFloat) {
        (period.newer() == nil ? 0 : -width, period.older(oldest: oldest) == nil ? 0 : width)
    }

    /// 超出能拖的范围：越往外越拉不动，和系统滚动到头的回弹一样
    private func resisted(_ x: CGFloat) -> CGFloat {
        let limits = self.limits
        if x > limits.high { return limits.high + rubber(x - limits.high) }
        if x < limits.low { return limits.low - rubber(limits.low - x) }
        return x
    }

    /// `resisted` 反过来：回弹途中按住时，手指接着从这里拖
    private func unresisted(_ x: CGFloat) -> CGFloat {
        let limits = self.limits
        if x > limits.high { return limits.high + unrubber(x - limits.high) }
        if x < limits.low { return limits.low - unrubber(limits.low - x) }
        return x
    }

    private static let rubberFactor: CGFloat = 0.55

    private func rubber(_ distance: CGFloat) -> CGFloat {
        (1 - 1 / (distance * Self.rubberFactor / width + 1)) * width
    }

    private func unrubber(_ distance: CGFloat) -> CGFloat {
        let ratio = min(distance / width, 0.95)
        return (1 / (1 - ratio) - 1) * width / Self.rubberFactor
    }

    private func withoutAnimation(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }
}

/// 松手以后滑到一整页的那一下：临界阻尼的弹簧（不回弹），一开始的速度就是手指的速度，所以松手那一下是连着的。
/// 手指太快时按「刚好不冲过头」的速度算：这时就是一路减速停下，和系统滚动减速一样
private struct PagerGlide: Equatable {
    /// 多快停稳：0.36 秒左右基本到位
    static let omega: Double = 2 * .pi / 0.36

    let origin: HomePeriod
    let from: CGFloat
    let to: CGFloat
    /// SwiftUI 的弹簧要的起始速度：每秒走完全程的几倍
    let velocity: Double
    let start: CFTimeInterval

    init(origin: HomePeriod, from: CGFloat, to: CGFloat, velocity: CGFloat, start: CFTimeInterval) {
        self.origin = origin
        self.from = from
        self.to = to
        self.velocity = min(Self.omega, max(0, Double(velocity / (to - from))))
        self.start = start
    }

    var animation: Animation {
        .interpolatingSpring(mass: 1, stiffness: Self.omega * Self.omega, damping: 2 * Self.omega, initialVelocity: velocity)
    }

    /// 这一刻滑到了哪（和 `animation` 同一个弹簧）
    func value(at time: CFTimeInterval) -> CGFloat {
        let t = max(0, time - start)
        let remaining = (1 + (Self.omega - velocity) * t) * exp(-Self.omega * t)
        return to - (to - from) * CGFloat(remaining)
    }
}

/// 只认横着拖：手指先竖着走就不认，让列表滚动；横着走才开始翻页。
/// 用 UIKit 的拖动手势：要拿到松手时的速度，也要在开始之前就按方向决定认不认（SwiftUI 的拖动手势会挡住列表滚动）
struct PagerPan: UIGestureRecognizerRepresentable {
    enum Event {
        case began
        /// 从开始拖算起横着走了多少
        case changed(CGFloat)
        /// 松手（或者被打断）：走了多少、横着的速度（点 / 秒）
        case ended(CGFloat, velocity: CGFloat)
    }

    let onEvent: (Event) -> Void

    func makeUIGestureRecognizer(context: Context) -> HorizontalPanRecognizer {
        let pan = HorizontalPanRecognizer()
        pan.maximumNumberOfTouches = 1
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: HorizontalPanRecognizer, context: Context) {
        let view = recognizer.view
        switch recognizer.state {
        case .began:
            // 从开始翻页那一刻算起，手指走多少页面走多少（前面认方向走的那几点不算，页面不会一下跳过去）
            recognizer.setTranslation(.zero, in: view)
            onEvent(.began)
        case .changed:
            onEvent(.changed(recognizer.translation(in: view).x))
        case .ended:
            onEvent(.ended(recognizer.translation(in: view).x, velocity: recognizer.velocity(in: view).x))
        case .cancelled:
            onEvent(.ended(recognizer.translation(in: view).x, velocity: 0))
        default:
            break
        }
    }
}

/// 拖动手势开始之前先看方向：走了几点以后竖着的比横着的多，就不认（交给列表滚动）
final class HorizontalPanRecognizer: UIPanGestureRecognizer {
    private var origin: CGPoint?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if origin == nil, let touch = touches.first { origin = touch.location(in: view) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible, let origin, let touch = touches.first {
            let point = touch.location(in: view)
            let dx = abs(point.x - origin.x), dy = abs(point.y - origin.y)
            if dy >= dx, max(dx, dy) >= 5 {
                state = .failed
                return
            }
        }
        super.touchesMoved(touches, with: event)
    }

    override func reset() {
        super.reset()
        origin = nil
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
