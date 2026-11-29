import SwiftUI
import UIKit
import BKModel

/// 资产页交给卡包的操作：弹出各个页面
struct WalletActions {
    /// 打开了一张卡（它的标识）或返回了卡包（nil）：资产页据此隐藏标签栏
    var selectionChanged: (String?) -> Void = { _ in }
    var addAccount: () -> Void = {}
    /// 卡包状态的「更多」
    var manageAccounts: () -> Void = {}
    /// 点卡包正面：各币种明细
    var openNetWorth: () -> Void = {}
    var openInfo: () -> Void = {}
    var openFace: () -> Void = {}
    var openRecord: (RecordRow) -> Void = { _ in }
    /// 详情的分类统计里点了一个分类
    var openCategory: (CategoryStatsRoute) -> Void = { _ in }
    /// 流水左滑露出的两个按钮；删除在列表里确认过才到这里
    var editRecord: (RecordRow) -> Void = { _ in }
    var deleteRecord: (RecordRow) -> Void = { _ in }
    /// 流水的时间段选了「自定义…」
    var chooseCustomPeriod: () -> Void = {}
}

/// 资产页通过它换详情里流水的时间段（自定义时间的面板），再点一次标签栏的「资产」时让卡包滚回顶部。
@MainActor
final class WalletBridge {
    weak var controller: WalletController?

    func setPeriod(_ period: RecordPeriod) {
        controller?.setPeriod(period)
    }

    func scrollToTop() {
        controller?.scrollToTop()
    }
}

/// 卡包和卡片详情。界面和转场是 UIKit（`WalletController`），卡面、标题区、详情内容和每一行流水仍由 SwiftUI 画。
struct WalletPage: UIViewControllerRepresentable {
    /// 卡包顺序：使用中的卡在前，已停用的卡在后
    let accounts: [Account]
    let activeCount: Int
    /// 卡包里卡面上显示的余额（换算成「我的」主要币种，多币种的卡是合计）；打开的那张卡另外显示正在看的币种
    let balanceTexts: [String: String]
    let revision: Int
    let store: LedgerStore
    let rates: ExchangeRateStore
    let detail: WalletDetailModel
    let bridge: WalletBridge
    let actions: WalletActions

    func makeUIViewController(context: Context) -> WalletController {
        let controller = WalletController(store: store, rates: rates, detail: detail)
        bridge.controller = controller
        return controller
    }

    func updateUIViewController(_ controller: WalletController, context: Context) {
        controller.actions = actions
        controller.update(accounts: accounts, activeCount: activeCount, balanceTexts: balanceTexts, revision: revision)
    }
}

/// 资产页的卡包 → 点按卡片展开详情 → 返回。
///
/// 最上面是一个卡包（口袋，`WalletPocketView`），正面写着净资产，右上角是玻璃按钮。卡包下面是外面的一叠卡：
/// 往上滑时一张一张塞进卡包（一次只动一张，最后一张一直留在外面），往下滑一张一张拿出来，每塞好、拿出一张震一下。
/// 滚动区什么也不画，只用来接住手指：滑了多远决定塞进去几张（`PocketTuck`），停手时停在整张的位置。
/// 塞进去的卡放进卡包视图里（衬里上面、正面下面），只画最后塞进去的那张；打开详情时整个卡包连同里面的卡作为一块淡出。
///
/// 转场参考 Apple 钱包：选中的卡片移到顶部；它上面的卡一边上移一边缩小，收到选中卡片后面；
/// 它下面的卡同时向下落出屏幕；详情内容从屏幕底下整块升上来。返回时内容整块退到屏幕底下，卡片回到原位，
/// 下面的卡同时升回来，像原来一样压住它的下半部分。
///
/// 做法和钱包一样用 UIKit + Core Animation（ADR 0012）：
/// - 每张卡只有一个视图，放在卡包和详情两个滚动区的上层，按滚动距离摆放：卡包里的卡跟卡包滚动，选中的卡跟详情滚动。
///   层级始终按卡包顺序，下面的卡压在选中的卡和详情内容上面；
/// - 打开 / 关闭时把卡片的模型位置直接改成终点，再加 Core Animation 的叠加动画（`CardMotion`），由系统渲染进程播放，
///   主线程读流水、生成列表行都不影响动画。动画途中滚动或再次点按，新的位移叠加上去，卡片从当前位置平滑转向；
/// - 卡片不接收触摸。点按由下面的滚动区识别，再按卡片显示的位置（动画途中也是）找到点中的卡；
///   拖动卡片就是拖动下面的滚动区，所以点开马上能滑，返回一开始卡包就能滑、能点；
/// - 顶部按钮（`WalletTopBar`）也是 UIKit 的液态玻璃，和卡片同时开始动画；
/// - 屏幕外的卡不画（隐藏，不参与合成）。打开 / 关闭时只有起点或终点在屏幕上的卡做动画，
///   卡包滚到很下面时，上面滚出屏幕的卡不跟着飞进来，下面看不见的卡也不用落下去。
final class WalletController: UIViewController, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    var actions = WalletActions()

    private let store: LedgerStore
    private let rates: ExchangeRateStore
    private let detailModel: WalletDetailModel

    // 从下到上：详情列表、卡包的滚动区、卡片（卡包也在这一层，在外面的卡下面）、顶部按钮。
    // 详情打开时滚动区不接收触摸，触摸落到下面的详情
    private var detailList: WalletDetailList!
    private let stackScroll = WalletStackScrollView()
    private let cardsView = UIView()
    private let pocket = WalletPocketView()
    private let topBar = WalletTopBar()
    /// 卡包正面上的数字
    private var faceHost: UIHostingController<WalletPocketFace>!
    /// 没有使用中的卡时外面那一叠最上面的「添加账户」；和「已停用」标题一样在滚动区里，跟着外面的卡移动
    private var placeholderHost: UIHostingController<WalletPlaceholder>!
    private var archivedTitleHost: UIHostingController<ArchivedPileTitle>!
    private var stackTap: UITapGestureRecognizer!
    private var detailTap: UITapGestureRecognizer!
    private var detailSwipe: UIPanGestureRecognizer!

    private var accounts: [Account] = []
    private var activeCount = 0
    private var balanceTexts: [String: String] = [:]
    private var revision: Int?
    /// 状态栏（灵动岛）高度：卡包和详情铺满屏幕，内容从它下面开始。从窗口读，SwiftUI 传进来的安全区在这里是 0
    private var safeTop: CGFloat = 0
    /// 上次布局时的宽度；变了要重新量详情格子的高度
    private var laidOutWidth: CGFloat = 0
    /// 按卡包顺序
    private var cards: [StackCardView] = []
    /// 卡包的位置和形状
    private var geometry = PocketGeometry(viewport: 0, safeTop: 0)
    /// 「添加账户」占位的高度（有使用中的卡时不显示）
    private var placeholderHeight: CGFloat = 0
    /// 算作在卡包里的卡有几张（`pocketEvents`）：有卡进去、出来时震一下、卡包弹一下。nil 时下一次滚动只记下来，不算进出
    private var pocketCount: Int?
    private let tuckHaptic = UIImpactFeedbackGenerator(style: .light)
    /// 正在用动画滚到的位置（点卡包拿出一张、回到顶部）；这时不另外推到整张的位置
    private var stackScrollTarget: CGFloat?
    /// 读屏：卡包正面（净资产）和每张卡。卡包和卡片在不接收触摸、读屏看不见的图层里，读屏元素放在滚动区里
    private lazy var faceElement = CardAccessibilityElement(accessibilityContainer: stackScroll)
    private var cardElements: [CardAccessibilityElement] = []

    /// 打开的卡在卡包里的位置
    private var selectedIndex: Int?
    /// 打开动画进行中，收在后面的卡还看得见，跟着详情滚动；之后它们已透明，滚动时不再移动（返回时再摆到选中卡的位置）
    private var behindFollowsScroll = false
    /// 下面的卡落下的距离：页面高度（外面的卡都在卡包下面，落这么多一定到屏幕外）
    private var dropDistance: CGFloat = 0
    /// 每次打开 / 关闭 +1；延迟执行的收尾据此判断自己是否已经过时
    private var motionToken = 0
    /// 正在打开 / 关闭的动画里要显示的卡：动画停稳之前，模型位置在屏幕外也不隐藏
    private var transitionCards: Set<ObjectIdentifier> = []
    /// 转场停稳的时间：之后只显示屏幕上的卡
    private static let transitionSettle: Duration = .milliseconds(900)

    init(store: LedgerStore, rates: ExchangeRateStore, detail: WalletDetailModel) {
        self.store = store
        self.rates = rates
        self.detailModel = detail
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        detailList = WalletDetailList(store: store, model: detailModel, parent: self)
        let list = detailList.tableView
        list.isHidden = true
        list.accessibilityElementsHidden = true
        view.addSubview(list)
        detailList.onScroll = { [weak self] in self?.detailScrolled() }
        detailList.onSelectRecord = { [weak self] row in self?.actions.openRecord(row) }
        detailList.onSelectCategory = { [weak self] route in self?.actions.openCategory(route) }
        detailList.onEditRecord = { [weak self] row in self?.actions.editRecord(row) }
        detailList.onDeleteRecord = { [weak self] row in self?.actions.deleteRecord(row) }
        detailList.onActivateCard = { [weak self] in self?.close() }
        detailList.onCurrencyChange = { [weak self] in self?.refreshSelectedCard() }

        stackScroll.delegate = self
        stackScroll.backgroundColor = .clear
        stackScroll.contentInsetAdjustmentBehavior = .never
        stackScroll.alwaysBounceVertical = true
        stackScroll.showsVerticalScrollIndicator = false
        stackScroll.showsHorizontalScrollIndicator = false
        stackScroll.touchesFinished = { [weak self] in
            // 手指刚抬起，滚动区还没更新拖动的状态，下一轮再看
            Task { @MainActor [weak self] in self?.snapIfIdle() }
        }
        view.addSubview(stackScroll)
        archivedTitleHost = host(ArchivedPileTitle(count: 0), in: stackScroll)
        placeholderHost = host(makePlaceholder(), in: stackScroll)

        cardsView.isUserInteractionEnabled = false
        // 读屏用卡包滚动区里的代替元素（见 rebuildAccessibility），这里的卡包和卡片视图不出现
        cardsView.accessibilityElementsHidden = true
        view.addSubview(cardsView)
        cardsView.addSubview(pocket)
        faceHost = host(makeFace(), in: pocket.faceView)
        faceHost.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        view.addSubview(topBar)
        topBar.onBack = { [weak self] in self?.close() }
        topBar.onAdd = { [weak self] in self?.actions.addAccount() }
        topBar.onManage = { [weak self] in self?.actions.manageAccounts() }
        topBar.moreMenu = { [weak self] in self?.moreMenuItems() ?? [] }
        topBar.periodMenu = { [weak self] in self?.periodMenuItems() ?? [] }

        stackTap = UITapGestureRecognizer(target: self, action: #selector(stackTapped(_:)))
        stackTap.delegate = self
        stackScroll.addGestureRecognizer(stackTap)

        detailTap = UITapGestureRecognizer(target: self, action: #selector(detailTapped(_:)))
        detailTap.delegate = self
        list.addGestureRecognizer(detailTap)

        // 右滑返回卡包（左滑不响应，避免误触）
        detailSwipe = UIPanGestureRecognizer(target: self, action: #selector(detailSwiped(_:)))
        detailSwipe.delegate = self
        list.addGestureRecognizer(detailSwipe)

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (controller: WalletController, _: UITraitCollection) in
            controller.detailList.invalidateSizes()
            controller.view.setNeedsLayout()
        }
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        settleAtTop(animated: false)
        // 第一次放进窗口后才读得到状态栏高度
        view.setNeedsLayout()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        view.setNeedsLayout()
    }

    /// SwiftUI 画的内容放进 UIKit：不使用安全区（位置由这里决定，滚到状态栏下面时内容也不移动），背景透明
    private func host<Content: View>(_ content: Content, in container: UIView) -> UIHostingController<Content> {
        let host = UIHostingController(rootView: content)
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        addChild(host)
        container.addSubview(host.view)
        host.didMove(toParent: self)
        return host
    }

    private func makeFace() -> WalletPocketFace {
        WalletPocketFace(
            store: store, rates: rates,
            // 右上角「+ 更多」胶囊的宽度，再空开一点
            trailingReserve: 2 * GlassControls.size + 12,
            labelChanged: { [weak self] label in self?.faceElement.accessibilityLabel = label }
        )
    }

    private func makePlaceholder() -> WalletPlaceholder {
        WalletPlaceholder(action: { [weak self] in self?.actions.addAccount() })
    }

    /// 外面那一叠停在顶部以下（往下拉开了一截）、手指没在拖、也不在回弹时，回到顶部。
    /// 例如回弹途中点开一张卡，滚动区停在拉开的位置，返回后外面的卡一直偏下
    private func settleAtTop(animated: Bool) {
        // 转场途中不动：卡片的位置跟着滚动位置
        guard selectedIndex == nil, transitionCards.isEmpty, stackScrollTarget == nil,
              !stackScroll.isTracking, !stackScroll.isDecelerating else { return }
        guard stackScroll.contentOffset.y < -0.5 else { return }
        if animated {
            scrollStack(to: 0)
        } else {
            stackScroll.contentOffset.y = 0
        }
    }

    /// 停在半路（一张卡塞了一半）、手指没在拖、也不在惯性滚动时，推到最近的整张：一张卡要么塞好，要么完全在外面。
    /// 惯性滚动途中按住再松开、转场途中停下时会这样
    private func snapIfIdle() {
        guard selectedIndex == nil, transitionCards.isEmpty, stackScrollTarget == nil,
              !stackScroll.isTracking, !stackScroll.isDragging, !stackScroll.isDecelerating else { return }
        let layout = stackLayout, offset = stackScroll.contentOffset.y
        guard layout.step > 0, offset > 0, offset < layout.maxScroll else { return }
        let target = (offset / layout.step).rounded() * layout.step
        guard abs(target - offset) > 0.5 else { return }
        scrollStack(to: target)
    }

    /// 用动画滚到 `offset`（系统的滚动动画，卡片每一帧跟着摆）
    private func scrollStack(to offset: CGFloat) {
        stackScrollTarget = offset
        stackScroll.setContentOffset(CGPoint(x: 0, y: offset), animated: true)
    }

    /// 点卡包：最后塞进去的那张拿出来。连点几下一张一张往外拿
    private func takeOutOne() {
        let layout = stackLayout
        let from = stackScrollTarget ?? stackScroll.contentOffset.y
        let progress = PocketTuck(scroll: from, step: layout.step, count: layout.count).progress
        guard progress > 0 else { return }
        scrollStack(to: (progress.rounded(.up) - 1) * layout.step)
    }

    // MARK: 数据

    func update(accounts: [Account], activeCount: Int, balanceTexts: [String: String], revision: Int) {
        loadViewIfNeeded()
        var needsLayout = false
        let textsChanged = balanceTexts != self.balanceTexts
        self.balanceTexts = balanceTexts
        if accounts != self.accounts || activeCount != self.activeCount {
            let selectedID = selectedIndex.map { self.accounts[$0].id }
            self.accounts = accounts
            self.activeCount = activeCount
            syncCards()
            archivedTitleHost.rootView = ArchivedPileTitle(count: accounts.count - activeCount)
            if let selectedID { keepSelection(selectedID) }
            needsLayout = true
        } else if textsChanged {
            syncCards()
        }
        if revision != self.revision {
            self.revision = revision
            detailList.reload()
        }
        // 打开的卡显示详情里的币种；卡片换了位置时上面按旧位置算过一次，这里按新位置再对一遍（没变的卡不重画）
        for index in cards.indices { refreshCard(at: index) }
        if needsLayout {
            view.setNeedsLayout()
            view.layoutIfNeeded()
        } else if textsChanged {
            rebuildAccessibility()
        }
    }

    /// 卡面上的余额：卡包里换算成「我的」主要币种（多币种的卡是合计）；打开的那张卡显示详情里正在看的币种，默认账户主币种（ADR 0018）
    private func cardBalance(_ account: Account) -> CardBalance {
        guard let selectedIndex, accounts.indices.contains(selectedIndex), accounts[selectedIndex].id == account.id else {
            return CardBalance(text: balanceTexts[account.id] ?? L("余额未知"), currency: nil)
        }
        let currency = detailModel.currency ?? account.currency
        let text = store.balances[account.id]?.item(currency)?.cardText ?? L("余额未知")
        return CardBalance(text: text, currency: account.isMultiCurrency ? currency : nil)
    }

    private func refreshCard(at index: Int) {
        guard cards.indices.contains(index), accounts.indices.contains(index) else { return }
        cards[index].update(account: accounts[index], balance: cardBalance(accounts[index]))
    }

    /// 详情里换了币种
    private func refreshSelectedCard() {
        if let selectedIndex { refreshCard(at: selectedIndex) }
    }

    /// 卡片视图和账户一一对应：新卡新建，没了的卡移除，其余更新卡面。层级按卡包顺序，后面的卡在上层（`sortIntoPocket`）
    private func syncCards() {
        var existing: [String: StackCardView] = [:]
        for card in cards { existing[card.account.id] = card }
        let width = view.bounds.width
        let size = CGSize(width: AppLayout.cardWidth(width), height: AppLayout.cardHeight(width))
        var ordered: [StackCardView] = []
        for account in accounts {
            let balance = cardBalance(account)
            if let card = existing.removeValue(forKey: account.id) {
                card.update(account: account, balance: balance)
                ordered.append(card)
            } else {
                let card = StackCardView(account: account, balance: balance)
                card.bounds = CGRect(origin: .zero, size: size)
                addChild(card.host)
                cardsView.addSubview(card)
                card.host.didMove(toParent: self)
                ordered.append(card)
            }
        }
        for card in existing.values {
            card.host.willMove(toParent: nil)
            card.removeFromSuperview()
            card.host.removeFromParent()
        }
        cards = ordered
        sortIntoPocket(tuck, force: true)
    }

    /// 详情打开时卡片换了位置（停用 / 启用）：详情保持打开，按新位置重新区分上面和下面的卡；卡片没了就直接关闭
    private func keepSelection(_ id: String) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else {
            closeImmediately()
            return
        }
        detailList.update(account: accounts[index])
        // 位置没变（例如只改了卡面、初始余额）时不动卡片，正在进行的转场继续
        guard index != selectedIndex else { return }
        selectedIndex = index
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        for (i, card) in cards.enumerated() {
            let behind = role(i) == .behind
            let transform = behind && !reduceMotion ? CardMotion.behindTransform : CATransform3DIdentity
            CardMotion.setTransform(card.layer, transform, timing: nil)
            CardMotion.setOpacity(card.layer, behind ? 0 : 1, timing: nil)
        }
        transitionCards = []
    }

    // MARK: 布局

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if let window = view.window { safeTop = window.safeAreaInsets.top }
        let bounds = view.bounds
        geometry = PocketGeometry(viewport: bounds.width, safeTop: safeTop)
        // 只改尺寸和中心：详情列表返回时带着下移的变换、卡包打开详情时带着上移的变换，这时不能设 frame；
        // 滚动区的 bounds 原点是滚动位置，不能动。详情列表和卡片一样宽（系统的滑动按钮贴着格子右边）。
        // 卡包铺满卡片这一层，塞进去的卡和外面的卡用同一套坐标
        let listSize = CGSize(width: AppLayout.cardWidth(bounds.width), height: bounds.height)
        let sizes: [(UIView, CGSize)] = [(detailList.tableView, listSize), (stackScroll, bounds.size), (cardsView, bounds.size), (pocket, bounds.size)]
        for (subview, size) in sizes {
            if subview.bounds.size != size { subview.bounds.size = size }
            subview.center = CGPoint(x: bounds.midX, y: bounds.midY)
        }
        if bounds.width != laidOutWidth {
            laidOutWidth = bounds.width
            detailList.invalidateSizes()
        }
        // 详情里按钮在状态栏下面 2pt 那一行；卡包里「+ 更多」贴着卡包正面的右上角，离右边和离上边一样远
        let inset = AppLayout.cardInset, barTop = safeTop + 2, margin = PocketGeometry.buttonMargin
        let stackTop = geometry.pocket.minY + margin - barTop
        let barFrame = CGRect(x: inset, y: barTop, width: bounds.width - 2 * inset, height: WalletTopBar.height + stackTop)
        if topBar.frame != barFrame { topBar.frame = barFrame }
        topBar.setStackOffset(top: stackTop, trailing: barFrame.maxX - (geometry.pocket.maxX - margin))
        layoutStack()
    }

    private var stackLayout: StackLayout {
        let width = view.bounds.width
        return StackLayout(
            active: activeCount,
            archived: accounts.count - activeCount,
            cardHeight: AppLayout.cardHeight(width),
            peek: AppLayout.peek(width),
            lead: activeCount == 0 ? placeholderHeight : 0,
            // 塞一张卡要滑的距离：这张卡要走的路（外面那一叠的顶端到卡包里）的一半
            step: ((geometry.outsideTop - geometry.slotTop) / 2).rounded()
        )
    }

    /// 现在塞进去了几张
    private var tuck: PocketTuck {
        let layout = stackLayout
        return PocketTuck(scroll: stackScroll.contentOffset.y, step: layout.step, count: layout.count)
    }

    /// 卡包里（没打开详情时）这一刻各处的位置
    private var positions: StackPositions {
        StackPositions(geometry: geometry, layout: stackLayout, tuck: tuck)
    }

    /// 卡包、占位、能滑多远和所有卡片的位置
    private func layoutStack() {
        let width = view.bounds.width
        guard width > 0 else { return }
        // 卡片数量、尺寸可能变了：下面改滚动位置不算塞进、拿出了一张
        pocketCount = nil
        detailList.setTopInset(safeTop)
        pocket.layout(geometry)
        faceHost.view.frame = pocket.faceView.bounds
        placeholderHeight = activeCount > 0 ? 0 : placeholderHost
            .sizeThatFits(in: CGSize(width: AppLayout.cardWidth(width), height: .greatestFiniteMagnitude)).height.rounded(.up)

        let layout = stackLayout
        // 滚动区的内容只是用来滑的：比页面高多少，就能塞进去几张（最后一张不塞）
        stackScroll.contentSize = CGSize(width: width, height: view.bounds.height + layout.maxScroll)
        if selectedIndex == nil, !stackScroll.isDragging, !stackScroll.isDecelerating {
            // 卡片变少时不停在内容外面（手指拖动和惯性滚动时不打断）
            if stackScroll.contentOffset.y > layout.maxScroll { stackScroll.contentOffset.y = layout.maxScroll }
        }

        let size = CGSize(width: AppLayout.cardWidth(width), height: layout.cardHeight)
        for card in cards where card.bounds.size != size {
            card.bounds = CGRect(origin: .zero, size: size)
        }
        placeCards()
        rebuildAccessibility()
        settleAtTop(animated: false)
        pocketCount = insideCount(positions)
    }

    /// 用 bounds 和 center 摆放：视图可能带着变换（打开详情时上移淡出），这时不能直接设 frame
    private func place(_ view: UIView, _ rect: CGRect) {
        if view.bounds.size != rect.size { view.bounds = CGRect(origin: .zero, size: rect.size) }
        view.center = CGPoint(x: rect.midX, y: rect.midY)
    }

    // MARK: 卡片位置

    private enum CardRole {
        /// 卡包里：外面的一叠，或者塞在卡包里
        case resting
        /// 选中的卡：在详情顶部，跟详情滚动
        case selected
        /// 选中卡上面、在外面的卡：收在选中卡后面，缩小，最后隐藏
        case behind
        /// 选中卡下面的卡：落出屏幕
        case below
        /// 详情打开时塞在卡包里的卡：不动，跟卡包一起淡出
        case tucked
    }

    private func role(_ index: Int, _ tuck: PocketTuck? = nil) -> CardRole {
        guard let selectedIndex else { return .resting }
        if index == selectedIndex { return .selected }
        if (tuck ?? self.tuck).amount(index) > 0 { return .tucked }
        return index < selectedIndex ? .behind : .below
    }

    /// 详情里卡片上边缘在屏幕上的位置：跟着详情往上滚；在顶部往下拉时不动
    private var detailCardTop: CGFloat { safeTop + AppLayout.detailTop - max(0, detailList.scrolledDistance) }

    private func cardTop(_ index: Int, _ role: CardRole, _ positions: StackPositions) -> CGFloat {
        switch role {
        case .resting, .tucked: positions.cardTop(index)
        case .selected, .behind: detailCardTop
        case .below: positions.cardTop(index) + dropDistance
        }
    }

    /// 按当前状态把卡片放到位：只改模型位置，不加动画，进行中的叠加动画继续叠在上面。
    /// 滚动时每一帧调用，卡片和滚动在同一帧移动
    private func placeCards(only roles: Set<CardRole>? = nil) {
        let positions = self.positions
        let x = cardsView.bounds.midX
        UIView.performWithoutAnimation {
            for (index, card) in cards.enumerated() {
                let cardRole = role(index, positions.tuck)
                if let roles, !roles.contains(cardRole) { continue }
                card.center = CGPoint(x: x, y: cardTop(index, cardRole, positions) + card.bounds.height / 2)
            }
        }
        sortIntoPocket(positions.tuck)
        placeStackItems(positions)
        cullCards(positions)
        positionAccessibility(positions)
    }

    /// 塞进去（哪怕一点点）的卡放进卡包里（衬里上面、正面下面），打开详情时跟着卡包一起淡出；其余的卡在卡包上面。
    /// 两边都是后面的卡压着前面的卡。一张卡在卡包下面开始往里塞，这时换到卡包里，看不出来。只在有卡进出时重排
    private func sortIntoPocket(_ tuck: PocketTuck, force: Bool = false) {
        guard force || cards.indices.contains(where: { (cards[$0].superview === pocket.tuckedCards) != (tuck.amount($0) > 0) }) else { return }
        for (index, card) in cards.enumerated() {
            (tuck.amount(index) > 0 ? pocket.tuckedCards : cardsView).addSubview(card)
        }
    }

    /// 「添加账户」占位和「已停用」标题跟着外面那一叠移动（它们在滚动区里，按滚动位置换算）。
    /// 滚动区在卡包下面，它们往上移到卡包后面就被挡住；整个过了卡包下沿就不再画
    private func placeStackItems(_ positions: StackPositions) {
        let inset = AppLayout.cardInset, width = AppLayout.cardWidth(view.bounds.width)
        let scrolled = stackScroll.contentOffset.y
        let layout = positions.layout
        let items: [(UIView, CGFloat, CGFloat, Bool)] = [
            (placeholderHost.view, positions.outsideTop, layout.lead, activeCount == 0),
            (archivedTitleHost.view, positions.outsideTop + layout.archivedTitleY, StackLayout.sectionTitleHeight, layout.archived > 0),
        ]
        for (item, top, height, used) in items {
            let shown = used && top + height > geometry.pocket.maxY
            if item.isHidden == shown { item.isHidden = !shown }
            if shown { place(item, CGRect(x: inset, y: top + scrolled, width: width, height: height)) }
        }
    }

    /// 卡片上边缘在 `top` 时，有没有一部分在屏幕上（多算一点阴影）
    private func isOnScreen(top: CGFloat, _ layout: StackLayout) -> Bool {
        let margin: CGFloat = 16
        return top < view.bounds.height + margin && top + layout.cardHeight > -margin
    }

    /// 屏幕外的卡、透明的卡、卡包里被后塞进去的卡挡住的卡隐藏起来，不参与绘制（阴影也不会越叠越重）；转场途中要显示的卡除外
    private func cullCards(_ positions: StackPositions) {
        let tuck = positions.tuck, topSeated = tuck.topSeated
        for (index, card) in cards.enumerated() {
            let covered = tuck.amount(index) >= 1 && topSeated.map { index < $0 } == true
            let shown = !covered && (transitionCards.contains(ObjectIdentifier(card))
                || (card.layer.opacity > 0 && isOnScreen(top: card.center.y - card.bounds.height / 2, positions.layout)))
            if card.isHidden == shown { card.isHidden = !shown }
        }
    }

    /// 转场停稳后：不再特别保留哪张卡，只显示屏幕上的。打开了详情时卡包已经淡出，连同里面的卡都不画了
    private func finishTransition(_ token: Int) {
        guard token == motionToken else { return }
        transitionCards = []
        pocket.isHidden = selectedIndex != nil
        cullCards(positions)
        settleAtTop(animated: true)
        snapIfIdle()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        placeCards(only: [.resting, .below, .tucked])
        pocketEvents(positions)
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        // 手指一拖，进行中的滚动动画就停了
        stackScrollTarget = nil
        tuckHaptic.prepare()
    }

    /// 松手后停在整张的位置：一张卡要么塞好，要么完全在外面。惯性滚动照常，快速一划可以接连塞好几张，还是一张一张地塞
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        let layout = stackLayout
        let target = targetContentOffset.pointee.y
        guard layout.step > 0, target > 0, target < layout.maxScroll else { return }
        targetContentOffset.pointee.y = (target / layout.step).rounded() * layout.step
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        stackScrollTarget = nil
        snapIfIdle()
    }

    /// 不管之前怎样，现在算作在卡包里的卡：塞好的，加上正在动、上边缘还在卡包正面后面的那张
    private func insideCount(_ positions: StackPositions) -> Int {
        let seated = positions.tuck.seatedCount
        let moving = seated < positions.layout.count && positions.tuck.amount(seated) > 0
            && positions.cardTop(seated) <= positions.geometry.face.maxY
        return seated + (moving ? 1 : 0)
    }

    /// 卡进出卡包的那一刻震一下，卡包跟着弹一下（开发与调试里能关）：
    /// - 进去：一张卡塞到底；
    /// - 出来：已经进去的卡往外拿，上边缘出了卡包正面的下沿（整张露出来）。之后它在外面停下来不再震；
    /// - 塞了一半、没塞到底又退回外面的卡没进去过，不震。
    private func pocketEvents(_ positions: StackPositions) {
        guard selectedIndex == nil, let previous = pocketCount else {
            pocketCount = insideCount(positions)
            return
        }
        var count = previous
        var entered = false, left = false
        if positions.tuck.seatedCount > count {
            count = positions.tuck.seatedCount
            entered = true
        }
        while count > 0, positions.cardTop(count - 1) > positions.geometry.face.maxY {
            count -= 1
            left = true
        }
        pocketCount = count
        guard entered || left else { return }
        tuckHaptic.impactOccurred()
        tuckHaptic.prepare()
        // 卡往上塞到底，把卡包顶起来一点；往下拿出来，把卡包带下来一点。卡包和贴在它上面的按钮一起动
        guard PocketBounce.isOn, !UIAccessibility.isReduceMotionEnabled else { return }
        for layer in [pocket.layer, topBar.layer] {
            CardMotion.addBounce(layer, amplitude: left ? 5 : -6)
        }
    }

    /// 再点一次标签栏的「资产」：塞进去的卡都拿出来（和其他标签页的系统行为一样回到顶部）。卡包是 UIKit 的滚动区，系统不会替它滚
    func scrollToTop() {
        guard selectedIndex == nil else { return }
        scrollStack(to: 0)
    }

    private func detailScrolled() {
        placeCards(only: behindFollowsScroll ? [.selected, .behind] : [.selected])
    }

    // MARK: 转场

    private func openCard(_ index: Int) {
        guard selectedIndex == nil, cards.indices.contains(index) else { return }
        // 读屏直接打开塞在卡包里的卡：先不带动画把它拿出来，变成外面的第一张
        if tuck.amount(index) > 0 {
            stackScroll.setContentOffset(CGPoint(x: 0, y: CGFloat(index) * stackLayout.step), animated: false)
        }
        motionToken += 1
        let token = motionToken
        let signpost = AppServices.signposter.beginInterval("DetailOpen")
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let account = accounts[index]

        // 滚动区停在当前位置，之后不接收触摸；塞在卡包里的卡不动，跟卡包一起淡出
        stackScrollTarget = nil
        stackScroll.setContentOffset(stackScroll.contentOffset, animated: false)
        stackScroll.isUserInteractionEnabled = false
        stackScroll.scrollsToTop = false
        stackScroll.accessibilityElementsHidden = true

        let before = cards.map(\.center.y)
        let wasShown = cards.map { !$0.isHidden }
        selectedIndex = index
        behindFollowsScroll = true
        dropDistance = view.bounds.height
        detailList.open(account)
        // 和动画同一次提交：卡面从第一帧起就是账户主币种（原币种）的余额
        refreshCard(at: index)
        topBar.setPeriodTitle(detailModel.period.title, animated: false)
        topBar.setDetail(true, animated: true)
        // 只有看得见的卡做动画：选中的卡，和本来就在屏幕上的上面、下面的卡。
        // 滚出屏幕的上面的卡直接收起来，看不见的下面的卡直接落到屏幕外
        let moving = Set(cards.indices.filter { role($0) == .selected || wasShown[$0] })
        transitionCards = Set(moving.map { ObjectIdentifier(cards[$0]) })
        placeCards()

        let transition = CardMotion.transition(reduceMotion: reduceMotion)
        for (i, card) in cards.enumerated() {
            let layer = card.layer
            let delta = before[i] - card.center.y
            guard moving.contains(i) else {
                if role(i) == .behind {
                    CardMotion.setTransform(layer, reduceMotion ? CATransform3DIdentity : CardMotion.behindTransform, timing: nil)
                    CardMotion.setOpacity(layer, 0, timing: nil)
                }
                continue
            }
            switch role(i) {
            case .selected:
                CardMotion.addMove(layer, deltaY: delta, timing: transition)
            case .behind:
                CardMotion.addMove(layer, deltaY: delta, timing: transition)
                if !reduceMotion {
                    CardMotion.setTransform(layer, CardMotion.behindTransform, timing: transition)
                }
                // 先收到后面，末段再淡出（这时已被选中的卡挡住，淡出后不再参与绘制）
                CardMotion.setOpacity(layer, 0, timing: .easeIn(0.15), delay: 0.25)
            case .below:
                CardMotion.addMove(layer, deltaY: delta, timing: reduceMotion ? transition : CardMotion.drop)
            case .resting, .tucked:
                break
            }
        }
        setHeaderShown(false, reduceMotion: reduceMotion)
        announceScreenChange()
        actions.selectionChanged(account.id)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            AppServices.signposter.endInterval("DetailOpen", signpost)
            // 收在后面的卡这时已经透明，滚动详情时不再移动它们
            guard let self, token == self.motionToken else { return }
            self.behindFollowsScroll = false
            try? await Task.sleep(for: Self.transitionSettle - .milliseconds(500))
            self.finishTransition(token)
        }
    }

    /// 详情里流水换一个时间段：顶部时间段胶囊的菜单，或自定义时间的面板
    func setPeriod(_ period: RecordPeriod) {
        detailList.setPeriod(period)
        topBar.setPeriodTitle(detailModel.period.title, animated: true)
    }

    /// 顶部时间段胶囊的菜单：常用时间段，另起一组「自定义…」（选中时写自定义的日期）
    private func periodMenuItems() -> [UIMenuElement] {
        let current = detailModel.period
        let presets: [UIMenuElement] = RecordPeriod.presets.map { period in
            UIAction(title: period.title, state: period == current ? .on : .off) { [weak self] _ in self?.setPeriod(period) }
        }
        let custom = UIAction(title: current.isCustom ? current.title : L("自定义…"), state: current.isCustom ? .on : .off) { [weak self] _ in
            self?.actions.chooseCustomPeriod()
        }
        return presets + [UIMenu(options: .displayInline, children: [custom])]
    }

    /// 详情里「更多」的菜单
    private func moreMenuItems() -> [UIMenuElement] {
        [
            UIAction(title: L("卡片信息"), image: UIImage(systemName: "creditcard")) { [weak self] _ in self?.actions.openInfo() },
            UIAction(title: L("编辑卡面"), image: UIImage(systemName: "paintbrush")) { [weak self] _ in self?.actions.openFace() },
        ]
    }

    func close() {
        guard selectedIndex != nil else { return }
        motionToken += 1
        let token = motionToken
        let signpost = AppServices.signposter.beginInterval("DetailClose")
        let reduceMotion = UIAccessibility.isReduceMotionEnabled

        // 详情停在当前位置：卡片从它现在的位置（详情滚动过就更靠上）回卡包。
        // 收在后面的卡已透明，先不带动画摆到选中卡的位置，再和它一起回去
        detailList.stopScrolling()
        placeCards(only: [.selected, .behind])
        // 卡包从这一帧起重新画出来，淡入在后面（`setHeaderShown`）
        pocket.isHidden = false
        let roles = cards.indices.map { role($0) }
        let before = cards.map(\.center.y)
        let closing = selectedIndex
        selectedIndex = nil
        // 回卡包：换回卡包里换算成主要币种的余额，和动画同一次提交
        if let closing { refreshCard(at: closing) }
        behindFollowsScroll = false
        // 只有回到屏幕上的卡做动画；回到屏幕外的直接放回卡包
        let positions = self.positions
        let moving = Set(cards.indices.filter {
            roles[$0] == .selected || isOnScreen(top: cardTop($0, .resting, positions), positions.layout)
        })
        transitionCards = Set(moving.map { ObjectIdentifier(cards[$0]) })
        placeCards()

        let transition = CardMotion.transition(reduceMotion: reduceMotion)
        for (i, card) in cards.enumerated() {
            let layer = card.layer
            let delta = before[i] - card.center.y
            guard moving.contains(i) else {
                if roles[i] == .behind {
                    CardMotion.setTransform(layer, CATransform3DIdentity, timing: nil)
                    CardMotion.setOpacity(layer, 1, timing: nil)
                }
                continue
            }
            switch roles[i] {
            case .selected:
                CardMotion.addMove(layer, deltaY: delta, timing: transition)
            case .behind:
                CardMotion.addMove(layer, deltaY: delta, timing: transition)
                CardMotion.setTransform(layer, CATransform3DIdentity, timing: transition)
                CardMotion.setOpacity(layer, 1, timing: .easeOut(0.1))
            case .below:
                // 稍晚一点，让详情内容先开始退下。下面的卡走得最远（一整屏多）：带回弹的弹簧会冲过头 4pt 左右再退回来，
                // 正好在快收完的时候，和选中的卡错开，看起来顿一下，所以用不回弹的弹簧
                CardMotion.addMove(layer, deltaY: delta, timing: transition, delay: reduceMotion ? 0 : CardMotion.riseDelay)
            case .resting, .tucked:
                break
            }
        }
        // 内容退到屏幕底下；卡包马上能滑动、能点，返回途中再点卡片会从当前位置转向重新打开
        detailList.close()
        topBar.setDetail(false, animated: true)
        stackScroll.isUserInteractionEnabled = true
        stackScroll.scrollsToTop = true
        stackScroll.accessibilityElementsHidden = false
        setHeaderShown(true, reduceMotion: reduceMotion)
        announceScreenChange()
        actions.selectionChanged(nil)
        Task { @MainActor [weak self] in
            // 详情内容已退到屏幕外，隐藏并清空。这一步要拆掉列表里的格子，
            // 0.5 秒时卡片还在收尾，所以等全部停稳再做；停稳前再点同一张卡，内容从当前位置升回来
            try? await Task.sleep(for: .milliseconds(500))
            AppServices.signposter.endInterval("DetailClose", signpost)
            guard let self, token == self.motionToken else { return }
            try? await Task.sleep(for: Self.transitionSettle - .milliseconds(500))
            guard token == self.motionToken else { return }
            self.detailList.finishClose()
            self.finishTransition(token)
        }
    }

    /// 打开的卡没了（例如数据被清空）：不带动画回到卡包
    private func closeImmediately() {
        motionToken += 1
        selectedIndex = nil
        behindFollowsScroll = false
        transitionCards = []
        pocket.isHidden = false
        for view in cards.map({ $0 as UIView }) + headerViews {
            view.layer.removeAllAnimations()
            view.layer.transform = CATransform3DIdentity
            view.layer.opacity = 1
        }
        detailList.close()
        detailList.finishClose()
        topBar.setDetail(false, animated: false)
        stackScroll.isUserInteractionEnabled = true
        stackScroll.scrollsToTop = true
        stackScroll.accessibilityElementsHidden = false
        // 这时正在 SwiftUI 更新视图的过程中，改它的状态要放到之后
        Task { @MainActor [weak self] in self?.actions.selectionChanged(nil) }
    }

    /// 卡包（连同塞在里面的卡、正面上的数字）、「添加账户」占位和「已停用」标题
    private var headerViews: [UIView] { [pocket, placeholderHost.view, archivedTitleHost.view] }

    /// 这几块随详情打开向上淡出，返回时在卡片回位后淡入。卡包整块淡出（组透明度），里面的卡不会透出衬里
    private func setHeaderShown(_ shown: Bool, reduceMotion: Bool) {
        let transition = CardMotion.transition(reduceMotion: reduceMotion)
        for view in headerViews {
            CardMotion.setTransform(view.layer, shown ? CATransform3DIdentity : CATransform3DMakeTranslation(0, -32, 0), timing: transition)
            CardMotion.setOpacity(view.layer, shown ? 1 : 0, timing: shown ? .easeIn(0.2) : .easeOut(0.18), delay: shown ? 0.18 : 0)
        }
    }

    // MARK: 手势

    /// 点外面的卡打开详情；点卡包正面看各币种明细；点拱下面露出来的卡（或衬里）拿出一张
    @objc private func stackTapped(_ recognizer: UITapGestureRecognizer) {
        let point = recognizer.location(in: cardsView)
        if let index = cardIndex(at: point, roles: [.resting]) {
            openCard(index)
        } else if geometry.faceContains(point) {
            actions.openNetWorth()
        } else if geometry.pocket.contains(point) {
            takeOutOne()
        }
    }

    @objc private func detailTapped(_ recognizer: UITapGestureRecognizer) {
        close()
    }

    @objc private func detailSwiped(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        let translation = recognizer.translation(in: view)
        let velocity = recognizer.velocity(in: view)
        // 按系统滚动的减速率估算松手后还会滑多远
        let rate = UIScrollView.DecelerationRate.normal.rawValue
        let predicted = translation.x + velocity.x / 1000 * rate / (1 - rate)
        if translation.x > 70, abs(translation.y) < 60, predicted > 140 { close() }
    }

    /// 点按位置上最上层的卡，按卡片显示的位置找（动画途中也是）。外面一叠里后面的卡压在前面的卡上；
    /// 塞在卡包里的卡不算（点它是拿出来，见 `stackTapped`）
    private func cardIndex(at point: CGPoint, roles: Set<CardRole>) -> Int? {
        for index in cards.indices.reversed() where roles.contains(role(index)) && cards[index].superview !== pocket.tuckedCards {
            let layer = cards[index].layer
            let shown = layer.presentation() ?? layer
            if shown.opacity > 0.5, shown.frame.contains(point) { return index }
        }
        return nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === stackTap {
            // 正在惯性滚动时，点一下只是让它停下（松手时推到整张的位置）
            let point = touch.location(in: cardsView)
            return !stackScroll.isDecelerating && (cardIndex(at: point, roles: [.resting]) != nil || geometry.pocket.contains(point))
        }
        if gestureRecognizer === detailTap {
            return cardIndex(at: touch.location(in: cardsView), roles: [.selected]) != nil
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === detailSwipe else { return true }
        let velocity = detailSwipe.velocity(in: view)
        // 有一行流水露着按钮时，右滑是把它合上
        return velocity.x > abs(velocity.y) && !detailList.hasOpenRow
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        // 右滑和详情的上下滚动同时识别；右滑一旦识别，手指下面的流水、按钮就不再响应点按
        gestureRecognizer === detailSwipe
    }

    // MARK: 读屏

    /// 读屏元素放在卡包的滚动区里：卡包正面（净资产，激活看各币种明细）、每张卡（激活打开，塞在卡包里的先拿出来）、
    /// 「添加账户」占位和「已停用」标题。卡片或余额变了时重建
    private func rebuildAccessibility() {
        let layout = stackLayout
        faceElement.accessibilityHint = L("查看各币种明细")
        faceElement.accessibilityTraits = .button
        faceElement.activate = { [weak self] in self?.actions.openNetWorth() }
        cardElements = accounts.indices.map { index in
            let account = accounts[index]
            let element = CardAccessibilityElement(accessibilityContainer: stackScroll)
            element.accessibilityLabel = L("\(account.spokenTitle)，\(cardBalance(account).text)")
            element.accessibilityHint = account.archived ? L("已停用，打开账户详情") : L("打开账户详情")
            element.accessibilityTraits = .button
            element.activate = { [weak self] in self?.openCard(index) }
            return element
        }
        var ordered: [Any] = [faceElement]
        if activeCount == 0, let placeholder = placeholderHost.view { ordered.append(placeholder) }
        ordered += cardElements.prefix(layout.active).map { $0 as Any }
        if layout.archived > 0, let title = archivedTitleHost.view { ordered.append(title) }
        ordered += cardElements.dropFirst(layout.active).map { $0 as Any }
        stackScroll.accessibilityElements = ordered
        positionAccessibility(positions)
    }

    /// 读屏元素放在卡片现在露出来的地方：外面的卡是没被下一张压住的那一截，塞在卡包里的是正面下面露出的那一截。
    /// 滚动区的坐标是屏幕位置加上滚动的距离
    private func positionAccessibility(_ positions: StackPositions) {
        guard cardElements.count == cards.count else { return }
        let scrolled = stackScroll.contentOffset.y
        let face = positions.geometry.face
        faceElement.accessibilityFrameInContainerSpace = face.offsetBy(dx: 0, dy: scrolled)
        for (index, element) in cardElements.enumerated() {
            let card = cards[index]
            var frame = CGRect(
                x: card.center.x - card.bounds.width / 2, y: card.center.y - card.bounds.height / 2,
                width: card.bounds.width, height: card.bounds.height
            )
            if positions.tuck.amount(index) > 0 {
                let top = max(frame.minY, face.maxY)
                frame = CGRect(x: frame.minX, y: top, width: frame.width, height: max(0, frame.maxY - top))
            } else if cards.indices.contains(index + 1), positions.tuck.amount(index + 1) == 0 {
                let next = cards[index + 1]
                frame.size.height = max(0, min(frame.height, next.center.y - next.bounds.height / 2 - frame.minY))
            }
            element.accessibilityFrameInContainerSpace = frame.offsetBy(dx: 0, dy: scrolled)
        }
    }

    private func announceScreenChange() {
        guard UIAccessibility.isVoiceOverRunning else { return }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }
}

// MARK: - 卡片

/// 卡包里的一张卡。卡面仍由 SwiftUI 的 `WalletCardView` 画；位置、缩放、倾斜和透明度由 UIKit 控制，
/// 动画时卡面不重新计算，只是整张移动。
private final class StackCardView: UIView {
    let host: UIHostingController<CardFace>
    private(set) var account: Account
    private var balance: CardBalance

    init(account: Account, balance: CardBalance) {
        self.account = account
        self.balance = balance
        host = UIHostingController(rootView: CardFace(account: account, balance: balance))
        super.init(frame: .zero)
        // 不使用安全区：卡片滚到状态栏下面时卡面不重新布局
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.frame = bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(host.view)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(account: Account, balance: CardBalance) {
        guard account != self.account || balance != self.balance else { return }
        self.account = account
        self.balance = balance
        host.rootView = CardFace(account: account, balance: balance)
    }
}

/// 卡面上的余额，和右下角的币种
private struct CardBalance: Equatable {
    var text: String
    /// 详情里多币种的卡正在看的币种；nil 时写账户的币种（「HKD +2」）
    var currency: CurrencyCode?
}

/// 已停用的卡画成灰色
private struct CardFace: View {
    let account: Account
    let balance: CardBalance

    var body: some View {
        Group {
            if account.archived {
                WalletCardView(account: account, balanceText: balance.text, currency: balance.currency).grayscale(1)
            } else {
                WalletCardView(account: account, balanceText: balance.text, currency: balance.currency)
            }
        }
        .appLocale()
    }
}

private final class CardAccessibilityElement: UIAccessibilityElement {
    var activate: () -> Void = {}

    override func accessibilityActivate() -> Bool {
        activate()
        return true
    }
}

/// 外面那一叠卡（还没有卡塞进去时）的排法：没有使用中的卡时最上面是「添加账户」占位；使用中的卡从顶端开始叠放；
/// 已停用的卡在下面，中间隔一行「已停用」标题。
private struct StackLayout {
    let active: Int
    let archived: Int
    let cardHeight: CGFloat
    let peek: CGFloat
    /// 「添加账户」占位的高度（有使用中的卡时是 0）
    let lead: CGFloat
    /// 塞进一张卡要滑的距离
    let step: CGFloat

    static let sectionTitleHeight: CGFloat = 64

    var count: Int { active + archived }

    private func pileHeight(_ count: Int) -> CGFloat {
        count > 0 ? cardHeight + CGFloat(count - 1) * peek : 0
    }

    var archivedTitleY: CGFloat { lead + pileHeight(active) }
    private var archivedTop: CGFloat { archivedTitleY + Self.sectionTitleHeight }

    /// 第 index 张卡离这一叠顶端多远
    func restY(_ index: Int) -> CGFloat {
        index < active ? lead + CGFloat(index) * peek : archivedTop + CGFloat(index - active) * peek
    }

    /// 能滑多远：除了最后一张，每张卡塞进去要滑一个 step
    var maxScroll: CGFloat { CGFloat(max(0, count - 1)) * step }
}

/// 卡包里（没打开详情时）这一刻各处的位置（屏幕坐标）。
/// 一张卡往里塞时，后面的卡一起往上补到它原来的位置，和塞卡同样的快慢；占位、标题跟着外面的卡走
private struct StackPositions {
    let geometry: PocketGeometry
    let layout: StackLayout
    let tuck: PocketTuck
    /// 外面那一叠往上移了多少
    let shift: CGFloat

    init(geometry: PocketGeometry, layout: StackLayout, tuck: PocketTuck) {
        self.geometry = geometry
        self.layout = layout
        self.tuck = tuck
        guard layout.count > 0 else {
            shift = 0
            return
        }
        let seated = min(Int(tuck.progress.rounded(.down)), layout.count - 1)
        let fraction = tuck.progress - CGFloat(seated)
        var top = layout.restY(seated)
        if fraction > 0, seated + 1 < layout.count {
            top += (layout.restY(seated + 1) - top) * PocketTuck.ease(fraction)
        }
        shift = top - layout.restY(0)
    }

    /// 外面那一叠（占位或第一张卡）的上边缘；在最上面往下拉时跟着往下
    var outsideTop: CGFloat { geometry.outsideTop - shift + tuck.pull }

    /// 卡片上边缘：在外面时排在那一叠里；往里塞时从外面第一张的位置走进卡包
    func cardTop(_ index: Int) -> CGFloat {
        let amount = tuck.amount(index)
        guard amount > 0 else { return outsideTop + layout.restY(index) }
        let from = geometry.outsideTop + layout.restY(0)
        return from + (geometry.slotTop - from) * PocketTuck.ease(amount)
    }
}

/// 没有使用中的卡时外面那一叠最上面的「添加账户」
private struct WalletPlaceholder: View {
    let action: () -> Void

    var body: some View {
        EmptyWalletCard(action: action).appLocale()
    }
}
