import Foundation
import XCTest
@testable import BKBackend
import BKDatabase

/// 读别的记账 App 导出的文件（计划 R01）：解压、CSV 的编码和写法、xlsx 几张表、老 xls、.db 只读打开、坏文件不崩。
/// 内容全是编的。
final class ForeignFileTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("foreign-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private var work: URL { folder.appendingPathComponent("work.db") }

    private func file(_ data: Data, _ name: String = "f") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private struct NotSheets: Error {}

    private func sheets(_ content: ForeignFile.Content) throws -> [ForeignSheet] {
        guard case .sheets(let sheets) = content else { throw NotSheets() }
        return sheets
    }

    private func failure(_ body: () throws -> ForeignFile.Content) -> ForeignFile.Failure? {
        do {
            _ = try body()
            return nil
        } catch {
            return error as? ForeignFile.Failure
        }
    }

    // MARK: 解压

    func testInflate() throws {
        let dynamic = try Inflate.decompress([UInt8](SheetFixtures.data(SheetFixtures.deflateDynamic)))
        XCTAssertEqual(Data(dynamic), SheetFixtures.data(SheetFixtures.deflateDynamicText))
        XCTAssertEqual(String(decoding: try Inflate.decompress([UInt8](SheetFixtures.data(SheetFixtures.deflateFixed))), as: UTF8.self), "abcabcabc hello")
        XCTAssertEqual(String(decoding: try Inflate.decompress([UInt8](SheetFixtures.data(SheetFixtures.deflateStored))), as: UTF8.self), "stored block")
        XCTAssertThrowsError(try Inflate.decompress([0xFF, 0xFF]))
        XCTAssertThrowsError(try Inflate.decompress([UInt8](SheetFixtures.data(SheetFixtures.deflateDynamic)), limit: 10)) {
            XCTAssertEqual($0 as? Inflate.Failure, .tooLarge)
        }
    }

    func testZipLimitCountsAllFiles() throws {
        let xlsx = SheetFixtures.data(SheetFixtures.xlsx)
        XCTAssertFalse(try ZipReader.names(xlsx).isEmpty)
        XCTAssertThrowsError(try ZipReader.files(xlsx, limit: 100)) { XCTAssertEqual($0 as? ZipReader.Failure, .tooLarge) }
    }

    // MARK: CSV

    func testCSVQuotesAndBlankRows() {
        let rows = SheetReaders.csv("\u{FEFF}a,\"b,c\",\"d \"\"e\"\"\"\r\n1, 2\t,3\n\n\"多\n行\",x\n")
        XCTAssertEqual(rows, [["a", "b,c", "d \"e\""], ["1", "2", "3"], ["多\n行", "x"]])
    }

    func testCSVEncodings() throws {
        let expected = [["测试", "1"], ["测试", "2,5"]]
        let utf8 = Data("测试,1\r\n测试,\"2,5\"\n".utf8)
        XCTAssertEqual(try sheets(ForeignFile.content(utf8, work: work)).first?.rows, expected)
        XCTAssertEqual(try sheets(ForeignFile.content(Data([0xEF, 0xBB, 0xBF]) + utf8, work: work)).first?.rows, expected)
        // GB18030（GBK 里的「测试」是 B2E2 CAD4）：Windows 上中文 Excel 存的 CSV
        let 测试: [UInt8] = [0xB2, 0xE2, 0xCA, 0xD4]
        let gb = Data(测试 + Array(",1\r\n".utf8) + 测试 + Array(",\"2,5\"\n".utf8))
        XCTAssertEqual(try sheets(ForeignFile.content(gb, work: work)).first?.rows, expected)
    }

    // MARK: xlsx、xls

    func testXLSXTurnsDateCellsIntoText() throws {
        let sheets = try SheetReaders.xlsx(SheetFixtures.data(SheetFixtures.xlsx))
        let grid = try XCTUnwrap(sheets.first).rows
        XCTAssertEqual(grid.first?.first, "测试钱包账单明细")
        let header = try XCTUnwrap(grid.firstIndex { $0.first == "交易时间" })
        XCTAssertEqual(grid[header + 1][0], "2026-01-05 08:30:15")
        XCTAssertEqual(grid[header + 1][4], "12.5")
        XCTAssertEqual(grid[header + 2][4], "100")
        XCTAssertEqual(grid[header + 3][2], "测试银行(1234)")
    }

    /// 一个 xlsx 几张表：按工作簿里的顺序、带名字；不压缩的 zip 也读；行内文字、共享文字、数字
    func testXLSXKeepsEverySheetInOrder() throws {
        func xml(_ text: String) -> Data { Data(("<?xml version=\"1.0\" encoding=\"UTF-8\"?>" + text).utf8) }
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let entries = [
            ZipStore.Entry(name: "xl/workbook.xml", data: xml("<workbook xmlns=\"\(main)\" xmlns:r=\"\(rel)\"><sheets><sheet name=\"账单\" sheetId=\"1\" r:id=\"rId2\"/><sheet name=\"说明\" sheetId=\"2\" r:id=\"rId1\"/></sheets></workbook>")),
            ZipStore.Entry(name: "xl/_rels/workbook.xml.rels", data: xml("<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Target=\"worksheets/sheet2.xml\"/><Relationship Id=\"rId2\" Target=\"/xl/worksheets/sheet1.xml\"/></Relationships>")),
            ZipStore.Entry(name: "xl/sharedStrings.xml", data: xml("<sst xmlns=\"\(main)\"><si><t>时间</t></si><si><t>金额</t></si><si><r><t>测试</t></r><r><t>早餐</t></r></si></sst>")),
            ZipStore.Entry(name: "xl/worksheets/sheet1.xml", data: xml("<worksheet xmlns=\"\(main)\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c><c r=\"B1\" t=\"s\"><v>1</v></c><c r=\"C1\" t=\"s\"><v>2</v></c></row><row r=\"3\"><c r=\"A3\" t=\"inlineStr\"><is><t>2026-12-01 08:15:00</t></is></c><c r=\"B3\"><v>12.499999999999998</v></c></row></sheetData></worksheet>")),
            ZipStore.Entry(name: "xl/worksheets/sheet2.xml", data: xml("<worksheet xmlns=\"\(main)\"><sheetData><row r=\"1\"><c r=\"B1\" t=\"str\"><v> 编的 </v></c></row></sheetData></worksheet>")),
        ]
        let zip = ZipStore.archive(entries, modified: ParserSampleTests.reference, calendar: ParserSampleTests.calendar)
        let read = try sheets(ForeignFile.content(zip, work: work))
        XCTAssertEqual(read.map(\.name), ["账单", "说明"])
        XCTAssertEqual(read[0].rows, [["时间", "金额", "测试早餐"], ["2026-12-01 08:15:00", "12.5", ""]])
        XCTAssertEqual(read[1].rows, [["", "编的"]])
    }

    /// 几万笔的表：整张表、共享文字都只有一行、各超过 10 MB，照样读完（一次交给 XMLParser 会在 10 MB 处停，12-18 编的 3 万笔钱迹文件碰到）
    func testXLSXLongerThanTenMegabytesOnOneLine() throws {
        func xml(_ text: String) -> Data { Data(("<?xml version=\"1.0\" encoding=\"UTF-8\"?>" + text).utf8) }
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let filler = String(repeating: "编的备注", count: 300)
        let count = 3_500
        var shared = "<sst xmlns=\"\(main)\">"
        var body = ""
        for n in 1...count {
            shared += "<si><t>\(n)\(filler)</t></si>"
            body += "<row r=\"\(n)\"><c r=\"A\(n)\" t=\"s\"><v>\(n - 1)</v></c><c r=\"B\(n)\" t=\"inlineStr\"><is><t>\(filler)\(n)</t></is></c></row>"
        }
        let files = [
            "xl/sharedStrings.xml": xml(shared + "</sst>"),
            "xl/worksheets/sheet1.xml": xml("<worksheet xmlns=\"\(main)\"><sheetData>\(body)</sheetData></worksheet>"),
        ]
        XCTAssertTrue(files.values.allSatisfy { $0.count > 10_000_000 })
        let rows = try XCTUnwrap(SheetReaders.xlsx(files).first).rows
        XCTAssertEqual(rows.count, count)
        XCTAssertEqual(rows.last, ["\(count)\(filler)", "\(filler)\(count)"])
    }

    func testXLSReadsFirstSheet() throws {
        let read = try sheets(ForeignFile.content(SheetFixtures.data(SheetFixtures.xls), work: work))
        let grid = try XCTUnwrap(read.first).rows
        XCTAssertEqual(grid.first?.first, "测试银行活期账户交易明细")
        let header = try XCTUnwrap(grid.firstIndex { $0.first == "序号" })
        XCTAssertEqual(grid[header + 1], ["1", "消费", "人民币元", "20260105", "-12.50", "87.50", "Z******0001/测试早餐店"])
        XCTAssertEqual(grid[header + 2][4], "100")
        XCTAssertEqual(grid[header + 2][5], "187.5")
    }

    // MARK: .db

    /// .db 拷一份再只读打开：读得到表，写不进去，用户选的那份不变
    func testDatabaseIsCopiedAndOpenedReadOnly() throws {
        let original = folder.appendingPathComponent("mypocket.db")
        do {
            let db = try SQLiteConnection(path: original.path)
            try db.execute("CREATE TABLE BillRecord (id INTEGER PRIMARY KEY, money REAL, remark TEXT)")
            _ = try db.run("INSERT INTO BillRecord (money, remark) VALUES (12.5, '测试早餐')")
        }
        let before = try Data(contentsOf: original)
        guard case .database(let db) = try ForeignFile.read(original, work: work) else { return XCTFail("没当成数据库") }
        XCTAssertEqual(try db.queryOne("SELECT remark FROM BillRecord", [], { $0.string(0) }), "测试早餐")
        XCTAssertThrowsError(try db.execute("INSERT INTO BillRecord (money) VALUES (1)"))
        XCTAssertThrowsError(try db.execute("CREATE TABLE x (a)"))
        XCTAssertEqual(try Data(contentsOf: original), before)
        XCTAssertTrue(FileManager.default.fileExists(atPath: work.path))
    }

    // MARK: 认不出的

    func testOtherZipIsLeftForTacitoBackup() throws {
        let zip = ZipStore.archive([ZipStore.Entry(name: "Tacito/settings.json", data: Data("{}".utf8))], modified: ParserSampleTests.reference, calendar: ParserSampleTests.calendar)
        guard case .archive = try ForeignFile.content(zip, work: work, limit: 10) else { return XCTFail("不是 xlsx 的 zip 要交给备份导入，也不受大小限制") }
    }

    func testBrokenEmptyAndLargeFilesFailWithoutCrashing() throws {
        XCTAssertEqual(failure { try ForeignFile.read(try file(Data()), work: work) }, .empty)
        XCTAssertEqual(failure { try ForeignFile.read(folder.appendingPathComponent("没有这个文件"), work: work) }, .unreadable)
        XCTAssertEqual(failure { try ForeignFile.content(Data("时间,金额\n2026-12-01,1".utf8), work: work, limit: 10) }, .tooLarge)
        XCTAssertEqual(failure { try ForeignFile.content(SheetFixtures.data(SheetFixtures.xlsx), work: work, limit: 100) }, .tooLarge)
        // 二进制、截断的 xlsx、开头像 SQLite 其实是坏的、开头像 xls 其实是坏的
        XCTAssertEqual(failure { try ForeignFile.content(Data([0x00, 0x01, 0x02, 0xFF, 0x00]), work: work) }, .unreadable)
        XCTAssertEqual(failure { try ForeignFile.content(SheetFixtures.data(SheetFixtures.xlsx).prefix(300), work: work) }, .unreadable)
        XCTAssertEqual(failure { try ForeignFile.content(Data("SQLite format 3".utf8) + Data(count: 200), work: work) }, .unreadable)
        XCTAssertEqual(failure { try ForeignFile.content(Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) + Data(count: 600), work: work) }, .unreadable)
        // 只有空行的文字
        XCTAssertEqual(failure { try ForeignFile.content(Data("\n\r\n\n".utf8), work: work) }, .empty)
    }
}
