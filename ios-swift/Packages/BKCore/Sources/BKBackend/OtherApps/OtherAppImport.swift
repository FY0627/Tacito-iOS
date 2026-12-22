import Foundation
import BKModel
import BKDatabase

/// 导入新建的账户，和「整理账户」页先填好的
public struct ImportedAccount: Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var cardType: CardType
    /// 导入那一刻的余额：千万记账算得出（那之前没删的流水加起来，`ForeignAccount.balance(at:)`），钱迹的空着
    public var balanceMinor: Int64?
    /// 名字最后 4 位是数字的（「测试储蓄卡0001」）当尾号，名字不改。现金、电子钱包没有尾号
    public var last4: String?

    public init(id: String, name: String, cardType: CardType, balanceMinor: Int64?, last4: String?) {
        self.id = id
        self.name = name
        self.cardType = cardType
        self.balanceMinor = balanceMinor
        self.last4 = last4
    }

    /// 名字最后 4 位是数字的，取出来
    public static func tail(of name: String) -> String? {
        let tail = String(name.suffix(4))
        return Account.isValidLast4(tail) ? tail : nil
    }

    /// 「整理账户」页余额框里的数（计划 import-balance R04）：存了余额的是现在的余额（卡上显示的那个）；没存的是 nil，框空着。
    /// 存了 = 主币种的初始余额时间不早于建账户的时间：导入时存的、整理页或卡片信息里后来填的都是；
    /// 导入自己建的初始余额 0 在这份账最早一笔（和导入那一刻）之前，不算（那时卡上是导入流水的合计，不是真余额）
    public static func savedBalance(of account: Account, balances: AccountBalances?) -> Int64? {
        guard let opening = account.openingBalance(account.currency), opening.at >= account.createdAt else { return nil }
        return balances?.items.first { $0.currency == account.currency }?.ledgerDerivedMinor
    }
}

/// 导完给用户看的：进了几笔、以前导过的几笔、导不了的是哪几笔、新建了哪些账户（「整理账户」页用）
public struct OtherAppImportSummary: Hashable, Sendable {
    public var app: OtherApp
    /// 这次进账本的几笔（转帐两边算一笔）
    public var imported: Int
    /// 从当前文件补回的笔数，与新增分开。
    public var recovered: Int = 0
    /// 以前导过、这次跳过的几笔
    public var alreadyImported: Int
    /// 导不了的几笔：读的时候就认出导不了的（余额变更、借入借出），加上写进来时发现不对的（转帐两边是同一个账户）
    public var skipped: [ForeignSkip]
    /// 这次新建的账户，按建的先后
    public var newAccounts: [ImportedAccount]
    public var newCategories: Int
    /// 原文件中没有流水、仅凭余额新建的账户，与流水两端的账户不重叠。
    var balanceOnlyCount = 0

    public var canImport: Bool {
        imported > 0 || recovered > 0 || !newAccounts.isEmpty
    }

    public init(app: OtherApp, imported: Int, alreadyImported: Int, skipped: [ForeignSkip], newAccounts: [ImportedAccount], newCategories: Int) {
        self.app = app
        self.imported = imported
        self.alreadyImported = alreadyImported
        self.skipped = skipped
        self.newAccounts = newAccounts
        self.newCategories = newCategories
    }
}

/// 把别的 App 的账写进账本（计划 R03）。在调用方的写事务里做：出错整份不导。
///
/// - 每笔建一条来源，指纹「import|哪家|原编号」：再导时导过的跳过（问题 13）。没有原编号的不记，每次都进。
/// - 账户按名字找，同名的记到同一个；没有的新建：旧 App 写明了类型的照类型，没写的按名字猜；没选账户的记进「未选账户」。
///   新建的账户初始余额是 0，从这份账最早一笔（和导入那一刻）之前算起：卡片上的余额先是导入流水的合计，导完在「整理账户」里改（问题 11）。
///   千万记账算得出余额的，同一个事务里存成导入那一刻的校准余额（跟「卡片信息」里填余额一样），晚于导入的流水从它往上加（计划 import-balance R03）。
/// - 分类照 `OtherAppCategories` 的对照表；转帐不存分类。
/// - 转帐两边各一笔配成一对，转进信用卡算还款；手续费是转出那边另一笔「手续费」，转入那边收到原金额（问题 16）。
/// - 来源记成「导入」：不学分类，新来的消息不和它合、不和它配转帐（`RecordDAO.candidates` 这些查的时候排除）
enum OtherAppImport {
    static let unselectedAccount = "未选账户"

    static func recoveryKey(source: String, part: Int) -> String { "i|\(source)|restored|\(part)" }

    static func fingerprint(app: OtherApp, originalID: String) -> String { "import|\(app.rawValue)|\(originalID)" }

    static func selected(
        _ db: SQLiteConnection, preview: OtherAppPreview, checked: Set<Int>, recovering: Set<String>,
        currency: CurrencyCode, now: Date, calendar: Calendar, newID: @escaping () -> String
    ) throws -> OtherAppImportSummary {
        let chosen = preview.recoverable.filter { recovering.contains($0.id) }
        guard chosen.count == recovering.count else { throw OtherAppRecoveryError.staleSelection }
        let sources = Dictionary(uniqueKeysWithValues: chosen.map { ($0.id, $0.sourceID) })
        return try run(db, ledger: preview.ledgerToImport(checked: checked, recovering: recovering),
                       currency: currency, now: now, calendar: calendar, newID: newID, recovering: sources)
    }

    static func run(
        _ db: SQLiteConnection, ledger: ForeignLedger, currency defaultCurrency: CurrencyCode, now: Date, calendar: Calendar, newID: @escaping () -> String,
        recovering: [String: String] = [:]
    ) throws -> OtherAppImportSummary {
        var categories = try ImportCategoryResolver(db: db, app: ledger.app, now: now, newID: newID)
        var accounts = ImportAccountResolver(
            db: db, ledger: ledger, currency: defaultCurrency,
            openingAt: min(ledger.entries.map(\.time).min() ?? now, now).addingTimeInterval(-1), now: now, newID: newID
        )
        let feeCategory = categories.all.first { $0.autoKey == CategoryKey.fee && $0.type == .expense }?.id
        let missing = recovering.isEmpty ? [:] : try IngestDAO.deletedImports(db)
        var recovered = 0
        var imported = 0
        var already = 0
        var skipped = ledger.skipped
        var seen = Set<String>()

        for entry in ledger.entries {
            let fingerprint = entry.originalID.map { Self.fingerprint(app: ledger.app, originalID: $0) }
            let originalSource = fingerprint.flatMap { recovering[$0] }
            if let fingerprint {
                let existing = try IngestDAO.exists(db, fingerprint: fingerprint)
                if let originalSource, existing != originalSource { throw OtherAppRecoveryError.staleSelection }
                let canRecover = originalSource != nil && missing[fingerprint] == originalSource
                if !seen.insert(fingerprint).inserted || (existing != nil && !canRecover) {
                    already += 1
                    continue
                }
            }
            let currency = entry.currency ?? defaultCurrency
            let fromName = entry.account.trimmingCharacters(in: .whitespacesAndNewlines)
            let toName = entry.toAccount?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if entry.amountMinor <= 0 || (entry.kind == .transfer && (toName.isEmpty || toName == fromName)) {
                skipped.append(ForeignSkip(time: entry.time, type: entry.kind.label, account: fromName, amountMinor: entry.amountMinor, currency: currency))
                continue
            }

            let ingestID = originalSource ?? newID()
            if originalSource == nil {
                try IngestDAO.insertImported(
                    db, id: ingestID, fingerprint: fingerprint ?? "import|\(ledger.app.rawValue)|-\(ingestID)", receivedAt: entry.time, processedAt: now
                )
            }
            let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: entry.time)
            let time = WallClock(year: c.year, month: c.month, day: c.day, hour: c.hour, minute: c.minute, second: c.second)
            let merchant = entry.merchant.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : String($0.prefix(200)) }
            let note = ([entry.note] + entry.tags)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "·")
            func record(_ account: Account, _ direction: FlowDirection, _ kind: TransactionKind, part: Int, amount: Int64, category: String?) -> LedgerRecord {
                var record = LedgerRecord(
                    id: newID(), accountID: account.id, amountMinor: amount, currency: currency, direction: direction, kind: kind, status: .posted,
                    counterparty: part == 0 ? merchant : nil, transactionTime: time, receivedAt: entry.time, processedAt: now, source: .imported,
                    ingestID: ingestID, partIndex: part, bankReference: nil, balanceAfterMinor: nil, includedFeeMinor: nil,
                    note: part == 1 ? "" : String(note.prefix(500)), transferGroupID: nil, relatedRecordID: nil, categoryID: category
                )
                record.setCharge(nil, actualMinor: nil, account: account)
                return record
            }

            let from = try accounts.account(named: fromName)
            var records: [LedgerRecord]
            switch entry.kind {
            case .expense:
                records = [record(from, .outflow, .purchase, part: 0, amount: entry.amountMinor,
                                  category: try categories.resolve(type: .expense, group: entry.group, name: entry.name))]
            case .income:
                records = [record(from, .inflow, .income, part: 0, amount: entry.amountMinor,
                                  category: try categories.resolve(type: .income, group: entry.group, name: entry.name))]
            case .transfer:
                let to = try accounts.account(named: toName)
                let repayment = to.cardType == .credit
                records = [
                    record(from, .outflow, repayment ? .repayment : .transferOut, part: 0, amount: entry.amountMinor, category: nil),
                    record(to, .inflow, repayment ? .repayment : .transferIn, part: 2, amount: entry.amountMinor, category: nil),
                ]
                let group = newID()
                for index in records.indices { records[index].transferGroupID = group }
            }
            if let fee = entry.feeMinor, fee > 0 {
                records.append(record(from, .outflow, .fee, part: 1, amount: fee, category: feeCategory))
            }
            for r in records {
                let key = originalSource == nil ? "i|" + r.id : recoveryKey(source: ingestID, part: r.partIndex)
                guard try RecordDAO.insertIfAbsent(db, r, dedupeKey: key, now: now) else { throw OtherAppRecoveryError.writeFailed }
                try RecordDAO.addEvidence(db, recordID: r.id, ingestID: ingestID, source: .imported, at: now)
            }
            if originalSource == nil { imported += 1 } else { recovered += 1 }
        }
        // 到这里才处理仅余额账户，不能根据本次没有写入流水来判断。
        let fromEntries = accounts.created.count
        if ledger.app == .qianwan {
            var applied: [String: Set<Int64>] = [:]
            for hint in ledger.accounts where hint.isVisibleBalanceOnly {
                guard let balance = accounts.balances[hint.name], balance != 0 else { continue }
                let before = accounts.created.count
                _ = try accounts.account(named: hint.name)
                guard accounts.created.count > before else { continue }
                applied[hint.name] = Set((hint.flows ?? []).compactMap { $0.time <= now ? $0.adjustmentID : nil })
            }
            skipped.removeAll { row in
                guard let id = row.adjustmentID else { return false }
                return applied[row.account]?.contains(id) == true
            }
        }
        var summary = OtherAppImportSummary(
            app: ledger.app, imported: imported, alreadyImported: already, skipped: skipped, newAccounts: accounts.created, newCategories: categories.created
        )
        summary.balanceOnlyCount = accounts.created.count - fromEntries
        summary.recovered = recovered
        return summary
    }
}

extension ForeignEntry.Kind {
    /// 导不了时列出来写的类型
    var label: String {
        switch self {
        case .expense: "支出"
        case .income: "收入"
        case .transfer: "转账"
        }
    }
}

/// 导入时按名字找账户、没有的建上
struct ImportAccountResolver {
    let db: SQLiteConnection
    let hints: [String: CardType]
    let balances: [String: Int64]
    /// 每个账户名用到的币种，用得多的在前（一样多时主要币种在前）：新建的账户主币种用第一个，其余的当其他币种
    let currencies: [String: [CurrencyCode]]
    let currency: CurrencyCode
    let openingAt: Date
    let now: Date
    let newID: () -> String
    private var cache: [String: Account] = [:]
    private(set) var created: [ImportedAccount] = []

    init(db: SQLiteConnection, ledger: ForeignLedger, currency: CurrencyCode, openingAt: Date, now: Date, newID: @escaping () -> String) {
        self.db = db
        let hints = ledger.accounts
        var counts: [String: [CurrencyCode: Int]] = [:]
        for entry in ledger.entries where entry.amountMinor > 0 {
            for name in [entry.account] + (entry.kind == .transfer ? [entry.toAccount ?? ""] : []) {
                counts[name.trimmingCharacters(in: .whitespacesAndNewlines), default: [:]][entry.currency ?? currency, default: 0] += 1
            }
        }
        currencies = counts.mapValues { used in
            used.sorted { a, b in
                if a.value != b.value { return a.value > b.value }
                if (a.key == currency) != (b.key == currency) { return a.key == currency }
                return a.key < b.key
            }.map(\.key)
        }
        self.hints = Dictionary(hints.compactMap { hint in hint.cardType.map { (hint.name.trimmingCharacters(in: .whitespacesAndNewlines), $0) } }) { first, _ in first }
        balances = Dictionary(hints.compactMap { hint in hint.balance(at: now).map { (hint.name.trimmingCharacters(in: .whitespacesAndNewlines), $0) } }) { first, _ in first }
        self.currency = currency
        self.openingAt = openingAt
        self.now = now
        self.newID = newID
    }

    /// 这个名字的账户：Tacito 里有同名的（没删的，不在卡包里的也算）就用它，不动它的余额；没有就建，带上这份账里它用到的币种，都从 0 起算，
    /// 算得出导入那一刻余额的存成校准余额
    mutating func account(named rawName: String) throws -> Account {
        let name = rawName.isEmpty ? OtherAppImport.unselectedAccount : rawName
        if let cached = cache[name] { return cached }
        let existing = try AccountDAO.all(db, includeArchived: true).filter { !$0.deleted && $0.name == name }
        if let found = existing.first(where: { !$0.archived }) ?? existing.first {
            cache[name] = found
            return found
        }
        var guess = rawName.isEmpty ? Guess(cardType: .other, bankID: nil, bankName: name, paletteID: nil) : Self.guess(name, hint: hints[name])
        // 同一家银行、同一种卡、都还没填尾号的已经有一张（添加账户时算重复）：这张先不填银行，名字照旧显示
        if guess.bankID != nil, guess.cardType.isCard, try AccountDAO.all(db).contains(where: {
            $0.last4 == Account.placeholderLast4 && $0.bankName == guess.bankName && $0.cardType == guess.cardType
        }) {
            guess = Guess(cardType: guess.cardType, bankID: nil, bankName: name, paletteID: nil)
        }
        let used = currencies[rawName] ?? [currency]
        let account = Account(
            id: newID(), name: name, bankID: guess.bankID, bankName: guess.bankName, last4: Account.placeholderLast4, cardType: guess.cardType,
            currency: used[0], extraCurrencies: Array(used.dropFirst()), paletteID: guess.paletteID ?? "ocean",
            sortOrder: try AccountDAO.nextSortOrder(db), createdAt: now, openingBalances: used.map { OpeningBalance(currency: $0, amountMinor: 0, at: openingAt) }
        )
        try AccountDAO.insert(db, account)
        let balance = balances[rawName.isEmpty ? "" : name]
        if let balance {
            // 导入那一刻的余额：只算一次，比这一刻晚的流水（到达时间是原时间）照常往上加（import-balance R03）
            _ = try AccountDAO.setOpeningBalance(db, id: account.id, currency: account.currency, amountMinor: balance, at: now)
        }
        cache[name] = account
        created.append(ImportedAccount(
            id: account.id, name: name, cardType: account.cardType, balanceMinor: balance,
            last4: account.isCard ? ImportedAccount.tail(of: name) : nil
        ))
        return account
    }

    struct Guess: Equatable {
        var cardType: CardType
        var bankID: String?
        var bankName: String
        var paletteID: String?
    }

    /// 旧 App 写明了是信用卡、借记卡的照它；没写的按名字猜：有「现金」的是现金，「微信」「零钱」「支付宝」「余额宝」这些是电子钱包，
    /// 有「信用卡」的是信用卡，其余是借记卡。银行卡名字里认得出银行的填上银行
    static func guess(_ name: String, hint: CardType?) -> Guess {
        let lowered = name.lowercased()
        if hint == nil || hint?.isCard == false {
            if hint == .cash || AccountNameHints.cashWords.contains(where: { lowered.contains($0) }) {
                return Guess(cardType: .cash, bankID: nil, bankName: name, paletteID: nil)
            }
            if let wallet = WalletDirectory.all.first(where: { $0.accountNames.contains { lowered.contains($0.lowercased()) } }) {
                return Guess(cardType: .wallet, bankID: wallet.id, bankName: name, paletteID: BankCatalog.entry(id: wallet.id)?.paletteID)
            }
            if hint == .wallet { return Guess(cardType: .wallet, bankID: nil, bankName: name, paletteID: nil) }
        }
        var type: CardType = lowered.contains("信用卡") || lowered.contains("credit") ? .credit : .debit
        if let hint, hint.isCard { type = hint }
        guard let bank = bank(in: name) else { return Guess(cardType: type, bankID: nil, bankName: name, paletteID: nil) }
        return Guess(cardType: type, bankID: bank.id, bankName: bank.name, paletteID: bank.paletteID)
    }

    /// 名字里包含的银行：最长的那个叫法算。中文至少 2 个字，英文至少 4 个字母；电子钱包不算
    static func bank(in name: String) -> BankEntry? {
        let q = BankCatalog.normalize(name)
        guard !q.isEmpty else { return nil }
        var best: (length: Int, entry: BankEntry)?
        for entry in BankCatalog.all where !AccountNameHints.catalogWallets.contains(entry.id) {
            for key in ([entry.name, entry.localName] + entry.aliases).map(BankCatalog.normalize) where !key.isEmpty && q.contains(key) {
                let latin = key.unicodeScalars.allSatisfy(\.isASCII)
                guard key.count >= (latin ? 4 : 2), key.count > (best?.length ?? 0) else { continue }
                best = (key.count, entry)
            }
        }
        return best?.entry
    }
}
