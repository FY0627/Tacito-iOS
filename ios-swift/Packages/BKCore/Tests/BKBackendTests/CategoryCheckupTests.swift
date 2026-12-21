import Foundation
import XCTest
@testable import BKBackend
import BKDatabase
import BKModel

/// 分类建议体检：按时间重放已经选好分类的流水，每笔只用它之前的记录算建议。商户、尾号、金额都是假的。
final class CategoryCheckupTests: XCTestCase {
    var sequence = 0

    func makeBackend() async throws -> LedgerBackend {
        let clock = CategoryLearningTests.Clock()
        let backend = LedgerBackend(database: try Database.inMemory(), calendar: ParserSampleTests.calendar, clock: { clock.tick() })
        _ = try await backend.addAccount(AccountDraft(name: "", bankID: "boc", bankName: "中国银行", last4: "8810", cardType: .credit, currency: .cny, paletteID: "ocean"))
        return backend
    }

    @discardableResult
    func ingest(_ backend: LedgerBackend, _ text: String) async throws -> String {
        let result = try await backend.ingest(IngestRequest(text: text, source: .sms, receivedAt: ParserSampleTests.reference.addingTimeInterval(Double(sequence) * 3600)))
        return try XCTUnwrap(result.items.first?.recordID)
    }

    func spend(_ backend: LedgerBackend, at merchant: String) async throws -> String {
        sequence += 1
        return try await ingest(backend, "您尾号8810的信用卡10月20日12:\(String(format: "%02d", sequence))消费人民币\(10 + sequence).00元，商户：\(merchant)。【中国银行】")
    }

    func category(_ backend: LedgerBackend, _ name: String) async throws -> LedgerCategory {
        let all = try await backend.categories()
        return try XCTUnwrap(all.first { $0.name == name && $0.type == .expense })
    }

    func testEmptyLedgerHasNothingToScore() async throws {
        let backend = try await makeBackend()
        let checkup = try await backend.categoryCheckup()
        XCTAssertEqual(checkup.all.count, 0)
        XCTAssertNil(checkup.all.averageTaps)
        XCTAssertEqual(checkup.autoFiling.map(\.filed), [0, 0])
    }

    func testReplayScoresEachPickWithOnlyEarlierRecords() async throws {
        let backend = try await makeBackend()
        let lunch = try await category(backend, "午餐")
        let snack = try await category(backend, "饮料零食")
        for _ in 0..<3 {
            let id = try await spend(backend, at: "财付通-测试外卖")
            try await backend.setCategory(recordID: id, categoryID: lunch.id)
        }
        // 第 4 笔连续选够 3 次，自动归类：不是用户选的，不打分，但算进常用分类
        let auto = try await spend(backend, at: "财付通-测试外卖")
        let autoRow = try await backend.recordDetail(id: auto).row
        XCTAssertEqual(autoRow.record.categoryAuto, true)
        // 中行的通知不写商户
        sequence += 1
        let plain = try await ingest(backend, "您的借记卡账户8810，于10月25日网上支付支取人民币15.64元,交易后余额62.36【中国银行】")
        try await backend.setCategory(recordID: plain, categoryID: snack.id)
        let before = try await backend.categorySuggestions(recordID: auto)

        let checkup = try await backend.categoryCheckup()
        XCTAssertEqual(checkup.all.count, 4)
        XCTAssertEqual(checkup.automatic, 4)

        // 第 1 笔这个商户没选过：小词库认出「外卖」，中午排午餐第一（ADR 0026），通知上还是长按、点「饮食」、点「午餐」，3 下；
        // 第 2、3 笔这个商户选过午餐，排在第一个：长按、点「午餐」，2 下
        XCTAssertEqual(checkup.withMerchant, CategoryCheckup.Score(count: 3, first: 3, panel: 3, notification: 3, taps: 7))
        // 没有商户：常用的午餐排第一，饮料零食不在建议里；「饮食」在第一页，点开后饮料零食在小类的第二页：长按、饮食、更多、饮料零食，4 下
        XCTAssertEqual(checkup.withoutMerchant, CategoryCheckup.Score(count: 1, first: 0, panel: 0, notification: 1, taps: 4))
        XCTAssertEqual(checkup.all.taps, 11)
        // 连续 3 次：打分的 3 笔之前最多连续 2 次，一笔也不会自动归；连续 2 次：第 3 笔会自动归，归对了
        XCTAssertEqual(checkup.autoFiling, [
            CategoryCheckup.AutoFiling(streak: 3, filed: 0, wrong: 0),
            CategoryCheckup.AutoFiling(streak: 2, filed: 1, wrong: 0),
        ])

        let after = try await backend.categorySuggestions(recordID: auto)
        XCTAssertEqual(after, before, "体检不改学到的规律")
    }

    func testChangedMindCountsAsWrongAutoFiling() async throws {
        let backend = try await makeBackend()
        let lunch = try await category(backend, "午餐")
        let dinner = try await category(backend, "晚餐")
        for categoryID in [lunch.id, lunch.id, dinner.id] {
            let id = try await spend(backend, at: "测试餐厅")
            try await backend.setCategory(recordID: id, categoryID: categoryID)
        }
        let checkup = try await backend.categoryCheckup()
        XCTAssertEqual(checkup.autoFiling.last, CategoryCheckup.AutoFiling(streak: 2, filed: 1, wrong: 1), "连续 2 次就自动归的话，第 3 笔会归错")
        // 第 1 笔小词库认出「餐」，中午排午餐第一；第 2 笔选过午餐排第一；第 3 笔改成了晚餐
        XCTAssertEqual(checkup.withMerchant.first, 2)
    }

    // MARK: 旧账熟店（imported-merchant-category R07）

    /// 2026 年 11 月某天某时（上海时间）
    func november(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        ParserSampleTests.calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    func old(_ id: Int, _ note: String, _ name: String, at time: Date) -> ForeignEntry {
        ForeignEntry(originalID: "\(id)", kind: .expense, time: time, amountMinor: Int64(1_000 + id), account: "现金", group: "食品酒水", name: name, note: note)
    }

    func testImportedReplayComparesMealRules() async throws {
        let backend = try await makeBackend()
        _ = try await backend.importOtherApp(ForeignLedger(app: .qianwan, entries: [
            old(1, "测试小馆", "早餐", at: november(1, 8)),
            old(2, "测试小馆", "午餐", at: november(2, 12)),
            old(3, "测试小馆", "午餐", at: november(3, 12, 30)),
            // 早餐、午餐、午餐之后在午饭时间：乙归午餐（对），甲不归
            old(4, "测试小馆", "午餐", at: november(4, 12, 15)),
            // 午餐、午餐、午餐之后在午饭时间选了晚餐：甲、乙都归午餐（错）
            old(5, "测试小馆", "晚餐", at: november(5, 12, 20)),
            // 只有日期：不打分，算进跳过
            old(6, "测试小馆", "午餐", at: november(6, 0)),
            // 备注跟分类名一样，认不出店名：跳过
            old(7, "午餐", "午餐", at: november(7, 12)),
        ]), currency: .cny)
        let recordsBefore = try await backend.records(limit: 50)
        let picksBefore = try await backend.database.read { db in try MerchantCategoryDAO.picks(db, merchant: "expense|测试小馆") }

        let checkup = try await backend.categoryCheckup()
        XCTAssertEqual(checkup.all.count, 0, "导入的不算进上面那几段")
        let imported = checkup.imported
        XCTAssertEqual(imported.scored, 5)
        XCTAssertEqual(imported.skipped, 2)
        XCTAssertEqual(imported.sameCategory, CategoryCheckup.Imported.Filing(filed: 1, wrong: 1))
        XCTAssertEqual(imported.anyMeal, CategoryCheckup.Imported.Filing(filed: 2, wrong: 1))
        // 加旧账：第 2–4 笔旧账用过的三餐在午饭时间换成午餐，排第一，对；第 5 笔选的是晚餐，不对；第 1 笔没有旧账
        // 不加旧账：店名猜不出分类，第 1 个是分类顺序里的第一个，一笔都不对；
        // 加旧账：第 2–4 笔旧账用过的三餐在午饭时间换成午餐，排第一，对；第 5 笔选的是晚餐，不对
        XCTAssertEqual(imported.firstWithout, 0)
        XCTAssertEqual(imported.firstWith, 3)

        let recordsAfter = try await backend.records(limit: 50)
        XCTAssertEqual(recordsAfter, recordsBefore, "体检不改账本")
        let picksAfter = try await backend.database.read { db in try MerchantCategoryDAO.picks(db, merchant: "expense|测试小馆") }
        XCTAssertEqual(picksAfter, picksBefore)
        XCTAssertTrue(picksAfter.isEmpty)
    }
}
