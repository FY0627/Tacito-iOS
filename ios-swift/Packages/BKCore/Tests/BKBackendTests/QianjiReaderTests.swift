import Foundation
import XCTest
@testable import BKBackend
import BKModel

/// 搬旧账 R04：读钱迹导出的 xlsx 和导入模板的 CSV。列照 F27、F7，账户、金额、备注、编号都是编的
final class QianjiReaderTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("qianji-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    var calendar: Calendar { ParserSampleTests.calendar }

    func ledger(_ data: Data) throws -> ForeignLedger {
        let file = OtherAppFile.recognize(try ForeignFile.content(data, work: folder.appendingPathComponent(UUID().uuidString + ".db")))
        guard let file, file.app == .qianji else { throw XCTSkip("没认出") }
        return try file.ledger(currency: .cny, calendar: calendar)
    }

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int, _ s: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
    }

    /// 导出的样子：新的在上
    static let export: [[String: String]] = [
        ["ID": "qj0000000000000000009", "时间": "2026-12-17 21:47:04", "账本": "测试账本", "分类": "借入借出", "类型": "借入", "金额": "300.0", "账户1": "微信"],
        ["ID": "qj0000000000000000008", "时间": "2026-12-17 21:46:00", "分类": "其它", "类型": "报销", "金额": "88.0", "账户1": "测试信用卡", "已报销": "1"],
        ["ID": "qj0000000000000000007", "时间": "2026-12-17 21:45:00", "分类": "三餐", "二级分类": "午餐", "类型": "支出", "金额": "120.0", "币种": "HKD",
         "账户1": "现金"],
        ["ID": "qj0000000000000000006", "时间": "2026-12-17 21:44:11", "分类": "其它", "类型": "转账", "金额": "999.0", "账户1": "测试储蓄卡",
         "账户2": "支付宝", "手续费": "1.0"],
        ["ID": "qj0000000000000000005", "时间": "2026-12-17 21:43:37", "分类": "其它", "类型": "还款", "金额": "199.9", "账户1": "测试储蓄卡",
         "账户2": "测试信用卡"],
        ["ID": "qj0000000000000000004", "时间": "2026-12-17 21:41:55", "分类": "收红包", "类型": "收入", "金额": "66.66", "账户1": ""],
        ["ID": "qj0000000000000000003", "时间": "不是时间", "分类": "三餐", "类型": "支出", "金额": "5.0", "账户1": "现金"],
        ["ID": "qj0000000000000000002", "时间": "2026-11-02 08:00:30", "分类": "日用品", "类型": "支出", "金额": "199.9", "账户1": "测试信用卡",
         "备注": "洗衣液，纸巾", "标签": "家里", "账单标记": "测试标记", "优惠券": "5.0", "记账者": "测试昵称"],
        ["ID": "qj0000000000000000001", "时间": "2026-11-01 07:37:48", "分类": "三餐", "二级分类": "早餐", "类型": "支出", "金额": "12.5", "币种": "CNY",
         "账户1": "现金", "备注": "豆浆，油条"],
    ]

    func exportFile() -> Data {
        let rows = [OtherAppFixtures.qianjiExportHeader] + Self.export.map { OtherAppFixtures.qianjiRow($0) } + [Array(repeating: "", count: 19)]
        return OtherAppFixtures.xlsx([(name: "账单", rows: rows)])
    }

    func testExport() throws {
        let ledger = try ledger(exportFile())
        XCTAssertEqual(ledger.app, .qianji)
        XCTAssertEqual(ledger.entries.map(\.originalID), ["8", "7", "6", "5", "4", "2", "1"].map { "qj000000000000000000" + $0 })
        let byID = Dictionary(uniqueKeysWithValues: ledger.entries.map { (String($0.originalID?.suffix(1) ?? ""), $0) })

        let breakfast = try XCTUnwrap(byID["1"])
        XCTAssertEqual(breakfast.kind, .expense)
        XCTAssertEqual(breakfast.time, date(2026, 11, 1, 7, 37, 48), "带秒，按手机所在时区")
        XCTAssertEqual(breakfast.amountMinor, 1_250)
        XCTAssertEqual(breakfast.currency, .cny)
        XCTAssertEqual([breakfast.group, breakfast.name], ["三餐", "早餐"])
        XCTAssertEqual(breakfast.note, "豆浆，油条")

        let daily = try XCTUnwrap(byID["2"])
        XCTAssertEqual(daily.tags, ["家里", "测试标记", "优惠券 5"], "标签、账单标记、优惠券接在备注后面；记账者不要")
        XCTAssertEqual(byID["7"]?.currency, .hkd)
        XCTAssertEqual(byID["8"]?.kind, .expense, "报销记成支出")
        XCTAssertEqual(byID["8"]?.tags.last, "已报销 1")
        XCTAssertEqual(byID["4"]?.account, "", "没选账户")

        let transfer = try XCTUnwrap(byID["6"])
        XCTAssertEqual(transfer.kind, .transfer)
        XCTAssertEqual([transfer.account, transfer.toAccount], ["测试储蓄卡", "支付宝"])
        XCTAssertEqual(transfer.amountMinor, 99_900)
        XCTAssertEqual(transfer.feeMinor, 100)
        XCTAssertEqual([transfer.group, transfer.name], ["", ""], "转账的「其它」不当分类")
        XCTAssertEqual(byID["5"]?.kind, .transfer, "还款也是账户1 转到账户2")
        XCTAssertEqual(byID["5"]?.toAccount, "测试信用卡")

        XCTAssertEqual(ledger.skipped.map(\.type), ["借入", "支出"], "借入不导；时间读不出的那行列出来；末尾空行不算")
        XCTAssertEqual(ledger.skipped.first?.amountMinor, 30_000)
    }

    func testImportedBalances() async throws {
        let backend = try LedgerBackend.inMemory(calendar: calendar, clock: { ParserSampleTests.reference })
        let summary = try await backend.importOtherApp(try ledger(exportFile()), currency: .cny)
        XCTAssertEqual(summary.imported, 7)
        XCTAssertTrue(summary.newAccounts.allSatisfy { $0.balanceMinor == nil }, "钱迹的余额空着")
        let balances = try await backend.balanceSummaries()
        func balance(_ name: String) async throws -> Int64? {
            let all = try await backend.accounts()
            return try balances[XCTUnwrap(all.first { $0.name == name }?.id)]?.items.first?.ledgerDerivedMinor
        }
        let debit = try await balance("测试储蓄卡")
        XCTAssertEqual(debit, -99_900 - 100 - 19_990, "转出那边多扣手续费")
        let alipay = try await balance("支付宝")
        XCTAssertEqual(alipay, 99_900)
        let credit = try await balance("测试信用卡")
        XCTAssertEqual(credit, -8_800 + 19_990 - 19_990)
        let unselected = try await balance("未选账户")
        XCTAssertEqual(unselected, 6_666)
        let rows = try await backend.records(limit: 50)
        XCTAssertEqual(rows.filter { $0.record.kind == .repayment }.count, 2, "还进信用卡")
    }

    func testTemplateCSV() throws {
        let csv = (
            [OtherAppFixtures.qianjiTemplateHeader.joined(separator: ",")]
                + [
                    "2026/11/1 08:15,三餐,早餐,支出,12.5,现金,,\"豆浆,油条\",,,,,",
                    "2026/11/2 9:05,其它,,转账,100,测试储蓄卡,微信,,,,2,,",
                ]
        ).joined(separator: "\r\n")
        let ledger = try ledger(Data(csv.utf8))
        XCTAssertEqual(ledger.entries.count, 2)
        XCTAssertTrue(ledger.entries.allSatisfy { $0.originalID == nil }, "模板没有 ID")
        XCTAssertEqual(ledger.entries[0].time, date(2026, 11, 1, 8, 15))
        XCTAssertEqual(ledger.entries[0].note, "豆浆,油条")
        XCTAssertEqual(ledger.entries[1].time, date(2026, 11, 2, 9, 5))
        XCTAssertEqual(ledger.entries[1].feeMinor, 200)
        XCTAssertNil(ledger.entries[1].currency)
    }

    func testTimeFormats() {
        XCTAssertEqual(QianjiReader.time("2026-12-17 21:47:04", calendar: calendar), date(2026, 12, 17, 21, 47, 4))
        XCTAssertEqual(QianjiReader.time("2018/4/8 22:15", calendar: calendar), date(2018, 4, 8, 22, 15))
        XCTAssertEqual(QianjiReader.time("2026-12-17", calendar: calendar), date(2026, 12, 17, 0, 0))
        XCTAssertNil(QianjiReader.time("2026-02-30 10:00", calendar: calendar))
        XCTAssertNil(QianjiReader.time("2026-12-17 25:00", calendar: calendar))
        XCTAssertNil(QianjiReader.time("12/17 10:00", calendar: calendar))
        XCTAssertNil(QianjiReader.time("", calendar: calendar))
    }

    func testAmounts() {
        XCTAssertEqual(QianjiReader.minor("1.0", exponent: 2), 100)
        XCTAssertEqual(QianjiReader.minor("12345.67", exponent: 2), 1_234_567)
        XCTAssertEqual(QianjiReader.minor("-3", exponent: 2), 300)
        XCTAssertEqual(QianjiReader.minor("1200", exponent: 0), 1_200)
        XCTAssertNil(QianjiReader.minor("12.5", exponent: 0))
        XCTAssertNil(QianjiReader.minor("", exponent: 2))
        XCTAssertNil(QianjiReader.minor("五块", exponent: 2))
    }
}
