import SwiftUI
import BKModel
import BKBackend

/// 资产页：卡包 → 点按卡片展开详情 → 返回。最下方是灰色的「已停用」卡包，也可以点开查看详情。
///
/// 卡包、详情、顶部按钮和它们之间的转场在 `WalletController`（UIKit + Core Animation，ADR 0012）。
/// 这里是 SwiftUI 的外壳：标签栏显隐和各个弹出页面。打开 / 关闭时 `WalletController` 通知这里，
/// 标签栏和卡片用同样参数的弹簧同时开始。
struct AssetsView: View {
    let openAddAccount: () -> Void
    /// 每次再点一次标签栏的「资产」加 1
    let reselectCount: Int

    @Environment(LedgerStore.self) private var store
    @Environment(ExchangeRateStore.self) private var rates
    @Environment(DetailMotionState.self) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ExchangeRateStore.primaryKey) private var primaryCode = CurrencyCode.cny.rawValue

    @State private var detail = WalletDetailModel()
    @State private var bridge = WalletBridge()
    @State private var sheet: AssetsSheet?
    @State private var swipe = RecordSwipeState()

    private var selectedID: String? { motion.selectedAccountID }
    private var isOpen: Bool { selectedID != nil }

    enum AssetsSheet: Identifiable, Hashable {
        case info, face, manage, customPeriod, netWorth
        case record(RecordRow)
        case category(CategoryStatsRoute)
        var id: Self { self }
    }

    var body: some View {
        WalletPage(
            accounts: store.accounts + store.archivedAccounts,
            activeCount: store.accounts.count,
            // 卡包里都换算成「我的」主要币种（多币种的卡是合计）；打开详情后那张卡显示正在看的币种（`WalletController`）
            balanceTexts: store.balances.mapValues { $0.stackText(rates: rates.rates, primary: CurrencyCode(primaryCode)) },
            revision: store.revision,
            store: store,
            rates: rates,
            detail: detail,
            bridge: bridge,
            actions: actions
        )
        // 铺满屏幕：标签栏显隐不改变页面尺寸；内容和顶部按钮从状态栏下面开始，由 WalletController 按窗口的安全区处理
        .ignoresSafeArea()
        // 详情展开时用系统的方式隐藏标签栏（随打开 / 关闭的动画滑出 / 滑入）。
        // 放在资产页里而不是根视图上：打开详情时只有资产页重新计算，其他标签页不受影响
        .toolbarVisibility(isOpen ? .hidden : .visible, for: .tabBar)
        .onChange(of: reselectCount) { bridge.scrollToTop() }
        .sheet(item: $sheet) { sheet in
            sheetContent(sheet)
        }
        .recordSwipeHost($swipe)
    }

    private var actions: WalletActions {
        WalletActions(
            selectionChanged: { [motion, reduceMotion] id in
                withAnimation(DetailMotionState.transition(reduceMotion: reduceMotion)) {
                    motion.selectedAccountID = id
                }
            },
            addAccount: openAddAccount,
            manageAccounts: { sheet = .manage },
            openNetWorth: { sheet = .netWorth },
            openInfo: { sheet = .info },
            openFace: { sheet = .face },
            // 卡片详情里待分类的也打开流水详情：待分类只在首页提醒
            openRecord: { sheet = .record($0) },
            openCategory: { sheet = .category($0) },
            editRecord: { swipe.editing = $0 },
            deleteRecord: { swipe.confirmedDelete = $0 },
            chooseCustomPeriod: { sheet = .customPeriod }
        )
    }

    @ViewBuilder
    private func sheetContent(_ sheet: AssetsSheet) -> some View {
        switch sheet {
        case .manage:
            AccountManagerView()
        case .netWorth:
            NetWorthDetailView()
        case .record(let row):
            RecordDetailSheet(recordID: row.id, initialRow: row)
        case .category(let route):
            // 资产页没有导航栈：分类明细放在面板里，左上角是关闭
            NavigationStack { CategoryStatsView(route: route, inSheet: true) }
        case .info:
            if let selectedID { CardInfoView(accountID: selectedID) }
        case .face:
            if let selectedID { CardFaceEditor(accountID: selectedID) }
        case .customPeriod:
            CustomPeriodSheet(initial: detail.period.customDates) { [bridge] period in bridge.setPeriod(period) }
        }
    }
}

// MARK: - 分组标题

/// 卡包下面的分组标题：「已停用 共 N 张」
struct WalletSectionTitle: View {
    let title: LocalizedStringKey
    /// 「共 3 张」
    let countText: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.semibold))
            Spacer()
            Text(countText).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
        .padding(.top, 24)
        .padding(.bottom, 10)
    }
}

/// 已停用的卡上方的标题，贴着下面的卡。和外面的卡一起往上移，移到卡包后面就看不见了
struct ArchivedPileTitle: View {
    let count: Int

    var body: some View {
        WalletSectionTitle(title: "已停用", countText: L("共 \(count) 张"))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .appLocale()
    }
}

// MARK: - 净资产与空状态

/// 净资产明细：合计（有汇率时为换算后的金额）、各币种的原币金额、汇率来源。
/// 各币种默认只列有资产或有负债的；资产、负债都是 0 的收在最后一行「显示其余 N 个币种」里
struct NetWorthDetailView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(ExchangeRateStore.self) private var rates
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ExchangeRateStore.primaryKey) private var primaryCode = CurrencyCode.cny.rawValue
    @State private var showsEmpty = false

    var body: some View {
        let summary = NetWorth(store: store, rates: rates.rates, primary: CurrencyCode(primaryCode))
        NavigationStack {
            List {
                Section {
                    totalsRows(summary.main)
                } header: {
                    Text(summary.converted == nil ? summary.main.currency.localizedName : L("合计（\(summary.main.currency.localizedName)）"))
                        .padding(.top, -ListTop.titleLift)
                }
                if !summary.totals.isEmpty {
                    let empty = summary.totals.filter { $0.assets == 0 && $0.liabilities == 0 }
                    let shown = showsEmpty ? summary.totals : summary.totals.filter { $0.assets != 0 || $0.liabilities != 0 }
                    Section("各币种") {
                        ForEach(shown, id: \.currency) { t in
                            let skipped = summary.converted?.skipped.contains(t.currency) == true
                            VStack(alignment: .leading, spacing: 6) {
                                LabeledContent(t.currency.localizedName) {
                                    Text(skipped ? L("无汇率") : amount(t.net, t.currency)).monospacedDigit()
                                }
                                .font(.headline)
                                if !skipped {
                                    LabeledContent("资产", value: amount(t.assets, t.currency))
                                    LabeledContent("负债", value: amount(t.liabilities, t.currency))
                                }
                            }
                            .monospacedDigit()
                        }
                        if !empty.isEmpty, !showsEmpty {
                            Button(L("显示其余 \(empty.count) 个币种")) {
                                withAnimation { showsEmpty = true }
                            }
                        }
                    }
                }
                if let current = rates.rates {
                    Section("汇率") {
                        LabeledContent("更新时间", value: Fmt.day(current.updatedAt))
                        Link(ExchangeRateFeed.attribution, destination: ExchangeRateFeed.attributionURL)
                    }
                }
            }
            .compactListTop(titled: true)
            .navigationTitle("净资产")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成", systemImage: "checkmark") { dismiss() } }
            }
        }
    }

    @ViewBuilder
    private func totalsRows(_ t: NetWorth.Totals) -> some View {
        LabeledContent("净资产", value: amount(t.net, t.currency))
        LabeledContent("总资产", value: amount(t.assets, t.currency))
        LabeledContent("总负债", value: amount(t.liabilities, t.currency))
    }

    private func amount(_ minor: Int64, _ currency: CurrencyCode) -> String {
        Fmt.money(minor, currency)
    }
}

/// 净资产的计算：按币种汇总各卡的推算余额，有汇率时换算成主要币种合计。
struct NetWorth {
    struct Totals {
        var currency: CurrencyCode
        var assets: Int64 = 0
        var liabilities: Int64 = 0
        var cards = 0
        var net: Int64 { assets - liabilities }
    }

    struct Converted {
        var total: Totals
        var skipped: Set<CurrencyCode>
    }

    /// 每个币种一项：主要币种在前，其余按有余额的卡多少、金额大小排序
    let totals: [Totals]
    /// 有汇率时的换算结果
    let converted: Converted?
    /// 卡片上显示的合计：换算后的金额，或者主要币种的金额
    let main: Totals

    @MainActor
    init(store: LedgerStore, rates: ExchangeRates?, primary: CurrencyCode) {
        let totals = Self.totals(store.accounts, store.balances, primary: primary)
        let converted = rates.flatMap { Self.convert(totals, to: primary, with: $0) }
        self.totals = totals
        self.converted = converted
        self.main = converted?.total ?? totals.first(where: { $0.currency == primary }) ?? Totals(currency: primary)
    }

    static func totals(_ accounts: [Account], _ balances: [String: AccountBalances], primary: CurrencyCode) -> [Totals] {
        var byCurrency: [CurrencyCode: Totals] = [:]
        for account in accounts {
            for item in balances[account.id]?.items ?? [] {
                guard let amount = item.ledgerDerivedMinor else { continue }
                var entry = byCurrency[item.currency] ?? Totals(currency: item.currency)
                if amount >= 0 { entry.assets += amount } else { entry.liabilities += -amount }
                entry.cards += 1
                byCurrency[item.currency] = entry
            }
        }
        return byCurrency.values.sorted { a, b in
            if (a.currency == primary) != (b.currency == primary) { return a.currency == primary }
            if a.cards != b.cards { return a.cards > b.cards }
            let sizeA = a.assets + a.liabilities, sizeB = b.assets + b.liabilities
            if sizeA != sizeB { return sizeA > sizeB }
            return a.currency < b.currency
        }
    }

    /// 资产和负债分别换算后相加；缺汇率的币种不计入。
    static func convert(_ totals: [Totals], to primary: CurrencyCode, with rates: ExchangeRates) -> Converted? {
        guard rates.rate(primary) != nil else { return nil }
        var sum = Totals(currency: primary)
        var skipped: Set<CurrencyCode> = []
        for t in totals {
            guard let assets = rates.convert(t.assets, from: t.currency, to: primary),
                  let liabilities = rates.convert(t.liabilities, from: t.currency, to: primary) else {
                skipped.insert(t.currency)
                continue
            }
            sum.assets += assets
            sum.liabilities += liabilities
            sum.cards += t.cards
        }
        return Converted(total: sum, skipped: skipped)
    }
}

/// 没有使用中的卡时，卡包下面「添加账户」的虚线框
struct EmptyWalletCard: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: "creditcard.and.123").font(.largeTitle).foregroundStyle(.secondary)
                Text("添加账户").font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
