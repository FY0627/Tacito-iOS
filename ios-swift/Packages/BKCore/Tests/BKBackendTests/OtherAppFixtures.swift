import Foundation
@testable import BKBackend
import BKDatabase

/// 编别家导出的文件（计划 R02–R05 的测试用）。表结构照理解文档 F26、F27，数据全是编的，不放真账、真名。
enum OtherAppFixtures {
    // MARK: xlsx

    /// 编一个 xlsx：像数字的格子写成数字，其余写成行内文字；不压缩
    static func xlsx(_ sheets: [(name: String, rows: [[String]])]) -> Data {
        func escape(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        func column(_ index: Int) -> String {
            var n = index + 1
            var name = ""
            while n > 0 {
                name = String(UnicodeScalar(UInt8(65 + (n - 1) % 26))) + name
                n = (n - 1) / 26
            }
            return name
        }
        func xml(_ text: String) -> Data { Data(("<?xml version=\"1.0\" encoding=\"UTF-8\"?>" + text).utf8) }
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        var entries: [ZipStore.Entry] = []
        var sheetTags = ""
        var relations = ""
        for (index, sheet) in sheets.enumerated() {
            sheetTags += "<sheet name=\"\(escape(sheet.name))\" sheetId=\"\(index + 1)\" r:id=\"rId\(index + 1)\"/>"
            relations += "<Relationship Id=\"rId\(index + 1)\" Target=\"worksheets/sheet\(index + 1).xml\"/>"
            var body = ""
            for (r, row) in sheet.rows.enumerated() {
                body += "<row r=\"\(r + 1)\">"
                for (c, text) in row.enumerated() where !text.isEmpty {
                    let ref = column(c) + String(r + 1)
                    if text.range(of: "^-?[0-9]+(\\.[0-9]+)?$", options: .regularExpression) != nil {
                        body += "<c r=\"\(ref)\"><v>\(text)</v></c>"
                    } else {
                        body += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t>\(escape(text))</t></is></c>"
                    }
                }
                body += "</row>"
            }
            entries.append(ZipStore.Entry(name: "xl/worksheets/sheet\(index + 1).xml", data: xml("<worksheet xmlns=\"\(main)\"><sheetData>\(body)</sheetData></worksheet>")))
        }
        entries.insert(ZipStore.Entry(name: "xl/workbook.xml", data: xml("<workbook xmlns=\"\(main)\" xmlns:r=\"\(rel)\"><sheets>\(sheetTags)</sheets></workbook>")), at: 0)
        entries.insert(ZipStore.Entry(name: "xl/_rels/workbook.xml.rels", data: xml("<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\(relations)</Relationships>")), at: 1)
        return ZipStore.archive(entries, modified: ParserSampleTests.reference, calendar: ParserSampleTests.calendar)
    }

    // MARK: 钱迹

    /// 钱迹导出的 19 列（F27）
    static let qianjiExportHeader = ["ID", "时间", "账本", "分类", "二级分类", "类型", "金额", "币种", "账户1", "账户2", "备注", "已报销", "手续费", "优惠券", "记账者", "账单标记", "标签", "账单图片", "关联账单"]
    /// 钱迹导入模板的列（F7）
    static let qianjiTemplateHeader = ["时间", "分类", "二级分类", "类型", "金额", "账户1", "账户2", "备注", "账单图片", "账单标记", "手续费", "优惠券", "标签"]

    /// 照导出的列名一行：没给的列空着
    static func qianjiRow(_ values: [String: String], header: [String] = qianjiExportHeader) -> [String] {
        header.map { values[$0] ?? "" }
    }

    // MARK: 千万记账

    /// 千万记账 `mypocket.db` 的几张表（F26，列照样本 `user_version` 42）
    static let qianwanSchema = """
    CREATE TABLE BillRecord (id INTEGER PRIMARY KEY AUTOINCREMENT, account TEXT, money REAL, remark TEXT, categoryName TEXT, image TEXT, \
    type INTEGER, isSync INTEGER, isDelete INTEGER, transactionTime TEXT, transactionTimestamp INTEGER, updateTime TEXT, updateTimestamp INTEGER, \
    source TEXT, code TEXT, price REAL, count INTEGER, close REAL, fee REAL, relatedID TEXT, is_reimbursable INTEGER, isIncludedNetAssets INTEGER);
    CREATE TABLE AccountNames (id INTEGER PRIMARY KEY AUTOINCREMENT, account TEXT, money REAL, drawDownDate TEXT, firstRepaymentDate TEXT, \
    firstMonthOfInterest INTEGER, equalPrincipalPayment INTEGER, initialMoney INTEGER, interest REAL, number INTEGER, isOver INTEGER, \
    isCreditCard INTEGER, isIncludedTotal INTEGER, isNeedHidden INTEGER, type TEXT, sortIndex INTEGER);
    CREATE TABLE initialExpendCategory (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, image TEXT, levelOneName TEXT, sortIndex INTEGER);
    CREATE TABLE initialIncomeCategory (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, image TEXT, levelOneName TEXT, sortIndex INTEGER);
    CREATE TABLE RemarkToCategory (id INTEGER PRIMARY KEY AUTOINCREMENT, remark TEXT, categoryName TEXT);
    """

    /// 在 `url` 建一个千万记账的库，跑 `sql`（插数据），返回文件内容
    @discardableResult
    static func qianwan(_ url: URL, schema: String = qianwanSchema, _ sql: String = "") throws -> Data {
        try? FileManager.default.removeItem(at: url)
        do {
            let db = try SQLiteConnection(path: url.path)
            try db.execute(schema)
            if !sql.isEmpty { try db.execute(sql) }
        }
        return try Data(contentsOf: url)
    }
}
