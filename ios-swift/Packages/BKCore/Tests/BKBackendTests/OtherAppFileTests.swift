import Foundation
import XCTest
@testable import BKBackend
import BKDatabase

/// 认是哪一家（计划 R02）：千万记账的 .db、钱迹导出的 xlsx、钱迹模板的 CSV 认对；
/// Tacito 的备份不在这里认；微信账单、随便一张表、改过表头、少了表或列的都认不出。内容全是编的。
final class OtherAppFileTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("other-app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func recognize(_ data: Data) throws -> OtherAppFile? {
        OtherAppFile.recognize(try ForeignFile.content(data, work: folder.appendingPathComponent("work-\(UUID().uuidString).db")))
    }

    private func csv(_ rows: [[String]]) -> Data {
        Data(rows.map { $0.joined(separator: ",") }.joined(separator: "\n").utf8)
    }

    func testQianwanDatabase() throws {
        let data = try OtherAppFixtures.qianwan(folder.appendingPathComponent("mypocket.db"),
            "INSERT INTO BillRecord (account, money, categoryName, type, isDelete, transactionTimestamp) VALUES ('现金', -12.5, '早餐', 1, 0, 1796000000000);")
        XCTAssertEqual(try recognize(data)?.app, .qianwan)
    }

    func testQianwanNeedsAllFourTablesAndColumns() throws {
        let noCategories = OtherAppFixtures.qianwanSchema.replacingOccurrences(of: "CREATE TABLE initialIncomeCategory", with: "CREATE TABLE somethingElse")
        XCTAssertNil(try recognize(OtherAppFixtures.qianwan(folder.appendingPathComponent("a.db"), schema: noCategories)))
        let noDeleteFlag = OtherAppFixtures.qianwanSchema.replacingOccurrences(of: "isDelete INTEGER", with: "deleted INTEGER")
        XCTAssertNil(try recognize(OtherAppFixtures.qianwan(folder.appendingPathComponent("b.db"), schema: noDeleteFlag)))
        // 随便一个 SQLite 库
        XCTAssertNil(try recognize(OtherAppFixtures.qianwan(folder.appendingPathComponent("c.db"), schema: "CREATE TABLE notes (id INTEGER, text TEXT);")))
    }

    func testQianjiExportXLSX() throws {
        let row = OtherAppFixtures.qianjiRow(["ID": "qj1000000000000000001", "时间": "2026-12-01 08:15:00", "分类": "三餐", "类型": "支出", "金额": "12.5", "账户1": "现金"])
        let data = OtherAppFixtures.xlsx([("账单", [OtherAppFixtures.qianjiExportHeader, row])])
        guard case .qianji(let sheet) = try recognize(data) else { return XCTFail("没认出钱迹导出的 xlsx") }
        XCTAssertTrue(sheet.hasID)
        XCTAssertEqual(sheet.rows.count, 1)
        XCTAssertEqual(sheet.cell(sheet.rows[0], "金额"), "12.5")
        XCTAssertEqual(sheet.cell(sheet.rows[0], "账户1"), "现金")
        XCTAssertEqual(sheet.cell(sheet.rows[0], "没有这列"), "")
    }

    /// 导入模板的 CSV：列少、顺序不一样，按列名取
    func testQianjiTemplateCSV() throws {
        let row = OtherAppFixtures.qianjiRow(["时间": "2026/12/1 08:15", "分类": "三餐", "类型": "支出", "金额": "12.5", "账户1": "现金"], header: OtherAppFixtures.qianjiTemplateHeader)
        guard case .qianji(let sheet) = try recognize(csv([OtherAppFixtures.qianjiTemplateHeader, row])) else { return XCTFail("没认出钱迹模板") }
        XCTAssertFalse(sheet.hasID)
        XCTAssertEqual(sheet.cell(sheet.rows[0], "时间"), "2026/12/1 08:15")
    }

    /// 第一张表不是账单，后面那张是的也认
    func testQianjiSheetCanBeAnyOfThem() throws {
        let data = OtherAppFixtures.xlsx([("说明", [["编的说明"]]), ("账单", [OtherAppFixtures.qianjiExportHeader])])
        XCTAssertEqual(try recognize(data)?.app, .qianji)
    }

    func testOtherFilesAreNotRecognized() throws {
        // 微信账单的样子：前面几行说明，表头没有「账户1」
        let wechat = csv([
            ["微信支付账单明细"], ["起始时间：[2026-11-01 00:00:00] 终止时间：[2026-11-30 23:59:59]"],
            ["交易时间", "交易类型", "交易对方", "商品", "收/支", "金额(元)", "支付方式", "当前状态"],
            ["2026-11-02 08:00:00", "商户消费", "测试早餐店", "早餐", "支出", "¥12.50", "零钱", "支付成功"],
        ])
        XCTAssertNil(try recognize(wechat))
        XCTAssertNil(try recognize(csv([["日期", "金额", "说明"], ["2026-11-02", "12.5", "编的"]])))
        // 改过表头：「账户1」改成「账户」
        let renamed = OtherAppFixtures.qianjiExportHeader.map { $0 == "账户1" ? "账户" : $0 }
        XCTAssertNil(try recognize(OtherAppFixtures.xlsx([("账单", [renamed])])))
        // 表头不在第一行
        XCTAssertNil(try recognize(csv([["钱迹账单"], OtherAppFixtures.qianjiTemplateHeader])))
    }

    /// Tacito 自己的备份是 zip：交给备份导入，这里不认
    func testTacitoBackupIsLeftAlone() async throws {
        let backend = try LedgerBackend.inMemory(calendar: ParserSampleTests.calendar, clock: { ParserSampleTests.reference })
        let url = folder.appendingPathComponent("Tacito.zip")
        _ = try await backend.exportData(to: url)
        let content = try ForeignFile.content(try Data(contentsOf: url), work: folder.appendingPathComponent("w.db"))
        guard case .archive = content else { return XCTFail("Tacito 的备份应该留给备份导入") }
        XCTAssertNil(OtherAppFile.recognize(content))
    }
}
