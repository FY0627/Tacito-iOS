import Foundation
import BKModel
import BKDatabase

/// 「导入数据」选的文件是什么（搬旧账 R07）
public enum ImportFileKind: Hashable, Sendable {
    /// 「导出数据」得到的 zip（ADR 0019）
    case backup(BackupInfo)
    /// 别的记账 App 导出的
    case otherApp(OtherAppPreview)
    /// 认不出是哪家的、坏了的
    case unrecognized
    /// 别家的文件超过 `ForeignFile.maxBytes`
    case tooLarge
}

public enum OtherAppRecoveryError: Error, Sendable {
    case staleSelection
    case writeFailed
}

/// 界面按指纹选。保留来源 id 供写入时复查，不能从文件直接指定本机来源。
public struct RecoveryEntry: Hashable, Sendable, Identifiable {
    public let id: String
    public let entry: ForeignEntry
    public let possibleDuplicate: PossibleDuplicate?
    let sourceID: String
    let index: Int
}

/// 认出别家的文件、还没导入：给用户看的
public struct OtherAppPreview: Hashable, Sendable {
    public let ledger: ForeignLedger
    /// 现在导的话会怎样：进几笔、导过的几笔、导不了的是哪几笔、新建哪些账户、几个新分类。
    /// 在一个不提交的写事务里照样导一遍算的，和真导的一样
    public var summary: OtherAppImportSummary
    /// 能导的那几笔最早、最晚的时间
    public var firstDate: Date?
    public var lastDate: Date?
    /// 保留完整文件的流水账户数，另加试导中实际会建的仅余额账户。
    private let entryAccountCount: Int
    public var accounts: Int { accountCount(for: summary) }

    public func accountCount(for trial: OtherAppImportSummary) -> Int {
        entryAccountCount + trial.balanceOnlyCount
    }

    /// 开始用 Tacito 的时间（R10）；Tacito 里只有导入的流水（新用户）是 nil，不分段
    public var startedAt: Date?
    /// 开始用 Tacito 以后、还没导过的几笔，不跟着导，让用户勾。`summary` 是不算它们时的
    public let later: [LaterEntry]
    public private(set) var recoverable: [RecoveryEntry] = []
    public var selectableRecovery: Set<String> {
        Set(recoverable.lazy.filter { $0.possibleDuplicate == nil }.map(\.id))
    }

    public init(ledger: ForeignLedger, summary: OtherAppImportSummary, startedAt: Date? = nil, later: [LaterEntry] = []) {
        self.ledger = ledger
        self.summary = summary
        self.startedAt = startedAt
        self.later = later
        firstDate = ledger.entries.map(\.time).min()
        lastDate = ledger.entries.map(\.time).max()
        var names = Set<String>()
        for entry in ledger.entries {
            names.insert(entry.account.trimmingCharacters(in: .whitespacesAndNewlines))
            if entry.kind == .transfer, let to = entry.toAccount { names.insert(to.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        entryAccountCount = names.count
    }

    /// 保留文件全部账户和余额。整笔已删的同号行只留一份，不同内容的全部列为不能导入。
    static func prepare(_ db: SQLiteConnection, ledger: ForeignLedger, currency: CurrencyCode) throws -> OtherAppPreview {
        let missing = try IngestDAO.deletedImports(db)
        var file = ledger
        var candidates: [LaterEntry] = []
        var seen = Set<String>()
        var keys: [String] = []
        if !missing.isEmpty {
            let keyed = ledger.entries.map { entry in
                entry.originalID.map { OtherAppImport.fingerprint(app: ledger.app, originalID: $0) }
            }
            var first: [String: ForeignEntry] = [:]
            var conflicts = Set<String>()
            for (index, entry) in ledger.entries.enumerated() {
                guard let key = keyed[index], missing[key] != nil else { continue }
                if let prior = first[key], prior != entry { conflicts.insert(key) }
                first[key] = entry
            }
            file.entries = []
            for (index, entry) in ledger.entries.enumerated() {
                if let key = keyed[index], missing[key] != nil {
                    guard !conflicts.contains(key), OtherAppLater.importable(entry) else {
                        file.skipped.append(ForeignSkip(time: entry.time, type: entry.kind.label, account: entry.account,
                                                        amountMinor: entry.amountMinor, currency: entry.currency ?? currency))
                        continue
                    }
                    guard seen.insert(key).inserted else { continue }
                    keys.append(key)
                    candidates.append(LaterEntry(id: file.entries.count, entry: entry))
                }
                file.entries.append(entry)
            }
        }
        try OtherAppLater.markDuplicates(db, entries: &candidates, currency: currency)
        let found = try OtherAppLater.find(db, ledger: file, currency: currency)
        let empty = OtherAppImportSummary(app: file.app, imported: 0, alreadyImported: 0, skipped: [], newAccounts: [], newCategories: 0)
        var result = OtherAppPreview(ledger: file, summary: empty, startedAt: found.startedAt, later: found.later)
        result.recoverable = zip(keys, candidates).compactMap { key, row in
            guard let source = missing[key] else { return nil }
            return RecoveryEntry(id: key, entry: row.entry, possibleDuplicate: row.possibleDuplicate, sourceID: source, index: row.id)
        }
        return result
    }

    /// 点「导入」时导的：开始用 Tacito 以前的全部，以后的只导勾上的（`LaterEntry.id`）
    public func ledgerToImport(checked: Set<Int>, recovering: Set<String> = []) -> ForeignLedger {
        var held = Set(recoverable.lazy.filter { !recovering.contains($0.id) }.map(\.index))
        for item in later where !checked.contains(item.id) {
            held.insert(item.id)
            held.formUnion(item.repeats)
        }
        guard !held.isEmpty else { return ledger }
        var result = ledger
        result.entries = ledger.entries.enumerated().filter { !held.contains($0.offset) }.map(\.element)
        return result
    }
}

/// 「整理账户」页填的（问题 11）：名称、卡类型（只在银行卡之间换）、尾号（空着不改）、现在的余额（nil 不改）
public struct ImportedAccountTidy: Hashable, Sendable {
    public var name: String
    public var cardType: CardType
    public var last4: String
    public var balanceMinor: Int64?

    public init(name: String, cardType: CardType, last4: String, balanceMinor: Int64?) {
        self.name = name
        self.cardType = cardType
        self.last4 = last4
        self.balanceMinor = balanceMinor
    }
}

extension LedgerBackend {
    private enum Parsed {
        case archive
        case ledger(ForeignLedger)
        case unrecognized
        case tooLarge
    }

    private struct DryRun: Error {
        let preview: OtherAppPreview
    }

    /// 选了文件、还没导入：看是什么。Tacito 的备份照旧（`backupInfo`）；别家的读出来，再试导一遍（不提交）算出导了会怎样。
    /// 读、解析都在数据库队列上，不占主线程。`currency`：没写币种的按这个（「我的」里的主要币种）
    public func inspectImport(_ data: Data, currency: CurrencyCode) async throws -> ImportFileKind {
        let calendar = calendar
        let parsed: Parsed = try await database.read { _ in
            let work = Self.workFile()
            defer { try? FileManager.default.removeItem(at: work) }
            let content: ForeignFile.Content
            do {
                content = try ForeignFile.content(data, work: work)
            } catch ForeignFile.Failure.tooLarge {
                return .tooLarge
            } catch {
                return .unrecognized
            }
            if case .archive = content { return .archive }
            guard let file = OtherAppFile.recognize(content) else { return .unrecognized }
            return .ledger(try file.ledger(currency: currency, calendar: calendar))
        }
        switch parsed {
        case .archive:
            do {
                return .backup(try await backupInfo(archive: data))
            } catch BackendError.backupUnreadable {
                return .unrecognized
            }
        case .ledger(let ledger):
            return .otherApp(try await previewOtherApp(ledger, currency: currency))
        case .unrecognized: return .unrecognized
        case .tooLarge: return .tooLarge
        }
    }

    /// 先找出开始用 Tacito 以后的几笔（R10），再把其余的照样导一遍、撤回：导了会怎样
    func previewOtherApp(_ ledger: ForeignLedger, currency: CurrencyCode) async throws -> OtherAppPreview {
        let now = clock()
        let calendar = calendar
        let newID = newID
        do {
            try await database.write { db -> Void in
                var preview = try OtherAppPreview.prepare(db, ledger: ledger, currency: currency)
                preview.summary = try OtherAppImport.run(db, ledger: preview.ledgerToImport(checked: []), currency: currency,
                                                          now: now, calendar: calendar, newID: newID)
                throw DryRun(preview: preview)
            }
        } catch let result as DryRun {
            return result.preview
        }
        throw BackendError.notFound
    }

    /// 每次试导和正式导入都使用同一份不可变文件，选择改变只影响要写的流水。
    public func previewSelection(_ preview: OtherAppPreview, checked: Set<Int>, recovering: Set<String>,
                                 currency: CurrencyCode) async throws -> OtherAppImportSummary {
        let now = clock()
        let calendar = calendar
        let newID = newID
        do {
            return try await database.write { db -> OtherAppImportSummary in
                var result = preview
                result.summary = try OtherAppImport.selected(db, preview: preview, checked: checked, recovering: recovering,
                                                             currency: currency, now: now, calendar: calendar, newID: newID)
                throw DryRun(preview: result)
            }
        } catch let result as DryRun {
            return result.preview.summary
        }
    }

    /// 用原预览的不可变文件重新检查来源。写完所有选中的账和关联证据才提交。
    public func importSelection(_ preview: OtherAppPreview, checked: Set<Int>, recovering: Set<String>,
                                currency: CurrencyCode) async throws -> OtherAppImportSummary {
        let now = clock()
        let calendar = calendar
        let newID = newID
        return try await database.write { db in
            try OtherAppImport.selected(db, preview: preview, checked: checked, recovering: recovering,
                                        currency: currency, now: now, calendar: calendar, newID: newID)
        }
    }

    /// 把别的记账 App 读出来的账写进账本（搬旧账 R03，`OtherAppImport`）。整份一个写事务，出错整份不导。
    /// 导入前界面先存一份副本（`saveDatabaseCopy`），撤销和导入备份一样用它覆盖回去。`currency`：没写币种的按这个（「我的」里的主要币种）
    public func importOtherApp(_ ledger: ForeignLedger, currency: CurrencyCode) async throws -> OtherAppImportSummary {
        let now = clock()
        let calendar = calendar
        let newID = newID
        return try await database.write { db in
            try OtherAppImport.run(db, ledger: ledger, currency: currency, now: now, calendar: calendar, newID: newID)
        }
    }

    /// 「整理账户」页存一个导入新建的账户：名称（空着不改）、卡类型（银行卡之间换）、尾号（空着不改）、现在的余额。
    /// 余额和「卡片信息」的校准余额一样：从现在算起，以前的流水不改它。填了尾号，待处理里这张卡的通知能对上的记上
    public func tidyImportedAccount(id: String, _ tidy: ImportedAccountTidy) async throws {
        let now = clock()
        let calendar = calendar
        let newID = newID
        let name = tidy.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let last4 = tidy.last4.trimmingCharacters(in: .whitespacesAndNewlines)
        try await database.write { db in
            guard let account = try AccountDAO.find(db, id: id) else { throw BackendError.notFound }
            let type = account.isCard && tidy.cardType.isCard ? tidy.cardType : account.cardType
            var tail = account.last4
            if account.isCard, !last4.isEmpty {
                guard Account.isValidLast4(last4) else { throw BackendError.invalidAccount(.invalidLast4) }
                tail = last4
            }
            if tail != account.last4 || type != account.cardType, try AccountDAO.all(db).contains(where: {
                $0.id != id && $0.last4 == tail && $0.bankName == account.bankName && $0.cardType == type
            }) {
                throw BackendError.invalidAccount(.duplicateAccount)
            }
            try AccountDAO.updateDetails(
                db, id: id, name: name.isEmpty ? account.name : name, cardType: type, currency: account.currency, extras: account.extraCurrencies,
                cardNumber: account.cardNumber, accountNumber: account.accountNumber
            )
            if let balance = tidy.balanceMinor {
                _ = try AccountDAO.setOpeningBalance(db, id: id, currency: account.currency, amountMinor: balance, at: now)
            }
            if tail != account.last4 {
                try AccountDAO.updateLast4(db, id: id, last4: tail)
                try Self.rematchOpenPending(db, engine: IngestEngine(db: db, now: now, calendar: calendar, newID: newID))
            }
        }
    }
}
