import SwiftUI
import UIKit

/// 首页顶部一行，放进 SwiftUI 的首页。搜索框里打的字和「全部 / 支出 / 收入 / 转帐」通过绑定交给首页去查；「+」是记一笔。
/// 左边的标题是首页按什么看（`title`），点开是换时间段的菜单（`periodMenu`）。展开、收起搜索告诉首页（`searching`）。
struct HomeTopBar: UIViewRepresentable {
    @Binding var query: String
    @Binding var scope: HomeView.SearchScope
    /// 搜索框展开着：首页这时收起卡片和这段时间的流水，只列搜索结果
    @Binding var searching: Bool
    let title: String
    let periodMenu: @MainActor () -> [UIMenuElement]
    let add: () -> Void

    func makeUIView(context: Context) -> HomeTopBarView {
        HomeTopBarView(titled: true)
    }

    func updateUIView(_ view: HomeTopBarView, context: Context) {
        view.bind(query: $query, scope: $scope, searching: $searching, add: add)
        view.periodMenu = periodMenu
        view.setTitle(title)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: HomeTopBarView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 320, height: HomeTopBarView.height)
    }
}

/// 首页顶部一行（UIKit 液态玻璃，和资产页顶部按钮同一种做法，共用部分在 `GlassControls`）。
///
/// 平时：左边大标题是按什么看（「周」「月」「季度」「年」「自定义」，和资产页的「资产」一样的位置和字号，写不下时字缩小），
/// 后面一个小箭头，点开换时间段；右边「+」（记一笔）和搜索两个圆形按钮。
/// 点搜索：「+」先像水滴一样并进右边的圆，紧接着搜索框从圆里向左分出来，最左边再分出「全部 / 支出 / 收入 / 转帐」的下拉按钮，
/// 代替标题；右边的圆留在原地变成关闭按钮。
/// 点关闭：把展开动画倒过来播放，搜索框和下拉按钮沿原路缩回圆里；快缩完时「+」从圆里分出来，冲过一点再弹回原处，标题回来。
/// 首页和统计分开时（`titled: false`）左边没有标题，有两份：支出卡片里一份、顶部一行的位置一份，
/// 搜索时顶上那份从卡片的位置平移上来再展开（`setDock`，见 `HomeSearchDock`）。
///
/// 右边的圆不用系统的交互玻璃：系统按住的效果会让它浮在上层、不和分出来的玻璃融合，
/// 看起来像一个圆盖在水滴上面。按下的鼓起和松手的回弹由 `GlassControls.pressFeedback` 做。
@MainActor
final class HomeTopBarView: UIView, UITextFieldDelegate {
    var onQueryChange: (String) -> Void = { _ in }
    /// 搜索框展开、收起
    var onSearchingChange: (Bool) -> Void = { _ in }
    /// 关闭搜索：清空关键字，回到「全部」
    var onClose: () -> Void = {}
    /// 记一笔
    var onAdd: () -> Void = {}
    /// 「全部 / 支出 / 收入」的菜单项，每次打开菜单时生成
    var scopeMenu: () -> [UIMenuElement] = { [] }
    /// 换时间段的菜单项，每次打开菜单时生成
    var periodMenu: @MainActor () -> [UIMenuElement] = { [] }
    /// 点搜索时不在这里展开，交给别处（支出卡片里那份：交给顶上那份平移上去再展开，`HomeSearchDock`）
    var onSearchTap: (() -> Void)?

    static let height = GlassControls.size
    /// 「+」并进圆里之后搜索框才开始分出来
    private static let splitDelay = 0.1
    /// 合上时搜索框缩到差不多了，「+」再分出来
    private static let addReturnDelay = 0.24

    /// 左上角的时间段：大字加一个向下的小箭头，点开是菜单
    private let titleButton = UIButton(configuration: .plain())
    private var title = ""
    /// 上次排好的标题字号和宽度，标题、宽度、字号设置没变时不重排
    private var titleLayoutKey = ""
    private let container = GlassControls.container()
    /// 平时没有玻璃效果，叠在圆的下面；展开前一刻加上玻璃，和圆完全重叠，再一起分开（`setSplit`）
    private let scopeGlass = GlassControls.capsule(nil)
    private let fieldGlass = GlassControls.capsule(nil)
    /// 右边的圆：平时是搜索按钮，展开后是关闭按钮
    private let circleGlass = GlassControls.capsule(GlassControls.glass(interactive: false))
    /// 搜索左边的「+」：搜索时并进右边的圆，停稳后去掉玻璃效果（叠在圆下面）
    private let addGlass = GlassControls.capsule(GlassControls.glass())
    private let addButton = GlassControls.iconButton("plus", label: L("记一笔"))
    private let searchButton = GlassControls.iconButton("magnifyingglass", label: L("搜索流水"))
    private let closeButton = GlassControls.iconButton("xmark", label: L("关闭搜索"))
    private let scopeButton = UIButton(configuration: GlassControls.pillConfiguration(L("全部")))
    private let fieldIcon = UIImageView(image: UIImage(
        systemName: "magnifyingglass",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
    ))
    private let textField = UITextField()

    /// 左边有没有时间段标题：放在首页顶部时有，放进支出卡片时没有（`HomeCardButtons`）
    private let titled: Bool
    private(set) var isSearching = false
    /// 「+」和搜索平时的位置挪开多远（`setDock`）：顶上那份从支出卡片的位置平移上来、平移回去时用；搜索时是 0
    private var dock = CGPoint.zero
    private var scopeTitle = L("全部")
    /// 上一次展开开始的时间：还没停稳时合上要从半路接着走
    private var lastMorph: CFTimeInterval = 0

    /// 搜索框里放大镜离左边的距离
    private static let iconInset: CGFloat = 14

    init(titled: Bool) {
        self.titled = titled
        super.init(frame: .zero)
        titleButton.showsMenuAsPrimaryAction = true
        titleButton.menu = GlassControls.deferredMenu { [weak self] in self?.periodMenu() ?? [] }
        titleButton.contentHorizontalAlignment = .leading
        titleButton.accessibilityTraits.insert(.header)

        container.frame = bounds
        container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(container)
        // 标题放在玻璃的上面：玻璃铺满这一行，放在下面的话点标题点到的是玻璃
        if titled { addSubview(titleButton) }
        // 圆在最上面：平时点到的是它
        for glass in [addGlass, scopeGlass, fieldGlass, circleGlass] {
            container.contentView.addSubview(glass)
        }
        addGlass.contentView.addSubview(addButton)
        addButton.addAction(UIAction { [weak self] _ in self?.onAdd() }, for: .primaryActionTriggered)
        scopeGlass.contentView.addSubview(scopeButton)
        fieldGlass.contentView.addSubview(fieldIcon)
        fieldGlass.contentView.addSubview(textField)
        circleGlass.contentView.addSubview(searchButton)
        circleGlass.contentView.addSubview(closeButton)
        GlassControls.pressFeedback([searchButton, closeButton], glass: circleGlass)

        fieldIcon.tintColor = .secondaryLabel
        fieldIcon.contentMode = .center
        searchButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if let onSearchTap = self.onSearchTap { onSearchTap() } else { self.setSearching(true) }
        }, for: .primaryActionTriggered)
        closeButton.addAction(UIAction { [weak self] _ in self?.setSearching(false) }, for: .primaryActionTriggered)
        scopeButton.showsMenuAsPrimaryAction = true
        scopeButton.menu = GlassControls.deferredMenu { [weak self] in self?.scopeMenu() ?? [] }
        scopeButton.accessibilityLabel = L("范围")

        textField.placeholder = L("商户、备注、金额、尾号")
        textField.font = UIFont.preferredFont(forTextStyle: .body)
        textField.adjustsFontForContentSizeCategory = true
        textField.textColor = .label
        textField.clearButtonMode = .whileEditing
        textField.returnKeyType = .search
        textField.autocorrectionType = .no
        textField.autocapitalizationType = .none
        textField.spellCheckingType = .no
        textField.delegate = self
        textField.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onQueryChange(self.textField.text ?? "")
        }, for: .editingChanged)

        setSplit(false)
        applyLayout()
        applyContent()
        applyInteraction()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: Self.height)
    }

    // MARK: 状态

    private var searchContent: [UIView] { [scopeButton, closeButton, fieldIcon, textField] }
    private var idleContent: [UIView] { titled ? [titleButton, addButton, searchButton] : [addButton, searchButton] }

    /// 把首页那边的绑定接上（顶部一行和支出卡片里共用）。`searchingAnimation`：展开、收起搜索时首页跟着变的动画
    func bind(
        query: Binding<String>, scope: Binding<HomeView.SearchScope>, searching: Binding<Bool>,
        searchingAnimation: Animation? = nil, add: @escaping () -> Void
    ) {
        onQueryChange = { query.wrappedValue = $0 }
        onSearchingChange = { value in
            if let searchingAnimation {
                withAnimation(searchingAnimation) { searching.wrappedValue = value }
            } else {
                searching.wrappedValue = value
            }
        }
        onAdd = add
        onClose = {
            query.wrappedValue = ""
            scope.wrappedValue = .all
        }
        scopeMenu = {
            HomeView.SearchScope.allCases.map { option -> UIMenuElement in
                UIAction(title: option.title, state: option == scope.wrappedValue ? .on : .off) { _ in scope.wrappedValue = option }
            }
        }
        setScopeTitle(scope.wrappedValue.title)
        setQuery(query.wrappedValue)
    }

    /// 重新建出来时（列表里这一格滚出屏幕又回来）接上首页记着的搜索状态：不播动画、不弹键盘、不再告诉首页
    func restoreSearching(_ searching: Bool) {
        guard searching != isSearching else { return }
        isSearching = searching
        setSplit(searching)
        GlassControls.setGlass([addGlass], !searching)
        applyInteraction()
        applyLayout()
        applyContent()
    }

    /// 展开搜索（和点搜索按钮一样）
    func startSearching() {
        setSearching(true)
    }

    // MARK: 从支出卡片平移上来（`HomeSearchDock`）

    /// 平移用的弹簧：比展开的弹簧（`GlassControls.morphDuration`）快，到了马上接着展开，中间不停顿
    static let dockDuration = 0.4

    /// 「+」和搜索挪开 `offset`。带动画时是一段不回弹的平移（像资产页打开卡片时按钮移到顶上那样）
    func setDock(_ offset: CGPoint, animated: Bool, completion: ((Bool) -> Void)? = nil) {
        dock = offset
        guard animated, window != nil else {
            UIView.performWithoutAnimation { applyLayout() }
            completion?(true)
            return
        }
        let options: UIView.AnimationOptions = [.beginFromCurrentState, .allowUserInteraction]
        if UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.25, delay: 0, options: options, animations: { self.applyLayout() }, completion: completion)
        } else {
            UIView.animate(
                springDuration: Self.dockDuration, bounce: 0, initialSpringVelocity: 0, delay: 0, options: options,
                animations: { self.applyLayout() }, completion: completion
            )
        }
    }

    /// 要挪开多远，「+」和搜索才正好盖在 `other`（另一份）的「+」和搜索上
    func dockOffset(toMatch other: HomeTopBarView) -> CGPoint {
        let target = other.convert(other.restingCircleFrame, to: self)
        let home = restingCircleFrame
        return CGPoint(x: target.minX - home.minX, y: target.minY - home.minY)
    }

    /// 支出卡片不在屏幕上时，收起搜索后就地消散（玻璃和图标一起淡掉）
    func dissolve(completion: @escaping () -> Void) {
        UIView.animate(withDuration: 0.3, delay: 0, options: [.beginFromCurrentState]) {
            self.circleGlass.effect = nil
            self.addGlass.effect = nil
            self.addButton.alpha = 0
            self.searchButton.alpha = 0
        } completion: { _ in
            completion()
        }
    }

    /// 再出来之前把消散掉的玻璃和图标放回去（不带动画；只在没在搜索时调用）
    func resetIdleAppearance() {
        UIView.performWithoutAnimation {
            circleGlass.effect = GlassControls.glass(interactive: false)
            addGlass.effect = GlassControls.glass()
            addButton.alpha = 1
            searchButton.alpha = 1
        }
    }

    private func setSearching(_ searching: Bool) {
        guard searching != isSearching else { return }
        isSearching = searching
        onSearchingChange(searching)
        applyInteraction()
        if !searching {
            textField.resignFirstResponder()
            textField.text = ""
            onClose()
        }
        guard window != nil else {
            setSplit(searching)
            GlassControls.setGlass([addGlass], !searching)
            applyLayout()
            applyContent()
            if searching { textField.becomeFirstResponder() }
            return
        }
        // 「+」可能还在上一次的半路上：从看到的位置出发
        GlassControls.freeze(addGlass)
        if searching {
            setSplit(true)
            lastMorph = CACurrentMediaTime()
            // 「+」像水滴一样并进圆里（不冲过头），停稳后只留圆这一块玻璃
            GlassControls.merge({ self.placeAdd(self.circleFrame) }, completion: { [weak self] finished in
                guard let self, finished, self.isSearching else { return }
                GlassControls.setGlass([self.addGlass], false)
            })
            // 搜索框紧接着从圆里分出来，到位时冲过一点再弹回
            GlassControls.morph({ self.placeSearch() }, delay: Self.splitDelay)
            GlassControls.swapContent(show: searchContent, hide: idleContent, showDelay: 0.22 + Self.splitDelay)
            // 搜索框已经是展开后的大小：键盘和玻璃同时出来
            textField.becomeFirstResponder()
            return
        }
        let finish: (Bool) -> Void = { [weak self] finished in
            // 缩回去停稳了：只留圆这一块玻璃（中途又展开了就不动）
            guard let self, finished, !self.isSearching else { return }
            self.setSplit(false)
        }
        // 「+」先和圆重叠着加回玻璃，等搜索框缩得差不多了再分出来
        GlassControls.setGlass([addGlass], true)
        if CACurrentMediaTime() - lastMorph >= GlassControls.morphSettle + Self.splitDelay {
            // 展开已经停稳：把展开动画倒过来播放
            let scopeFrom = GlassControls.frame(of: scopeGlass), fieldFrom = GlassControls.frame(of: fieldGlass)
            let circle = circleFrame
            GlassControls.reverseMorph({ progress in
                self.placeSearch(scope: GlassControls.lerp(scopeFrom, circle, progress), field: GlassControls.lerp(fieldFrom, circle, progress))
            }, completion: finish)
        } else {
            // 还在展开的半路：从当前位置直接回去，不回弹
            GlassControls.morph({ self.placeSearch(scope: self.circleFrame, field: self.circleFrame) }, bounce: 0, completion: finish)
        }
        GlassControls.split({ self.placeAdd(self.addFrame) }, delay: Self.addReturnDelay)
        GlassControls.swapContent(show: idleContent, hide: searchContent)
    }

    /// 搜索框和下拉按钮是不是单独的玻璃（展开时和展开、合上的途中）
    private func setSplit(_ split: Bool) {
        GlassControls.setGlass([scopeGlass, fieldGlass], split)
        scopeGlass.isUserInteractionEnabled = split
        fieldGlass.isUserInteractionEnabled = split
    }

    func setScopeTitle(_ title: String) {
        guard title != scopeTitle else { return }
        scopeTitle = title
        UIView.performWithoutAnimation {
            scopeButton.configuration = GlassControls.pillConfiguration(title)
            scopeButton.layoutIfNeeded()
        }
        setNeedsLayout()
    }

    /// 正在看的时间段换了：标题淡出淡入
    func setTitle(_ newTitle: String) {
        guard newTitle != title else { return }
        let first = title.isEmpty
        title = newTitle
        titleButton.accessibilityLabel = newTitle
        titleLayoutKey = ""
        if first || window == nil {
            layoutTitle()
        } else {
            UIView.transition(with: titleButton, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.layoutTitle()
            }
        }
    }

    /// 标题按 34pt（跟着系统字号）写，写不下时缩小，最小到一半
    private func layoutTitle() {
        guard titled else { return }
        let size = GlassControls.size, gap = GlassControls.gap
        let room = max(0, bounds.width - 2 * size - 2 * gap - 4)
        let base = UIFontMetrics(forTextStyle: .largeTitle).scaledValue(for: 34)
        let key = "\(title)|\(room)|\(base)"
        guard key != titleLayoutKey else { return }
        titleLayoutKey = key
        let chevronWidth: CGFloat = 22
        let fullWidth = (title as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: base, weight: .bold)]).width
        let fontSize = fullWidth + chevronWidth <= room || fullWidth == 0
            ? base : max(base * 0.5, floor(base * (room - chevronWidth) / fullWidth))
        var config = UIButton.Configuration.plain()
        var text = AttributedString(title)
        text.font = UIFont.systemFont(ofSize: fontSize, weight: .bold)
        config.attributedTitle = text
        config.image = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold))
        config.imagePlacement = .trailing
        config.imagePadding = 6
        config.baseForegroundColor = .label
        config.titleLineBreakMode = .byTruncatingTail
        config.contentInsets = .zero
        config.imageColorTransformer = UIConfigurationColorTransformer { _ in .secondaryLabel }
        titleButton.configuration = config
        let width = min(room, titleButton.sizeThatFits(CGSize(width: room, height: size)).width)
        titleButton.frame = CGRect(x: 4, y: 0, width: width, height: size)
    }

    /// 首页改了关键字（例如关闭后清空）。正在打拼音时不改，免得打断输入法
    func setQuery(_ query: String) {
        guard textField.text != query, textField.markedTextRange == nil else { return }
        textField.text = query
    }

    // MARK: 布局

    override func layoutSubviews() {
        super.layoutSubviews()
        applyLayout()
    }

    /// 右边的圆在这一行里平时的位置（没挪开时）
    var restingCircleFrame: CGRect {
        CGRect(x: bounds.width - GlassControls.size, y: 0, width: GlassControls.size, height: GlassControls.size)
    }

    private var circleFrame: CGRect {
        restingCircleFrame.offsetBy(dx: dock.x, dy: dock.y)
    }

    /// 「+」平时的位置：搜索按钮左边，隔开一个间距（不和圆连在一起）
    private var addFrame: CGRect {
        CGRect(
            x: bounds.width - 2 * GlassControls.size - GlassControls.gap + dock.x, y: dock.y,
            width: GlassControls.size, height: GlassControls.size
        )
    }

    /// 按当前状态摆放全部（不带动画的布局）
    private func applyLayout() {
        let size = GlassControls.size
        layoutTitle()
        GlassControls.place(circleGlass, circleFrame)
        searchButton.frame = CGRect(x: 0, y: 0, width: size, height: size)
        closeButton.frame = CGRect(x: 0, y: 0, width: size, height: size)
        addButton.frame = CGRect(x: 0, y: 0, width: size, height: size)
        placeAdd(isSearching ? circleFrame : addFrame)
        placeSearch()
    }

    /// 下拉按钮和搜索框按当前状态摆放；在动画里调用时就是动画的终点
    private func placeSearch() {
        guard isSearching else {
            placeSearch(scope: circleFrame, field: circleFrame)
            return
        }
        let size = GlassControls.size, gap = GlassControls.gap
        let scope = CGRect(x: 0, y: 0, width: GlassControls.pillWidth(scopeButton), height: size)
        let left = scope.maxX + gap
        let field = CGRect(x: left, y: 0, width: max(size, bounds.width - size - gap - left), height: size)
        placeSearch(scope: scope, field: field)
    }

    private func placeSearch(scope: CGRect, field: CGRect) {
        let size = GlassControls.size
        GlassControls.place(scopeGlass, scope)
        scopeButton.frame = CGRect(origin: .zero, size: scope.size)
        GlassControls.place(fieldGlass, field)
        fieldIcon.frame = CGRect(x: Self.iconInset, y: 0, width: 17, height: size)
        let textX = Self.iconInset + 17 + 8
        textField.frame = CGRect(x: textX, y: 0, width: max(0, field.width - textX - 10), height: size)
    }

    private func placeAdd(_ rect: CGRect) {
        GlassControls.place(addGlass, rect)
    }

    private func applyContent() {
        for view in idleContent { view.alpha = isSearching ? 0 : 1 }
        for view in searchContent { view.alpha = isSearching ? 1 : 0 }
    }

    /// 只有看得见的按钮接收点按和读屏
    private func applyInteraction() {
        searchButton.isUserInteractionEnabled = !isSearching
        addButton.isUserInteractionEnabled = !isSearching
        addGlass.isUserInteractionEnabled = !isSearching
        closeButton.isUserInteractionEnabled = isSearching
        scopeButton.isUserInteractionEnabled = isSearching
        textField.isUserInteractionEnabled = isSearching
        accessibilityElements = isSearching ? [scopeButton, textField, closeButton] as [UIView] : idleContent
        titleButton.isUserInteractionEnabled = !isSearching
    }

    /// 只有玻璃和时间段标题接收触摸，空白处不挡住下面的列表
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        if !isSearching, hit.isDescendant(of: titleButton) { return hit }
        return [addGlass, scopeGlass, fieldGlass, circleGlass].contains(where: { hit.isDescendant(of: $0) }) ? hit : nil
    }

    // MARK: 输入

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    func textFieldShouldClear(_ textField: UITextField) -> Bool {
        onQueryChange("")
        return true
    }
}
