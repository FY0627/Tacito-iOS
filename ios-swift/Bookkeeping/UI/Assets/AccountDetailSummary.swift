import SwiftUI
import BKModel

/// 卡片详情里卡片下面、流水之前的一行：左边是「交易记录 / 分类统计」的下拉按钮（下面列一笔笔流水，还是按分类合计），
/// 多币种的卡右边是选币种的按钮（按币种分开看）。
/// 放在详情列表（`WalletDetailList`）里；卡片本身、流水、分类、「暂无流水」和顶部按钮（含时间段）在别处。
/// 余额在卡片上，初始余额在「卡片信息」里。待处理、待分类只在首页提醒，详情里不出现。
///
/// 高度固定：换卡、换币种、换时间段、换看法时这一格不变高变矮，下面的格子增减。
struct AccountDetailSummary: View {
    let model: WalletDetailModel
    let selectContent: (WalletDetailContent) -> Void
    let selectCurrency: (CurrencyCode) -> Void
    @State private var choosingContent = false
    @State private var choosingCurrency = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            contentMenu
            Spacer(minLength: 0)
            if model.currencies.count > 1 {
                currencyMenu
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    /// 标题本身就是下拉按钮：点开在下面弹出「交易记录」「分类统计」，选中的打勾（和选币种的弹窗一样）
    private var contentMenu: some View {
        let current = model.content
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(verbatim: current.title).font(.title3.weight(.semibold))
            Image(systemName: "chevron.up.chevron.down")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(Color.primary)
        .tapAction { choosingContent = true }
        .accessibilityLabel(Text(verbatim: current.title))
        .accessibilityAddTraits(.isHeader)
        .popover(isPresented: $choosingContent, arrowEdge: .top) {
            DetailChoices(values: WalletDetailContent.allCases, current: current, title: \.title) { content in
                choosingContent = false
                selectContent(content)
            }
            .presentationCompactAdaptation(.popover)
        }
    }

    /// 每个币种分开看，放在这一行的最右边（英文标题长，放在标题旁边会挤得换行）。
    /// 卡里没有的币种的交易按主币种扣款，放在主币种里。
    /// 点开是一个小弹窗：币种名称靠左对齐，选中的在最右边打勾。系统菜单的勾（或图标）在名称前面，
    /// 只有选中的那行有，几行名称对不齐。
    /// 弹窗固定从按钮左边弹出（按钮靠屏幕右边，左边地方大）。不指定时系统按放不放得下选，币种少的在上面、多的在旁边。
    /// iOS 上 `arrowEdge` 是箭头在弹窗的哪一边：`.trailing` 箭头在弹窗右边、弹窗在按钮左边；
    /// `.leading` 弹窗在按钮右边，挤在屏幕边上只剩一小条（真机上试过）
    private var currencyMenu: some View {
        let current = model.currency ?? model.currencies.first ?? .cny
        return HStack(spacing: 3) {
            Text(current.localizedName)
            Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(Color.primary)
        .tapAction { choosingCurrency = true }
        .accessibilityLabel("币种：\(current.localizedName)")
        .popover(isPresented: $choosingCurrency, arrowEdge: .trailing) {
            DetailChoices(values: model.currencies, current: current, title: { "\($0.localizedName) \($0.rawValue)" }) { code in
                choosingCurrency = false
                selectCurrency(code)
            }
            .presentationCompactAdaptation(.popover)
        }
    }
}

/// 卡片详情里卡片下面列什么：一笔笔流水，或者按分类合计（在「交易记录」那一行的下拉按钮里换）
enum WalletDetailContent: CaseIterable {
    case records
    case categories

    var title: String {
        switch self {
        case .records: L("交易记录")
        case .categories: L("分类统计")
        }
    }
}

/// 卡片详情里的小弹窗（看法、币种）：每行左边是名称，选中的右边打勾。行多时可以滚动。
/// 宽度跟着最长的名称
private struct DetailChoices<Value: Hashable>: View {
    let values: [Value]
    let current: Value
    let title: (Value) -> String
    let select: (Value) -> Void

    var body: some View {
        ViewThatFits(in: .vertical) {
            rows
            ScrollView { rows }
        }
        .frame(minWidth: 150)
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(values, id: \.self) { value in
                if value != values.first {
                    Divider().padding(.leading, 16)
                }
                Button { select(value) } label: {
                    HStack(spacing: 12) {
                        Text(verbatim: title(value))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                        Image(systemName: "checkmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.tint)
                            .opacity(value == current ? 1 : 0)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(value == current ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
    }
}

/// 当前币种、时间段里没有流水。单独一格，出现和消失不改变上面一格的高度
struct EmptyRecordsView: View {
    var body: some View {
        Text("暂无流水")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
    }
}

/// 分类统计里的一个大类：和首页的分类一行一样（`CategoryTotalRow`），像流水一样自带卡片背景，右边一个箭头（点进去看小类和每一笔）。
/// 名称、金额都只有一行，行高固定（详情列表事先量好高度）
struct WalletCategoryRow: View {
    let item: MonthStats.CategoryTotal
    let currency: CurrencyCode
    let maxAmount: Int64
    let percent: Int?

    var body: some View {
        HStack(spacing: 10) {
            CategoryTotalRow(item: item, currency: currency, maxAmount: maxAmount, percent: percent)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(.secondarySystemGroupedBackground))
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

private extension View {
    /// 点按执行。不用 Button：按钮在手指横向划过后松手仍会触发，右滑返回时会同时点开它；点按手势一移动就不算
    func tapAction(_ action: @escaping () -> Void) -> some View {
        contentShape(Rectangle())
            .onTapGesture(perform: action)
            .accessibilityAddTraits(.isButton)
    }
}

/// 卡片详情里看哪段时间的流水（按收到通知的时间）。在详情右上角的时间段胶囊里选。
/// 存成文字：统计页记住上次选的（`@AppStorage`），自定义的连同开始、结束日期一起存
enum RecordPeriod: Hashable, RawRepresentable {
    case all
    case thisWeek
    case thisMonth
    case lastMonth
    case thisYear
    /// 含开始和结束那天
    case custom(from: Date, to: Date)

    static let presets: [RecordPeriod] = [.all, .thisWeek, .thisMonth, .lastMonth, .thisYear]

    init?(rawValue: String) {
        switch rawValue {
        case "all": self = .all
        case "thisWeek": self = .thisWeek
        case "thisMonth": self = .thisMonth
        case "lastMonth": self = .lastMonth
        case "thisYear": self = .thisYear
        default:
            let parts = rawValue.split(separator: ":")
            guard parts.count == 3, parts[0] == "custom", let from = Double(parts[1]), let to = Double(parts[2]) else { return nil }
            self = .custom(from: Date(timeIntervalSinceReferenceDate: from), to: Date(timeIntervalSinceReferenceDate: to))
        }
    }

    var rawValue: String {
        switch self {
        case .all: "all"
        case .thisWeek: "thisWeek"
        case .thisMonth: "thisMonth"
        case .lastMonth: "lastMonth"
        case .thisYear: "thisYear"
        case .custom(let from, let to): "custom:\(from.timeIntervalSinceReferenceDate):\(to.timeIntervalSinceReferenceDate)"
        }
    }

    var isCustom: Bool {
        if case .custom = self { return true }
        return false
    }

    var title: String {
        switch self {
        case .all: L("全部")
        case .thisWeek: L("本周")
        case .thisMonth: L("本月")
        case .lastMonth: L("上月")
        case .thisYear: L("今年")
        case .custom(let from, let to): "\(Fmt.shortDate(from))–\(Fmt.shortDate(to))"
        }
    }

    /// 查询的时间范围：含 `from`，不含 `to`
    func range(now: Date = Date(), calendar: Calendar = .current) -> (from: Date?, to: Date?) {
        func interval(_ component: Calendar.Component, _ date: Date) -> (from: Date?, to: Date?) {
            guard let interval = calendar.dateInterval(of: component, for: date) else { return (nil, nil) }
            return (interval.start, interval.end)
        }
        switch self {
        case .all:
            return (nil, nil)
        case .thisWeek:
            return interval(.weekOfYear, now)
        case .thisMonth:
            return interval(.month, now)
        case .lastMonth:
            return interval(.month, calendar.date(byAdding: .month, value: -1, to: now) ?? now)
        case .thisYear:
            return interval(.year, now)
        case .custom(let from, let to):
            let start = calendar.startOfDay(for: min(from, to))
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: max(from, to)))
            return (start, end)
        }
    }

    /// 自定义时打开的初始日期：当前的自定义范围，否则本月 1 日到今天
    var customDates: (from: Date, to: Date) {
        if case .custom(let from, let to) = self { return (from, to) }
        let now = Date()
        let start = Calendar.current.dateInterval(of: .month, for: now)?.start ?? now
        return (start, now)
    }
}

/// 自定义时间段：选开始和结束日期
struct CustomPeriodSheet: View {
    let initial: (from: Date, to: Date)
    let apply: (RecordPeriod) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var from = Date()
    @State private var to = Date()

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("开始", selection: $from, in: ...to, displayedComponents: .date)
                DatePicker("结束", selection: $to, in: from..., displayedComponents: .date)
            }
            .compactListTop()
            .navigationTitle("自定义时间")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成", systemImage: "checkmark") {
                        apply(.custom(from: from, to: to))
                        dismiss()
                    }
                }
            }
            .onAppear {
                from = initial.from
                to = initial.to
            }
        }
        .presentationDetents([.medium])
    }
}

struct PaletteGrid: View {
    @Binding var selection: String

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 12) {
            ForEach(CardPalette.all) { palette in
                Button { selection = palette.id } label: {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(palette.gradient)
                        .frame(height: 64)
                        .overlay(alignment: .bottomLeading) {
                            Text(palette.name.loc).font(.footnote.weight(.semibold)).foregroundStyle(palette.textColor).padding(10)
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(.tint, lineWidth: selection == palette.id ? 3 : 0)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(palette.name.loc)
                .accessibilityAddTraits(selection == palette.id ? [.isSelected] : [])
            }
        }
    }
}
