import Foundation
import XCTest
@testable import BKBackend
import BKDatabase
import BKModel

/// 搬旧账 R05：读千万记账的 .db。表结构照 F26，账户、金额、备注都是编的
final class QianwanReaderTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("qianwan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    /// 2026-11-01 08:00（上海）起第几个小时，毫秒
    static func ms(_ hours: Int) -> Int64 { (1_793_491_200 + Int64(hours) * 3600) * 1000 }

    /// 导入那一刻：2026-12-01 08:00（上海），在样本第 17 笔之后、第 18 笔（比今天晚的）之前
    static let importedAt = Date(timeIntervalSince1970: Double(ms(24 * 30)) / 1000)

    static let categories = """
    INSERT INTO initialExpendCategory (name, levelOneName) VALUES ('餐饮', '食品酒水'), ('午餐', '食品酒水'), ('公共交通', '行车交通'), \
    ('日用品', '日常消费'), ('数码', '居家物业'), ('其他', '其他杂项'), ('余额变更', '金融理财'), ('转账', '金融理财'), \
    ('测试大类', '测试大类'), ('测试小类', '测试大类');
    INSERT INTO initialIncomeCategory (name, levelOneName) VALUES ('工资', '职业收入'), ('红包', '其他收入'), ('退款', '其他收入');
    INSERT INTO AccountNames (account, type, isCreditCard, isNeedHidden) VALUES ('现金', NULL, NULL, NULL), ('测试储蓄卡1234', 'bank', NULL, 0), \
    ('测试信用卡5678', 'credit', 1, 0), ('测试旧卡', NULL, NULL, 1);
    """

    /// (id, 账户, 金额, 备注, 分类, 类型, 删了没有, 第几个小时, 手续费, relatedID)
    static func bills(_ rows: [(Int, String, String, String, String, Int, Int, Int, String, String)]) -> String {
        rows.map { id, account, money, remark, category, type, deleted, hour, fee, related in
            "INSERT INTO BillRecord (id, account, money, remark, categoryName, type, isDelete, transactionTimestamp, fee, relatedID) VALUES "
                + "(\(id), '\(account)', \(money), '\(remark)', '\(category)', \(type), \(deleted), \(ms(hour)), \(fee), \(related));"
        }.joined(separator: "\n")
    }

    static let sample = categories + bills([
        (1, "测试旧卡", "0", "", "余额变更", 3, 1, 0, "NULL", "NULL"),
        (2, "现金", "300", "余额变更", "余额变更", 3, 0, 1, "NULL", "NULL"),
        (3, "测试储蓄卡1234", "5000", "", "余额变更", 3, 0, 1, "NULL", "NULL"),
        (4, "现金", "12.5", "测试早点", "餐饮", 1, 0, 2, "NULL", "NULL"),
        (5, "测试信用卡5678", "99.9", " 纸巾 ", "日用品", 1, 0, 3, "NULL", "NULL"),
        (6, "测试储蓄卡1234", "8000.01", "", "工资", 2, 0, 4, "NULL", "NULL"),
        (7, "现金", "20", "删掉的", "餐饮", 1, 1, 5, "NULL", "NULL"),
        // id 挨着、时间一样：负的那边转出，手续费写在转出那行
        (8, "测试信用卡5678", "500", "还信用卡", "转账", 3, 0, 6, "NULL", "NULL"),
        (9, "测试储蓄卡1234", "-500", "", "转账", 3, 0, 6, "2", "NULL"),
        // 隔开了，靠 relatedID 配
        (10, "现金", "100", "", "转账", 3, 0, 7, "NULL", "'12'"),
        (11, "现金", "9.99", "", "测试小类", 1, 0, 7, "NULL", "NULL"),
        (12, "测试储蓄卡1234", "-100", "取现", "转账", 3, 0, 7, "NULL", "'10'"),
        // 只剩一边（另一边删了）
        (13, "现金", "-50", "", "转账", 3, 0, 8, "NULL", "NULL"),
        (14, "测试储蓄卡1234", "50", "", "转账", 3, 1, 8, "NULL", "NULL"),
        (15, "测试信用卡5678", "39.9", "", "退款", 2, 0, 9, "NULL", "NULL"),
        (16, "现金", "8", "", "自定义分类", 1, 0, 10, "NULL", "NULL"),
        (17, "现金", "1000", "", "股票", 4, 0, 11, "NULL", "NULL"),
        // 比今天晚的照样导
        (18, "现金", "0.01", "", "其他", 1, 0, 24 * 400, "NULL", "NULL"),
    ])

    func ledger(_ sql: String = sample, currency: CurrencyCode = .cny) throws -> ForeignLedger {
        let url = folder.appendingPathComponent(UUID().uuidString + ".db")
        let data = try OtherAppFixtures.qianwan(url, sql)
        guard case .qianwan(let db) = OtherAppFile.recognize(try ForeignFile.content(data, work: folder.appendingPathComponent(UUID().uuidString + ".db"))) else {
            throw XCTSkip("没认出")
        }
        return try QianwanReader.read(db, currency: currency)
    }

    func testInvalidAdjustmentsDoNotLeavePartialBalances() throws {
        let sql = """
        INSERT INTO BillRecord (account, money, categoryName, type, isDelete, transactionTimestamp) VALUES
        ('空金额', 20, '余额变更', 3, 0, 1), ('空金额', NULL, '余额变更', 3, 0, 2),
        ('非数字', 30, '余额变更', 3, 0, 1), ('非数字', 'abc', '余额变更', 3, 0, 2),
        ('超范围', 1e30, '余额变更', 3, 0, 1), ('正常', 12, '余额变更', 3, 0, 1);
        """
        let file = try ledger(sql)
        XCTAssertEqual(file.accounts.count, 4)
        for account in file.accounts {
            XCTAssertEqual(account.balance(at: Self.importedAt), account.name == "正常" ? 1200 : nil, account.name)
        }
    }

    func testBalanceOnlyUsesAllOriginalRowsAndHiddenFlags() throws {
        let file = try ledger("""
        INSERT INTO AccountNames (account, isNeedHidden) VALUES ('甲', 0), (' 乙 ', 1), ('乙', 0), ('丙', NULL);
        INSERT INTO BillRecord (account, money, categoryName, type, isDelete, transactionTimestamp) VALUES
        (' 甲 ', 12, '余额变更', 3, 0, 1000), ('甲', 5, '余额变更', 3, 0, 2000),
        ('甲', 9, '工资', 2, 1, 1000), ('乙', 20, '余额变更', 3, 0, 1),
        ('丙', -80, '余额变更', 3, 0, 1), ('未列', 10, '余额变更', 3, 0, 1),
        (' ', 9, '余额变更', 3, 0, 1), ('缺时间', 9, '余额变更', 3, 0, NULL),
        ('坏时间', 9, '余额变更', 3, 0, 1e30), ('非整数', 9, '余额变更', 3, 0, 1.5),
        ('转出', 8, '余额变更', 3, 0, 1), ('转出', -3, '转账', 3, 0, 2),
        ('收入', 8, '余额变更', 3, 0, 1), ('收入', 3, '工资', 2, 0, 9000),
        ('未知', 8, '余额变更', 3, 0, 1), ('未知', 3, '余额变更', 4, 0, 2);
        """)
        let candidates = file.accounts.filter(\.isVisibleBalanceOnly)
        XCTAssertEqual(candidates.map(\.name), ["甲", "丙", "未列"])
        XCTAssertEqual(candidates.map { $0.balance(at: Date(timeIntervalSince1970: 1)) }, [1200, -8000, 1000])
        XCTAssertEqual(candidates.first?.balance(at: Date(timeIntervalSince1970: 2)), 1700)
    }

    func testBalanceOverflowIsUnknown() {
        let now = Self.importedAt
        let account = ForeignAccount(name: "溢出", cardType: nil, flows: [
            .init(time: now, amountMinor: Int64.max), .init(time: now, amountMinor: 1)
        ])
        XCTAssertNil(account.balance(at: now))
    }

    func testEntries() throws {
        let ledger = try ledger()
        XCTAssertEqual(ledger.app, .qianwan)
        XCTAssertEqual(ledger.entries.map(\.originalID), ["4", "5", "6", "9", "11", "12", "15", "16", "18"], "转账用转出那行的编号")
        let byID = Dictionary(uniqueKeysWithValues: ledger.entries.map { ($0.originalID ?? "", $0) })

        let breakfast = try XCTUnwrap(byID["4"])
        XCTAssertEqual(breakfast.kind, .expense)
        XCTAssertEqual(breakfast.amountMinor, 1_250)
        XCTAssertNil(breakfast.currency, "千万记账不写币种：按主要币种")
        XCTAssertEqual(breakfast.account, "现金")
        XCTAssertEqual([breakfast.group, breakfast.name], ["食品酒水", "餐饮"])
        XCTAssertEqual(breakfast.note, "测试早点")
        XCTAssertEqual(breakfast.time, Date(timeIntervalSince1970: Double(Self.ms(2)) / 1000))

        XCTAssertEqual(byID["6"]?.kind, .income)
        XCTAssertEqual(byID["6"]?.amountMinor, 800_001, "两位小数按文字取，不经过浮点数")
        XCTAssertEqual(byID["15"]?.kind, .income, "退款照收入导")
        XCTAssertEqual([byID["15"]?.group, byID["15"]?.name], ["其他收入", "退款"])
        XCTAssertEqual([byID["11"]?.group, byID["11"]?.name], ["测试大类", "测试小类"])
        XCTAssertEqual([byID["16"]?.group, byID["16"]?.name], ["自定义分类", ""], "表里找不到的：名字当大类")

        let repay = try XCTUnwrap(byID["9"])
        XCTAssertEqual(repay.kind, .transfer)
        XCTAssertEqual(repay.account, "测试储蓄卡1234")
        XCTAssertEqual(repay.toAccount, "测试信用卡5678")
        XCTAssertEqual(repay.amountMinor, 50_000)
        XCTAssertEqual(repay.feeMinor, 200)
        XCTAssertEqual(repay.note, "还信用卡")
        let cash = try XCTUnwrap(byID["12"])
        XCTAssertEqual([cash.account, cash.toAccount], ["测试储蓄卡1234", "现金"], "relatedID 配上的")
    }

    func testSkipped() throws {
        let ledger = try ledger()
        XCTAssertEqual(ledger.skipped.map(\.type), ["余额变更", "余额变更", "转账", "股票"], "删掉的不列；只剩一边的转账、认不出的类型列出来")
        XCTAssertEqual(ledger.skipped.map(\.account), ["现金", "测试储蓄卡1234", "现金", "现金"])
        XCTAssertEqual(ledger.skipped.map(\.amountMinor), [30_000, 500_000, 5_000, 100_000])
    }

    func testAccountsAndBalances() throws {
        let ledger = try ledger()
        let accounts = Dictionary(uniqueKeysWithValues: ledger.accounts.map { ($0.name, $0) })
        XCTAssertNil(accounts["测试旧卡"], "只有删掉的流水：不算")
        XCTAssertNil(accounts["现金"]?.cardType)
        XCTAssertEqual(accounts["测试储蓄卡1234"]?.cardType, .debit)
        XCTAssertEqual(accounts["测试信用卡5678"]?.cardType, .credit)
        // 到导入那一刻为止没删的流水加起来：余额变更、只剩一边的转账都算
        XCTAssertNil(accounts["现金"]?.balance(at: Self.importedAt), "导入以前有一笔认不出的类型（股票），不知道是加是减：算不出")
        XCTAssertEqual(accounts["测试储蓄卡1234"]?.balance(at: Self.importedAt), 500_000 + 800_001 - 50_000 - 10_000)
        XCTAssertEqual(accounts["测试信用卡5678"]?.balance(at: Self.importedAt), -9_990 + 50_000 + 3_990)
    }

    /// import-balance R01：只加到导入那一刻；比那一刻晚的（第 18 笔）到了那天才算
    func testBalanceOnlyUpToTheImportMoment() throws {
        let cash = try XCTUnwrap(try ledger().accounts.first { $0.name == "现金" })
        let beforeStock = Date(timeIntervalSince1970: Double(Self.ms(11)) / 1000 - 1)
        XCTAssertEqual(cash.balance(at: beforeStock), 30_000 - 1_250 + 10_000 - 999 - 5_000 - 800)
        XCTAssertEqual(cash.balance(at: Date(timeIntervalSince1970: Double(Self.ms(2)) / 1000)), 30_000 - 1_250, "到了那一刻（含）就算上")
        XCTAssertEqual(cash.balance(at: Date(timeIntervalSince1970: Double(Self.ms(2)) / 1000 - 1)), 30_000, "早餐之前只有余额变更")
    }

    /// import-balance R02：导入以前有一笔认不出的（类型不是 1、2、3，或者金额读不出）只空这一个账户；认不出的在导入以后不碍事
    func testUnreadableRowLeavesOnlyThatAccountEmpty() throws {
        let ledger = try ledger(Self.categories + Self.bills([
            (1, "现金", "100", "", "余额变更", 3, 0, 1, "NULL", "NULL"),
            (2, "现金", "50", "", "股票", 4, 0, 2, "NULL", "NULL"),
            (3, "测试储蓄卡1234", "200", "", "余额变更", 3, 0, 1, "NULL", "NULL"),
            (4, "测试储蓄卡1234", "30", "", "股票", 4, 0, 24 * 400, "NULL", "NULL"),
        ]))
        let accounts = Dictionary(uniqueKeysWithValues: ledger.accounts.map { ($0.name, $0) })
        XCTAssertNil(accounts["现金"]?.balance(at: Self.importedAt))
        XCTAssertEqual(accounts["测试储蓄卡1234"]?.balance(at: Self.importedAt), 20_000, "认不出的那笔比导入晚")

        let yen = try self.ledger(Self.categories + Self.bills([
            (1, "现金", "1200", "", "余额变更", 3, 0, 1, "NULL", "NULL"),
            (2, "现金", "12.5", "", "餐饮", 1, 0, 2, "NULL", "NULL"),
            (3, "测试储蓄卡1234", "5000", "", "余额变更", 3, 0, 1, "NULL", "NULL"),
        ]), currency: .jpy)
        let byName = Dictionary(uniqueKeysWithValues: yen.accounts.map { ($0.name, $0) })
        XCTAssertNil(byName["现金"]?.balance(at: Self.importedAt), "日元的 12.5 读不成金额")
        XCTAssertEqual(byName["测试储蓄卡1234"]?.balance(at: Self.importedAt), 5_000)
    }

    /// import-balance R01：合计正好是 0 的存 0，不当成算不出
    func testBalanceThatAddsUpToZero() throws {
        let ledger = try ledger(Self.categories + Self.bills([
            (1, "测试储蓄卡1234", "100", "", "余额变更", 3, 0, 1, "NULL", "NULL"),
            (2, "测试储蓄卡1234", "100", "", "日用品", 1, 0, 2, "NULL", "NULL"),
        ]))
        XCTAssertEqual(ledger.accounts.first?.balance(at: Self.importedAt), 0)
    }

    func testImportedIntoLedger() async throws {
        let backend = try LedgerBackend.inMemory(calendar: ParserSampleTests.calendar, clock: { Self.importedAt })
        let summary = try await backend.importOtherApp(try ledger(), currency: .cny)
        XCTAssertEqual(summary.imported, 9)
        XCTAssertEqual(summary.skipped.count, 4)
        let byName = Dictionary(uniqueKeysWithValues: summary.newAccounts.map { ($0.name, $0) })
        XCTAssertEqual(byName["测试储蓄卡1234"]?.last4, "1234", "名字最后 4 位是数字：先填进尾号")
        XCTAssertEqual(byName["测试储蓄卡1234"]?.balanceMinor, 1_240_001)
        XCTAssertEqual(byName["测试信用卡5678"]?.balanceMinor, -9_990 + 50_000 + 3_990)
        XCTAssertNil(byName["现金"]?.balanceMinor, "现金有一笔认不出的：空着，别的账户照样有")
        XCTAssertNil(byName["现金"]?.last4, "现金没有尾号")
        let accounts = try await backend.accounts()
        XCTAssertEqual(accounts.first { $0.name == "测试信用卡5678" }?.cardType, .credit)
        XCTAssertEqual(accounts.first { $0.name == "测试储蓄卡1234" }?.last4, Account.placeholderLast4, "尾号等用户在「整理账户」里点了才存")

        let rows = try await backend.records(limit: 50)
        let repayment = rows.filter { $0.record.kind == .repayment }
        XCTAssertEqual(repayment.count, 2, "转进信用卡算还款")
        let categories = try await backend.categories()
        let custom = try XCTUnwrap(categories.first { $0.name == "自定义分类" })
        XCTAssertTrue(custom.isTopLevel)

        let again = try await backend.importOtherApp(try ledger(), currency: .cny)
        XCTAssertEqual(again.imported, 0)
        XCTAssertEqual(again.alreadyImported, 9)
    }

    func testOptionalColumnsMayBeMissing() throws {
        let schema = """
        CREATE TABLE BillRecord (id INTEGER PRIMARY KEY, account TEXT, money REAL, categoryName TEXT, type INTEGER, isDelete INTEGER, \
        transactionTimestamp INTEGER);
        CREATE TABLE AccountNames (id INTEGER PRIMARY KEY, account TEXT);
        CREATE TABLE initialExpendCategory (id INTEGER PRIMARY KEY, name TEXT, levelOneName TEXT);
        CREATE TABLE initialIncomeCategory (id INTEGER PRIMARY KEY, name TEXT, levelOneName TEXT);
        """
        let url = folder.appendingPathComponent("old.db")
        let data = try OtherAppFixtures.qianwan(url, schema: schema, """
        INSERT INTO BillRecord VALUES (1, '现金', 3.5, '餐饮', 1, 0, \(Self.ms(1)));
        INSERT INTO BillRecord VALUES (2, '测试卡', 3.5, '转账', 3, 0, \(Self.ms(2)));
        INSERT INTO AccountNames VALUES (1, '旧格式');
        INSERT INTO BillRecord VALUES (4, '旧格式', 5, '余额变更', 3, 0, 1000);
        INSERT INTO BillRecord VALUES (3, '现金', -3.5, '转账', 3, 0, \(Self.ms(2)));
        """)
        guard case .qianwan(let db) = OtherAppFile.recognize(try ForeignFile.content(data, work: folder.appendingPathComponent("work.db"))) else {
            return XCTFail("没认出")
        }
        let ledger = try QianwanReader.read(db, currency: .cny)
        XCTAssertEqual(ledger.entries.map(\.kind), [.expense, .transfer])
        XCTAssertEqual(ledger.accounts.filter(\.isVisibleBalanceOnly).map(\.name), ["旧格式"])
        XCTAssertEqual(ledger.entries.first?.note, "")
        XCTAssertNil(ledger.entries.last?.feeMinor)
    }

    func testCurrencyWithoutDecimals() throws {
        let ledger = try ledger(Self.categories + Self.bills([
            (1, "现金", "1200", "", "餐饮", 1, 0, 1, "NULL", "NULL"),
            (2, "现金", "12.5", "", "餐饮", 1, 0, 2, "NULL", "NULL"),
        ]), currency: .jpy)
        XCTAssertEqual(ledger.entries.map(\.amountMinor), [1_200], "日元没有小数：12.5 记不了，列出来")
        XCTAssertEqual(ledger.skipped.map(\.type), ["支出"])
    }
}
