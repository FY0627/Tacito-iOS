import Foundation
import BKModel
import BKDatabase

/// 读千万记账导出的 .db（计划 R05，表结构见理解文档 F26）：
/// - 只读没删的（`isDelete` = 0）；`type` 1 支出、2 收入；3 是「转账」（一正一负两行配成一笔）和「余额变更」（不导，列出来）；别的不导、列出来。
/// - 转账：`relatedID` 写了另一行的先按它配；没写的，id 挨着、时间一样、金额相反的两行配上，负的那边转出，用它的编号。配不上的不导、列出来。
/// - 分类：支出查 `initialExpendCategory`、收入查 `initialIncomeCategory`，`levelOneName` 是大类；表里没有的，名字当大类。
/// - 金额是 REAL：按两位小数的文字取（`printf('%.2f')`），不经过浮点数相加。千万记账不写币种，按主要币种。
/// - 账户：`AccountNames` 里写明是信用卡、银行卡的照写的；带上这个账户没删的流水（连余额变更、配不上的转账、比今天晚的），
///   导入时加到导入那一刻，就是千万记账显示的余额（计划 import-balance R01）
enum QianwanReader {
    static let balanceChange = "余额变更"
    static let transfer = "转账"

    struct Row {
        var id: Int64
        var account: String
        /// 带正负号，最小货币单位；读不成金额的是 nil
        var money: Int64?
        var remark: String
        var category: String
        var type: Int64
        var time: Date
        var fee: Int64?
        var relatedID: String?
        var validAdjustment: Bool
        var adjustmentID: Int64? { validAdjustment && category == balanceChange ? id : nil }
    }

    static func read(_ db: SQLiteConnection, currency: CurrencyCode) throws -> ForeignLedger {
        let exponent = currency.minorUnitExponent
        func minor(_ text: String?) -> Int64? {
            guard let text, !text.isEmpty else { return nil }
            let negative = text.hasPrefix("-")
            guard case .success(let value) = AmountParser.minorUnits(negative ? String(text.dropFirst()) : text, exponent: exponent) else { return nil }
            return negative ? -value : value
        }
        let columns = Set(try db.query("PRAGMA table_info(BillRecord)", []) { $0.string(1) })
        func column(_ name: String, _ expression: String? = nil) -> String { columns.contains(name) ? (expression ?? name) : "NULL" }
        let rows = try db.query(
            """
            SELECT id, account, CASE WHEN typeof(money) IN ('integer', 'real') THEN printf('%.2f', money) END, \(column("remark")), categoryName, type, transactionTimestamp, \
            \(column("fee", "CASE WHEN fee IS NULL THEN NULL ELSE printf('%.2f', fee) END")), \(column("relatedID")), \
            type = 3 AND typeof(transactionTimestamp) = 'integer' \
            FROM BillRecord WHERE isDelete = 0 ORDER BY id
            """,
            []
        ) { row in
            Row(
                id: row.int(0), account: row.optionalString(1)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", money: minor(row.optionalString(2)),
                remark: row.optionalString(3) ?? "", category: row.optionalString(4)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                type: row.int(5), time: Date(timeIntervalSince1970: Double(row.int(6)) / 1000), fee: minor(row.optionalString(7)),
                relatedID: row.optionalString(8).flatMap { $0.isEmpty ? nil : $0 }, validAdjustment: row.int(9) == 1
            )
        }
        let expenseGroups = try groups(db, table: "initialExpendCategory")
        let incomeGroups = try groups(db, table: "initialIncomeCategory")

        var entries: [(id: Int64, entry: ForeignEntry)] = []
        var skipped: [ForeignSkip] = []
        func skip(_ row: Row, _ type: String) {
            var item = ForeignSkip(time: row.time, type: type, account: row.account, amountMinor: row.money.map { abs($0) })
            item.adjustmentID = row.adjustmentID
            skipped.append(item)
        }
        var transfers: [Row] = []
        for row in rows {
            switch row.type {
            case 1, 2:
                guard let money = row.money, money != 0 else {
                    skip(row, row.type == 1 ? "支出" : "收入")
                    continue
                }
                let group = (row.type == 1 ? expenseGroups : incomeGroups)[row.category] ?? row.category
                let entry = ForeignEntry(
                    originalID: String(row.id), kind: row.type == 1 ? .expense : .income, time: row.time, amountMinor: abs(money),
                    account: row.account, feeMinor: row.fee.map { abs($0) }, group: group, name: group == row.category ? "" : row.category, note: row.remark
                )
                entries.append((row.id, entry))
            case 3 where row.category == transfer:
                transfers.append(row)
            default:
                skip(row, row.category.isEmpty ? "其他" : row.category)
            }
        }

        // 转账配对：先按 relatedID，再按 id 挨着、时间一样、金额相反
        var paired = Set<Int64>()
        func pair(_ a: Row, _ b: Row) -> Bool {
            guard let x = a.money, let y = b.money, x != 0, x == -y, a.account != b.account else { return false }
            let (out, into) = x < 0 ? (a, b) : (b, a)
            let fee = [out.fee, into.fee].compactMap { $0 }.map { abs($0) }.first { $0 > 0 }
            entries.append((out.id, ForeignEntry(
                originalID: String(out.id), kind: .transfer, time: out.time, amountMinor: abs(x), account: out.account, toAccount: into.account,
                feeMinor: fee, note: [out.remark, into.remark].first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
            )))
            paired.insert(a.id)
            paired.insert(b.id)
            return true
        }
        let byID = Dictionary(transfers.map { ($0.id, $0) }) { first, _ in first }
        for row in transfers where !paired.contains(row.id) {
            guard let related = row.relatedID.flatMap(Int64.init), let other = byID[related], !paired.contains(other.id) else { continue }
            _ = pair(row, other)
        }
        for (index, row) in transfers.enumerated() where !paired.contains(row.id) {
            guard index + 1 < transfers.count else { continue }
            let next = transfers[index + 1]
            if !paired.contains(next.id), next.id == row.id + 1, next.time == row.time { _ = pair(row, next) }
        }
        for row in transfers where !paired.contains(row.id) { skip(row, transfer) }

        return ForeignLedger(
            app: .qianwan, entries: entries.sorted { $0.id < $1.id }.map(\.entry),
            skipped: skipped.enumerated().sorted { ($0.element.time ?? .distantPast, $0.offset) < ($1.element.time ?? .distantPast, $1.offset) }.map(\.element),
            accounts: try accounts(db, rows: rows)
        )
    }

    /// 小类名 → 大类名
    static func groups(_ db: SQLiteConnection, table: String) throws -> [String: String] {
        guard try db.scalarInt("SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = ?", [table]) > 0 else { return [:] }
        let pairs = try db.query("SELECT name, levelOneName FROM \(table)", []) { row in
            (row.optionalString(0)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", row.optionalString(1)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        }
        return Dictionary(pairs.filter { !$0.0.isEmpty && !$0.1.isEmpty }) { first, _ in first }
    }

    /// 写明了类型的账户，和每个账户没删的流水（算导入那一刻的余额用，`ForeignAccount.balance(at:)`）
    static func accounts(_ db: SQLiteConnection, rows: [Row]) throws -> [ForeignAccount] {
        var flows: [String: [ForeignAccount.Flow]] = [:]
        var order: [String] = []
        for row in rows {
            let signed: Int64?
            switch row.type {
            case 1: signed = row.money.map { -abs($0) }
            case 2: signed = row.money.map { abs($0) }
            case 3: signed = row.money
            default: signed = nil
            }
            if flows[row.account] == nil { order.append(row.account) }
            var flow = ForeignAccount.Flow(time: row.time, amountMinor: signed)
            flow.adjustmentID = row.adjustmentID
            flows[row.account, default: []].append(flow)
        }
        let columns = Set(try db.query("PRAGMA table_info(AccountNames)", []) { $0.string(1) })
        var types: [String: CardType] = [:]
        var hidden = Set<String>()
        if columns.contains("account") {
            let typeColumn = columns.contains("type") ? "type" : "NULL"
            let creditColumn = columns.contains("isCreditCard") ? "isCreditCard" : "NULL"
            let hiddenColumn = columns.contains("isNeedHidden") ? "isNeedHidden = 1" : "0"
            let query = "SELECT account, \(typeColumn), \(creditColumn), \(hiddenColumn) FROM AccountNames"
            for (name, type, credit, isHidden) in try db.query(query, [], { row in
                (row.optionalString(0)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", row.optionalString(1), row.optionalInt(2), row.int(3) == 1)
            }) where !name.isEmpty {
                if isHidden { hidden.insert(name) }
                if type == "credit" || credit == 1 {
                    types[name] = .credit
                } else if type == "bank" {
                    types[name] = .debit
                }
            }
        }
        return order.map { name in
            var account = ForeignAccount(name: name, cardType: types[name], flows: flows[name])
            account.isHidden = hidden.contains(name)
            return account
        }
    }
}
