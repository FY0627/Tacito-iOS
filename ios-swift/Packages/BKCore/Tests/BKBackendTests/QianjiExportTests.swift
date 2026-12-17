import Foundation
import XCTest
@testable import BKBackend
import BKModel

/// 搬旧账 R08：导出给钱迹，照它的导入模板。账户、尾号、金额、备注都是编的
final class QianjiExportTests: XCTestCase {
    private let now = ParserSampleTests.reference
    private let hour: TimeInterval = 3600

    func makeBackend() throws -> LedgerBackend {
        try LedgerBackend.inMemory(calendar: ParserSampleTests.calendar, clock: { ParserSampleTests.reference })
    }

    struct Accounts {
        let cash: Account
        let cmb: Account
        let boc: Account
        let wechat: Account
    }

    func addAccounts(_ backend: LedgerBackend) async throws -> Accounts {
        Accounts(
            cash: try await backend.addAccount(.pocket(name: "现金", type: .cash, currency: .cny, paletteID: "ocean")),
            cmb: try await backend.addAccount(AccountDraft(name: "", bankID: "cmb", bankName: "招商银行", last4: "0427", cardType: .debit, currency: .cny, paletteID: "ocean")),
            boc: try await backend.addAccount(AccountDraft(name: "", bankID: "boc", bankName: "中国银行", last4: "8810", cardType: .credit, currency: .cny, paletteID: "ocean")),
            wechat: try await backend.addAccount(.pocket(name: "微信", type: .wallet, currency: .cny, paletteID: "ocean"))
        )
    }

    /// 支出、收入、没分类的、日用品、转账、还款，时间都不一样
    func addOrdinary(_ backend: LedgerBackend, _ a: Accounts) async throws {
        try await backend.addRecord(ManualEntry(
            type: .expense, accountID: a.cash.id, amountMinor: 30_00, currency: .cny, categoryID: "ex.food.lunch",
            counterparty: "测试餐厅", note: "同事聚餐", time: now.addingTimeInterval(-9 * hour)
        ))
        try await backend.addRecord(ManualEntry(type: .income, accountID: a.cmb.id, amountMinor: 1_000_00, currency: .cny, categoryID: "in.salary", time: now.addingTimeInterval(-8 * hour)))
        try await backend.addRecord(ManualEntry(type: .expense, accountID: a.wechat.id, amountMinor: 5_00, currency: .cny, time: now.addingTimeInterval(-7 * hour)))
        try await backend.addRecord(ManualEntry(type: .expense, accountID: a.cash.id, amountMinor: 12_50, currency: .cny, categoryID: "ex.daily", time: now.addingTimeInterval(-6 * hour)))
        try await backend.addRecord(ManualEntry(type: .transfer, accountID: a.cmb.id, toAccountID: a.wechat.id, amountMinor: 200_00, currency: .cny, time: now.addingTimeInterval(-5 * hour)))
        try await backend.addRecord(ManualEntry(type: .transfer, accountID: a.cmb.id, toAccountID: a.boc.id, amountMinor: 500_00, currency: .cny, time: now.addingTimeInterval(-4 * hour)))
    }

    func export(_ backend: LedgerBackend) async throws -> (lines: [[String]], data: Data, text: String, summary: OtherAppExportSummary) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("qianji-\(UUID().uuidString).csv")
        defer { try? FileManager.default.removeItem(at: url) }
        let summary = try await backend.exportForQianji(to: url)
        let data = try Data(contentsOf: url)
        let text = String(decoding: data, as: UTF8.self)
        // 测试里的格子都没有逗号、引号、换行
        let lines = text.replacingOccurrences(of: "\u{FEFF}", with: "").components(separatedBy: "\r\n").filter { !$0.isEmpty }
            .map { $0.components(separatedBy: ",") }
        return (lines, data, text, summary)
    }

    func testTimeLooksLikeTheTemplate() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let date = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 8, minute: 5, second: 59))!
        XCTAssertEqual(QianjiExport.time(date, calendar: calendar), "2026/11/1 08:05")
    }

    func testRows() async throws {
        let backend = try makeBackend()
        let a = try await addAccounts(backend)
        try await addOrdinary(backend, a)
        // 退款写成收入，分类照原来的
        try await backend.addRecord(ManualEntry(
            type: .expense, accountID: a.cash.id, amountMinor: 10_00, currency: .cny, categoryID: "ex.food.lunch", isRefund: true, time: now.addingTimeInterval(-3 * hour)
        ))
        // 外币：写实际扣的人民币，备注后面接原币
        try await backend.addRecord(ManualEntry(
            type: .expense, accountID: a.cmb.id, amountMinor: 10_00, currency: .usd, categoryID: "ex.fun", note: "订阅",
            time: now.addingTimeInterval(-2 * hour), chargeCurrency: .cny, settlementMinor: 72_30
        ))

        let (lines, data, _, summary) = try await export(backend)
        XCTAssertEqual(Array(data.prefix(3)), [0xEF, 0xBB, 0xBF], "UTF-8 带 BOM")
        XCTAssertEqual(lines.first, QianjiExport.header)
        XCTAssertEqual(QianjiExport.header, ["时间", "分类", "二级分类", "类型", "金额", "账户1", "账户2", "备注", "账单图片", "账单标记", "手续费", "优惠券", "标签"], "表头照抄模板")
        XCTAssertEqual(summary.rows, 8)
        XCTAssertEqual(summary.skippedTransfers, 0)
        let rows = Array(lines.dropFirst())
        XCTAssertEqual(rows.count, 8, "转账、还款两边写一行")
        XCTAssertTrue(rows.allSatisfy { $0.count == 13 })
        let time = { (date: Date) in QianjiExport.time(date, calendar: ParserSampleTests.calendar) }
        func row(_ index: Int) -> [String] { Array(rows[index].prefix(8)) }
        XCTAssertEqual(row(0), [time(now.addingTimeInterval(-9 * hour)), "饮食", "午餐", "支出", "30.00", "现金", "", "同事聚餐·测试餐厅"])
        XCTAssertEqual(row(1), [time(now.addingTimeInterval(-8 * hour)), "工资", "", "收入", "1000.00", "招商银行 ·0427", "", ""])
        XCTAssertEqual(row(2), [time(now.addingTimeInterval(-7 * hour)), "", "", "支出", "5.00", "微信", "", ""], "没分类的分类空着")
        XCTAssertEqual(row(3)[1...4], ["日用品", "", "支出", "12.50"])
        XCTAssertEqual(row(4), [time(now.addingTimeInterval(-5 * hour)), "", "", "转账", "200.00", "招商银行 ·0427", "微信", ""])
        XCTAssertEqual(row(5)[3...6], ["还款", "500.00", "招商银行 ·0427", "中国银行 ·8810"])
        XCTAssertEqual(row(6)[1...5], ["饮食", "午餐", "收入", "10.00", "现金"], "退款写成收入")
        XCTAssertEqual(row(7)[1...7], ["娱乐", "", "支出", "72.30", "招商银行 ·0427", "", "订阅·USD 10.00"])
    }

    func testSkipsUnpostedAndOneSidedTransfers() async throws {
        let backend = try makeBackend()
        let a = try await addAccounts(backend)
        _ = try await backend.ingest(IngestRequest(text: "您尾号8810的信用卡10月24日在某某酒店预授权人民币2,000.00元。【中国银行】", source: .sms))
        _ = try await backend.ingest(IngestRequest(text: "您尾号8810的信用卡10月24日在苹果商店消费68.00元交易失败。【中国银行】", source: .sms))
        _ = try await backend.ingest(IngestRequest(text: "您尾号0427账户10月24日14:30向张三转账500.00元【招商银行】", source: .sms))
        let rows = try await backend.records(limit: 10)
        XCTAssertEqual(Set(rows.map(\.record.status)), [.hold, .failed, .posted])
        let transfer = try XCTUnwrap(rows.first { $0.record.status == .posted })
        XCTAssertEqual(transfer.record.accountID, a.cmb.id)

        // 没确认对方是谁：跟统计一样算支出
        var exported = try await export(backend)
        XCTAssertEqual(exported.summary.rows, 1, "冻结、失败不导")
        XCTAssertEqual(exported.lines.last?[3], "支出")

        // 转给自己另一个不在 Tacito 里的账户：只有一边，钱迹写不了
        try await backend.setTransferParty(recordID: transfer.id, party: .own)
        exported = try await export(backend)
        XCTAssertEqual(exported.summary.rows, 0)
        XCTAssertEqual(exported.summary.skippedTransfers, 1)
    }

    /// 往返：导出给钱迹，再导回一个空的 Tacito，笔数、收支合计、每个分类的合计一样
    func testRoundTrip() async throws {
        let source = try makeBackend()
        let a = try await addAccounts(source)
        try await addOrdinary(source, a)
        let exported = try await export(source)

        let work = FileManager.default.temporaryDirectory.appendingPathComponent("work-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }
        let content = try ForeignFile.content(exported.data, work: work)
        let file = try XCTUnwrap(OtherAppFile.recognize(content), "Tacito 认得自己写的模板")
        let ledger = try file.ledger(currency: .cny, calendar: ParserSampleTests.calendar)
        XCTAssertEqual(ledger.app, .qianji)
        XCTAssertEqual(ledger.skipped, [])

        let target = try makeBackend()
        let summary = try await target.importOtherApp(ledger, currency: .cny)
        XCTAssertEqual(summary.imported, 6)

        let before = try await source.records(limit: 50).count
        let after = try await target.records(limit: 50).count
        XCTAssertEqual(after, before)
        let oldStats = try await source.stats(from: nil, to: nil)
        let newStats = try await target.stats(from: nil, to: nil)
        let old = try XCTUnwrap(oldStats.currencies.first)
        let new = try XCTUnwrap(newStats.currencies.first)
        XCTAssertEqual(new.expenseMinor, old.expenseMinor)
        XCTAssertEqual(new.incomeMinor, old.incomeMinor)
        XCTAssertEqual(new.transferMinor, old.transferMinor)
        XCTAssertEqual(totals(new.expenseCategories), totals(old.expenseCategories))
        XCTAssertEqual(totals(new.incomeCategories), totals(old.incomeCategories))
    }

    private func totals(_ categories: [MonthStats.CategoryTotal]) -> [String: Int64] {
        var result: [String: Int64] = [:]
        for category in categories {
            result[category.categoryID ?? "待分类"] = category.amountMinor
            for child in category.children { result[child.categoryID ?? "待分类"] = child.amountMinor }
        }
        return result
    }
}
