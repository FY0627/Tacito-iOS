import Foundation
import BKModel
import BKDatabase

/// 导出给别的记账 App 的结果（搬旧账 R08）
public struct OtherAppExportSummary: Hashable, Sendable {
    public var app: OtherApp
    /// 写了几行（配对的转账两边算一行）
    public var rows: Int
    /// 只有一边的转账（另一边不在 Tacito 里）：钱迹的模板要两个账户，写不了
    public var skippedTransfers: Int

    public init(app: OtherApp, rows: Int, skippedTransfers: Int) {
        self.app = app
        self.rows = rows
        self.skippedTransfers = skippedTransfers
    }
}

/// 导出给钱迹（R08）：照钱迹「模板导入」的 CSV（F7），UTF-8 带 BOM。
/// - 只导已入账的；冻结、失败、待处理不导。
/// - 支出、收入照 Tacito 的分（转给别人、没确认的转账跟着统计算支出或收入）；退款、冲正钱迹的模板没有，写成收入，分类照原来的。
/// - 配对的转账写一行：账户1 转出、账户2 转入，还款写「还款」；手续费是 Tacito 里单独的一笔，照支出写。只有一边的转账不写，数出来。
/// - 分类、二级分类写大类、小类；账户写 App 里显示的名字；备注后面接交易对方。
/// - 外币：扣的不是这笔的币种时，金额写账户里实际扣的（没有就按当天汇率估），备注后面接原币金额；模板没有币种列
enum QianjiExport {
    static let header = ["时间", "分类", "二级分类", "类型", "金额", "账户1", "账户2", "备注", "账单图片", "账单标记", "手续费", "优惠券", "标签"]

    static func document(_ db: SQLiteConnection, calendar: Calendar) throws -> (text: String, summary: OtherAppExportSummary) {
        let rows = try LedgerBackend.withCharges(RecordDAO.allRows(db).filter { $0.record.status == .posted }, db: db, calendar: calendar)
        var groups: [String: [RecordRow]] = [:]
        for row in rows {
            if let group = row.record.transferGroupID { groups[group, default: []].append(row) }
        }
        var lines: [[String]] = []
        var skipped = 0
        for row in rows {
            let record = row.record
            if record.entryType == .transfer {
                guard let group = record.transferGroupID, let pair = groups[group], pair.count == 2,
                      let out = pair.first(where: { $0.record.direction == .outflow }),
                      let into = pair.first(where: { $0.record.direction == .inflow }) else {
                    skipped += 1
                    continue
                }
                // 一对只写一行，在转出那边写
                guard record.id == out.record.id else { continue }
                let repayment = out.record.kind == .repayment || into.record.kind == .repayment
                let money = amount(out)
                lines.append(line(
                    time: out.record.effectiveAt, category: nil, type: repayment ? "还款" : "转账", amount: money.text,
                    from: out.account.text, to: into.account.text, note: note(out.record, original: money.original), calendar: calendar
                ))
                continue
            }
            let type = record.entryType == .expense && record.direction == .outflow ? "支出" : "收入"
            let money = amount(row)
            lines.append(line(
                time: record.effectiveAt, category: row.category, type: type, amount: money.text,
                from: row.account.text, to: "", note: note(record, original: money.original), calendar: calendar
            ))
        }
        return (DataExport.document(header, lines), OtherAppExportSummary(app: .qianji, rows: lines.count, skippedTransfers: skipped))
    }

    private static func line(
        time: Date, category: CategoryLabel?, type: String, amount: String, from: String, to: String, note: String, calendar: Calendar
    ) -> [String] {
        let top = category.map { $0.parentName ?? $0.name } ?? ""
        let sub = category.flatMap { $0.parentName == nil ? nil : $0.name } ?? ""
        return [self.time(time, calendar: calendar), top, sub, type, amount, from, to, note, "", "", "", "", ""]
    }

    /// 「2026/11/1 08:15」（照模板的写法，月、日不补零）
    static func time(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(format: "%d/%d/%d %02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0)
    }

    /// 金额（正数）；扣的不是这笔的币种时写实际扣的（估的也行），`original` 是原币金额
    private static func amount(_ row: RecordRow) -> (text: String, original: String?) {
        let record = row.record
        guard row.isConverted else { return (plain(record.amountMinor, record.currency), nil) }
        let original = "\(record.currency.rawValue) \(plain(record.amountMinor, record.currency))"
        if let charge = row.charge, let minor = charge.amountMinor {
            return (plain(minor, charge.currency), original)
        }
        return (plain(record.amountMinor, record.currency), original)
    }

    private static func plain(_ minor: Int64, _ currency: CurrencyCode) -> String {
        MoneyFormat.plain(minor, exponent: currency.minorUnitExponent, grouping: false)
    }

    /// 备注 · 交易对方 · 原币金额
    private static func note(_ record: LedgerRecord, original: String?) -> String {
        [record.note, record.counterparty ?? "", original ?? ""]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "·")
    }
}

extension LedgerBackend {
    /// 导出给钱迹（R08，`QianjiExport`）：写一个 CSV 到 `url`
    public func exportForQianji(to url: URL) async throws -> OtherAppExportSummary {
        let calendar = calendar
        return try await database.read { db in
            let (text, summary) = try QianjiExport.document(db, calendar: calendar)
            try Data(text.utf8).write(to: url, options: .atomic)
            return summary
        }
    }
}
