import Foundation
import BKModel
import BKDatabase

/// 开始用 Tacito 以后的一笔（搬旧账 R10，问题 17）：不跟着导，列出来让用户勾
public struct LaterEntry: Hashable, Sendable, Identifiable {
    /// 在 `ForeignLedger.entries` 里是第几笔
    public var id: Int
    public var entry: ForeignEntry
    /// 文件里同一个编号又出现的几笔（第几笔）：跟着这一笔导不导
    public var repeats: [Int]
    /// Tacito 里可能记过的那笔
    public var possibleDuplicate: PossibleDuplicate?

    public init(id: Int, entry: ForeignEntry, repeats: [Int] = [], possibleDuplicate: PossibleDuplicate? = nil) {
        self.id = id
        self.entry = entry
        self.repeats = repeats
        self.possibleDuplicate = possibleDuplicate
    }

    /// 默认勾上：Tacito 里没有像它的
    public var checkedByDefault: Bool { possibleDuplicate == nil }
}

/// Tacito 里跟它金额、方向一样，前后 24 小时以内的一笔（只提示，不自动合，ADR 0019）
public struct PossibleDuplicate: Hashable, Sendable {
    public var time: Date
    /// 分类名（账本给的中文名称）；没分类是 nil
    public var category: String?
    public var kind: TransactionKind

    public init(time: Date, category: String?, kind: TransactionKind) {
        self.time = time
        self.category = category
        self.kind = kind
    }
}

/// 「开始用 Tacito」= Tacito 里最早一笔来源不是「导入」的流水的时间。文件里早于它的照常导；
/// 晚于（含）它、还没导过的列出来，Tacito 里可能记过的默认不勾。早于它 24 小时以内、Tacito 里可能记过的也列出来、不勾
/// （手动记的第一笔常比别家记的时间晚一点，真机 K4）。没勾的不记编号，再导还会列出来
enum OtherAppLater {
    /// 前后多久以内算「可能记过」
    static let window: TimeInterval = 24 * 3600

    static func find(_ db: SQLiteConnection, ledger: ForeignLedger, currency: CurrencyCode) throws -> (startedAt: Date?, later: [LaterEntry]) {
        guard let start = try RecordDAO.earliestNotImported(db) else { return (nil, []) }
        let earliest = start.addingTimeInterval(-window)
        var later: [LaterEntry] = []
        var byFingerprint: [String: Int] = [:]
        for (index, entry) in ledger.entries.enumerated() where entry.time >= earliest && importable(entry) {
            if let id = entry.originalID {
                let fingerprint = OtherAppImport.fingerprint(app: ledger.app, originalID: id)
                if let first = byFingerprint[fingerprint] {
                    later[first].repeats.append(index)
                    continue
                }
                guard try IngestDAO.exists(db, fingerprint: fingerprint) == nil else { continue }
                byFingerprint[fingerprint] = later.count
            }
            later.append(LaterEntry(id: index, entry: entry))
        }
        try markDuplicates(db, entries: &later, currency: currency)
        // 开始以前的那几笔只留 Tacito 里可能记过的，别的（连同同一编号又出现的）照常导
        return (start, later.filter { $0.entry.time >= start || $0.possibleDuplicate != nil })
    }

    /// 补回项不分「开始用」前后，只有比较时间、金额、类型的规则和新账共用。
    static func markDuplicates(_ db: SQLiteConnection, entries later: inout [LaterEntry], currency: CurrencyCode) throws {
        guard let first = later.map(\.entry.time).min(), let last = later.map(\.entry.time).max() else { return }

        // Tacito 里的流水按金额、币种、方向分好，每组从早到晚
        var groups: [Key: [RecordRow]] = [:]
        for row in try RecordDAO.notImportedRows(db, from: first.addingTimeInterval(-window), to: last.addingTimeInterval(window)) {
            groups[Key(row.record), default: []].append(row)
        }
        for index in later.indices {
            let entry = later[index].entry
            let key = Key(amountMinor: entry.amountMinor, currency: entry.currency ?? currency, kind: entry.kind)
            let nearest = groups[key]?
                .filter { abs($0.record.effectiveAt.timeIntervalSince(entry.time)) <= window }
                .min { abs($0.record.effectiveAt.timeIntervalSince(entry.time)) < abs($1.record.effectiveAt.timeIntervalSince(entry.time)) }
            if let nearest {
                later[index].possibleDuplicate = PossibleDuplicate(
                    time: nearest.record.effectiveAt, category: nearest.category?.name, kind: nearest.record.kind
                )
            }
        }
    }

    /// 导得进去的（金额大于 0，转账两边是两个账户）；导不进去的照常交给导入列出来
    static func importable(_ entry: ForeignEntry) -> Bool {
        guard entry.amountMinor > 0 else { return false }
        guard entry.kind == .transfer else { return true }
        let from = entry.account.trimmingCharacters(in: .whitespacesAndNewlines)
        let to = entry.toAccount?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !to.isEmpty && to != from
    }

    private struct Key: Hashable {
        let amountMinor: Int64
        let currency: CurrencyCode
        let kind: ForeignEntry.Kind

        init(amountMinor: Int64, currency: CurrencyCode, kind: ForeignEntry.Kind) {
            self.amountMinor = amountMinor
            self.currency = currency
            self.kind = kind
        }

        /// Tacito 的一笔算支出、收入还是转账：转账（含还款、存取款）两边都算转账
        init(_ record: LedgerRecord) {
            let kind: ForeignEntry.Kind = record.transferGroupID != nil || record.kind.isTransferLike
                ? .transfer : (record.direction == .outflow ? .expense : .income)
            self.init(amountMinor: record.amountMinor, currency: record.currency, kind: kind)
        }
    }
}
