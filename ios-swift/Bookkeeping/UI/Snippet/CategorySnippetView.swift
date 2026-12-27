import AppIntents
import BKBackend
import BKModel
import SwiftUI

private enum ReceiptLayout {
    // 快捷指令负责系统外框和按钮。只有设置演示需要模拟这两层间距。
    static let previewOuterMargin: CGFloat = 8
    static let previewInset: CGFloat = 15
    static let contentInset: CGFloat = 4
    static let rowHeight: CGFloat = 63
    static let rowSpacing: CGFloat = 5
    static let panelStart = rowHeight + 6
}

/// 设置页只读取分类建议，所有选项操作均在示例内完成。
struct SummaryExampleSection: View {
    typealias Delivery = PendingPrompt.Delivery
    let hasIsland: Bool
    @Binding var mode: Delivery
    @Binding var islandMode: PendingPrompt.IslandMode
    @Environment(LedgerStore.self) private var store
    @State private var preview: LiveCategoryPicker?
    @State private var sample = LedgerRecord(
        id: "preview", accountID: "example", amountMinor: 2850, currency: .cny,
        direction: .outflow, kind: .purchase, status: .posted, counterparty: "山间小店", transactionTime: nil, receivedAt: nil,
        processedAt: Date(), source: .screenshot, ingestID: "preview", partIndex: 0, bankReference: nil,
        balanceAfterMinor: nil,
        includedFeeMinor: nil, note: "", transferGroupID: nil, relatedRecordID: nil)
    var body: some View {
        Section {
            Picker(selection: $mode) {
                Text("关闭").tag(Delivery.off)
                Text(hasIsland ? L("灵动岛") : L("实时活动提醒")).tag(Delivery.island)
                Text("摘要卡片").tag(Delivery.summary)
            } label: {
                Label("待分类提示方式", systemImage: "tag")
            }
            .task(id: store.categories) {
                guard !store.categories.isEmpty else {
                    preview = nil
                    return
                }
                let record = sample
                let db = try? await Task.detached { try AppServices.shared.backend() }.value
                if let candidates = try? await db?.previewSuggestions(record), !Task.isCancelled {
                    preview = LiveCategoryActivity.makePicker(candidates)
                }
            }
            if mode == .island && hasIsland {
                Picker(selection: $islandMode) {
                    Text("仅提醒").tag(PendingPrompt.IslandMode.reminder)
                    Text("选分类").tag(PendingPrompt.IslandMode.all)
                } label: {
                    Label("灵动岛模式", systemImage: "iphone.gen3")
                }
            }
        }
        if mode == .island {
            Section("效果演示") {
                IslandPreview(hasIsland: hasIsland, reminderOnly: islandMode == .reminder, previewPicker: preview)
                    .id(islandMode)
            }
        } else if mode == .summary {
            Section("效果演示") {
                SummaryExample(picker: preview ?? IslandPreview.demoPicker(categories: store.categories), sample: sample)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            .listSectionMargins(.horizontal, ReceiptLayout.previewOuterMargin)
            .transition(.identity)
        }
    }
}

private struct ReceiptPage {
    let index: Int
    let count: Int
    let range: Range<Int>

    init(total: Int, capacity: Int, requested: Int) {
        count = max(1, (total + capacity - 1) / capacity)
        index = min(max(0, requested), count - 1)
        let start = index * capacity
        range = start..<min(start + capacity, total)
    }

    var label: String { "\(index + 1)/\(count)" }
    var next: String { String((index + 1) % count) }
}

private struct ReceiptSelection {
    var parentPage = 0
    var childPage = 0
    var all = false
    var parent: String?
    var choice: String?

    mutating func tap(_ action: String, _ id: String, parents: [String: String]) {
        switch action {
        case "all":
            all.toggle()
            parentPage = 0
            childPage = 0
            parent = nil
        case "parentPage":
            parentPage = Int(id) ?? 0
            childPage = 0
            parent = nil
        case "childPage":
            childPage = Int(id) ?? 0
        case "group":
            childPage = 0
            if parent == id {
                parent = nil
            } else {
                parent = id
                if choice.flatMap({ parents[$0] }) != id { choice = id }
            }
        case "pick":
            choice = id
            if parent != (parents[id] ?? id) { parent = nil }
        default: break
        }
    }

    func highlighted(_ action: String, _ id: String, top: String?, primary: Bool, hasQuickChoice: Bool) -> Bool {
        if action == "childPage" { return false }
        if !primary { return id == choice }
        if let parent { return id == parent }
        if !all && hasQuickChoice { return choice == id }
        return id == top && action != "all"
    }
}

extension LiveCategoryPicker {
    fileprivate var parentIDs: [String: String] {
        var result: [String: String] = [:]
        for group in groups {
            for child in group.children { result[child.id] = group.option.id }
        }
        return result
    }
}

private struct SummaryExample: View {
    let picker: LiveCategoryPicker
    let sample: LedgerRecord
    @AppStorage(ThemeColor.key) private var themeColor = ThemeColor.defaultValue
    @State private var selection = ReceiptSelection()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var primaryOpacity = 1.0
    @State private var lowerOpacity = 1.0
    @State private var change = 0

    /// 示例店名只在显示时换语言，取分类建议仍用原来的名字。真实流水的商户名不翻译
    private var exampleRow: RecordRow {
        var record = sample
        record.counterparty = sample.counterparty?.loc
        return RecordRow(record: record, accountName: "微信零钱", bankName: "", last4: "", paletteID: "")
    }

    private func reset() {
        change += 1
        selection = ReceiptSelection()
        primaryOpacity = 1
        lowerOpacity = 1
    }
    private func tap(_ action: String, _ id: String) {
        var next = selection
        next.tap(action, id, parents: picker.parentIDs)
        let switchesGrid = selection.all != next.all || selection.parentPage != next.parentPage
        let switchesPanel = switchesGrid || selection.parent != next.parent || selection.childPage != next.childPage
        change += 1
        let token = change
        guard switchesPanel && !reduceMotion else {
            primaryOpacity = 1
            lowerOpacity = 1
            selection = next
            return
        }
        withAnimation(.easeOut(duration: 0.10), completionCriteria: .logicallyComplete) {
            if switchesGrid { primaryOpacity = 0 }
            lowerOpacity = 0
        } completion: {
            guard token == change else { return }
            selection = next
            withAnimation(.easeIn(duration: 0.12)) {
                primaryOpacity = 1
                lowerOpacity = 1
            }
        }
    }
    var body: some View {
        VStack(spacing: ReceiptLayout.previewInset) {
            ReceiptBody(
                row: exampleRow,
                picker: picker, balance: Fmt.money(128650, sample.currency), selection: selection, tint: ThemeColor.color(stored: themeColor),
                session: nil, primaryOpacity: primaryOpacity, lowerOpacity: lowerOpacity, onTap: tap)
            HStack(spacing: 12) {
                Button(action: reset) {
                    Text("取消").font(.title3.weight(.medium)).frame(maxWidth: .infinity, minHeight: 54)
                        .background(Color.primary.opacity(0.08), in: .capsule)
                }
                Button(action: reset) {
                    Text("完成").font(.title3.weight(.medium)).frame(maxWidth: .infinity, minHeight: 54)
                        .foregroundStyle(Color(uiColor: .systemBackground)).background(.primary, in: .capsule)
                }
            }.buttonStyle(.plain)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .padding(ReceiptLayout.previewInset)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 40))
    }
}

@MainActor final class ReceiptDraft {
    static var sessions: [String: ReceiptDraft] = [:]
    fileprivate var selection = ReceiptSelection()
    let row: RecordRow
    let picker: LiveCategoryPicker
    let balance: String?
    let parents: [String: String]
    init(row: RecordRow, picker: LiveCategoryPicker, balance: String?) {
        self.row = row
        self.picker = picker
        self.balance = balance
        parents = picker.parentIDs
    }
    var choice: String? { selection.choice }
}

struct ReceiptSnippet: SnippetIntent {
    @Parameter(title: "本次选择") var session: String
    static let title: LocalizedStringResource = "付款摘要"
    static let isDiscoverable = false
    init() {}
    init(_ token: String) { session = token }
    @MainActor func perform() async throws -> some IntentResult & ShowsSnippetView {
        let draft = ReceiptDraft.sessions[session]
        let defaults = UserDefaults.standard
        let tint = ThemeColor.color(stored: defaults.string(forKey: ThemeColor.key) ?? ThemeColor.defaultValue)
        return .result(
            view: Group {
                if let draft {
                    ReceiptBody(
                        row: draft.row, picker: draft.picker, balance: draft.balance, selection: draft.selection, tint: tint,
                        session: session)
                } else {
                    Text("待分类").padding(ReceiptLayout.contentInset)
                }
            })
    }
}

struct ReceiptAction: AppIntent {
    static let title: LocalizedStringResource = "选择付款分类"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .background
    @Parameter(title: "本次选择") var session: String
    @Parameter(title: "操作") var action: String
    @Parameter(title: "选项") var option: String
    init() {}
    init(_ id: String, _ kind: String, _ target: String) {
        session = id
        action = kind
        option = target
    }
    @MainActor func perform() async throws -> some IntentResult {
        guard let draft = ReceiptDraft.sessions[session] else { return .result() }
        draft.selection.tap(action, option, parents: draft.parents)
        return .result()
    }
}

private struct ReceiptBody: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var fade: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.20) }
    let row: RecordRow
    let picker: LiveCategoryPicker
    let balance: String?
    let selection: ReceiptSelection
    private var all: Bool { selection.all }
    private var parent: String? { selection.parent }
    let tint: Color
    let session: String?
    private var choice: String? { selection.choice }
    private var selectedTop: String? {
        guard let choice else { return nil }
        return picker.parentIDs[choice] ?? choice
    }
    var primaryOpacity = 1.0
    var lowerOpacity = 1.0
    var onTap: ((String, String) -> Void)? = nil
    @ViewBuilder private func actionButton<Content: View>(_ action: String, _ id: String, @ViewBuilder label: () -> Content)
        -> some View
    {
        if let session {
            Button(intent: ReceiptAction(session, action, id), label: label)
        } else {
            Button(action: { onTap?(action, id) }, label: label)
        }
    }
    private func appFont(_ style: UIFont.TextStyle) -> Font {
        // 系统摘要与演示使用相同的 UIKit 字号，固定高度内要给详情和按钮留出空间。
        let limit = UITraitCollection(preferredContentSizeCategory: .extraExtraExtraLarge)
        let maxSize = UIFont.preferredFont(forTextStyle: style, compatibleWith: limit).pointSize
        return .system(size: min(UIFont.preferredFont(forTextStyle: style).pointSize, maxSize))
    }
    private var r: LedgerRecord { row.record }
    private func detail(_ label: LocalizedStringKey, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary).fixedSize()
            Spacer()
            Text(value).monospacedDigit().privacySensitive()
                .lineLimit(1).minimumScaleFactor(0.65)
        }
        .font(appFont(.subheadline))
        .frame(minHeight: 36)
    }
    private func cell(_ name: String, _ symbol: String, _ action: String, _ id: String, primary: Bool) -> some View {
        let active = selection.highlighted(
            action, id, top: selectedTop, primary: primary,
            hasQuickChoice: picker.quick.contains { $0.option.id == choice })
        return actionButton(action, id) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(appFont(.title3))
                    .foregroundStyle(active ? tint : Color.primary)
                    .frame(width: 44, height: 44)
                    .background((active ? tint : Color.primary).opacity(active ? 0.15 : 0.06), in: Circle())
                HStack(spacing: 1) {
                    Text(name).font(appFont(.caption1)).minimumScaleFactor(0.65).lineLimit(1)
                    if action == "group" {
                        Image(systemName: parent == id ? "chevron.up" : "chevron.down").font(.system(size: 8))
                            .contentTransition(.opacity).animation(fade, value: parent == id)
                    }
                }.foregroundStyle(.primary)
            }.frame(maxWidth: .infinity).frame(height: ReceiptLayout.rowHeight, alignment: .top)
        }.buttonStyle(.plain)
            .accessibilityLabel(name)
            .accessibilityAddTraits(active ? .isSelected : [])
            .animation(fade, value: active)
    }
    private var parentPage: ReceiptPage {
        ReceiptPage(total: picker.groups.count, capacity: 10, requested: selection.parentPage)
    }
    private var primaryItems: [LiveCategoryPicker.Option] {
        if all { return picker.groups[parentPage.range].map(\.option) }
        return picker.quick.map(\.option) + [.init(id: "receipt.all", name: picker.labels.all, symbol: "square.grid.2x2")]
    }
    private func grid(_ items: [LiveCategoryPicker.Option], parents: Bool, childPage: ReceiptPage? = nil) -> some View {
        VStack(spacing: ReceiptLayout.rowSpacing) {
            ForEach(Array(stride(from: 0, to: items.count, by: 5)), id: \.self) { start in
                HStack(spacing: 2) {
                    ForEach(0..<5, id: \.self) { i in
                        if let childPage, childPage.count > 1, i == 4 {
                            cell(childPage.label, "chevron.right", "childPage", childPage.next, primary: false)
                                .accessibilityLabel("小类下一页，当前 \(childPage.label)")
                        } else if start + i < items.count {
                            let option = items[start + i]
                            let opens =
                                parents
                                && (all
                                    ? picker.groups.contains { $0.option.id == option.id && !$0.children.isEmpty }
                                    : picker.quick.contains { $0.option.id == option.id && $0.opens })
                            cell(
                                option.name, option.symbol, option.id == "receipt.all" ? "all" : opens ? "group" : "pick",
                                option.id, primary: parents)
                        } else {
                            Color.clear.frame(maxWidth: .infinity).frame(height: 1)
                        }
                    }
                }
            }
        }
    }
    private var details: some View {
        VStack(spacing: 0) {
            detail("账户", row.account.localizedName)
            detail("账户余额", balance ?? "—")
            detail("时间", Fmt.dateTime(r.receivedAt ?? r.processedAt))
            detail("备注", r.counterparty ?? r.note)
        }
        // 卡片为展开的分类网格预留高度，详情只占文字和行距所需的空间。
        .fixedSize(horizontal: false, vertical: true)
    }
    @ViewBuilder private func changingPanel<Content: View>(
        _ identity: String?, opacity: Double, @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        if session != nil {
            ZStack(alignment: .topLeading) {
                ForEach([identity].compactMap { $0 }, id: \.self) { key in
                    content().compositingGroup().transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .animation(fade, value: identity)
        } else {
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .transition(.identity)
                .compositingGroup()
                .opacity(opacity)
        }
    }
    private var categoryArea: some View {
        let secondRow = primaryItems.count > 5 ? ReceiptLayout.rowHeight + ReceiptLayout.rowSpacing : 0
        return ZStack(alignment: .topLeading) {
            changingPanel(all ? "full-\(parentPage.index)" : "quick", opacity: primaryOpacity) {
                grid(primaryItems, parents: true)
                    .animation(nil, value: all)
            }
            let panel = parent.map { "\($0)-\(selection.childPage)" } ?? (all ? nil : "details")
            changingPanel(panel, opacity: lowerOpacity) {
                if let group = picker.groups.first(where: { $0.option.id == parent }) {
                    VStack(alignment: .leading, spacing: 6) {
                        Divider().padding(.vertical, 2)
                        let first = LiveCategoryPicker.Option(
                            id: group.option.id, name: picker.labels.only.replacingOccurrences(of: "%@", with: group.option.name), symbol: group.option.symbol)
                        // 首格始终可选大类，只有需要翻页时才把末格留给按钮。
                        let total = group.children.count
                        let page = ReceiptPage(total: total, capacity: total > 4 ? 3 : 4, requested: selection.childPage)
                        grid([first] + group.children[page.range], parents: false, childPage: page)
                    }
                    .padding(.top, ReceiptLayout.panelStart + secondRow)
                    .animation(nil, value: all)
                } else if !all {
                    details.padding(.top, ReceiptLayout.panelStart).animation(nil, value: all)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // 操作区始终占位，不参与金额的基线对齐，切换时只改变按钮的可见性。
            HStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Fmt.money(r.amountMinor, r.currency))
                        .font(.system(.largeTitle, design: .rounded).weight(.bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.3)
                    Text("支出").font(appFont(.subheadline)).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.65)
                        .frame(maxWidth: 56, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    if parentPage.count > 1 {
                        actionButton("parentPage", parentPage.next) {
                            HStack(spacing: 4) {
                                Text(verbatim: parentPage.label).monospacedDigit()
                                Image(systemName: "chevron.right").imageScale(.small)
                            }
                            .font(appFont(.subheadline))
                            .frame(minWidth: 54, minHeight: 42)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("大类下一页，当前 \(parentPage.label)")
                    }
                    actionButton("all", "all") {
                        Text("收起").font(appFont(.subheadline))
                            .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: 62)
                    }.buttonStyle(.plain)
                }
                .fixedSize()
                .opacity(all ? 1 : 0)
                .allowsHitTesting(all)
                .accessibilityHidden(!all)
                .animation(session == nil ? nil : fade, value: all)
            }
            .frame(height: 42, alignment: .leading)
            categoryArea
        }
        // 推荐页与全部共用同一高度，分类数量只影响页数。
        .padding(ReceiptLayout.contentInset)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(height: 270, alignment: .top)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .transition(.identity)
        .transaction { transaction in
            if reduceMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }
}
