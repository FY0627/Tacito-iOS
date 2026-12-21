import Foundation
import XCTest
@testable import BKBackend
import BKDatabase
import BKModel

/// 学习归类（ADR 0017）：候选排序、连续选够才自动归类、改掉后重新学、分类删除合并时学到的怎么处理。
/// 商户、尾号、金额都是假的。
final class CategoryLearningTests: XCTestCase {
    /// 每次取时间往后走一分钟：「最近选的」排在前面
    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var current = ParserSampleTests.reference

        func tick() -> Date {
            lock.lock()
            defer { lock.unlock() }
            current = current.addingTimeInterval(60)
            return current
        }
    }

    /// 同一条通知内容不重复：金额和分钟每笔都不同
    var sequence = 0

    func makeBackend() async throws -> LedgerBackend {
        let clock = Clock()
        let backend = LedgerBackend(database: try Database.inMemory(), calendar: ParserSampleTests.calendar, clock: { clock.tick() })
        _ = try await backend.addAccount(AccountDraft(name: "", bankID: "boc", bankName: "中国银行", last4: "8810", cardType: .credit, currency: .cny, paletteID: "ocean"))
        return backend
    }

    /// 消费一笔，返回入账的结果
    @discardableResult
    func spend(_ backend: LedgerBackend, at merchant: String, expecting reason: DiagnosticReason? = nil) async throws -> IngestItem {
        sequence += 1
        let text = "您尾号8810的信用卡10月20日12:\(String(format: "%02d", sequence))消费人民币\(10 + sequence).00元，商户：\(merchant)。【中国银行】"
        let result = try await backend.ingest(IngestRequest(text: text, source: .sms, receivedAt: ParserSampleTests.reference.addingTimeInterval(Double(sequence) * 3600)))
        if let reason { XCTAssertEqual(result.diagnostics.parts.first?.category, reason) }
        return try XCTUnwrap(result.items.first)
    }

    func spendAndPick(_ backend: LedgerBackend, at merchant: String, _ categoryID: String) async throws {
        let item = try await spend(backend, at: merchant)
        try await backend.setCategory(recordID: try XCTUnwrap(item.recordID), categoryID: categoryID)
    }

    func category(_ backend: LedgerBackend, _ name: String, type: CategoryType = .expense) async throws -> LedgerCategory {
        let all = try await backend.categories()
        return try XCTUnwrap(all.first { $0.name == name && $0.type == type })
    }

    func record(_ backend: LedgerBackend, _ id: String?) async throws -> RecordRow {
        try await backend.recordDetail(id: try XCTUnwrap(id)).row
    }

    // MARK: 候选

    func testFirstPickPutsCategoryFirstWithoutAutomating() async throws {
        let backend = try await makeBackend()
        let lunch = try await category(backend, "午餐")
        try await spendAndPick(backend, at: "财付通-测试外卖", lunch.id)

        let next = try await spend(backend, at: "财付通-测试外卖")
        let row = try await record(backend, next.recordID)
        XCTAssertNil(row.category, "只选过一次：还是待分类")
        let suggestions = try await backend.categorySuggestions(recordID: try XCTUnwrap(next.recordID))
        XCTAssertEqual(suggestions.categories.first?.id, lunch.id)
        XCTAssertEqual(suggestions.preferredID, lunch.id, "这个商户选过的：打开面板时预先选好")
        XCTAssertEqual(suggestions.categories.count, CategoryLearner.suggestionLimit)
        XCTAssertNil(suggestions.autoCategory)
    }

    func testLatestPickComesFirstThenFrequentCategories() async throws {
        let backend = try await makeBackend()
        let lunch = try await category(backend, "午餐")
        let dinner = try await category(backend, "晚餐")
        let daily = try await category(backend, "日用品")
        let book = try await category(backend, "书")
        for _ in 0..<2 { try await spendAndPick(backend, at: "测试书店", book.id) }
        try await spendAndPick(backend, at: "测试超市", lunch.id)
        try await spendAndPick(backend, at: "测试超市", daily.id)
        try await spendAndPick(backend, at: "测试超市", dinner.id)

        let next = try await spend(backend, at: "测试超市")
        let suggestions = try await backend.categorySuggestions(recordID: try XCTUnwrap(next.recordID))
        XCTAssertEqual(suggestions.categories.map(\.id), [dinner.id, daily.id, lunch.id, book.id], "商户选过的最近的在前，再用常用分类补齐")
    }

    func testRecordWithoutMerchantIsRankedByFrequentCategoriesOnly() async throws {
        let backend = try await makeBackend()
        let snack = try await category(backend, "饮料零食")
        for _ in 0..<3 { try await spendAndPick(backend, at: "测试奶茶", snack.id) }

        // 中行的通知不写商户
        for minute in 1...5 {
            let text = "您的借记卡账户8810，于10月2\(minute)日网上支付支取人民币1\(minute).64元,交易后余额62.36【中国银行】"
            let result = try await backend.ingest(IngestRequest(text: text, source: .sms, receivedAt: ParserSampleTests.reference.addingTimeInterval(Double(minute) * 86_400)))
            let id = try XCTUnwrap(result.items.first?.recordID)
            let row = try await record(backend, id)
            XCTAssertNil(row.category, "看不出商户，绝不自动归类")
            XCTAssertEqual(result.diagnostics.parts.first?.category, .noMerchant)
            let suggestions = try await backend.categorySuggestions(recordID: id)
            XCTAssertEqual(suggestions.categories.first?.id, snack.id, "常用分类排在前面")
            XCTAssertNil(suggestions.preferredID, "不是这个商户选过的，不预先选")
            try await backend.setCategory(recordID: id, categoryID: snack.id)
        }
    }

    func testCollectionCodesAreNeverLearned() async throws {
        let backend = try await makeBackend()
        let food = try await category(backend, "饮食")
        for merchant in ["ALP*QRCode0055", "Scan QR code"] {
            for _ in 0..<4 { try await spendAndPick(backend, at: merchant, food.id) }
            let next = try await spend(backend, at: merchant)
            let row = try await record(backend, next.recordID)
            XCTAssertNil(row.category, "\(merchant) 不是商户，选多少次都不自动归类")
        }
    }

    func testHiddenAndSystemCategoriesAreNotSuggested() async throws {
        let backend = try await makeBackend()
        let snack = try await category(backend, "饮料零食")
        let food = try await category(backend, "饮食")
        let fee = try await category(backend, "手续费")
        try await spendAndPick(backend, at: "测试奶茶", snack.id)
        try await spendAndPick(backend, at: "测试奶茶", fee.id)
        try await backend.setCategoryHidden(id: food.id, hidden: true)

        let next = try await spend(backend, at: "测试奶茶")
        let suggestions = try await backend.categorySuggestions(recordID: try XCTUnwrap(next.recordID))
        XCTAssertFalse(suggestions.categories.contains { $0.id == snack.id }, "大类隐藏了，小类也不出现")
        XCTAssertFalse(suggestions.categories.contains { $0.id == fee.id }, "手续费不当候选")
        XCTAssertFalse(suggestions.categories.contains { $0.id == food.id })
        XCTAssertEqual(suggestions.categories.count, CategoryLearner.suggestionLimit)
    }

    // MARK: 自动归类

    func testThreePicksInARowAutomateTheNextOne() async throws {
        let backend = try await makeBackend()
        let lunch = try await category(backend, "午餐")
        for _ in 0..<2 { try await spendAndPick(backend, at: "财付通-测试外卖", lunch.id) }
        try await spendAndPick(backend, at: "支付宝-测试外卖", lunch.id)
        let waitingBefore = try await backend.uncategorizedCount()

        let next = try await spend(backend, at: "财付通-测试外卖（人民路店）", expecting: .learnedCategory)
        let row = try await record(backend, next.recordID)
        XCTAssertEqual(row.category?.id, lunch.id, "渠道和分店不同，是同一个商户")
        XCTAssertTrue(row.record.categoryAuto, "看得出是自动归类的")
        let waitingAfter = try await backend.uncategorizedCount()
        XCTAssertEqual(waitingAfter, waitingBefore, "不进待分类")

        let suggestions = try await backend.categorySuggestions(recordID: row.id)
        XCTAssertEqual(suggestions.autoCategory?.id, lunch.id)
        XCTAssertFalse(suggestions.categories.contains { $0.id == lunch.id }, "按钮是改成别的分类")
        XCTAssertNil(suggestions.preferredID)
    }

    func testPicksThatChangeInBetweenDoNotAutomate() async throws {
        let backend = try await makeBackend()
        let lunch = try await category(backend, "午餐")
        let daily = try await category(backend, "日用品")
        for id in [lunch.id, lunch.id, daily.id, lunch.id] { try await spendAndPick(backend, at: "测试超市", id) }
        let next = try await spend(backend, at: "测试超市")
        let row = try await record(backend, next.recordID)
        XCTAssertNil(row.category, "A、A、B、A 不算连续")
    }

    func testCorrectingAnAutoCategoryStartsOver() async throws {
        let backend = try await makeBackend()
        let lunch = try await category(backend, "午餐")
        let dinner = try await category(backend, "晚餐")
        for _ in 0..<3 { try await spendAndPick(backend, at: "测试外卖", lunch.id) }
        let wrong = try await spend(backend, at: "测试外卖")
        let wrongID = try XCTUnwrap(wrong.recordID)
        try await backend.setCategory(recordID: wrongID, categoryID: dinner.id)
        let corrected = try await record(backend, wrongID)
        XCTAssertFalse(corrected.record.categoryAuto, "改过就不再是自动归类")

        // 改成晚餐算第一次：再选两次才够三次
        for count in 2...3 {
            let next = try await spend(backend, at: "测试外卖")
            let row = try await record(backend, next.recordID)
            XCTAssertNil(row.category, "重新学：第 \(count) 次还要选")
            let suggestions = try await backend.categorySuggestions(recordID: row.id)
            XCTAssertEqual(suggestions.categories.first?.id, dinner.id, "最近选的排在最前面")
            try await backend.setCategory(recordID: row.id, categoryID: dinner.id)
        }
        let next = try await spend(backend, at: "测试外卖")
        let row = try await record(backend, next.recordID)
        XCTAssertEqual(row.category?.id, dinner.id)
        XCTAssertTrue(row.record.categoryAuto)
    }

    func testChangingCategoryInTheEditorAlsoStartsOver() async throws {
        let backend = try await makeBackend()
        let lunch = try await category(backend, "午餐")
        let dinner = try await category(backend, "晚餐")
        for _ in 0..<3 { try await spendAndPick(backend, at: "测试外卖", lunch.id) }
        let wrong = try await spend(backend, at: "测试外卖")
        let row = try await record(backend, wrong.recordID)
        XCTAssertTrue(row.record.categoryAuto)

        func edit(_ r: LedgerRecord, category: String) -> RecordEdit {
            RecordEdit(
                accountID: r.accountID, amountMinor: r.amountMinor, currency: r.currency, direction: r.direction, kind: r.kind,
                counterparty: r.counterparty, time: nil, note: "", categoryID: category, keepsCategory: false
            )
        }
        try await backend.updateRecord(id: row.id, edit(row.record, category: lunch.id))
        let same = try await record(backend, row.id)
        XCTAssertTrue(same.record.categoryAuto, "分类没变：还是自动归类的")

        try await backend.updateRecord(id: row.id, edit(row.record, category: dinner.id))
        let changed = try await record(backend, row.id)
        XCTAssertFalse(changed.record.categoryAuto)
        let next = try await spend(backend, at: "测试外卖")
        let nextRow = try await record(backend, next.recordID)
        XCTAssertNil(nextRow.category, "改掉一次，重新学")
    }

    func testSavingTheSameCategoryAgainDoesNotCount() async throws {
        let backend = try await makeBackend()
        let lunch = try await category(backend, "午餐")
        let item = try await spend(backend, at: "测试外卖")
        let id = try XCTUnwrap(item.recordID)
        for _ in 0..<4 { try await backend.setCategory(recordID: id, categoryID: lunch.id) }
        let next = try await spend(backend, at: "测试外卖")
        let row = try await record(backend, next.recordID)
        XCTAssertNil(row.category, "同一笔反复保存只算一次")
    }

    func testHiddenCategoryIsNotUsedAutomatically() async throws {
        let backend = try await makeBackend()
        let daily = try await category(backend, "日用品")
        for _ in 0..<3 { try await spendAndPick(backend, at: "测试超市", daily.id) }
        try await backend.setCategoryHidden(id: daily.id, hidden: true)
        let next = try await spend(backend, at: "测试超市")
        let row = try await record(backend, next.recordID)
        XCTAssertNil(row.category)
    }

    // MARK: 通知上选分类（ADR 0020）

    func testNotificationListsEveryTopLevelWithLearnedFirst() async throws {
        let backend = try await makeBackend()
        let lunch = try await category(backend, "午餐")
        let dinner = try await category(backend, "晚餐")
        let food = try await category(backend, "饮食")
        try await spendAndPick(backend, at: "测试小馆", dinner.id)
        try await spendAndPick(backend, at: "测试小馆", lunch.id)
        let next = try await spend(backend, at: "测试小馆")
        let suggestions = try await backend.categorySuggestions(recordID: try XCTUnwrap(next.recordID))
        XCTAssertEqual(suggestions.categories.first, lunch, "面板的建议可以是小类")
        XCTAssertEqual(suggestions.groups.first?.parent, food)
        XCTAssertEqual(suggestions.groups.first?.children.prefix(2).map(\.id), [lunch.id, dinner.id], "这个商户最近选的小类在前")
        let all = try await backend.categories()
        let tops = all.filter { $0.type == .expense && $0.isTopLevel && !$0.hidden && !$0.locked }
        XCTAssertEqual(Set(suggestions.groups.map(\.parent.id)), Set(tops.map(\.id)), "全部能选的大类都在，手续费、扣息不在")
        XCTAssertEqual(suggestions.picker.first?.id, lunch.id, "这个商户选过的放在第一个，点了直接记")
    }

    /// 灵动岛第 1 页（ADR 0024）：比面板多一个推荐，顺序一样；没记录时补位的大类点了进小类
    func testIslandQuickPicksExtendThePanel() async throws {
        let backend = try await makeBackend()
        let lunch = try await category(backend, "午餐")
        let food = try await category(backend, "饮食")
        try await spendAndPick(backend, at: "测试小馆", lunch.id)
        let next = try await spend(backend, at: "测试小馆")
        let suggestions = try await backend.categorySuggestions(recordID: try XCTUnwrap(next.recordID))
        XCTAssertEqual(suggestions.quick.count, CategoryLearner.quickLimit)
        XCTAssertEqual(Array(suggestions.quick.prefix(CategoryLearner.suggestionLimit)), suggestions.categories, "面板是前 4 个")
        XCTAssertEqual(suggestions.quick.first, lunch)
        XCTAssertTrue(suggestions.learnedIDs.contains(lunch.id))
        XCTAssertFalse(suggestions.learnedIDs.contains(food.id), "饮食只是补位的")

        let picker = LiveCategoryPicker(suggestions)
        let cells = picker.screen(.quick).cells
        XCTAssertEqual(cells.first?.action, .pick(lunch.id))
        XCTAssertEqual(cells.first { $0.title == "饮食" }?.action, .show(.children(parentID: food.id, chunk: 0, fromQuick: true)))
        XCTAssertEqual(cells.count, LiveCategoryPicker.quickCount + 1)
    }

    func testWithoutHistoryTopLevelsFollowCategoryOrder() async throws {
        let backend = try await makeBackend()
        let next = try await spend(backend, at: "测试小馆")
        let suggestions = try await backend.categorySuggestions(recordID: try XCTUnwrap(next.recordID))
        let all = try await backend.categories()
        let order = CategoryTree(all).nodes(.expense).map(\.category).filter { !$0.locked }
        XCTAssertEqual(suggestions.groups.map(\.parent), order, "刚开始没有记录：按分类页的顺序全部列出")
        XCTAssertNil(suggestions.picker.first)
    }

    func testNotificationGroupsFollowArrangedCategories() async throws {
        let backend = try await makeBackend()
        let tops = CategoryTree(try await backend.categories()).nodes(.expense, includeHidden: true).map(\.id)
        let medical = try await category(backend, "医疗")
        try await backend.reorderCategories([medical.id] + tops.filter { $0 != medical.id })
        let snack = try await category(backend, "饮料零食")
        try await backend.moveCategory(id: snack.id, toParent: medical.id)
        let next = try await spend(backend, at: "测试小馆")
        let suggestions = try await backend.categorySuggestions(recordID: try XCTUnwrap(next.recordID))
        XCTAssertEqual(suggestions.groups.first?.parent.id, medical.id, "分类页拖到第一个，通知和灵动岛上也是第一个")
        XCTAssertEqual(suggestions.groups.first?.children.map(\.id), [snack.id], "拖进医疗的小类跟着到医疗下面")
        XCTAssertFalse(suggestions.groups.first { $0.parent.name == "饮食" }?.children.contains { $0.id == snack.id } ?? true)
    }

    func testAutoCategorizedRecordHasNoFirstPick() async throws {
        let backend = try await makeBackend()
        let lunch = try await category(backend, "午餐")
        for _ in 0..<3 { try await spendAndPick(backend, at: "测试小馆", lunch.id) }
        let next = try await spend(backend, at: "测试小馆")
        let suggestions = try await backend.categorySuggestions(recordID: try XCTUnwrap(next.recordID))
        XCTAssertEqual(suggestions.autoCategory, lunch)
        XCTAssertNil(suggestions.picker.first, "已经归到午餐，按钮是改成别的")
        XCTAssertFalse(suggestions.groups.isEmpty)
    }

    func testTwoStepPickCountsOnce() async throws {
        let backend = try await makeBackend()
        let lunch = try await category(backend, "午餐")
        let food = try await category(backend, "饮食")
        for round in 1...3 {
            let item = try await spend(backend, at: "测试小馆")
            let row = try await record(backend, item.recordID)
            XCTAssertNil(row.record.categoryID, "第 \(round) 笔还没选够")
            try await backend.setCategory(recordID: row.id, categoryID: food.id)
            try await backend.setCategory(recordID: row.id, categoryID: lunch.id)
        }
        let next = try await spend(backend, at: "测试小馆")
        let row = try await record(backend, next.recordID)
        XCTAssertEqual(row.record.categoryID, lunch.id)
        XCTAssertTrue(row.record.categoryAuto)
    }

    func testPickingOnlyTopLevelStillAutomates() async throws {
        let backend = try await makeBackend()
        let food = try await category(backend, "饮食")
        for _ in 0..<3 { try await spendAndPick(backend, at: "测试小馆", food.id) }
        let next = try await spend(backend, at: "测试小馆")
        let row = try await record(backend, next.recordID)
        XCTAssertEqual(row.record.categoryID, food.id)
        XCTAssertTrue(row.record.categoryAuto)
    }

    func testTopLevelPickKeepsStreakOfItsSubcategory() async throws {
        let backend = try await makeBackend()
        let lunch = try await category(backend, "午餐")
        let food = try await category(backend, "饮食")
        try await spendAndPick(backend, at: "测试小馆", lunch.id)
        try await spendAndPick(backend, at: "测试小馆", lunch.id)
        try await spendAndPick(backend, at: "测试小馆", food.id)
        try await spendAndPick(backend, at: "测试小馆", lunch.id)
        let next = try await spend(backend, at: "测试小馆")
        let row = try await record(backend, next.recordID)
        XCTAssertEqual(row.record.categoryID, lunch.id, "只选到大类不算改主意")
    }

    func testCorrectingInTwoStepsRestartsLearning() async throws {
        let backend = try await makeBackend()
        let lunch = try await category(backend, "午餐")
        let study = try await category(backend, "学习")
        let book = try await category(backend, "书")
        for _ in 0..<3 { try await spendAndPick(backend, at: "测试小馆", lunch.id) }
        let wrong = try await spend(backend, at: "测试小馆")
        let id = try XCTUnwrap(wrong.recordID)
        try await backend.setCategory(recordID: id, categoryID: study.id)
        try await backend.setCategory(recordID: id, categoryID: book.id)
        let next = try await spend(backend, at: "测试小馆")
        let row = try await record(backend, next.recordID)
        XCTAssertNil(row.record.categoryID, "改掉之后重新学")
        let suggestions = try await backend.categorySuggestions(recordID: row.id)
        XCTAssertEqual(suggestions.categories.first, book)
        XCTAssertEqual(suggestions.groups.first?.parent, study)
    }

    // MARK: 现有规则不变

    func testUnconfirmedTransferIsOnlyRanked() async throws {
        let backend = try await makeBackend()
        let gift = try await category(backend, "人情")
        var id = ""
        for day in 1...5 {
            let text = "您尾号8810的账户10月1\(day)日10:00向张三转账\(day)00.00元【中国银行】"
            let result = try await backend.ingest(IngestRequest(text: text, source: .sms, receivedAt: ParserSampleTests.reference.addingTimeInterval(Double(day) * 86_400)))
            id = try XCTUnwrap(result.items.first?.recordID)
            let row = try await record(backend, id)
            XCTAssertNil(row.category, "没确认对方的转账不自动归类")
            if day < 5 { try await backend.setCategory(recordID: id, categoryID: gift.id) }
        }
        let suggestions = try await backend.categorySuggestions(recordID: id)
        XCTAssertEqual(suggestions.categories.first?.id, gift.id)
        XCTAssertNil(suggestions.preferredID, "预先选好再点确定就成了转给别人，要用户自己选")
    }

    func testRulesStillComeFirst() async throws {
        let backend = try await makeBackend()
        let clothes = try await category(backend, "衣着")
        let gift = try await category(backend, "礼物")
        for _ in 0..<3 { try await spendAndPick(backend, at: "测试商城", gift.id) }
        let original = try await spend(backend, at: "测试商城")
        let originalID = try XCTUnwrap(original.recordID)
        try await backend.setCategory(recordID: originalID, categoryID: clothes.id)

        let refund = try await backend.ingest(IngestRequest(
            text: "您尾号8810的信用卡收到退款人民币\(10 + sequence).00元，商户：测试商城。【中国银行】", source: .sms, receivedAt: ParserSampleTests.reference.addingTimeInterval(86_400 * 30)
        ))
        let row = try await record(backend, refund.items.first?.recordID)
        XCTAssertEqual(row.category?.id, clothes.id, "退款跟着原交易")
        XCTAssertFalse(row.record.categoryAuto, "这是规则，不是学来的")
        let suggestions = try await backend.categorySuggestions(recordID: row.id)
        XCTAssertTrue(suggestions.categories.isEmpty, "已经有分类的不问")
    }

    func testTransferAndPendingHaveNoSuggestions() async throws {
        let backend = try await makeBackend()
        let result = try await backend.ingest(IngestRequest(text: "您尾号8810账户10月22日ATM取款500.00元，余额2,237.83元【中国银行】", source: .sms))
        let id = try XCTUnwrap(result.items.first?.recordID)
        let suggestions = try await backend.categorySuggestions(recordID: id)
        XCTAssertEqual(suggestions, CategorySuggestions(), "转帐不用选分类")

        let pending = try await backend.ingest(IngestRequest(text: "您尾号9999的卡消费人民币10.00元【中国银行】", source: .sms))
        XCTAssertNil(pending.items.first?.recordID, "待处理的还没有流水")
    }

    // MARK: 分类删除和合并

    func testMergingCategoriesKeepsWhatWasLearned() async throws {
        let backend = try await makeBackend()
        let lunch = try await category(backend, "午餐")
        let dinner = try await category(backend, "晚餐")
        for _ in 0..<3 { try await spendAndPick(backend, at: "测试外卖", lunch.id) }
        try await backend.mergeCategory(id: lunch.id, into: dinner.id)

        let next = try await spend(backend, at: "测试外卖")
        let row = try await record(backend, next.recordID)
        XCTAssertEqual(row.category?.id, dinner.id, "合并是说这两个分类一样：学到的并过去，继续自动归类")
        XCTAssertTrue(row.record.categoryAuto)
    }

    func testMergingAddsUpPicksOfBothCategories() async throws {
        let backend = try await makeBackend()
        let lunch = try await category(backend, "午餐")
        let dinner = try await category(backend, "晚餐")
        try await spendAndPick(backend, at: "测试外卖", dinner.id)
        for _ in 0..<2 { try await spendAndPick(backend, at: "测试外卖", lunch.id) }
        try await backend.mergeCategory(id: lunch.id, into: dinner.id)
        let next = try await spend(backend, at: "测试外卖")
        let row = try await record(backend, next.recordID)
        XCTAssertNil(row.category, "连续只有两次：合并不把次数凑上去")
        let suggestions = try await backend.categorySuggestions(recordID: row.id)
        XCTAssertEqual(suggestions.categories.first?.id, dinner.id)
    }

    func testDeletingCategoryWithTargetKeepsRankingButStopsAutomation() async throws {
        let backend = try await makeBackend()
        let daily = try await category(backend, "日用品")
        let other = try await category(backend, "其他")
        for _ in 0..<3 { try await spendAndPick(backend, at: "测试超市", daily.id) }
        try await backend.deleteCategory(id: daily.id, moveRecordsTo: other.id)

        let next = try await spend(backend, at: "测试超市")
        let row = try await record(backend, next.recordID)
        XCTAssertNil(row.category, "删掉的分类不再自动归类")
        let suggestions = try await backend.categorySuggestions(recordID: row.id)
        XCTAssertEqual(suggestions.categories.first?.id, other.id, "选过的记录跟着流水走")
    }

    func testDeletingCategoryWithoutTargetKeepsRecordsButForgetsIt() async throws {
        let backend = try await makeBackend()
        let daily = try await category(backend, "日用品")
        for _ in 0..<3 { try await spendAndPick(backend, at: "测试超市", daily.id) }
        let auto = try await spend(backend, at: "测试超市")
        try await backend.deleteCategory(id: daily.id, moveRecordsTo: nil)

        let kept = try await record(backend, auto.recordID)
        XCTAssertEqual(kept.category?.id, daily.id, "原来的流水还记在删掉的分类上")
        let next = try await spend(backend, at: "测试超市")
        let row = try await record(backend, next.recordID)
        XCTAssertNil(row.category, "删掉的分类不再自动归类")
        let suggestions = try await backend.categorySuggestions(recordID: row.id)
        XCTAssertNil(suggestions.preferredID, "这个商户学到的清掉了")
        XCTAssertFalse(suggestions.categories.contains { $0.id == daily.id }, "删掉的分类不当建议")
    }

    // MARK: 升级时回放

    func testSeedReplaysPastPicksOnce() async throws {
        let backend = try await makeBackend()
        let lunch = try await category(backend, "午餐")
        for _ in 0..<3 {
            let item = try await spend(backend, at: "测试外卖")
            let id = try XCTUnwrap(item.recordID)
            try await backend.database.write { try RecordDAO.setCategory($0, ids: [id], categoryID: lunch.id) }
        }
        let fee = try await backend.ingest(IngestRequest(text: "您尾号8810卡10月24日支出102.00元(含手续费2.00元)，商户：测试银行。【中国银行】", source: .sms))
        XCTAssertFalse(fee.items.isEmpty)

        let before = try await spend(backend, at: "测试外卖")
        let beforeRow = try await record(backend, before.recordID)
        XCTAssertNil(beforeRow.category, "老版本选的还没回放")

        try await backend.seedCategoryLearning()
        let after = try await spend(backend, at: "测试外卖")
        let afterRow = try await record(backend, after.recordID)
        XCTAssertEqual(afterRow.category?.id, lunch.id)

        let dinner = try await category(backend, "晚餐")
        try await backend.setCategory(recordID: afterRow.id, categoryID: dinner.id)
        try await backend.seedCategoryLearning()
        let again = try await spend(backend, at: "测试外卖")
        let againRow = try await record(backend, again.recordID)
        XCTAssertNil(againRow.category, "只回放一次，改掉的不会被老记录盖回去")
    }

    func testManualEntryWithMerchantCounts() async throws {
        let backend = try await makeBackend()
        let snack = try await category(backend, "饮料零食")
        let accounts = try await backend.accounts()
        let account = try XCTUnwrap(accounts.first)
        try await backend.addRecord(ManualEntry(
            type: .expense, accountID: account.id, amountMinor: 15_00, currency: .cny, categoryID: snack.id, counterparty: "测试奶茶", time: ParserSampleTests.reference
        ))
        let next = try await spend(backend, at: "测试奶茶")
        let suggestions = try await backend.categorySuggestions(recordID: try XCTUnwrap(next.recordID))
        XCTAssertEqual(suggestions.preferredID, snack.id)
    }

    func testIngestItemCarriesRecordID() async throws {
        let backend = try await makeBackend()
        let item = try await spend(backend, at: "测试外卖")
        XCTAssertNotNil(item.recordID)
        let row = try await record(backend, item.recordID)
        XCTAssertEqual(row.record.counterparty, "测试外卖")
    }
}

/// 旧账熟店（计划 imported-merchant-category）：从别的记账 App 导进来的旧账给新截图归类。
/// 店名、账户、金额、编号都是编的，不是真账
final class ImportedMerchantCategoryTests: XCTestCase {
    private var folder: URL!
    var calendar: Calendar { ParserSampleTests.calendar }
    /// 截图的金额、秒数每张都不同，不会被当成同一笔
    var sequence = 0

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("imported-merchant-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    /// 时钟从 2026-12-31 起每次往后一分钟：旧账、截图都在它之前
    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var current = Date(timeIntervalSince1970: 1_798_646_400) // 2026-12-31 08:00 +08:00

        func tick() -> Date {
            lock.lock()
            defer { lock.unlock() }
            current = current.addingTimeInterval(60)
            return current
        }
    }

    func makeBackend() async throws -> LedgerBackend {
        let clock = Clock()
        let backend = LedgerBackend(database: try Database.inMemory(), calendar: calendar, clock: { clock.tick() })
        _ = try await backend.addAccount(.pocket(name: "微信零钱", type: .wallet, currency: .cny, paletteID: "jade", walletID: "wechatpay"))
        return backend
    }

    func date(month: Int = 12, day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute, second: second))!
    }

    /// 截一张微信账单详情：标题是 `merchant`，支付时间 2026-12-`day` `hour`:`minute`
    @discardableResult
    func screenshot(_ backend: LedgerBackend, at merchant: String, day: Int = 20, hour: Int = 15, minute: Int = 30) async throws -> RecordRow {
        sequence += 1
        let second = sequence % 60
        let lines = [
            ScreenTextLine(text: merchant, x: 0.35, y: 0.10, width: 0.30, height: 0.03),
            ScreenTextLine(text: "-\(10 + sequence).00", x: 0.40, y: 0.16, width: 0.20, height: 0.05),
            ScreenTextLine(text: "支付方式", x: 0.05, y: 0.40, width: 0.20, height: 0.02),
            ScreenTextLine(text: "零钱", x: 0.70, y: 0.401, width: 0.10, height: 0.02),
            ScreenTextLine(text: "支付时间", x: 0.05, y: 0.45, width: 0.20, height: 0.02),
            ScreenTextLine(text: "2026年12月\(day)日 \(hour):\(String(format: "%02d", minute)):\(String(format: "%02d", second))", x: 0.50, y: 0.452, width: 0.40, height: 0.02),
        ]
        let result = try await backend.ingestScreenshot(lines: lines, capturedAt: date(day: day, hour, minute, second))
        XCTAssertEqual(result.recordedCount, 1, result.summary)
        let id = try XCTUnwrap(result.items.first?.recordID)
        return try await backend.recordDetail(id: id).row
    }

    /// 选文件、导入，跟「导入」页一样走 `inspectImport`
    func importFile(_ backend: LedgerBackend, _ data: Data) async throws {
        guard case .otherApp(let preview) = try await backend.inspectImport(data, currency: .cny) else { return XCTFail("没认出是别家的文件") }
        _ = try await backend.importOtherApp(preview.ledger, currency: .cny)
    }

    func importedCategoryIDs(_ backend: LedgerBackend) async throws -> Set<String?> {
        Set(try await backend.records(limit: 100).filter { $0.record.source == .imported }.map(\.record.categoryID))
    }

    /// 千万记账：店名写在备注里，同一家店三笔都是日用品
    func qianwanFile(_ remark: String = "测试杂货铺") throws -> Data {
        try OtherAppFixtures.qianwan(folder.appendingPathComponent("\(UUID().uuidString).db"), QianwanReaderTests.categories + QianwanReaderTests.bills([
            (1, "现金", "12.5", remark, "日用品", 1, 0, 2, "NULL", "NULL"),
            (2, "现金", "8.8", remark, "日用品", 1, 0, 30, "NULL", "NULL"),
            (3, "现金", "21", remark, "日用品", 1, 0, 60, "NULL", "NULL"),
        ]))
    }

    /// 钱迹导出的 xlsx：店名写在备注里，同一家店三笔都是日用品；`tag` 会拼在备注后面
    func qianjiFile(_ note: String = "测试杂货铺", tag: String = "") -> Data {
        let rows = (1...3).map { index in
            OtherAppFixtures.qianjiRow([
                "ID": "qj\(index)", "时间": "2026-11-0\(index) 10:15:00", "分类": "日用品", "类型": "支出", "金额": "1\(index).5",
                "账户1": "现金", "备注": note, "标签": tag,
            ])
        }
        return OtherAppFixtures.xlsx([("账单", [OtherAppFixtures.qianjiExportHeader] + rows)])
    }

    // MARK: R01 复现

    func testQianwanRegularStoreFilesNextScreenshot() async throws {
        let backend = try await makeBackend()
        try await importFile(backend, try qianwanFile())
        let imported = try await importedCategoryIDs(backend)
        XCTAssertEqual(imported.count, 1)
        let row = try await screenshot(backend, at: "测试杂货铺")
        XCTAssertEqual(row.record.categoryID, try XCTUnwrap(imported.first), "旧账最近 3 笔一样：新截图直接归类")
        XCTAssertTrue(row.record.categoryAuto)
    }

    func testQianjiRegularStoreFilesNextScreenshot() async throws {
        let backend = try await makeBackend()
        try await importFile(backend, qianjiFile())
        let imported = try await importedCategoryIDs(backend)
        XCTAssertEqual(imported.count, 1)
        let row = try await screenshot(backend, at: "测试杂货铺")
        XCTAssertEqual(row.record.categoryID, try XCTUnwrap(imported.first), "旧账最近 3 笔一样：新截图直接归类")
        XCTAssertTrue(row.record.categoryAuto)
    }

    // MARK: R02 哪些旧账能当依据

    /// 学到的规律里没有旧账：旧账只在截图时从账本里读
    func picks(_ backend: LedgerBackend, _ merchant: String) async throws -> [MerchantCategoryDAO.Pick] {
        try await backend.database.read { db in try MerchantCategoryDAO.picks(db, merchant: merchant) }
    }

    func testImportedBeforeUpgradeAndNewImportBothCount() async throws {
        // 升级前已导入：导入时还没有这条规则，流水已经在账本里，什么都不用重做
        let before = try await makeBackend()
        try await importFile(before, try qianwanFile())
        let early = try await screenshot(before, at: "测试杂货铺")
        XCTAssertEqual(early.record.categoryID, "ex.daily")
        // 这次新导入：Tacito 里已经记过别的店，再导一份
        let after = try await makeBackend()
        _ = try await screenshot(after, at: "测试面馆")
        try await importFile(after, qianjiFile())
        let late = try await screenshot(after, at: "测试杂货铺")
        XCTAssertEqual(late.record.categoryID, "ex.daily")
        XCTAssertTrue(late.record.categoryAuto)
        let learned = try await picks(after, "expense|测试杂货铺")
        XCTAssertTrue(learned.isEmpty, "旧账不写进学到的规律")
    }

    func testUndoneImportNoLongerCounts() async throws {
        let backend = try await makeBackend()
        let copy = folder.appendingPathComponent("before.sqlite")
        try await backend.saveDatabaseCopy(to: copy)
        try await importFile(backend, try qianwanFile())
        _ = try await backend.importDatabase(at: copy, mode: .replace, keepFaceImage: { _ in true })
        let row = try await screenshot(backend, at: "测试杂货铺")
        XCTAssertNil(row.record.categoryID, "撤销导入以后那批不算")
    }

    func testDeletedImportedRecordNoLongerCounts() async throws {
        let backend = try await makeBackend()
        try await importFile(backend, try qianwanFile())
        let oldest = try await backend.records(limit: 100).filter { $0.record.source == .imported }.min { $0.record.effectiveAt < $1.record.effectiveAt }
        try await backend.deleteRecord(id: try XCTUnwrap(oldest?.id))
        let row = try await screenshot(backend, at: "测试杂货铺")
        XCTAssertNil(row.record.categoryID, "删掉一笔只剩两笔，不够 3 笔")
    }

    func testImportedRecordsAreStillNotLearned() async throws {
        let backend = try await makeBackend()
        try await importFile(backend, try qianwanFile())
        let imported = try await backend.records(limit: 100).filter { $0.record.source == .imported }
        try await backend.setCategory(recordID: try XCTUnwrap(imported.first?.id), categoryID: "ex.food.lunch")
        let learned = try await picks(backend, "expense|测试杂货铺")
        XCTAssertTrue(learned.isEmpty, "在 Tacito 里改旧账的分类也不学（learn 照旧）")
        let row = try await screenshot(backend, at: "测试杂货铺")
        XCTAssertNil(row.record.categoryID, "改过的那笔按改后的分类算：最近 3 笔不一样了")
    }

    // MARK: R03 Tacito 自己的选择优先

    func category(_ backend: LedgerBackend, _ name: String) async throws -> LedgerCategory {
        let all = try await backend.categories()
        return try XCTUnwrap(all.first { $0.name == name && $0.type == .expense }, name)
    }

    func testOnePickInTacitoOutweighsImportedHistory() async throws {
        let backend = try await makeBackend()
        let book = try await category(backend, "书")
        try await importFile(backend, try qianwanFile())
        let first = try await screenshot(backend, at: "测试杂货铺")
        XCTAssertEqual(first.record.categoryID, "ex.daily")
        try await backend.setCategory(recordID: first.id, categoryID: book.id)

        let next = try await screenshot(backend, at: "测试杂货铺")
        XCTAssertNil(next.record.categoryID, "Tacito 里选过一次就只看 Tacito 的：不够连续 3 次，不归，也不看旧账")
        let suggestions = try await backend.categorySuggestions(recordID: next.id)
        XCTAssertEqual(suggestions.categories.first?.id, book.id, "用户选的排第一")
        XCTAssertEqual(suggestions.preferredID, book.id)
    }

    func testTacitoStreakWinsOverImportedHistory() async throws {
        let backend = try await makeBackend()
        let book = try await category(backend, "书")
        try await importFile(backend, try qianwanFile())
        for _ in 0..<3 {
            let row = try await screenshot(backend, at: "测试杂货铺")
            try await backend.setCategory(recordID: row.id, categoryID: book.id)
        }
        let next = try await screenshot(backend, at: "测试杂货铺")
        XCTAssertEqual(next.record.categoryID, book.id, "旧账三笔日用品，用户在 Tacito 连续选了 3 次书：归书")
        XCTAssertTrue(next.record.categoryAuto)
    }

    func testAutoFiledFromImportedHistoryIsNotAPick() async throws {
        let backend = try await makeBackend()
        let first = try await screenshot(backend, at: "测试杂货铺")
        XCTAssertNil(first.record.categoryID)
        try await importFile(backend, try qianwanFile())
        for _ in 0..<2 {
            let row = try await screenshot(backend, at: "测试杂货铺")
            XCTAssertEqual(row.record.categoryID, "ex.daily", "自动归的、用户没改，不算选过：下次照样看旧账")
        }
        let learned = try await picks(backend, "expense|测试杂货铺")
        XCTAssertTrue(learned.isEmpty)
    }

    // MARK: R04 怎么认同一家店

    /// 一笔千万记账的旧账：`note` 是备注，`merchant` 是交易对方（读文件时都不填，只有编的 `ForeignEntry` 才有）
    func old(
        _ note: String, _ group: String = "日常消费", _ name: String = "日用品", day: Int, hour: Int = 10, merchant: String? = nil,
        income: Bool = false
    ) -> ForeignEntry {
        sequence += 1
        return ForeignEntry(
            originalID: "old\(sequence)", kind: income ? .income : .expense, time: date(month: 11, day: day, hour), amountMinor: Int64(1_000 + sequence),
            account: "现金", group: group, name: name, note: note, merchant: merchant
        )
    }

    func importEntries(_ backend: LedgerBackend, _ entries: [ForeignEntry]) async throws {
        _ = try await backend.importOtherApp(ForeignLedger(app: .qianwan, entries: entries), currency: .cny)
    }

    /// 这一笔照乙（或者甲）会不会自动归、归到哪
    func decision(_ backend: LedgerBackend, _ row: RecordRow, _ rule: ImportedMealRule) async throws -> String? {
        let calendar = calendar
        return try await backend.database.read { db in
            var record = try XCTUnwrap(try RecordDAO.find(db, id: row.id))
            record.categoryID = nil
            record.categoryAuto = false
            let tree = CategoryTree(try CategoryDAO.all(db))
            return try CategoryLearner(db: db, calendar: calendar).autoCategory(for: record, tree: tree, mealRule: rule)?.id
        }
    }

    func testStoreNameSources() {
        let names: Set<String> = ["午饭", "超市", "日用品"]
        func merchant(_ counterparty: String?, _ note: String) -> String? {
            ImportedHistory.storeName(counterparty: counterparty, note: note, categoryNames: names).flatMap(MerchantName.key)
        }
        XCTAssertEqual(merchant("测试面包房", "随便写的，一句话"), "测试面包房", "有交易对方用交易对方，不看备注")
        XCTAssertEqual(merchant(nil, " 测试杂货铺 "), "测试杂货铺", "没有交易对方用整条备注")
        XCTAssertEqual(merchant("  ", "测试杂货铺"), "测试杂货铺")
        XCTAssertNil(merchant(nil, "测试杂货铺·出差"), "钱迹的标签接在备注后面：分不出哪段是店名")
        for note in ["测试杂货铺，买纸巾", "买菜。", "葱、姜", "早饭；午饭", "好吃！", "哪家？"] {
            XCTAssertNil(merchant(nil, note), "\(note)：句子，不是店名")
        }
        XCTAssertNil(merchant(nil, "超市"), "跟分类名一样的是泛称")
        XCTAssertNil(merchant(nil, "午饭"))
        for note in ["100*0001", "123456", "财付通", "微信转账", "ALP*QRCode0055"] {
            XCTAssertNil(merchant(nil, note), "\(note)：MerchantName 认为不是商户")
        }
        XCTAssertNil(merchant(nil, ""))
    }

    func testCounterpartyOfImportedRecordIsTheStoreName() async throws {
        let backend = try await makeBackend()
        try await importEntries(backend, (1...3).map { old("随便写的", day: $0, merchant: "测试面包房") })
        let row = try await screenshot(backend, at: "测试面包房")
        XCTAssertEqual(row.record.categoryID, "ex.daily")
    }

    func testQianjiTagsKeepTheNoteFromBeingAStoreName() async throws {
        let backend = try await makeBackend()
        try await importFile(backend, qianjiFile(tag: "出差"))
        let notes = try await backend.records(limit: 10).map(\.record.note)
        XCTAssertTrue(notes.allSatisfy { $0 == "测试杂货铺·出差" })
        let row = try await screenshot(backend, at: "测试杂货铺")
        XCTAssertNil(row.record.categoryID)
    }

    func testOnlyTheLatestThreeCount() async throws {
        let backend = try await makeBackend()
        try await importEntries(backend, [old("测试杂货铺", "学习培训", "书", day: 1)] + (2...4).map { old("测试杂货铺", day: $0) })
        let row = try await screenshot(backend, at: "测试杂货铺")
        XCTAssertEqual(row.record.categoryID, "ex.daily", "最早那笔不一样不要紧，最近 3 笔一样")

        let other = try await makeBackend()
        try await importEntries(other, (1...3).map { old("测试杂货铺", day: $0) } + [old("测试杂货铺", "学习培训", "书", day: 4)])
        let changed = try await screenshot(other, at: "测试杂货铺")
        XCTAssertNil(changed.record.categoryID, "最近一笔换了分类：最近 3 笔有分歧")
    }

    func testTwoRecordsAreNotEnough() async throws {
        let backend = try await makeBackend()
        try await importEntries(backend, (1...2).map { old("测试杂货铺", day: $0) })
        let row = try await screenshot(backend, at: "测试杂货铺")
        XCTAssertNil(row.record.categoryID)
    }

    func testExpenseAndIncomeAreSeparate() async throws {
        let backend = try await makeBackend()
        try await importEntries(backend, (1...2).map { old("测试杂货铺", day: $0) } + [old("测试杂货铺", "其他收入", "退款", day: 3, income: true)])
        let row = try await screenshot(backend, at: "测试杂货铺")
        XCTAssertNil(row.record.categoryID, "支出只有 2 笔，收入那笔不算")
    }

    func testHiddenCategoryBreaksTheRun() async throws {
        let backend = try await makeBackend()
        try await importEntries(backend, (1...3).map { old("测试杂货铺", day: $0) })
        try await backend.setCategoryHidden(id: "ex.daily", hidden: true)
        let row = try await screenshot(backend, at: "测试杂货铺")
        XCTAssertNil(row.record.categoryID)
    }

    func testDeletedCategoryBreaksTheRun() async throws {
        let backend = try await makeBackend()
        let book = try await category(backend, "书")
        try await importEntries(backend, (1...3).map { old("测试书店", "学习培训", "书", day: $0) })
        let imported = try await importedCategoryIDs(backend)
        XCTAssertEqual(imported, [book.id])
        try await backend.deleteCategory(id: book.id, moveRecordsTo: nil)
        let row = try await screenshot(backend, at: "测试书店")
        XCTAssertNil(row.record.categoryID)
    }

    func testImportedTimeIsIgnoredOnlyTheScreenshotTimeCounts() async throws {
        let backend = try await makeBackend()
        // 只有日期的旧账导入后是当天 0 点
        let lunches = (1...3).map { day -> ForeignEntry in
            var entry = old("测试面馆", "食品酒水", "午餐", day: day)
            entry.time = date(month: 11, day: day, 0)
            return entry
        }
        try await importEntries(backend, lunches)
        let noon = try await screenshot(backend, at: "测试面馆", hour: 12)
        XCTAssertEqual(noon.record.categoryID, "ex.food.lunch")
        let morning = try await screenshot(backend, at: "测试面馆", hour: 8)
        XCTAssertEqual(morning.record.categoryID, "ex.food.breakfast", "3 笔是同一餐：在饭点归这个饭点的那一餐")
        let afternoon = try await screenshot(backend, at: "测试面馆", hour: 15)
        XCTAssertNil(afternoon.record.categoryID, "不在饭点不归")
    }

    func testDifferentMealsDependOnTheRule() async throws {
        let backend = try await makeBackend()
        try await importEntries(backend, [
            old("测试面馆", "食品酒水", "早餐", day: 1, hour: 8), old("测试面馆", "食品酒水", "午餐", day: 2, hour: 12),
            old("测试面馆", "食品酒水", "午餐", day: 3, hour: 12),
        ])
        let noon = try await screenshot(backend, at: "测试面馆", hour: 12)
        XCTAssertNil(noon.record.categoryID, "默认甲：早餐、午餐、午餐不一样，留待选")
        let sameCategory = try await decision(backend, noon, .sameCategory)
        XCTAssertNil(sameCategory)
        let anyMeal = try await decision(backend, noon, .anyMeal)
        XCTAssertEqual(anyMeal, "ex.food.lunch", "乙：都是三餐，在午饭时间归午餐")
        let evening = try await screenshot(backend, at: "测试面馆", hour: 19)
        let dinner = try await decision(backend, evening, .anyMeal)
        XCTAssertEqual(dinner, "ex.food.dinner")
        let afternoon = try await screenshot(backend, at: "测试面馆", hour: 15)
        let none = try await decision(backend, afternoon, .anyMeal)
        XCTAssertNil(none, "乙也是不在饭点不归")
    }

    func testMealsMixedWithOtherCategoriesStayPending() async throws {
        let backend = try await makeBackend()
        try await importEntries(backend, [
            old("测试便利店", "食品酒水", "午餐", day: 1, hour: 12), old("测试便利店", "食品酒水", "午餐", day: 2, hour: 12),
            old("测试便利店", day: 3),
        ])
        let noon = try await screenshot(backend, at: "测试便利店", hour: 12)
        XCTAssertNil(noon.record.categoryID)
        for rule in ImportedMealRule.allCases {
            let filed = try await decision(backend, noon, rule)
            XCTAssertNil(filed, "\(rule)：三餐混着别的分类，都留待选")
        }
    }

    // MARK: R08 旧账用过的分类进候选

    func testImportedCategoriesComeAfterTacitoPicks() async throws {
        let backend = try await makeBackend()
        let book = try await category(backend, "书")
        try await importEntries(backend, [old("测试杂货铺", day: 1)])
        let first = try await screenshot(backend, at: "测试杂货铺")
        try await backend.setCategory(recordID: first.id, categoryID: book.id)
        let next = try await screenshot(backend, at: "测试杂货铺")
        let suggestions = try await backend.categorySuggestions(recordID: next.id)
        XCTAssertEqual(Array(suggestions.categories.map(\.id).prefix(2)), [book.id, "ex.daily"], "Tacito 选过的在前，旧账用过的接在后面")
        XCTAssertEqual(suggestions.preferredID, book.id)
        XCTAssertTrue(suggestions.learnedIDs.contains("ex.daily"))
    }

    func testImportedCategoryAloneIsFirstAndPreselected() async throws {
        // 对照：没有旧账时，小词库从店名猜出书
        let control = try await makeBackend()
        let book = try await category(control, "书")
        let guess = try await screenshot(control, at: "测试书店")
        let guessed = try await control.categorySuggestions(recordID: guess.id)
        XCTAssertEqual(guessed.categories.first?.id, book.id)
        XCTAssertNil(guessed.preferredID)

        let backend = try await makeBackend()
        try await importEntries(backend, [old("测试书店", day: 1), old("测试书店", day: 2), old("测试书店", "其他杂项", "其他", day: 3)])
        let row = try await screenshot(backend, at: "测试书店")
        XCTAssertNil(row.record.categoryID, "最近 3 笔有分歧：不自动归")
        let suggestions = try await backend.categorySuggestions(recordID: row.id)
        let ids = suggestions.categories.map(\.id)
        let all = try await backend.categories()
        let other = try XCTUnwrap(all.first { $0.name == "其他" && $0.type == .expense && $0.parentID == nil }).id
        XCTAssertEqual(Array(ids.prefix(2)), [other, "ex.daily"], "旧账用过的，最近用的在前")
        XCTAssertEqual(suggestions.preferredID, other, "排第一：预先选好")
        XCTAssertFalse(ids.contains(book.id), "旧账用过就不出小词库猜的")
    }

    func testHiddenImportedCategoryIsNotSuggested() async throws {
        let backend = try await makeBackend()
        try await importEntries(backend, [old("测试杂货铺", day: 1)])
        try await backend.setCategoryHidden(id: "ex.daily", hidden: true)
        let row = try await screenshot(backend, at: "测试杂货铺")
        let suggestions = try await backend.categorySuggestions(recordID: row.id)
        XCTAssertFalse(suggestions.categories.contains { $0.id == "ex.daily" })
        XCTAssertNotEqual(suggestions.preferredID, "ex.daily")
    }

    func testImportedMealFollowsTheScreenshotTime() async throws {
        let backend = try await makeBackend()
        try await importEntries(backend, [old("测试面馆", "食品酒水", "午餐", day: 1, hour: 12)])
        let morning = try await screenshot(backend, at: "测试面馆", hour: 8)
        let early = try await backend.categorySuggestions(recordID: morning.id)
        XCTAssertEqual(early.categories.first?.id, "ex.food.breakfast", "旧账的午餐早上截图：换成早餐")
        XCTAssertEqual(early.preferredID, "ex.food.breakfast")
        let afternoon = try await screenshot(backend, at: "测试面馆", hour: 15)
        let late = try await backend.categorySuggestions(recordID: afternoon.id)
        XCTAssertEqual(late.categories.first?.id, "ex.food.lunch", "不在饭点保持原样")
    }

    // MARK: R05 归类以后

    func testAutoFiledFromImportedHistoryCanBeChanged() async throws {
        let backend = try await makeBackend()
        let book = try await category(backend, "书")
        try await importFile(backend, try qianwanFile())
        let row = try await screenshot(backend, at: "测试杂货铺")
        XCTAssertEqual(row.record.categoryID, "ex.daily")
        XCTAssertTrue(row.record.categoryAuto, "标成自动归类")
        let suggestions = try await backend.categorySuggestions(recordID: row.id)
        XCTAssertEqual(suggestions.autoCategory?.id, "ex.daily", "自动归的可以改：面板上有候选")

        try await backend.setCategory(recordID: row.id, categoryID: book.id)
        let changed = try await backend.recordDetail(id: row.id).row
        XCTAssertEqual(changed.record.categoryID, book.id)
        XCTAssertFalse(changed.record.categoryAuto)
        let learned = try await picks(backend, "expense|测试杂货铺")
        XCTAssertEqual(learned.first?.categoryID, book.id, "用户改了，这家店从此只看 Tacito")
        let next = try await screenshot(backend, at: "测试杂货铺")
        XCTAssertNil(next.record.categoryID)
    }

    func testNoExtraMergesOrPairsWithImportedRecords() async throws {
        let backend = try await makeBackend()
        // 旧账：同一家店三笔，最后一笔跟要截的图同一天、同金额；另有一笔转进微信零钱同金额的
        var entries = (1...2).map { old("测试杂货铺", day: $0) }
        var same = old("测试杂货铺", day: 3)
        same.time = date(day: 20, 15, 30)
        same.amountMinor = 1_100
        entries.append(same)
        entries.append(ForeignEntry(originalID: "t1", kind: .transfer, time: date(day: 20, 15, 30), amountMinor: 1_100, account: "测试储蓄卡", toAccount: "微信零钱"))
        try await importEntries(backend, entries)
        let before = try await backend.records(limit: 100)

        sequence = 0  // 截图金额是 10 + 1 = 11.00 元，跟旧账那笔一样
        let row = try await screenshot(backend, at: "测试杂货铺")
        XCTAssertEqual(row.record.amountMinor, 1_100)
        XCTAssertEqual(row.record.categoryID, "ex.daily", "照旧账归类")
        XCTAssertEqual(row.record.source, .screenshot, "记成新的一笔，不合进旧账")
        XCTAssertNil(row.record.transferGroupID, "不跟旧账的转账配成一对")
        XCTAssertNil(row.record.relatedRecordID, "不当退款、不配旧账")
        let after = try await backend.records(limit: 100)
        XCTAssertEqual(after.count, before.count + 1, "只多了这一笔")
        XCTAssertEqual(after.filter { $0.record.source == .imported }, before, "旧账原样不变")
        let pending = try await backend.pendingCount()
        XCTAssertEqual(pending, 0, "也不问是不是同一笔")
    }
}
