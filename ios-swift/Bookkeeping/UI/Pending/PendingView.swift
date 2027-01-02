import SwiftUI
import UIKit
import BKBackend
import BKModel

/// 待处理：上面是「待分类」——已经入账、还没分类的支出和收入。点一笔打开面板：写备注、选分类，点「确定」才保存，
/// 选错了可以换。最可能的几个分类排在面板上面，这个商户选过的预先选好（`CategorySuggestions`）；
/// 没确认对方的转账在面板里选「转给自己」（不算收支）或直接选分类（算转给别人）。
/// 列表里每笔只是一行，不在每一行里放分类格子（旧流水升级后可能有几百笔待分类）。
/// 下面是「通知待处理」：只能「确认系统给出的候选」或「忽略」，不能借此手动编辑金额、时间。
/// 通知没写是支出还是收入的（「无法确定资金方向」），由用户选「记支出」或「记收入」。
/// 通知和截图每条一张卡片，按钮在卡片底下排成一排：最该点的用主题色，「忽略」「删除」是灰的，
/// 「做成识别模板」「拷贝原文」收在「…」里（用户 2027-01-03 定，设计稿「待处理 · 两个改法」的方案一）。
/// 认不准的写法可以用这条通知「做成识别模板」，之后同样写法的通知按模板识别。
/// 哪种认不出就做哪种模板：截图还留着的只在「没认出的截图」里在截图上做（一笔也没认出的截图不再另列一条通知），
/// 文字（短信、邮件、推送，快捷指令交来的截图文字）在通知那一条上做。
/// 从卡片详情进入时只列出与这张卡有关的项（候选里有这张卡，或通知尾号与它相同）。
struct PendingView: View {
    var account: Account?
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var items: [PendingItem] = []
    @State private var waiting: [RecordRow] = []
    @State private var loaded = false
    @State private var errorText: String?
    @State private var templateSource: PendingItem?
    @State private var categorizing: CategorizeTarget?
    /// 留着的截图（ADR 0028）
    @State private var inbox: [ScreenshotInbox.Entry] = []
    @State private var screenSource: ScreenshotInbox.Entry?
    @State private var deleting: ScreenshotInbox.Entry?
    @State private var deletingAll = false

    var body: some View {
        NavigationStack {
            List {
                if let errorText {
                    Text(errorText).foregroundStyle(.red).font(.footnote)
                }
                if !shownWaiting.isEmpty {
                    Section {
                        ForEach(shownWaiting) { row in
                            Button { Task { await open(row) } } label: { WaitingRow(row: row) }
                        }
                    } header: {
                        Text("待分类").padding(.top, errorText == nil ? -ListTop.titleLift : 0)
                    }
                }
                Section {
                    if shown.isEmpty && loaded {
                        Text(account == nil ? "没有待处理的通知" : "这张卡没有待处理的账单").foregroundStyle(.secondary)
                    }
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                        PendingItemCard(
                            item: item,
                            accounts: store.accounts.filter { $0.isCard || $0.cardType == .wallet },
                            confirm: { accountID, direction in
                                await run { try await store.confirmPending(id: item.id, accountID: accountID, direction: direction) }
                            },
                            ignore: {
                                await run { try await store.ignorePending(id: item.id) }
                            },
                            makeTemplate: templateAction(for: item)
                        )
                        .pendingCardRow(first: index == 0)
                    }
                } header: {
                    // 没有待分类时它是第一组
                    Text(account.map { L("\($0.localizedTitle) 的通知") } ?? L("通知待处理"))
                        .padding(.top, errorText == nil && shownWaiting.isEmpty ? -ListTop.titleLift : 0)
                }
                if account == nil, !inbox.isEmpty {
                    Section {
                        ForEach(Array(inbox.enumerated()), id: \.element.id) { index, entry in
                            InboxRow(entry: entry, reason: waitingReason(entry), makeTemplate: templateHelps(entry) ? { screenSource = entry } : nil, delete: {
                                deleting = entry
                            })
                            .pendingCardRow(first: index == 0)
                        }
                    } header: {
                        HStack {
                            Text("没认出的截图")
                            Spacer()
                            Button("全部删除") { deletingAll = true }
                                .font(.footnote)
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }
            // 操作失败时第一组是那行红字，没有标题
            .compactListTop(titled: errorText == nil)
            .navigationTitle(account == nil ? "待处理" : "待处理账单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成", systemImage: "checkmark") { dismiss() } } }
            .task { await reload() }
            .refreshable { await reload() }
            .sheet(item: $templateSource, onDismiss: { Task { await reload() } }) { item in
                TemplateEditorView(item: item)
            }
            .sheet(item: $categorizing, onDismiss: { Task { await reload() } }) { target in
                CategorizeSheet(target: target)
            }
            .sheet(item: $screenSource, onDismiss: { Task { await reload() } }) { entry in
                ScreenTemplateEditorView(entry: entry)
            }
            .confirmationDialog(
                "删除后不能恢复", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible
            ) {
                Button("删除", role: .destructive) {
                    guard let entry = deleting else { return }
                    Task {
                        await ignoreCovered(by: [entry])
                        await ScreenshotInbox.delete(entry.id)
                        await store.refresh()
                        await reload()
                    }
                }
            }
            .confirmationDialog("删除后不能恢复", isPresented: $deletingAll, titleVisibility: .visible) {
                Button("全部删除", role: .destructive) {
                    Task {
                        await ignoreCovered(by: inbox)
                        await ScreenshotInbox.deleteAll()
                        await store.refresh()
                        await reload()
                    }
                }
            }
        }
    }

    /// 先取好候选再打开面板，面板里的内容不会在打开之后才跳出来
    private func open(_ row: RecordRow) async {
        let suggestions = await store.categorySuggestions(recordID: row.id)
        categorizing = CategorizeTarget(row: row, suggestions: suggestions)
    }

    private var shownWaiting: [RecordRow] {
        guard let account else { return waiting }
        return waiting.filter { $0.record.accountID == account.id }
    }

    private var shown: [PendingItem] {
        let listed = items.filter { !ScreenshotInbox.covers($0, in: inbox) }
        guard let account else { return listed }
        return listed.filter { Self.belongs($0, to: account) }
    }

    /// 通知那一条上的「做成识别模板」：文字做通知模板；截图还留着的在截图上做——
    /// 这里下面「没认出的截图」已经有这张，卡片上就不放；从卡片详情进来没有那一块，卡片上打开这张截图
    private func templateAction(for item: PendingItem) -> (() -> Void)? {
        guard item.source == .screenshot, let entry = inbox.first(where: { $0.ingestID == item.ingestID }) else {
            return { templateSource = item }
        }
        return account == nil ? nil : { screenSource = entry }
    }

    /// 认出了、在上面的通知里等着处理的截图为什么等着；一笔也没认出的是 nil
    private func waitingReason(_ entry: ScreenshotInbox.Entry) -> PendingReason? {
        guard entry.ingestID != nil, !items.contains(where: { ScreenshotInbox.covers($0, in: [entry]) }) else { return nil }
        return items.first { $0.ingestID == entry.ingestID }?.reason
    }

    /// 只是问是不是重复的截图已经认出来了（多半是模板认的），再做一遍模板没有用，不放「做成识别模板」
    private func templateHelps(_ entry: ScreenshotInbox.Entry) -> Bool {
        let open = items.filter { $0.ingestID == entry.ingestID }
        return entry.ingestID == nil || open.isEmpty || !open.allSatisfy { $0.reason == .possibleDuplicate }
    }

    /// 删掉留着的截图前，只由它代表的那条待处理（一笔也没认出）一起忽略，不然删了截图又在通知里冒出来
    private func ignoreCovered(by entries: [ScreenshotInbox.Entry]) async {
        for item in items where ScreenshotInbox.covers(item, in: entries) {
            try? await store.ignorePending(id: item.id)
        }
    }

    static func belongs(_ item: PendingItem, to account: Account) -> Bool {
        if item.candidateAccountIDs.contains(account.id) { return true }
        guard account.isCard, item.candidateAccountIDs.isEmpty, let tail = item.draft?.cardTail else { return false }
        return account.matches(tail: tail)
    }

    private func reload() async {
        items = await store.pendingItems()
        waiting = await store.uncategorized()
        inbox = await ScreenshotInbox.all()
        loaded = true
    }

    private func run(_ action: () async throws -> Void) async {
        do {
            try await action()
            errorText = nil
        } catch {
            errorText = L("操作失败：\(error.localizedDescription)")
        }
        await reload()
    }
}

/// 要打开面板的这一笔和它的候选。候选放在 sheet 的 item 里传：只在 sheet 闭包里读的 `@State` 打开时可能还是旧值
struct CategorizeTarget: Identifiable, Hashable {
    let row: RecordRow
    let suggestions: CategorySuggestions

    var id: String { row.id }
}

/// 留着的一张截图：缩略图、为什么留着、截图的时间，「做成识别模板」「删除」
private struct InboxRow: View {
    let entry: ScreenshotInbox.Entry
    /// 认出了、在上面的通知里等着选账户、问是不是重复这类的：写出为什么等着；一笔也没认出的是 nil
    let reason: PendingReason?
    /// nil 时不放「做成识别模板」（已经认出来、只是问是不是重复）
    let makeTemplate: (() -> Void)?
    let delete: () -> Void
    @State private var thumbnail: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Group {
                    if let thumbnail {
                        Image(uiImage: thumbnail).resizable().scaledToFill()
                    } else {
                        Color(.secondarySystemFill)
                    }
                }
                .frame(width: 44, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
                PendingHeadText(title: reason.map { $0.displayName.loc } ?? L("没有认出付款"), subtitle: Fmt.dateTime(entry.capturedAt ?? entry.savedAt))
            }
            PendingButtons { stacked in
                Button(action: delete) { PendingPill(title: "删除", fills: stacked || makeTemplate == nil) }
                if let makeTemplate {
                    Button(action: makeTemplate) { PendingPill(title: "做成识别模板", prominent: true) }
                }
            }
        }
        .task { thumbnail = await ScreenshotInbox.thumbnail(entry.id, maxPixel: 300) }
    }
}

// MARK: 待处理卡片的几个部分

private extension View {
    /// 一条一张卡片：列表自己的底色去掉，卡片之间空 12pt
    func pendingCardRow(first: Bool) -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .listRowInsets(EdgeInsets(top: first ? 0 : 12, leading: 0, bottom: 0, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// 标题和下面一行小字，和首页的流水行一样的字
private struct PendingHeadText: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.body.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1)
            Text(subtitle).font(.subheadline).foregroundStyle(Color.secondary).lineLimit(1)
        }
    }
}

/// 长得像一笔账的一行：图标、标题、小字、金额
private struct PendingHead: View {
    let symbol: String
    let title: String
    let subtitle: String
    var amount: String?
    var amountStyle = AnyShapeStyle(Color.primary)
    /// 金额下面的小字（通知写明的实际扣款）
    var detail: String?

    var body: some View {
        HStack(spacing: 12) {
            CategoryIcon(symbol: symbol)
            PendingHeadText(title: title, subtitle: subtitle)
            Spacer(minLength: 8)
            if let amount {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(amount)
                        .font(.body.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(amountStyle)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    if let detail {
                        Text(detail).font(.caption).monospacedDigit().foregroundStyle(Color.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                .layoutPriority(1)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// 卡片底下的一排按钮；字太大、一排放不下时竖着排（`stacked`），字不会被切掉
private struct PendingButtons<Content: View>: View {
    @ViewBuilder let content: (_ stacked: Bool) -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { content(false) }
            VStack(spacing: 8) { content(true) }
        }
        // 列表的一行里有几个按钮：写明样式，才各点各的
        .buttonStyle(.plain)
        .menuStyle(.button)
    }
}

/// 按钮的样子：胶囊，最该点的用主题色，其余是灰的
private struct PendingPill: View {
    let title: LocalizedStringKey
    var prominent = false
    /// 点了弹出菜单
    var opensMenu = false
    /// 占满剩下的宽度；主题色的总是占满
    var fills = false
    var minWidth: CGFloat = 104
    @AppStorage(ThemeColor.key) private var themeColor = ThemeColor.defaultValue
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 5) {
            Text(title).lineLimit(1)
            if opensMenu { Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)) }
        }
        .font(.callout.weight(prominent ? .semibold : .medium))
        .foregroundStyle(prominent ? ThemeColor.ink(stored: themeColor, scheme: scheme) : Color.primary)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(minWidth: prominent ? nil : minWidth, maxWidth: prominent || fills ? .infinity : nil, minHeight: 44)
        .background(prominent ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.tertiarySystemFill)), in: Capsule())
        .contentShape(Capsule())
    }
}

/// 待处理列表里待分类的一行，和下面的通知一样带图标
private struct WaitingRow: View {
    let row: RecordRow

    var body: some View {
        PendingHead(
            symbol: row.symbol, title: row.title,
            subtitle: "\(Fmt.dateTime(row.record.effectiveAt)) · \(row.account.localizedText)",
            amount: row.amountText(inAccount: false), amountStyle: row.amountColor(inAccount: false)
        )
    }
}

/// 选分类面板最上面那一笔：标题、时间和账户、金额
private struct UncategorizedRow: View {
    let row: RecordRow

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.headline).foregroundStyle(Color.primary).lineLimit(1)
                Text("\(Fmt.dateTime(row.record.effectiveAt)) · \(row.account.localizedText)").font(.subheadline).foregroundStyle(Color.secondary).lineLimit(1)
            }
            Spacer()
            Text(row.amountText(inAccount: false))
                .font(.headline).monospacedDigit()
                .foregroundStyle(row.amountColor(inAccount: false))
        }
        .contentShape(Rectangle())
    }
}

/// 选分类的面板（待处理页、通知点进来）：带「取消」的弹出面板，内容是 `CategorizeForm`
struct CategorizeSheet: View {
    let target: CategorizeTarget
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CategorizeForm(target: target)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消", systemImage: "xmark") { dismiss() } }
                }
        }
    }
}

/// 列表里点一笔待分类的流水推进来的选分类页：先取好候选再显示，「确定」后回到列表
struct CategorizePage: View {
    let row: RecordRow
    @Environment(LedgerStore.self) private var store
    @State private var target: CategorizeTarget?

    var body: some View {
        Group {
            if let target {
                CategorizeForm(target: target)
            } else {
                Color(.systemGroupedBackground).ignoresSafeArea()
            }
        }
        .navigationTitle("选分类")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard target == nil else { return }
            target = CategorizeTarget(row: row, suggestions: await store.categorySuggestions(recordID: row.id))
        }
    }
}

/// 从相册选截图记上的几笔，一笔接一笔选分类：确定了就换下一笔，「跳过」的留在首页待分类，最后一笔完了交给 `finish`。
/// 每到一笔再取候选：前一笔刚选的分类学到了，同一个商户的下一笔就是选好的；已经有分类的跳过
struct CategorizeQueue: View {
    let recordIDs: [String]
    let finish: () -> Void
    @Environment(LedgerStore.self) private var store
    @State private var position = 0
    @State private var target: CategorizeTarget?

    private var title: LocalizedStringKey {
        recordIDs.count > 1 ? "选分类 \(position + 1)/\(recordIDs.count)" : "选分类"
    }

    var body: some View {
        Group {
            if let target {
                CategorizeForm(target: target, title: title) { next() }
                    .id(target.id)
            } else {
                Color(.systemGroupedBackground).ignoresSafeArea()
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("跳过") { next() }.disabled(target == nil)
            }
        }
        .task { await advance(from: 0) }
    }

    private func next() {
        let from = position + 1
        Task { await advance(from: from) }
    }

    private func advance(from start: Int) async {
        target = nil
        for i in recordIDs.indices where i >= start {
            if let found = await store.categorizeTarget(recordID: recordIDs[i]), found.row.needsCategory {
                position = i
                target = found
                return
            }
        }
        finish()
    }
}

/// 首页、统计列表里点一笔弹出的面板：和资产页卡片详情里点一笔一样是流水详情（`RecordDetailSheet`）；
/// 待分类的是选分类，和待处理页、通知点进来的选分类面板一样带「取消」
struct RecordSheet: View {
    let row: RecordRow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if row.needsCategory {
            NavigationStack {
                CategorizePage(row: row)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消", systemImage: "xmark") { dismiss() } }
                    }
            }
        } else {
            RecordDetailSheet(recordID: row.id, initialRow: row)
        }
    }
}

/// 给一笔待分类选分类：先写备注（选填），点分类选上（可以换），点「确定」才保存。
/// 「建议」是最可能的几个分类，这个商户选过的已经选好，看一眼点「确定」就行。
/// 没确认对方的转账多一个「转给自己的账户」：算转帐，不算收支（选了分类就是转给别人）。
/// 从通知点进来也是这个面板；自动归类的那笔，现在的分类已经选好。
/// 保存后 `dismiss`：弹出面板里是关掉，推进来的页面是返回；给了 `onSaved` 时交给它（一笔接一笔选，`CategorizeQueue`）
struct CategorizeForm: View {
    let row: RecordRow
    let suggested: [LedgerCategory]
    let title: LocalizedStringKey
    let onSaved: (() -> Void)?

    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var categoryID: String?
    /// 选分类时就地加、改、删、整理分类
    @State private var categoryActions = CategoryPickerActions()
    @State private var busy = false
    @State private var errorText: String?

    init(target: CategorizeTarget, title: LocalizedStringKey = "选分类", onSaved: (() -> Void)? = nil) {
        row = target.row
        suggested = target.suggestions.categories
        self.title = title
        self.onSaved = onSaved
        _categoryID = State(initialValue: target.suggestions.preferredID ?? target.row.record.categoryID)
    }

    var body: some View {
        let r = row.record
        Form {
            Section {
                UncategorizedRow(row: row)
                if let counterparty = r.counterparty, counterparty != row.title {
                    LabeledContent("交易对方", value: counterparty)
                }
            }
            Section("备注") {
                TextField("选填，比如买了什么", text: $note, axis: .vertical)
                    .lineLimit(1...4)
            }
            if r.needsTransferConfirmation {
                Section {
                    Button {
                        Task { await save { try await store.setTransferParty(recordID: row.id, party: .own) } }
                    } label: {
                        Label(r.direction == .outflow ? "转给自己的账户（不算支出）" : "来自自己的账户（不算收入）", systemImage: "arrow.left.arrow.right.circle")
                    }
                } footer: {
                    Text("转给别人的话，直接在下面选分类。")
                }
            }
            if !suggested.isEmpty {
                Section("建议") {
                    SuggestedCategories(categories: suggested, selected: categoryID) { categoryID = $0 }
                }
            }
            Section {
                CategoryGrid(type: CategoryType(row.entryType), selected: categoryID, expandsSelected: true, actions: categoryActions) { categoryID = $0 }
            } header: {
                CategoryPickerHeader(type: CategoryType(row.entryType), actions: categoryActions)
            }
            if let errorText {
                Section { Text(errorText).foregroundStyle(.red) }
            }
        }
        .compactListTop()
        .disabled(busy)
        .categoryPickerActions(categoryActions, type: CategoryType(row.entryType), selected: $categoryID)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("确定", systemImage: "checkmark") {
                    guard let categoryID else { return }
                    let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task { await save { try await store.setCategory(recordID: row.id, categoryID: categoryID, note: trimmed.isEmpty ? nil : trimmed) } }
                }
                .disabled(categoryID == nil || busy)
            }
        }
        .onAppear { note = row.record.note }
    }

    private func save(_ action: () async throws -> Void) async {
        busy = true
        defer { busy = false }
        do {
            try await action()
            if let onSaved { onSaved() } else { dismiss() }
        } catch {
            errorText = L("保存失败：\(error.localizedDescription)")
        }
    }
}

private struct PendingItemCard: View {
    let item: PendingItem
    let accounts: [Account]
    /// 记入这个账户；通知没写方向的（「无法确定资金方向」）带上用户选的方向
    let confirm: (String, FlowDirection?) async -> Void
    let ignore: () async -> Void
    /// nil：截图还留着，模板在「没认出的截图」里做
    let makeTemplate: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let draft = item.draft {
                PendingHead(
                    symbol: draft.kind.symbolName, title: title(draft), subtitle: "\(timeText) · \(placeText)",
                    amount: amountText(draft), amountStyle: draft.direction == .inflow ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary),
                    detail: draft.settlement.map { L("合 \(Self.money($0, direction: nil))") }
                )
                HStack(spacing: 6) {
                    Image(systemName: "info.circle").foregroundStyle(.tint).accessibilityHidden(true)
                    Text(item.reason.displayName.loc)
                }
                .font(.subheadline.weight(.medium))
            } else {
                PendingHead(symbol: sourceSymbol, title: item.reason.displayName.loc, subtitle: "\(timeText) · \(item.source.displayName.loc)")
            }
            if let text = item.draft?.evidenceSnippet ?? item.rawText {
                Text(text).font(.footnote).foregroundStyle(.secondary).lineLimit(4)
            }
            if item.reason == .ambiguousAmount {
                Text("这条通知里认出了几个金额，每个是一条。记入正确的那一条，其余的会自动忽略。").font(.caption2).foregroundStyle(.secondary)
            }
            PendingButtons { stacked in
                Button { Task { await ignore() } } label: {
                    PendingPill(title: item.reason == .possibleDuplicate ? "是重复" : "忽略", fills: stacked || main == .none, minWidth: main == .direction ? 80 : 104)
                }
                mainButtons
                if hasMore { moreMenu(stacked: stacked) }
            }
        }
    }

    // MARK: 按钮

    /// 这一条最该做的事，用主题色的按钮
    private enum Main { case record, direction, template, none }

    private var main: Main {
        if let draft = item.draft {
            if item.reason.allowsConfirmation, !recordTargets.isEmpty { return .record }
            // 通知没写是支出还是收入：选了方向才能记入
            if item.reason == .uncertainKind, draft.direction == nil, !directionTargets.isEmpty { return .direction }
        }
        return templateUseful ? .template : .none
    }

    /// 用这条通知做识别模板：以后同样写法的通知按模板识别。只是问是不是重复的已经认出来了，不用做
    private var templateUseful: Bool { makeTemplate != nil && item.rawText != nil && item.reason != .possibleDuplicate }

    private var hasMore: Bool { item.rawText != nil }

    @ViewBuilder private var mainButtons: some View {
        switch main {
        case .record:
            let duplicate = item.reason == .possibleDuplicate
            if let only = recordTargets.first, candidates.count == 1 {
                Button { Task { await confirm(only.id, nil) } } label: {
                    PendingPill(title: duplicate ? "不是，记上" : "记上", prominent: true)
                }
                .accessibilityLabel(duplicate ? Text("不是重复，记入 \(only.localizedTitle)") : Text("记入 \(only.localizedTitle)"))
            } else {
                accountMenu(duplicate ? "不是，记上" : "选账户", accounts: recordTargets, direction: nil)
            }
        case .direction:
            ForEach([FlowDirection.outflow, .inflow], id: \.self) { direction in
                let out = direction == .outflow
                // 只有一个账户时直接记，否则再选账户
                if let only = directionTargets.first, directionTargets.count == 1 {
                    Button { Task { await confirm(only.id, direction) } } label: {
                        PendingPill(title: out ? "记支出" : "记收入", prominent: true)
                    }
                    .accessibilityLabel(out ? Text("记为支出，记入 \(only.localizedTitle)") : Text("记为收入，记入 \(only.localizedTitle)"))
                } else {
                    accountMenu(out ? "记支出" : "记收入", accounts: directionTargets, direction: direction)
                }
            }
        case .template:
            if let makeTemplate {
                Button(action: makeTemplate) { PendingPill(title: "做成识别模板", prominent: true) }
            }
        case .none:
            EmptyView()
        }
    }

    private func accountMenu(_ title: LocalizedStringKey, accounts: [Account], direction: FlowDirection?) -> some View {
        Menu {
            ForEach(accounts) { account in
                Button(account.localizedTitle) { Task { await confirm(account.id, direction) } }
            }
        } label: {
            PendingPill(title: title, prominent: true, opensMenu: direction == nil)
        }
    }

    private func moreMenu(stacked: Bool) -> some View {
        Menu {
            if templateUseful, main != .template, let makeTemplate {
                Button("做成识别模板", systemImage: "text.viewfinder", action: makeTemplate)
            }
            if let raw = item.rawText {
                // 截图识别出的文字很长、只显示几行：整段拷出来核对，或者发给开发者做样本
                Button("拷贝原文", systemImage: "doc.on.doc") { UIPasteboard.general.string = raw }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.medium))
                .foregroundStyle(Color.primary)
                .frame(minWidth: 44, maxWidth: stacked ? .infinity : nil, minHeight: 44)
                .background(Color(.tertiarySystemFill), in: Capsule())
                .contentShape(Capsule())
        }
        .accessibilityLabel("更多")
    }

    // MARK: 账户

    /// 能记入的账户：有候选就只有候选；通知里没认出尾号、或尾号对不上任何卡时是全部账户。
    /// 收益截图只能记入候选
    private var recordTargets: [Account] {
        candidates.isEmpty && item.draft?.interestTotalMinor == nil ? accounts : candidates
    }

    private var candidates: [Account] {
        if item.candidateAccountIDs.isEmpty, let tail = item.draft?.cardTail {
            return accounts.filter { $0.isCard && $0.matches(tail: tail) }
        }
        return accounts.filter { item.candidateAccountIDs.contains($0.id) }
    }

    /// 选方向后可以记入的账户：系统给了候选就只有候选，没有就是全部账户
    private var directionTargets: [Account] {
        candidates.isEmpty ? accounts : candidates
    }

    // MARK: 文字

    /// 交易对方，没有就写交易性质；从「含手续费」拆出来的那一条写「手续费」
    private func title(_ d: EventDraft) -> String {
        if !d.isSplitFee, let counterparty = d.counterparty, !counterparty.isEmpty { return counterparty }
        return d.kind.displayName.loc
    }

    /// 通知收到的时间；通知写的交易日期不是收到那天时写交易日期，免得看错是哪天
    private var timeText: String {
        let received = item.receivedAt ?? item.createdAt
        if let t = item.draft?.transactionTime, t.hasDate {
            let day = Fmt.calendar.dateComponents([.month, .day], from: received)
            if day.month != t.month || day.day != t.day { return Fmt.wallClock(t) }
        }
        return Fmt.dateTime(received)
    }

    /// 点了按钮就记到的那个账户（只有一个可记时），否则写通知里的尾号，都没有写从哪来的
    private var placeText: String {
        let targets = main == .direction ? directionTargets : candidates
        if targets.count == 1 { return targets[0].localizedTitle }
        if let tail = item.draft?.cardTail { return L("尾号 \(tail)") }
        return item.source.displayName.loc
    }

    private var sourceSymbol: String {
        switch item.source {
        case .sms: "message"
        case .email: "envelope"
        case .screenshot: "photo"
        default: "bell"
        }
    }

    /// 收益截图读到的是累计收益，不是这一笔的金额，不写
    private func amountText(_ d: EventDraft) -> String? {
        d.interestTotalMinor == nil ? Self.money(d.amount, direction: d.direction) : nil
    }

    /// 和流水行一样写「-¥26.00」；不知道方向不带正负号；币种或数字定不下来照通知里的写「CNY/JPY 1,000」
    private static func money(_ amount: AmountText, direction: FlowDirection?) -> String {
        let currency = amount.preferredCurrency ?? (amount.currencyCandidates.count == 1 ? amount.currencyCandidates[0] : nil)
        if let currency, case .success(let minor) = AmountParser.minorUnits(amount.digits, exponent: currency.minorUnitExponent) {
            return direction.map { MoneyFormat.signed(minor, currency: currency, direction: $0) } ?? Fmt.money(minor, currency)
        }
        let codes = currency?.rawValue ?? amount.currencyCandidates.map(\.rawValue).joined(separator: "/")
        let sign = direction.map { $0 == .inflow ? "+" : "-" } ?? ""
        return sign + (codes.isEmpty ? amount.digits : "\(codes) \(amount.digits)")
    }
}
