import SwiftUI
import UIKit

/// 页面顶部一行的磨砂背景：列表滚到这一行下面时出现，往下渐渐变淡。首页、统计页、「我的」用。
///
/// 不用系统的滚动边缘效果：系统的效果按这一行里的文字决定画在哪，首页搜索展开、标题淡出时它会突然消失。
/// 这里只看列表有没有滚到下面，搜索展开、收起都不变。
struct TopBarBackdrop: View {
    let visible: Bool

    var body: some View {
        Rectangle()
            .fill(.bar)
            .mask {
                LinearGradient(
                    stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.65), .init(color: .clear, location: 1)],
                    startPoint: .top, endPoint: .bottom
                )
            }
            // 往下多盖一点，渐变到透明；往上盖住状态栏
            .padding(.bottom, -18)
            .ignoresSafeArea(edges: .top)
            .opacity(visible ? 1 : 0)
            .animation(.easeOut(duration: 0.2), value: visible)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension View {
    /// 列表有没有滚到顶部那一行下面（给 `TopBarBackdrop` 用）；同时关掉系统的上边缘效果，免得画两层
    func trackingScrollUnderTopBar(_ scrolled: Binding<Bool>) -> some View {
        scrollEdgeEffectHidden(true, for: .top)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 1
            } action: { _, value in
                scrolled.wrappedValue = value
            }
    }
}

/// 列表第一条内容离顶上那排按钮（或搜索框）多远：都照「记一笔」，按钮底边到第一个框 16pt（用户 2027-01-02）。
/// 系统默认是 45pt 左右
enum ListTop {
    /// 看得见的间距
    static let gap: CGFloat = 16
    /// 系统导航栏的底边比按钮底边低 10pt，列表顶上再留这么多就是 `gap`
    static let margin: CGFloat = 6
    /// 第一组有标题时，标题文字上面系统自己留了 13pt：列表顶上不再留，标题再往上提 7pt，文字离按钮就是 `gap`
    static let titleLift: CGFloat = 7
}

extension View {
    /// 有系统导航栏的列表：第一个框离按钮和「记一笔」一样近。
    /// `titled`：第一组有标题，量到标题文字，标题上另加 `.padding(.top, -ListTop.titleLift)`
    func compactListTop(titled: Bool = false) -> some View {
        contentMargins(.top, titled ? 0 : ListTop.margin, for: .scrollContent)
            .environment(\.defaultMinListHeaderHeight, 14)
    }
}

/// 列表第一组的位置，从状态栏下面算
struct FirstBoxPosition: Equatable {
    /// 第一个白框的顶端
    let box: CGFloat
    /// 分组标题文字的底边
    let title: CGFloat
}

/// 首页第一组的实际位置。系统列表顶上的间距随系统版本、字号变，所以不写死：
/// 首页、统计、「我的」由系统排（同一种列表，上面的顶部一行一样高），资产页不是系统列表，跟着首页排，四个标签页的第一个白框一样高。
/// 资产页的净资产卡里的边距也照着首页合计那一格（系统给格子留的边距），两张卡一样高。
/// 资产页只读这里，不往回写：首页量出来的不受资产页影响
@MainActor
@Observable
final class FirstBoxLayout {
    static let shared = FirstBoxLayout()
    var home: FirstBoxPosition?
    /// 首页合计那一格里，内容离白框上、左、下的距离（右边和左边一样）
    var homeRowInsets: EdgeInsets?
}

/// 放在列表一格的内容上，量出内容离这一格白框的距离（系统给格子留的边距）
struct RowInsetsProbe: UIViewRepresentable {
    let report: @MainActor (EdgeInsets) -> Void

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: Probe, context: Context) {
        uiView.report = report
        uiView.scheduleMeasure()
    }

    final class Probe: UIView {
        var report: @MainActor (EdgeInsets) -> Void = { _ in }

        override func layoutSubviews() {
            super.layoutSubviews()
            scheduleMeasure()
        }

        /// 放到布局之后：这时格子的大小排好了
        func scheduleMeasure() {
            Task { [weak self] in self?.measure() }
        }

        private func measure() {
            var view = superview
            while let current = view, !(current is UICollectionViewCell) { view = current.superview }
            guard let cell = view as? UICollectionViewCell, cell.bounds.height > 0 else { return }
            let frame = convert(bounds, to: cell)
            // 内容不一定撑满一行，右边不量
            report(EdgeInsets(top: frame.minY, leading: frame.minX, bottom: cell.bounds.height - frame.maxY, trailing: frame.minX))
        }
    }
}

extension View {
    /// 列表顶部的内边距，给 `FirstBoxProbe` 用：内边距变了要重新算
    func trackingListInset(_ inset: Binding<CGFloat>) -> some View {
        onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.top } action: { _, value in
            inset.wrappedValue = value
        }
    }
}

/// 放在列表第一组的分组标题上，算出这一组停在顶部时的位置。
/// 用列表内容里的坐标算，滚动和下拉都不影响结果，也不用每帧计算。
struct FirstBoxProbe: UIViewRepresentable {
    /// 这个值变了 SwiftUI 才会调 `updateUIView` 重新算；算的时候读列表自己的内边距
    let listInset: CGFloat
    let report: @MainActor (FirstBoxPosition) -> Void

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: Probe, context: Context) {
        uiView.report = report
        uiView.scheduleMeasure()
    }

    final class Probe: UIView {
        var report: @MainActor (FirstBoxPosition) -> Void = { _ in }

        override func layoutSubviews() {
            super.layoutSubviews()
            scheduleMeasure()
        }

        /// 放到布局之后：这时列表的格子都排好了
        func scheduleMeasure() {
            Task { [weak self] in self?.measure() }
        }

        private func measure() {
            var view = superview
            while let current = view, !(current is UICollectionView) { view = current.superview }
            guard let window, let list = view as? UICollectionView else { return }
            let title = convert(bounds, to: list).maxY
            guard let box = list.visibleCells.map(\.frame.minY).filter({ $0 >= title }).min() else { return }
            let top = list.convert(list.bounds.origin, to: nil).y + list.adjustedContentInset.top - window.safeAreaInsets.top
            report(FirstBoxPosition(box: top + box, title: top + title))
        }
    }
}

/// 页面顶部一行：左边大标题，右边可以有几个玻璃胶囊下拉按钮（写着当前选的，点开是菜单）。
/// 和首页、资产页的标题行一样高、一样的字号。「我的」只有标题；统计页的支出卡片里放一个没有标题的，
/// 只有选时间段的胶囊（`StatsView`，和卡片详情的时间段胶囊一样）。
struct TitleBar: UIViewRepresentable {
    struct Menu {
        /// 胶囊上写的字，例如「本月」
        let title: String
        /// 每次打开菜单时生成，显示的永远是当时的状态
        let items: @MainActor () -> [UIMenuElement]
    }

    let title: String
    /// 从左到右
    var menus: [Menu] = []

    func makeUIView(context: Context) -> TitleBarView {
        TitleBarView(title: title.loc, menuCount: menus.count)
    }

    func updateUIView(_ view: TitleBarView, context: Context) {
        for (index, menu) in menus.enumerated() {
            view.setMenu(index, title: menu.title, items: menu.items)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: TitleBarView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 320, height: GlassControls.size)
    }
}

@MainActor
final class TitleBarView: UIView {
    private let titleLabel = UILabel()
    private let container = GlassControls.container()
    private let capsules: [UIVisualEffectView]
    private let menuButtons: [UIButton]
    private var menuTitles: [String]
    private var menuItems: [@MainActor () -> [UIMenuElement]]

    init(title: String, menuCount: Int) {
        capsules = (0..<menuCount).map { _ in GlassControls.capsule(GlassControls.glass()) }
        menuButtons = (0..<menuCount).map { _ in UIButton(configuration: GlassControls.pillConfiguration("")) }
        menuTitles = Array(repeating: "", count: menuCount)
        menuItems = Array(repeating: { [] }, count: menuCount)
        super.init(frame: .zero)
        let metrics = UIFontMetrics(forTextStyle: .largeTitle)
        titleLabel.font = metrics.scaledFont(for: UIFont.systemFont(ofSize: 34, weight: .bold))
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.text = title
        titleLabel.textColor = .label
        titleLabel.accessibilityTraits = .header
        // 没有标题时只有胶囊（统计页的时间段胶囊放在支出卡片里）
        titleLabel.isHidden = title.isEmpty
        addSubview(titleLabel)

        container.frame = bounds
        container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.isHidden = menuCount == 0
        addSubview(container)
        for (index, (capsule, button)) in zip(capsules, menuButtons).enumerated() {
            container.contentView.addSubview(capsule)
            button.showsMenuAsPrimaryAction = true
            button.menu = GlassControls.deferredMenu { [weak self] in self?.menuItems[index]() ?? [] }
            capsule.contentView.addSubview(button)
        }
        accessibilityElements = (title.isEmpty ? [] : [titleLabel as UIView]) + (menuButtons as [UIView])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 胶囊上写的字和菜单；宽度跟着字变（玻璃胶囊伸缩）
    func setMenu(_ index: Int, title: String, items: @escaping @MainActor () -> [UIMenuElement]) {
        guard menuButtons.indices.contains(index) else { return }
        menuItems[index] = items
        guard title != menuTitles[index] else { return }
        let first = menuTitles[index].isEmpty
        menuTitles[index] = title
        let button = menuButtons[index]
        UIView.performWithoutAnimation {
            button.configuration = GlassControls.pillConfiguration(title)
            button.layoutIfNeeded()
        }
        setNeedsLayout()
        if !first, window != nil {
            GlassControls.morph { self.layoutIfNeeded() }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = GlassControls.size
        var widths = menuButtons.map { GlassControls.pillWidth($0) }
        // 放不下时缩最左边的胶囊（字截断），标题完整显示
        let room = bounds.width - 4 - titleLabel.intrinsicContentSize.width - CGFloat(widths.count) * GlassControls.gap
        if let first = widths.indices.first, widths.reduce(0, +) > room {
            widths[first] = max(size * 2, room - widths.dropFirst().reduce(0, +))
        }
        var x = bounds.width
        for index in menuButtons.indices.reversed() {
            x -= widths[index]
            GlassControls.place(capsules[index], CGRect(x: x, y: 0, width: widths[index], height: size))
            menuButtons[index].frame = CGRect(x: 0, y: 0, width: widths[index], height: size)
            x -= GlassControls.gap
        }
        titleLabel.frame = CGRect(x: 4, y: 0, width: max(0, x - 4), height: size)
    }

    /// 只有玻璃接收触摸，标题和空白处不挡住下面的列表
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        return capsules.contains { hit.isDescendant(of: $0) } ? hit : nil
    }
}
