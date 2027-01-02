import SwiftUI
import BKBackend
import BKModel

/// 「导入数据」认出别家记账 App 的文件（搬旧账 R07）：看了再导、导完的几笔数。
/// 开始用 Tacito 以后的几笔（R10）另起一行，点进去勾
struct OtherAppPreviewSection: View {
    let fileName: String
    let preview: OtherAppPreview
    let trial: OtherAppImportSummary?
    @Binding var checked: Set<Int>
    @Binding var recovering: Set<String>
    let importAction: () -> Void

    var body: some View {
        let summary = preview.summary
        if preview.ledger.entries.isEmpty && preview.ledger.skipped.isEmpty && !summary.canImport {
            Section("「\(fileName)」里有") {
                LabeledContent("来自", value: preview.ledger.app.displayName.loc)
                Text("没有能导入的流水")
            }
        } else {
            Section("「\(fileName)」里有") {
                LabeledContent("来自", value: preview.ledger.app.displayName.loc)
                if !preview.recoverable.isEmpty {
                    LabeledContent("新的流水", value: L("\(trial?.imported ?? summary.imported) 笔"))
                    LabeledContent("账本里已有", value: L("\(summary.alreadyImported) 笔"))
                    NavigationLink {
                        RecoveryList(entries: preview.recoverable, selectable: preview.selectableRecovery, checked: $recovering)
                    } label: {
                        let count = preview.recoverable.count
                        LabeledContent("可补回的流水", value: recovering.isEmpty
                                       ? L("\(count) 笔") : L("已选 \(recovering.count) 笔，共 \(count) 笔"))
                    }
                } else if summary.alreadyImported > 0 {
                    LabeledContent("新的流水", value: L("\(summary.imported) 笔"))
                    LabeledContent("导入过的流水", value: L("\(summary.alreadyImported) 笔"))
                } else {
                    LabeledContent("流水", value: L("\(summary.imported) 笔"))
                }
                if let first = preview.firstDate, let last = preview.lastDate {
                    LabeledContent("日期", value: Self.range(first, last))
                }
                LabeledContent("账户", value: L("\(preview.accountCount(for: trial ?? summary)) 个"))
                if let trial, !trial.newAccounts.isEmpty {
                    LabeledContent("将新增账户", value: L("\(trial.newAccounts.count) 个"))
                }
                if let trial, trial.newCategories > 0 {
                    LabeledContent("新的分类", value: L("\(trial.newCategories) 个"))
                }
                if !preview.later.isEmpty {
                    NavigationLink {
                        LaterImportList(later: preview.later, checked: $checked)
                    } label: {
                        LabeledContent("开始用 Tacito 以后", value: L("导入 \(checked.count) 笔，共 \(preview.later.count) 笔"))
                    }
                }
                SkippedImportLink(items: trial?.skipped ?? summary.skipped)
            }
            Section {
                Button(action: importAction) {
                    Label("导入", systemImage: "square.and.arrow.down")
                }
                .disabled(trial?.canImport != true)
            }
        }
    }

    /// 「2025年3月1日 – 2026年12月1日」；同一天只写一个
    static func range(_ first: Date, _ last: Date) -> String {
        let from = Fmt.date(first, template: "yMMMd"), to = Fmt.date(last, template: "yMMMd")
        return from == to ? from : "\(from) – \(to)"
    }
}

/// 导完了：加了几笔、导过的几笔、新建几个账户和分类；没导的几笔点进去看
struct OtherAppResultSection: View {
    let result: OtherAppImportSummary
    let tidyAction: () -> Void

    var body: some View {
        Section("导入完了") {
            LabeledContent("加了流水", value: L("\(result.imported) 笔"))
            if result.recovered > 0 {
                LabeledContent("已补回的流水", value: L("\(result.recovered) 笔"))
            }
            if result.alreadyImported > 0 {
                LabeledContent("导入过的流水", value: L("\(result.alreadyImported) 笔"))
            }
            LabeledContent("加了账户", value: L("\(result.newAccounts.count) 个"))
            LabeledContent("加了分类", value: L("\(result.newCategories) 个"))
            SkippedImportLink(items: result.skipped)
        }
        if !result.newAccounts.isEmpty {
            Section {
                Button(action: tidyAction) {
                    Label("整理账户", systemImage: "creditcard")
                }
            }
        }
    }
}

/// 「不能导入 N 笔 ›」：余额变更、借贷这些导不了的，点进去看是哪几笔
private struct SkippedImportLink: View {
    let items: [ForeignSkip]

    var body: some View {
        if !items.isEmpty {
            NavigationLink {
                SkippedImportList(items: items)
            } label: {
                LabeledContent("不能导入", value: L("\(items.count) 笔"))
            }
        }
    }
}

/// 没导入的每一笔：类型、金额，下面是日期和账户
struct SkippedImportList: View {
    let items: [ForeignSkip]

    var body: some View {
        List(items.indices, id: \.self) { index in
            let item = items[index]
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.type.loc)
                    Spacer(minLength: 8)
                    if let amount = item.amountMinor {
                        Text(Fmt.money(amount, item.currency ?? ExchangeRateStore.primaryCurrency))
                            .font(.body.monospacedDigit())
                    }
                }
                let detail = [item.time.map { Fmt.date($0, template: "yMMMdjmm") }, item.account.isEmpty ? nil : item.account]
                    .compactMap { $0 }.joined(separator: " · ")
                if !detail.isEmpty {
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .compactListTop()
        .navigationTitle("不能导入")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 开始用 Tacito 以后的几笔（R10）：一笔一行（分类 · 账户、时间、金额），点一下勾上或不勾。
/// Tacito 里可能记过的写那一笔的时间和分类，默认不勾
struct LaterImportList: View {
    let later: [LaterEntry]
    @Binding var checked: Set<Int>

    var body: some View {
        List(later) { item in
            ImportChoiceRow(entry: item.entry, duplicate: item.possibleDuplicate, id: item.id, checked: $checked)
        }
        .compactListTop()
        .navigationTitle("开始用 Tacito 以后")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct RecoveryList: View {
    let entries: [RecoveryEntry]
    let selectable: Set<String>
    @Binding var checked: Set<String>

    var body: some View {
        List {
            if !selectable.isEmpty || !checked.isEmpty {
                Section {
                    if !selectable.isSubset(of: checked) {
                        Button("全选") { checked.formUnion(selectable) }
                    }
                    if !checked.isEmpty {
                        Button("取消全选") { checked.removeAll() }
                    }
                }
            }
            Section {
                ForEach(entries) { item in
                    ImportChoiceRow(entry: item.entry, duplicate: item.possibleDuplicate, id: item.id,
                                    checked: $checked, showKind: true)
                }
            }
        }
        .compactListTop()
        .navigationTitle("可补回的流水")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ImportChoiceRow<ID: Hashable>: View {
    let entry: ForeignEntry
    let duplicate: PossibleDuplicate?
    let id: ID
    @Binding var checked: Set<ID>
    var showKind = false

    var body: some View {
        let on = checked.contains(id)
        Button {
            if on { checked.remove(id) } else { checked.insert(id) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(on ? Color.accentColor : Color.secondary)
                    .imageScale(.large)
                VStack(alignment: .leading, spacing: 4) {
                    let name = Self.title(entry)
                    let amount = Fmt.money(entry.amountMinor, entry.currency ?? ExchangeRateStore.primaryCurrency)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(name).fixedSize()
                            Spacer(minLength: 8)
                            Text(amount).font(.body.monospacedDigit()).fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(name)
                            Text(amount).font(.body.monospacedDigit())
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                    if let duplicate {
                        Label {
                            Text(Self.duplicate(duplicate)).foregroundStyle(.secondary)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                        .font(.footnote)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var detail: String {
        let date = Fmt.date(entry.time, template: "yMMMdjmm")
        guard showKind else { return date }
        let code = (entry.currency ?? ExchangeRateStore.primaryCurrency).rawValue
        let stamp = date + " · " + code
        guard entry.kind != .transfer, !entry.name.isEmpty || !entry.group.isEmpty else { return stamp }
        return (entry.kind == .income ? "收入" : "支出").loc + " · " + stamp
    }

    /// 「三餐 · 现金」；转账「转账 · 储蓄卡 → 微信」
    static func title(_ entry: ForeignEntry) -> String {
        let category: String
        switch entry.kind {
        case .transfer: category = "转账".loc
        case .expense, .income:
            let name = entry.name.isEmpty ? entry.group : entry.name
            category = name.isEmpty ? (entry.kind == .income ? "收入" : "支出").loc : name
        }
        let account = entry.kind == .transfer ? "\(entry.account) → \(entry.toAccount ?? "")" : entry.account
        return account.isEmpty ? category : "\(category) · \(account)"
    }

    /// 「Tacito 里可能记过 · 2026年12月1日 12:30 · 三餐」
    static func duplicate(_ duplicate: PossibleDuplicate) -> String {
        let name = duplicate.category?.loc ?? duplicate.kind.displayName.loc
        return [L("Tacito 里可能记过"), Fmt.date(duplicate.time, template: "yMMMdjmm"), name].joined(separator: " · ")
    }
}

/// 打开「整理账户」要的：导了几笔、新建了哪些账户
struct ImportTidyRequest: Identifiable {
    let id = UUID()
    let imported: Int
    let accounts: [ImportedAccount]
}

/// 整理账户（问题 11）：导入新建的每个账户改名称、卡类型，填尾号和现在的余额，能跳过。
/// 名字最后 4 位是数字的先填进尾号。余额框读已经存的（import-balance R04，`ImportedAccount.savedBalance`）：
/// 千万记账导入时存好的、后来填过的，黑字显示现在的余额；没存的（钱迹、有一笔认不出的）空着，只有灰色「0.00」。
/// 只提交改了的余额，和卡片信息里的校准余额一样，从现在算起；清空、跳过都不动已存的
struct ImportTidyView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let request: ImportTidyRequest
    @State private var drafts: [String: Draft] = [:]
    @State private var saving = false
    @State private var problem: InputProblem?

    struct Draft: Hashable {
        var name: String
        var cardType: CardType
        var last4: String
        var balance: BalanceInput
        /// 打开时框里的：没改就不提交
        var savedBalance: BalanceInput
    }

    private struct Row: Identifiable {
        let imported: ImportedAccount
        let account: Account
        var id: String { account.id }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if request.imported == 0 {
                        Label(L("新增了 \(request.accounts.count) 个账户"), systemImage: "checkmark.circle")
                    } else {
                        Label(L("导入了 \(request.imported) 笔"), systemImage: "checkmark.circle")
                    }
                }
                ForEach(rows) { row in
                    Section(row.imported.name) {
                        TextField("账户名称", text: binding(row).name)
                        if row.account.isCard {
                            Picker("卡类型", selection: binding(row).cardType) {
                                ForEach(CardType.cardCases, id: \.self) { Text($0.displayName.loc).tag($0) }
                            }
                            LabeledContent("尾号") {
                                TextField(Account.placeholderLast4, text: binding(row).last4)
                                    .keyboardType(.numberPad)
                                    .multilineTextAlignment(.trailing)
                                    .font(.body.monospacedDigit())
                            }
                        } else {
                            LabeledContent("类型", value: row.account.cardType.displayName.loc)
                        }
                        OpeningBalanceRow(
                            currency: row.account.currency, input: binding(row).balance,
                            placeholderTitle: "现在的余额", emptyPlaceholder: MoneyInput.placeholder(row.account.currency)
                        )
                    }
                }
            }
            .disabled(saving)
            .compactListTop()
            .navigationTitle("整理账户")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("跳过") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { Task { await save() } }
                        .disabled(saving)
                }
            }
            .inputProblemAlert($problem)
        }
    }

    /// 账户删了的不列
    private var rows: [Row] {
        request.accounts.compactMap { imported in
            store.accounts.first { $0.id == imported.id }.map { Row(imported: imported, account: $0) }
        }
    }

    private func initial(_ row: Row) -> Draft {
        let account = row.account
        let last4 = account.last4 == Account.placeholderLast4 ? (row.imported.last4 ?? "") : account.last4
        var balance = BalanceInput(isDebt: account.cardType == .credit)
        if let minor = ImportedAccount.savedBalance(of: account, balances: store.balances[row.id]) {
            balance = BalanceInput(text: MoneyInput.editingText(minor, currency: account.currency), isDebt: minor < 0)
        }
        return Draft(name: account.name, cardType: account.cardType, last4: last4, balance: balance, savedBalance: balance)
    }

    private func binding(_ row: Row) -> Binding<Draft> {
        Binding { drafts[row.id] ?? initial(row) } set: { drafts[row.id] = $0 }
    }

    private func save() async {
        var edits: [(row: Row, tidy: ImportedAccountTidy)] = []
        for row in rows {
            let draft = drafts[row.id] ?? initial(row)
            let last4 = draft.last4.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? row.account.name : draft.name
            if row.account.isCard, !last4.isEmpty, !Account.isValidLast4(last4) {
                problem = InputProblem(title: title, message: L("后四位必须是 4 位数字。"))
                return
            }
            // 没改的、清空的不提交：不另写校准余额（import-balance R04）
            var balance: Int64?
            if draft.balance != draft.savedBalance {
                switch draft.balance.value(row.account.currency) {
                case .invalid:
                    problem = InputProblem(title: title, message: L("金额格式不对，例如 1234.56"))
                    return
                case .empty: balance = nil
                case .valid(let minor): balance = minor
                }
            }
            edits.append((row: row, tidy: ImportedAccountTidy(name: draft.name, cardType: draft.cardType, last4: last4, balanceMinor: balance)))
        }
        saving = true
        defer { saving = false }
        for edit in edits {
            do {
                try await store.tidyImportedAccount(id: edit.row.id, edit.tidy)
            } catch BackendError.invalidAccount(.duplicateAccount) {
                problem = InputProblem(title: edit.row.imported.name, message: L("已经有一张同一银行、同一尾号的\(edit.tidy.cardType.displayName.loc)。"))
                await store.refresh()
                return
            } catch {
                problem = InputProblem(title: L("保存失败：\(error.localizedDescription)"))
                await store.refresh()
                return
            }
        }
        await store.refresh()
        dismiss()
    }
}
