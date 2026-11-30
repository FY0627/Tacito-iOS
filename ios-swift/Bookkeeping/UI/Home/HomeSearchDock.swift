import SwiftUI
import UIKit

/// 首页和统计分开时（`ClassicHomeView`），首页的「+」和搜索有两份，都是没有标题的 `HomeTopBarView`，看起来一模一样：
/// 平时在支出卡片的右上角（`HomeCardButtons`，跟着列表滚）；搜索时在原来顶部一行的位置（`HomeFloatingSearchBar`，固定在上面）。
///
/// 点卡片上的搜索：顶上那份先摆到卡片上那份的位置、把它换下来，再平移到顶部一行的位置（像资产页打开卡片时按钮移到顶上），
/// 快到了再展开搜索框；卡片同时淡出，空出顶部一行（首页的 `searching`）。
/// 点关闭：搜索框先缩回圆里、「+」分出来，卡片回来，再平移回卡片的右上角，换回卡片上那份；
/// 卡片不在屏幕上（列表往下翻过了）时就地消散。
@MainActor
final class HomeSearchDock {
    enum Phase {
        /// 按钮在卡片上，顶上那份藏着
        case idle
        /// 正往上平移，还没展开搜索框
        case opening
        case searching
        /// 搜索框收起了，等着平移回卡片
        case closing
    }

    private(set) var phase = Phase.idle
    private weak var card: HomeTopBarView?
    private weak var bar: HomeTopBarView?
    /// 告诉首页搜索开没开（带 `animation`）：首页这时把卡片换成空白，空出顶部一行
    var setSearching: (Bool) -> Void = { _ in }

    /// 卡片淡出、淡入的动画
    static var animation: Animation { .smooth(duration: 0.35) }
    /// 平移开始后多久展开搜索框：平移（`HomeTopBarView.dockDuration` 的弹簧）走了八成，看起来刚到就展开，中间不停顿
    private static let expandDelay = 0.2
    /// 点关闭后多久平移回卡片：搜索框缩回圆里、「+」分出来以后，卡片也回来了
    private static let returnDelay = 0.42

    /// 卡片上那份（列表里这一格滚出屏幕再回来、卡片淡出再回来时会重新建）
    func attach(card view: HomeTopBarView) {
        card = view
        view.isHidden = phase != .idle
    }

    func attach(bar view: HomeTopBarView) {
        bar = view
        view.isHidden = phase == .idle
    }

    /// 点了卡片上的搜索
    func open() {
        guard phase == .idle, let bar else { return }
        phase = .opening
        bar.resetIdleAppearance()
        bar.isUserInteractionEnabled = true
        if let card, card.window != nil, bar.window != nil {
            bar.setDock(bar.dockOffset(toMatch: card), animated: false)
        } else {
            bar.setDock(.zero, animated: false)
        }
        bar.isHidden = false
        card?.isHidden = true
        setSearching(true)
        bar.setDock(.zero, animated: true)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.expandDelay))
            guard let self, self.phase == .opening else { return }
            self.phase = .searching
            self.bar?.startSearching()
        }
    }

    /// 顶上那份展开或收起了搜索（点了它的搜索、关闭）
    func barSearchingChanged(_ searching: Bool) {
        if searching {
            if phase == .opening { phase = .searching }
            return
        }
        guard phase == .searching || phase == .opening else { return }
        phase = .closing
        // 平移回去的途中不接收点按：这时再展开会和平移打架
        bar?.isUserInteractionEnabled = false
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.returnDelay))
            self?.returnToCard()
        }
    }

    private func returnToCard() {
        guard phase == .closing, let bar else { return }
        let finish: () -> Void = { [weak self] in
            guard let self, self.phase == .closing, let topBar = self.bar else { return }
            self.phase = .idle
            self.card?.isHidden = false
            topBar.isHidden = true
            topBar.setDock(.zero, animated: false)
            topBar.isUserInteractionEnabled = true
        }
        if let card, card.window != nil, bar.window != nil, Self.isOnScreen(card) {
            bar.setDock(bar.dockOffset(toMatch: card), animated: true) { _ in finish() }
        } else {
            bar.dissolve(completion: finish)
        }
    }

    private static func isOnScreen(_ view: UIView) -> Bool {
        guard let window = view.window else { return false }
        let frame = view.convert(view.bounds, to: window)
        return frame.minY >= 0 && frame.maxY <= window.bounds.height
    }
}

/// 支出卡片右上角的「+」和搜索（平时那份）。点搜索交给 `HomeSearchDock`：顶上那份从这里平移上去再展开
struct HomeCardButtons: UIViewRepresentable {
    let dock: HomeSearchDock
    let add: () -> Void

    func makeUIView(context: Context) -> HomeTopBarView {
        let view = HomeTopBarView(titled: false)
        view.onSearchTap = { [weak dock] in dock?.open() }
        dock.attach(card: view)
        return view
    }

    func updateUIView(_ view: HomeTopBarView, context: Context) {
        view.onAdd = add
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: HomeTopBarView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 320, height: HomeTopBarView.height)
    }
}

/// 顶部一行位置上的那份：平时藏着，搜索时在这里展开搜索框（和原来首页顶部一行同样的位置、同样的搜索和筛选）
struct HomeFloatingSearchBar: UIViewRepresentable {
    @Binding var query: String
    @Binding var scope: HomeView.SearchScope
    @Binding var searching: Bool
    let dock: HomeSearchDock
    let add: () -> Void

    func makeUIView(context: Context) -> HomeTopBarView {
        let view = HomeTopBarView(titled: false)
        view.restoreSearching(searching)
        dock.attach(bar: view)
        return view
    }

    func updateUIView(_ view: HomeTopBarView, context: Context) {
        view.bind(query: $query, scope: $scope, searching: $searching, searchingAnimation: HomeSearchDock.animation, add: add)
        let notifyHome = view.onSearchingChange
        view.onSearchingChange = { [weak dock] value in
            notifyHome(value)
            dock?.barSearchingChanged(value)
        }
        let binding = $searching
        dock.setSearching = { value in
            withAnimation(HomeSearchDock.animation) { binding.wrappedValue = value }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: HomeTopBarView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 320, height: HomeTopBarView.height)
    }
}
