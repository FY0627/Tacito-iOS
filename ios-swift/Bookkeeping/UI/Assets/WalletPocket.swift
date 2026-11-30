import SwiftUI
import UIKit
import BKModel

/// 资产页最上面的卡包（口袋）：和卡一样大、四周多出 `rim`，开口朝下。正面盖住上面一大半，下沿是一道宽拱，
/// 拱下面露出灰色的衬里和最后塞进去的那张卡。往上滑时外面的卡一张一张塞进去（`WalletController`）。
struct PocketGeometry {
    /// 卡包比卡四周多出来的
    static let rim: CGFloat = 6
    /// 状态栏下面空出来的
    static let topGap: CGFloat = 6
    /// 卡包下沿到外面第一张卡
    static let stackGap: CGFloat = 16
    /// 右上角「+ 更多」胶囊离正面右边、上边的距离（一样远）。
    /// 净资产数字的中心和胶囊的中心在同一条水平线上，数字离左边和离上边一样远（`WalletPocketFace`）
    static let buttonMargin: CGFloat = 16
    /// 和卡的圆角同心
    static let cornerRadius = AppLayout.cardCornerRadius + rim
    static let bottomCornerRadius: CGFloat = 22
    /// 正面占卡包高度的比例；拱顶比两侧高出正面高度的多少（设计稿 180 / 238、34 / 180）
    private static let faceRatio: CGFloat = 180.0 / 238.0
    private static let archRatio: CGFloat = 34.0 / 180.0

    let pocket: CGRect
    let faceHeight: CGFloat

    init(viewport: CGFloat, safeTop: CGFloat) {
        let width = AppLayout.cardWidth(viewport), height = AppLayout.cardHeight(viewport)
        pocket = CGRect(x: AppLayout.cardInset - Self.rim, y: safeTop + Self.topGap, width: width + 2 * Self.rim, height: height + 2 * Self.rim)
        faceHeight = (pocket.height * Self.faceRatio).rounded()
    }

    var face: CGRect { CGRect(x: pocket.minX, y: pocket.minY, width: pocket.width, height: faceHeight) }

    /// 拱顶比正面两侧的下沿高出多少（正面上的内容要在拱顶上面）
    static func archRise(faceHeight: CGFloat) -> CGFloat { faceHeight * archRatio }
    /// 塞好的卡的上边缘
    var slotTop: CGFloat { pocket.minY + Self.rim }
    /// 外面那一叠的上边缘
    var outsideTop: CGFloat { pocket.maxY + Self.stackGap }

    /// 正面的形状（以正面左上角为原点）：上面两个圆角，下面两个小圆角之间是一道宽拱
    static func facePath(_ size: CGSize) -> UIBezierPath {
        let w = size.width, h = size.height, r = cornerRadius, rb = bottomCornerRadius
        let mid = w / 2, sx = w / 370, rise = h * archRatio
        let path = UIBezierPath()
        path.move(to: CGPoint(x: r, y: 0))
        path.addLine(to: CGPoint(x: w - r, y: 0))
        path.addArc(withCenter: CGPoint(x: w - r, y: r), radius: r, startAngle: -.pi / 2, endAngle: 0, clockwise: true)
        path.addLine(to: CGPoint(x: w, y: h - rb))
        path.addArc(withCenter: CGPoint(x: w - rb, y: h - rb), radius: rb, startAngle: 0, endAngle: .pi / 2, clockwise: true)
        path.addCurve(to: CGPoint(x: mid, y: h - rise), controlPoint1: CGPoint(x: mid + 107 * sx, y: h - 2), controlPoint2: CGPoint(x: mid + 37 * sx, y: h - rise))
        path.addCurve(to: CGPoint(x: rb, y: h), controlPoint1: CGPoint(x: mid - 37 * sx, y: h - rise), controlPoint2: CGPoint(x: mid - 107 * sx, y: h - 2))
        path.addArc(withCenter: CGPoint(x: rb, y: h - rb), radius: rb, startAngle: .pi / 2, endAngle: .pi, clockwise: true)
        path.addLine(to: CGPoint(x: 0, y: r))
        path.addArc(withCenter: CGPoint(x: r, y: r), radius: r, startAngle: .pi, endAngle: .pi * 3 / 2, clockwise: true)
        path.close()
        return path
    }

    /// 点在正面上（不算拱下面露出来的地方）
    func faceContains(_ point: CGPoint) -> Bool {
        face.contains(point) && Self.facePath(face.size).contains(CGPoint(x: point.x - face.minX, y: point.y - face.minY))
    }
}

/// 往上滑时外面的卡一张一张塞进卡包：一次只动一张，前一张塞好下一张才开始；最后一张不塞。
/// 滑过 `step` 塞好一张，停手时停在整张的位置（`WalletController.scrollViewWillEndDragging`）
struct PocketTuck {
    /// 塞进去了几张；有小数时第 `floor` 张（从 0 数）正在往里塞
    let progress: CGFloat
    /// 在最上面往下拉开的距离（橡皮筋），外面那一叠跟着往下
    let pull: CGFloat

    init(scroll: CGFloat, step: CGFloat, count: Int) {
        var progress = step > 0 ? scroll / step : 0
        progress = min(max(progress, 0), CGFloat(max(0, count - 1)))
        // 停在整张的位置时算成整数：浮点误差不让卡停在差一点点塞好的地方，也不多震一下
        let whole = progress.rounded()
        if abs(progress - whole) < 0.001 { progress = whole }
        self.progress = progress
        pull = max(0, -scroll)
    }

    /// 第 index 张塞进去了多少：0 在外面，1 塞好了
    func amount(_ index: Int) -> CGFloat { min(max(progress - CGFloat(index), 0), 1) }

    /// 塞好了几张
    var seatedCount: Int { Int(progress.rounded(.down)) }

    /// 塞好的卡里最上面（最后塞进去）的那张；它下面的都被它挡住
    var topSeated: Int? { seatedCount > 0 ? seatedCount - 1 : nil }

    /// 一张卡从外面到塞好的快慢：一半匀速、一半两头慢，塞到底和刚开始拿出来时稍微慢一点
    static func ease(_ t: CGFloat) -> CGFloat { (t + t * t * (3 - 2 * t)) / 2 }
}

/// 卡进出卡包时卡包弹一下：「我的 › 开发与调试」里的开关，默认开
enum PocketBounce {
    static let key = "wallet.pocketBounce"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

/// 卡包（UIKit + Core Animation）：从下到上是衬里、塞进去的卡（`tuckedCards`）、正面。
/// 正面是 `CAShapeLayer`，阴影都给了 `shadowPath`，由渲染进程直接画，不用离屏渲染。
/// 打开详情时整个卡包（连同塞在里面的卡）作为一块淡出，看完回来再淡入。
final class WalletPocketView: UIView {
    /// 塞进卡包的卡放在这里：衬里上面、正面下面
    let tuckedCards = UIView()
    /// 正面；SwiftUI 画的数字放在它上面
    let faceView = UIView()
    private let lining = UIView()
    private let faceShape = CAShapeLayer()
    private var laidOut: PocketGeometry?

    /// 衬里：浅色 systemGray4，深色 systemGray3（和页面背景、阴影都分得开）
    private static let liningColor = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor.systemGray3.resolvedColor(with: traits) : UIColor.systemGray4.resolvedColor(with: traits)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        tuckedCards.isUserInteractionEnabled = false
        faceView.isUserInteractionEnabled = false
        addSubview(lining)
        addSubview(tuckedCards)
        addSubview(faceView)
        faceView.layer.insertSublayer(faceShape, at: 0)

        lining.backgroundColor = Self.liningColor
        lining.layer.cornerRadius = PocketGeometry.cornerRadius
        lining.layer.borderWidth = 0.5
        lining.layer.shadowColor = UIColor.black.cgColor
        lining.layer.shadowOffset = CGSize(width: 0, height: 2)
        lining.layer.shadowRadius = 3
        faceShape.shadowColor = UIColor.black.cgColor
        faceShape.shadowOffset = CGSize(width: 0, height: 4)
        faceShape.shadowRadius = 4

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: WalletPocketView, _: UITraitCollection) in
            view.applyColors()
        }
        applyColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 只在尺寸变了时重新生成形状
    func layout(_ geometry: PocketGeometry) {
        tuckedCards.frame = bounds
        guard laidOut?.pocket != geometry.pocket || laidOut?.faceHeight != geometry.faceHeight else { return }
        laidOut = geometry
        lining.frame = geometry.pocket
        lining.layer.shadowPath = UIBezierPath(roundedRect: lining.bounds, cornerRadius: PocketGeometry.cornerRadius).cgPath
        faceView.frame = geometry.face
        let path = PocketGeometry.facePath(geometry.face.size).cgPath
        faceShape.frame = faceView.bounds
        faceShape.path = path
        faceShape.shadowPath = path
    }

    /// 图层上的颜色不跟着深浅色自动变，换外观时重新设
    private func applyColors() {
        let traits = traitCollection
        let dark = traits.userInterfaceStyle == .dark
        faceShape.fillColor = UIColor.tertiarySystemBackground.resolvedColor(with: traits).cgColor
        faceShape.shadowOpacity = dark ? 0.35 : 0.07
        lining.layer.borderColor = (dark ? UIColor.white : UIColor.black).withAlphaComponent(0.06).cgColor
        lining.layer.shadowOpacity = dark ? 0.3 : 0.08
    }
}

/// 卡包正面：上面是净资产（大字），下面贴着拱顶是一整条「资产 + 负债」（`BalanceBar`：主题色是资产，淡的主题色是负债），
/// 条下面左边写资产、右边写负债，和条的两段对着。数字在上、条在下，撑满正面，不再空着一大块。
/// 数字的中心和右上角玻璃按钮（`WalletTopBar`）的中心在同一条水平线上；数字离左边和离上边一样远（上边按数字的顶端算），
/// 条和下面一行左右也离边这么远。点正面查看各币种明细（`WalletController` 识别点按）。
struct WalletPocketFace: View {
    let store: LedgerStore
    let rates: ExchangeRateStore
    /// 数字右边留给按钮的宽度
    let trailingReserve: CGFloat
    /// 读屏念的内容（正面在卡片图层里，读屏元素由 `WalletController` 放在卡包的滚动区里）
    var labelChanged: (String) -> Void = { _ in }

    @AppStorage(ExchangeRateStore.primaryKey) private var primaryCode = CurrencyCode.cny.rawValue
    @AppStorage(ThemeColor.key) private var themeColor = ThemeColor.defaultValue
    /// 货币符号比数字小一号
    @ScaledMetric(relativeTo: .largeTitle) private var symbolSize: CGFloat = 25

    /// 下面一行离拱顶多远
    private static let archClearance: CGFloat = 10

    var body: some View {
        let main = NetWorth(store: store, rates: rates.rates, primary: CurrencyCode(primaryCode)).main
        let net = Fmt.money(main.net, main.currency)
        let assets = Fmt.money(main.assets, main.currency)
        let liabilities = Fmt.money(main.liabilities, main.currency)
        let label = [L("资产"), assets, L("负债"), liabilities].reduce(L("\(L("净资产"))，\(net)")) { L("\($0)，\($1)") }
        let metrics = Self.figureMetrics()
        let tint = ThemeColor.color(stored: themeColor)
        // 数字顶端离正面上边多远：数字的中心对着按钮的中心
        let figureTop = PocketGeometry.buttonMargin + GlassControls.size / 2 - metrics.capHeight / 2
        GeometryReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                Text(figure(net))
                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    // 按钮离右边 `buttonMargin`，这一列离右边 `figureTop`
                    .padding(.trailing, trailingReserve + PocketGeometry.buttonMargin - figureTop)
                Spacer(minLength: 10)
                BalanceBar(assets: main.assets, liabilities: main.liabilities, tint: tint)
                HStack(alignment: .center, spacing: 12) {
                    legend("资产", assets, tint)
                    Spacer(minLength: 0)
                    legend("负债", liabilities, tint.opacity(BalanceBar.liabilityOpacity))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.top, 8)
            }
            // 左边和上边一样远；上边按数字的顶端算，不是这一行的顶端。下面一行在拱顶上面
            .padding(.horizontal, figureTop)
            .padding(.top, max(0, figureTop - metrics.capInset))
            .padding(.bottom, PocketGeometry.archRise(faceHeight: proxy.size.height) + Self.archClearance)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .accessibilityHidden(true)
        .onChange(of: label, initial: true) { labelChanged(label) }
        .appLocale()
    }

    /// 「● 资产 ¥…」：圆点是条上那一段的颜色
    private func legend(_ title: LocalizedStringKey, _ value: String, _ color: Color) -> some View {
        BalanceLegendItem(title: title, value: value, color: color)
    }

    /// 货币符号（¥、US$、HK$）比数字小一号，负号、数字、分隔符照常
    private func figure(_ text: String) -> AttributedString {
        var result = AttributedString()
        var run = ""
        var runIsSymbol = false
        for character in text + "\u{0}" {
            let end = character == "\u{0}"
            let symbol = !(character.isNumber || character.isWhitespace || ",.-−+".contains(character))
            if end || (symbol != runIsSymbol && !run.isEmpty) {
                var part = AttributedString(run)
                if runIsSymbol { part.font = Font.system(size: symbolSize, weight: .bold, design: .rounded) }
                result += part
                run = ""
            }
            if end { break }
            runIsSymbol = symbol
            run.append(character)
        }
        return result
    }

    /// 大字的数字有多高（大写字母高度，数字和它一样高），这一行的顶端到数字顶端多远（上升高度减去大写字母高度）。
    /// 首页和统计分开时的支出卡片也照这个排（`ConvertedTotalsView`）
    static func figureMetrics() -> (capHeight: CGFloat, capInset: CGFloat) {
        let size = UIFont.preferredFont(forTextStyle: .largeTitle).pointSize
        let bold = UIFont.systemFont(ofSize: size, weight: .bold)
        let font = bold.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? bold
        return (font.capHeight, max(0, font.ascender - font.capHeight))
    }
}

/// 条下面的一项「● 资产 ¥…」：圆点是条上那一段的颜色，小字标题后面跟着数。
/// 首页和统计分开时的卡片（`ConvertedTotalsView`）写支出、收入也用它，和卡包正面一个样子
struct BalanceLegendItem: View {
    let title: LocalizedStringKey
    let value: String
    let color: Color

    var body: some View {
        HStack(alignment: .center, spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(title).font(.footnote).foregroundStyle(.secondary)
                Text(value).font(.subheadline).monospacedDigit()
            }
        }
    }
}

/// 卡包正面的一整条：资产加负债是整条，左边主题色一段是资产，右边淡的主题色一段是负债，两段之间留一道缝。
/// 很小的一段也至少有条那么宽（一个圆点），看得出来有；都是 0 时是一条灰色的空条
struct BalanceBar: View {
    let assets: Int64
    let liabilities: Int64
    let tint: Color

    static let height: CGFloat = 8
    /// 负债那段（和图例的圆点）：主题色淡下去多少
    static let liabilityOpacity = 0.35
    private static let gap: CGFloat = 2

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let assetWidth = Self.assetWidth(assets: assets, liabilities: liabilities, width: width)
            if assets <= 0, liabilities <= 0 {
                Rectangle().fill(Color(.tertiarySystemFill))
            } else {
                HStack(spacing: assets > 0 && liabilities > 0 ? Self.gap : 0) {
                    Rectangle().fill(tint).frame(width: assetWidth)
                    Rectangle().fill(tint.opacity(Self.liabilityOpacity))
                }
                // 金额变了时两段平滑地变长变短（只在余额变的时候，不在滚动时）
                .animation(.smooth(duration: 0.4), value: assetWidth)
            }
        }
        .frame(height: Self.height)
        .clipShape(Capsule())
    }

    /// 资产那段多宽（总宽减去中间的缝，按金额分）
    static func assetWidth(assets: Int64, liabilities: Int64, width: CGFloat) -> CGFloat {
        let a = Double(max(assets, 0)), l = Double(max(liabilities, 0))
        guard a > 0 else { return 0 }
        guard l > 0 else { return width }
        let usable = max(0, width - gap)
        let share = usable * CGFloat(a / (a + l))
        return min(max(share, height), max(height, usable - height))
    }
}

/// 卡包触摸结束（没有拖动、也不在惯性滚动）时告诉 `WalletController`：
/// 惯性滚动途中按住会让它停在半路，一张卡塞到一半，松手时要把它推到整张的位置
final class WalletStackScrollView: UIScrollView {
    var touchesFinished: () -> Void = {}

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        touchesFinished()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        touchesFinished()
    }
}
