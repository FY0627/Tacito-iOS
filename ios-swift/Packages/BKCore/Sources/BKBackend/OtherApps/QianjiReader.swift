import Foundation
import BKModel

/// 读钱迹导出的 xlsx（计划 R04，列见理解文档 F27）和导入模板写的 CSV（F7）。按列名取，第一行是表头：
/// - 类型：支出、收入照旧；转账、还款是账户1 转到账户2，手续费是转出那边另扣的；报销记成支出；别的字不导、列出来。
/// - 时间是文字，当作手机所在时区的时间：导出的写到秒（`2026-12-17 21:47:04`），模板写到分（`2018/4/8 22:15`）。
/// - 金额、手续费按小数文字转成最小单位（币种没写的按主要币种的小数位）；读不出的那行列出来。
/// - 标签、账单标记、优惠券、已报销接在备注后面（优惠券、已报销的意思样本里没有，先只记下来）。账本、记账者、账单图片、关联账单不用。
/// - 账户1 空着的记进「未选账户」（`OtherAppImport`）。导出的 ID 拿来记编号，模板没有 ID 就不记
enum QianjiReader {
    static func read(_ sheet: QianjiSheet, currency: CurrencyCode, calendar: Calendar) -> ForeignLedger {
        var entries: [ForeignEntry] = []
        var skipped: [ForeignSkip] = []
        for row in sheet.rows {
            func cell(_ column: String) -> String { sheet.cell(row, column).trimmingCharacters(in: .whitespacesAndNewlines) }
            let type = cell("类型")
            let account = cell("账户1")
            let code = cell("币种").uppercased()
            let rowCurrency = code.count == 3 && code.allSatisfy({ $0.isASCII && $0.isLetter }) ? CurrencyCode(code) : nil
            let exponent = (rowCurrency ?? currency).minorUnitExponent
            let time = Self.time(cell("时间"), calendar: calendar)
            let amount = Self.minor(cell("金额"), exponent: exponent)
            // 整行空着（表格末尾的空行）不算
            if row.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { continue }

            let kind: ForeignEntry.Kind? = switch type {
            case "支出", "报销": .expense
            case "收入": .income
            case "转账", "还款": .transfer
            default: nil
            }
            guard let kind, let time, let amount, amount > 0 else {
                skipped.append(ForeignSkip(time: time, type: type.isEmpty ? "其他" : type, account: account, amountMinor: amount, currency: rowCurrency))
                continue
            }
            var tags = [cell("标签"), cell("账单标记")]
            let coupon = cell("优惠券")
            if !coupon.isEmpty { tags.append("优惠券 " + coupon) }
            let reimbursed = cell("已报销")
            if !reimbursed.isEmpty { tags.append("已报销 " + reimbursed) }
            let id = cell("ID")
            entries.append(ForeignEntry(
                originalID: id.isEmpty ? nil : id, kind: kind, time: time, amountMinor: amount, currency: rowCurrency, account: account,
                toAccount: kind == .transfer ? cell("账户2") : nil, feeMinor: Self.minor(cell("手续费"), exponent: exponent),
                group: kind == .transfer ? "" : cell("分类"), name: kind == .transfer ? "" : cell("二级分类"), note: cell("备注"), tags: tags
            ))
        }
        return ForeignLedger(app: .qianji, entries: entries, skipped: skipped)
    }

    /// 「1.0」「12345.67」「-3」→ 最小单位的正数；空的、读不出的是 nil
    static func minor(_ text: String, exponent: Int) -> Int64? {
        var digits = text.replacingOccurrences(of: ",", with: "")
        if digits.hasPrefix("-") { digits.removeFirst() }
        guard !digits.isEmpty, case .success(let value) = AmountParser.minorUnits(digits, exponent: exponent) else { return nil }
        return value
    }

    /// `2026-12-17 21:47:04`、`2026/11/1 08:15`、`2026-12-17`：年月日用「-」或「/」，时分秒用「:」，按手机所在时区
    static func time(_ text: String, calendar: Calendar) -> Date? {
        let parts = text.split(separator: " ", omittingEmptySubsequences: true)
        guard let datePart = parts.first, parts.count <= 2 else { return nil }
        let ymd = datePart.split(whereSeparator: { $0 == "-" || $0 == "/" }).compactMap { Int($0) }
        let hms = parts.count == 2 ? parts[1].split(separator: ":").compactMap { Int($0) } : [0, 0]
        guard ymd.count == 3, (1...12).contains(ymd[1]), (1...31).contains(ymd[2]), (2...3).contains(hms.count),
              (0...23).contains(hms[0]), (0...59).contains(hms[1]), hms.count == 2 || (0...59).contains(hms[2]) else { return nil }
        let components = DateComponents(year: ymd[0], month: ymd[1], day: ymd[2], hour: hms[0], minute: hms[1], second: hms.count == 3 ? hms[2] : 0)
        guard let date = calendar.date(from: components), calendar.component(.day, from: date) == ymd[2] else { return nil }
        return date
    }
}

extension OtherAppFile {
    /// 读成两家共用的样子。`currency`：没写币种的按这个（「我的」里的主要币种）
    func ledger(currency: CurrencyCode, calendar: Calendar) throws -> ForeignLedger {
        switch self {
        case .qianwan(let db): try QianwanReader.read(db, currency: currency)
        case .qianji(let sheet): QianjiReader.read(sheet, currency: currency, calendar: calendar)
        }
    }
}
