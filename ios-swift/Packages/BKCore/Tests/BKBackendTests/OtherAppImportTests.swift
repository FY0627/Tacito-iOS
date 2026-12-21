import Foundation
import XCTest
@testable import BKBackend
import BKDatabase
import BKModel

/// 搬旧账 R03：读出来的账写进账本。账户名、商户、金额、编号都是编的
final class OtherAppImportTests: XCTestCase {
    func makeBackend() throws -> LedgerBackend {
        try LedgerBackend.inMemory(calendar: ParserSampleTests.calendar, clock: { ParserSampleTests.reference })
    }

    /// 2026 年 10 月某天某时（上海时间）
    func day(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        ParserSampleTests.calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute))!
    }

    func expense(_ id: String?, _ amount: Int64, _ account: String, _ group: String, _ name: String = "", day d: Int = 1, merchant: String? = nil) -> ForeignEntry {
        ForeignEntry(originalID: id, kind: .expense, time: day(d), amountMinor: amount, account: account, group: group, name: name, merchant: merchant)
    }

    func income(_ id: String?, _ amount: Int64, _ account: String, _ group: String, _ name: String = "", day d: Int = 1) -> ForeignEntry {
        ForeignEntry(originalID: id, kind: .income, time: day(d), amountMinor: amount, account: account, group: group, name: name)
    }

    func transfer(_ id: String?, _ amount: Int64, from: String, to: String, fee: Int64? = nil, day d: Int = 1) -> ForeignEntry {
        ForeignEntry(originalID: id, kind: .transfer, time: day(d), amountMinor: amount, account: from, toAccount: to, feeMinor: fee)
    }

    func account(_ backend: LedgerBackend, _ name: String) async throws -> Account {
        let all = try await backend.accounts()
        return try XCTUnwrap(all.first { $0.name == name }, name)
    }

    func balance(_ backend: LedgerBackend, _ name: String) async throws -> Int64? {
        let id = try await account(backend, name).id
        return try await backend.balanceSummaries()[id]?.items.first?.ledgerDerivedMinor
    }

    func category(_ backend: LedgerBackend, of record: RecordRow) async throws -> String {
        let all = try await backend.categories()
        guard let category = all.first(where: { $0.id == record.record.categoryID }) else { return "" }
        guard let parent = all.first(where: { $0.id == category.parentID }) else { return category.name }
        return parent.name + "›" + category.name
    }

    // MARK: 类型、金额、余额、统计

    func testTypesBalancesAndStats() async throws {
        let backend = try makeBackend()
        let ledger = ForeignLedger(app: .qianwan, entries: [
            expense("1", 2_500, "现金", "食品酒水", "早餐", merchant: " 测试包子铺 "),
            income("2", 800_000, "测试储蓄卡", "职业收入", "工资"),
            transfer("3", 50_000, from: "测试储蓄卡", to: "测试信用卡", fee: 200),
            transfer("5", 10_000, from: "测试储蓄卡", to: "微信"),
        ], accounts: [ForeignAccount(name: "测试信用卡", cardType: .credit)])
        let summary = try await backend.importOtherApp(ledger, currency: .cny)
        XCTAssertEqual(summary.imported, 4)
        XCTAssertEqual(summary.alreadyImported, 0)
        XCTAssertEqual(summary.newAccounts.count, 4)

        let cash = try await balance(backend, "现金")
        XCTAssertEqual(cash, -2_500)
        let debit = try await balance(backend, "测试储蓄卡")
        XCTAssertEqual(debit, 800_000 - 50_000 - 200 - 10_000, "转出的、手续费都从转出那边扣")
        let credit = try await balance(backend, "测试信用卡")
        XCTAssertEqual(credit, 50_000, "转入那边收到原金额")
        let wechat = try await balance(backend, "微信")
        XCTAssertEqual(wechat, 10_000)

        let rows = try await backend.records(limit: 50)
        XCTAssertEqual(rows.count, 7, "收支各一条，两笔转帐各两条，手续费一条")
        XCTAssertTrue(rows.allSatisfy { $0.record.source == .imported })
        let repayment = rows.filter { $0.record.kind == .repayment }
        XCTAssertEqual(repayment.count, 2, "转进信用卡算还款")
        XCTAssertNotNil(repayment[0].record.transferGroupID)
        XCTAssertEqual(repayment[0].record.transferGroupID, repayment[1].record.transferGroupID)
        XCTAssertEqual(repayment.first { $0.record.direction == .outflow }?.feeMinor, 200, "手续费挂在转出那笔上")
        let own = rows.filter { $0.record.kind == .transferOut || $0.record.kind == .transferIn }
        XCTAssertEqual(own.count, 2)
        XCTAssertTrue(own.allSatisfy { $0.record.entryType == .transfer && $0.record.categoryID == nil }, "转帐不存分类")
        let breakfast = try XCTUnwrap(rows.first { $0.record.kind == .purchase })
        XCTAssertEqual(breakfast.record.counterparty, "测试包子铺", "商家写进交易对方")
        XCTAssertEqual(breakfast.record.transactionTime?.minute, 0)
        XCTAssertEqual(breakfast.record.receivedAt, day(1))

        let stats = try await backend.stats(from: nil, to: nil)
        let cny = try XCTUnwrap(stats.currencies.first { $0.currency == .cny })
        XCTAssertEqual(cny.expenseMinor, 2_500 + 200, "早餐和手续费是支出")
        XCTAssertEqual(cny.incomeMinor, 800_000)
        XCTAssertEqual(cny.transferMinor, 50_000 + 10_000, "转帐只算转出那边，不算收支")
        XCTAssertEqual(cny.expenseCategories.map(\.name).sorted(), ["手续费", "饮食"])
    }

    func testNoteTagsAndCurrency() async throws {
        let backend = try makeBackend()
        var entry = expense("1", 1_000, "现金", "其他杂项", "其他")
        entry.note = "  打印 "
        entry.tags = ["出差", " ", "项目甲"]
        entry.currency = .hkd
        _ = try await backend.importOtherApp(ForeignLedger(app: .qianwan, entries: [entry]), currency: .cny)
        let listed = try await backend.records(limit: 5)
        let row = try XCTUnwrap(listed.first)
        XCTAssertEqual(row.record.note, "打印·出差·项目甲")
        XCTAssertEqual(row.record.currency, .hkd)
        let cash = try await account(backend, "现金")
        XCTAssertEqual(cash.currency, .hkd, "新建的账户用它的账用的币种")
    }

    func testAccountHoldsTheCurrenciesItUses() async throws {
        let backend = try makeBackend()
        var hkd = expense("1", 1_000, "现金", "其他杂项", "其他", day: 3)
        hkd.currency = .hkd
        let cny = [expense("2", 500, "现金", "其他杂项", "其他", day: 1), expense("3", 300, "现金", "其他杂项", "其他", day: 2)]
        _ = try await backend.importOtherApp(ForeignLedger(app: .qianji, entries: [hkd] + cny), currency: .cny)
        let cash = try await account(backend, "现金")
        XCTAssertEqual(cash.currencies, [.cny, .hkd], "用得多的当主币种，别的当其他币种")
        let items = try await backend.balanceSummaries()[cash.id]?.items ?? []
        XCTAssertEqual(items.map(\.ledgerDerivedMinor), [-800, -1_000], "每个币种各算各的")
    }

    // MARK: 账户

    func testAccountsByNameAndType() async throws {
        let backend = try makeBackend()
        let existing = try await backend.addAccount(.pocket(name: "现金", type: .cash, currency: .cny, paletteID: "lime", openingBalanceMinor: 30_000))
        let names = ["现金", "微信零钱", "支付宝", "招商银行信用卡", "测试储蓄卡0001", "测试信用卡0002", ""]
        let entries = names.enumerated().map { index, name in expense(String(index), 100, name, "其他杂项", "其他") }
        let summary = try await backend.importOtherApp(
            ForeignLedger(app: .qianwan, entries: entries, accounts: [
                ForeignAccount(name: "测试信用卡0002", cardType: .credit), ForeignAccount(name: "测试储蓄卡0001", cardType: .debit),
            ]),
            currency: .cny
        )
        XCTAssertEqual(summary.newAccounts.count, 6, "现金已经有了，记到它上面")
        XCTAssertFalse(summary.newAccounts.contains { $0.id == existing.id })
        let cash = try await balance(backend, "现金")
        XCTAssertEqual(cash, 30_000, "Tacito 里已有的账户：余额从用户填的那一刻算，以前的旧账不改它")

        let wechat = try await account(backend, "微信零钱")
        XCTAssertEqual(wechat.cardType, .wallet)
        XCTAssertEqual(wechat.bankID, "wechatpay")
        let alipay = try await account(backend, "支付宝")
        XCTAssertEqual(alipay.cardType, .wallet)
        XCTAssertEqual(alipay.bankID, "alipay")
        let cmb = try await account(backend, "招商银行信用卡")
        XCTAssertEqual(cmb.cardType, .credit)
        XCTAssertEqual(cmb.bankID, "cmb")
        XCTAssertEqual(cmb.bankName, "招商银行")
        XCTAssertEqual(cmb.last4, Account.placeholderLast4, "尾号导完在「整理账户」里填")
        let debit = try await account(backend, "测试储蓄卡0001")
        XCTAssertEqual(debit.cardType, .debit)
        XCTAssertNil(debit.bankID)
        XCTAssertEqual(debit.displayTitle, "测试储蓄卡0001", "名字不改")
        let credit = try await account(backend, "测试信用卡0002")
        XCTAssertEqual(credit.cardType, .credit)
        let unselected = try await account(backend, "未选账户")
        XCTAssertEqual(unselected.cardType, .other)
        let imported = try await balance(backend, "测试储蓄卡0001")
        XCTAssertEqual(imported, -100, "新建的账户从 0 起算，先是导入流水的合计")
    }

    func testGuessFromName() {
        XCTAssertEqual(ImportAccountResolver.guess("余额宝", hint: nil).cardType, .wallet)
        XCTAssertEqual(ImportAccountResolver.guess("现金钱包", hint: nil).cardType, .cash)
        XCTAssertEqual(ImportAccountResolver.guess("交通银行储蓄卡", hint: nil).bankID, "bocom")
        XCTAssertEqual(ImportAccountResolver.guess("测试信用卡", hint: nil).cardType, .credit)
        XCTAssertEqual(ImportAccountResolver.guess("测试账户", hint: nil).cardType, .debit)
        XCTAssertEqual(ImportAccountResolver.guess("测试账户", hint: .credit).cardType, .credit, "旧 App 写明的类型优先")
    }

    // MARK: 分类（问题 12）

    func testQianwanCategoriesFollowTheTable() async throws {
        let backend = try makeBackend()
        let entries = [
            expense("1", 100, "现金", "食品酒水", "早餐"),
            expense("2", 100, "现金", "食品酒水", "咖啡"),
            expense("3", 100, "现金", "日常消费", "日用品"),
            expense("4", 100, "现金", "休闲娱乐", "运动"),
            expense("5", 100, "现金", "金融理财", "彩票"),
            expense("6", 100, "现金", "测试大类"),
            expense("7", 100, "现金", "", ""),
            income("8", 100, "现金", "职业收入", "奖金"),
            income("9", 100, "现金", "职业收入", "加班"),
            income("10", 100, "现金", "其他收入", "股票"),
            income("11", 100, "现金", "其他收入", "红包"),
            income("12", 100, "现金", "其他收入", "退款"),
            expense("13", 100, "现金", "食品酒水", "咖啡"),
        ]
        let before = try await backend.categories().count
        let summary = try await backend.importOtherApp(ForeignLedger(app: .qianwan, entries: entries), currency: .cny)
        let after = try await backend.categories().count
        XCTAssertEqual(summary.newCategories, 7, "咖啡、金融理财›彩票、测试大类、加班、股票、退款；第二笔咖啡用第一笔建的")
        XCTAssertEqual(after - before, 7)

        let expected = [
            "饮食›早餐", "饮食›咖啡", "日用品", "娱乐›运动", "金融理财›彩票", "测试大类", "", "奖金", "工资›加班", "利息理财›股票", "红包和转来的钱",
            "其他›退款", "饮食›咖啡",
        ]
        let got = try await categoriesInOrder(backend, ids: entries.compactMap(\.originalID), app: .qianwan)
        XCTAssertEqual(got, expected)
    }

    func testQianjiCategoriesFollowTheTable() async throws {
        let backend = try makeBackend()
        let entries = [
            expense("a", 100, "现金", "三餐"),
            expense("b", 100, "现金", "三餐", "午餐"),
            expense("c", 100, "现金", "交通"),
            expense("d", 100, "现金", "交通", "地铁"),
            expense("e", 100, "现金", "话费网费"),
            expense("f", 100, "现金", "其它"),
            expense("g", 100, "现金", "宠物"),
            income("h", 100, "现金", "其它"),
            income("i", 100, "现金", "收红包"),
            income("j", 100, "现金", "工资"),
        ]
        _ = try await backend.importOtherApp(ForeignLedger(app: .qianji, entries: entries), currency: .cny)
        let expected = ["饮食›三餐", "饮食›午餐", "交通", "交通›地铁", "居住›话费网费", "其他", "宠物", "其他", "红包和转来的钱›收红包", "工资"]
        let got = try await categoriesInOrder(backend, ids: entries.compactMap(\.originalID), app: .qianji)
        XCTAssertEqual(got, expected)
    }

    func testHiddenCategoryIsUsedAsIs() async throws {
        let backend = try makeBackend()
        try await backend.setCategoryHidden(id: "ex.medical", hidden: true)
        _ = try await backend.importOtherApp(ForeignLedger(app: .qianji, entries: [expense("1", 100, "现金", "医疗")]), currency: .cny)
        let listed = try await backend.records(limit: 5)
        let row = try XCTUnwrap(listed.first)
        XCTAssertEqual(row.record.categoryID, "ex.medical")
        let categories = try await backend.categories()
        let medical = try XCTUnwrap(categories.first { $0.id == "ex.medical" })
        XCTAssertTrue(medical.hidden, "不改用户的隐藏")
    }

    /// 按原编号的顺序列出每笔的分类
    func categoriesInOrder(_ backend: LedgerBackend, ids: [String], app: OtherApp) async throws -> [String] {
        let rows = try await backend.records(limit: 100)
        let fingerprints = try await backend.database.read { db in
            try db.query("SELECT id, fingerprint FROM ingests", []) { ($0.string(0), $0.string(1)) }
        }
        let byFingerprint = Dictionary(uniqueKeysWithValues: fingerprints.map { ($0.1, $0.0) })
        var result: [String] = []
        for id in ids {
            let ingest = try XCTUnwrap(byFingerprint[OtherAppImport.fingerprint(app: app, originalID: id)], id)
            let row = try XCTUnwrap(rows.first { $0.record.ingestID == ingest && $0.record.partIndex == 0 }, id)
            result.append(try await category(backend, of: row))
        }
        return result
    }

    // MARK: 导不了的

    func testSkippedRowsAreListed() async throws {
        let backend = try makeBackend()
        let ledger = ForeignLedger(app: .qianwan, entries: [
            expense("1", 100, "现金", "其他杂项", "其他"),
            transfer("2", 100, from: "现金", to: "现金"),
            transfer("3", 100, from: "现金", to: ""),
            expense("4", 0, "现金", "其他杂项", "其他"),
        ], skipped: [
            ForeignSkip(time: day(2), type: "余额变更", account: "现金", amountMinor: 5_000),
            ForeignSkip(time: day(3), type: "借入", account: "微信", amountMinor: 20_000),
        ])
        let summary = try await backend.importOtherApp(ledger, currency: .cny)
        XCTAssertEqual(summary.imported, 1)
        XCTAssertEqual(summary.skipped.map(\.type), ["余额变更", "借入", "转账", "转账", "支出"])
        let accounts = try await backend.accounts()
        XCTAssertEqual(accounts.map(\.name), ["现金"], "导不了的那几笔用到的账户不建")
    }

    // MARK: 记编号（问题 13）

    func testReimportSkipsWhatWasImported() async throws {
        let backend = try makeBackend()
        let first = [expense("1", 100, "现金", "三餐"), transfer("2", 300, from: "现金", to: "微信"), expense("3", 500, "微信", "三餐")]
        let once = try await backend.importOtherApp(ForeignLedger(app: .qianji, entries: first), currency: .cny)
        XCTAssertEqual(once.imported, 3)

        let again = try await backend.importOtherApp(ForeignLedger(app: .qianji, entries: first), currency: .cny)
        XCTAssertEqual(again.imported, 0, "同一个文件：都导入过了")
        XCTAssertEqual(again.alreadyImported, 3)
        XCTAssertTrue(again.newAccounts.isEmpty)
        XCTAssertEqual(again.newCategories, 0)

        let later = first + [expense("4", 700, "现金", "三餐"), expense("5", 900, "支付宝", "三餐")]
        let more = try await backend.importOtherApp(ForeignLedger(app: .qianji, entries: later), currency: .cny)
        XCTAssertEqual(more.imported, 2, "后来导出的一份只进新的")
        XCTAssertEqual(more.alreadyImported, 3)
        XCTAssertEqual(more.newAccounts.count, 1, "支付宝是新的；现金、微信用上次建的")
        let count = try await backend.records(limit: 50).count
        XCTAssertEqual(count, 6)

        let otherApp = try await backend.importOtherApp(ForeignLedger(app: .qianwan, entries: [expense("1", 100, "现金", "其他杂项", "其他")]), currency: .cny)
        XCTAssertEqual(otherApp.imported, 1, "别家的同一个编号是另一笔")
    }

    func testRowsWithoutIDAndRepeatsInOneFile() async throws {
        let backend = try makeBackend()
        let entries = [expense(nil, 100, "现金", "三餐"), expense("1", 200, "现金", "三餐"), expense("1", 200, "现金", "三餐")]
        let once = try await backend.importOtherApp(ForeignLedger(app: .qianji, entries: entries), currency: .cny)
        XCTAssertEqual(once.imported, 2)
        XCTAssertEqual(once.alreadyImported, 1, "同一个文件里编号重复的只进一笔")
        let again = try await backend.importOtherApp(ForeignLedger(app: .qianji, entries: entries), currency: .cny)
        XCTAssertEqual(again.imported, 1, "没有编号的认不出导没导过，每次都进")
    }

    // MARK: 出错、撤销

    func testFailureLeavesLedgerUntouched() async throws {
        let backend = try makeBackend()
        struct Stop: Error {}
        let ledger = ForeignLedger(app: .qianwan, entries: [expense("1", 100, "测试账户", "测试大类"), transfer("2", 100, from: "测试账户", to: "现金")])
        let categories = try await backend.categories().count
        do {
            try await backend.database.write { db in
                _ = try OtherAppImport.run(db, ledger: ledger, currency: .cny, now: ParserSampleTests.reference, calendar: ParserSampleTests.calendar, newID: { UUID().uuidString })
                throw Stop()
            }
            XCTFail("应该出错")
        } catch is Stop {}
        let records = try await backend.records(limit: 10).count
        XCTAssertEqual(records, 0)
        let accounts = try await backend.accounts().count
        XCTAssertEqual(accounts, 0)
        let after = try await backend.categories().count
        XCTAssertEqual(after, categories)
        let summary = try await backend.importOtherApp(ledger, currency: .cny)
        XCTAssertEqual(summary.imported, 2, "没记下编号：再导照样进")
    }

    func testUndoRestoresAndAllowsImportingAgain() async throws {
        let backend = try makeBackend()
        _ = try await backend.addAccount(.pocket(name: "测试钱包", type: .wallet, currency: .cny, paletteID: "ocean"))
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: copy) }
        try await backend.saveDatabaseCopy(to: copy)
        let ledger = ForeignLedger(app: .qianji, entries: [expense("1", 100, "现金", "宠物"), transfer("2", 300, from: "现金", to: "测试钱包")])
        _ = try await backend.importOtherApp(ledger, currency: .cny)

        _ = try await backend.importDatabase(at: copy, mode: .replace, keepFaceImage: { _ in true })
        let records = try await backend.records(limit: 10).count
        XCTAssertEqual(records, 0)
        let names = try await backend.accounts().map(\.name)
        XCTAssertEqual(names, ["测试钱包"])
        let pet = try await backend.categories().contains { $0.name == "宠物" }
        XCTAssertFalse(pet)

        let again = try await backend.importOtherApp(ledger, currency: .cny)
        XCTAssertEqual(again.imported, 2, "撤销以后能重新导")
    }

    // MARK: 只给人看

    func testNewMessageIsNotMergedIntoImportedRecord() async throws {
        let backend = try makeBackend()
        let card = try await backend.addAccount(AccountDraft(name: "", bankID: "boc", bankName: "中国银行", last4: "8810", cardType: .credit, currency: .cny, paletteID: "ocean"))
        var entry = expense("1", 3_100, card.name, "食品酒水", "早餐", merchant: "测试早餐")
        entry.time = day(20, 12, 1)
        let summary = try await backend.importOtherApp(ForeignLedger(app: .qianwan, entries: [entry]), currency: .cny)
        XCTAssertTrue(summary.newAccounts.isEmpty, "名字一样，记到已有的卡上")

        // 短信没写时间：只看金额、账户、收到的时间，手动记的一笔这样会问是不是同一笔
        let text = "您尾号8810的信用卡消费人民币31.00元，商户：测试早餐。【中国银行】"
        let result = try await backend.ingest(IngestRequest(text: text, source: .sms, receivedAt: day(20, 12, 1)))
        let item = try XCTUnwrap(result.items.first)
        let recordID = try XCTUnwrap(item.recordID)
        let rows = try await backend.records(limit: 10)
        XCTAssertEqual(rows.count, 2, "短信记成新的一笔")
        XCTAssertEqual(rows.first { $0.id == recordID }?.record.source, .sms)
        let pending = try await backend.pendingCount()
        XCTAssertEqual(pending, 0, "也不问是不是同一笔")
    }

    func testImportedCategoriesAreNotLearned() async throws {
        let backend = try makeBackend()
        _ = try await backend.addAccount(AccountDraft(name: "测试信用卡", bankID: "boc", bankName: "中国银行", last4: "8810", cardType: .credit, currency: .cny, paletteID: "ocean"))
        let entry = expense("1", 1_200, "测试信用卡", "食品酒水", "午餐", merchant: "测试外卖")
        _ = try await backend.importOtherApp(ForeignLedger(app: .qianwan, entries: [entry]), currency: .cny)
        let listed = try await backend.records(limit: 5)
        let imported = try XCTUnwrap(listed.first)
        try await backend.setCategory(recordID: imported.id, categoryID: "ex.food.dinner")

        func spend(_ minute: Int, at merchant: String) async throws -> String {
            let text = "您尾号8810的信用卡10月21日12:\(String(format: "%02d", minute))消费人民币\(10 + minute).00元，商户：\(merchant)。【中国银行】"
            let result = try await backend.ingest(IngestRequest(text: text, source: .sms, receivedAt: day(21, 12, minute)))
            return try XCTUnwrap(result.items.first?.recordID)
        }
        let next = try await spend(1, at: "测试外卖")
        let learned = try await backend.database.read { db in try MerchantCategoryDAO.picks(db, merchant: "expense|测试外卖") }
        XCTAssertTrue(learned.isEmpty, "导入的、导入后在 Tacito 里改的分类都不学")
        // 旧账用过的分类进候选（imported-merchant-category R08）：改成的晚餐在午饭时间换成午餐
        let suggestions = try await backend.categorySuggestions(recordID: next)
        XCTAssertEqual(suggestions.preferredID, "ex.food.lunch")

        // 对照：短信记的一笔选了分类，同一家再来就预先选好
        let picked = try await spend(2, at: "测试面馆")
        try await backend.setCategory(recordID: picked, categoryID: "ex.food.dinner")
        let control = try await backend.categorySuggestions(recordID: try await spend(3, at: "测试面馆"))
        XCTAssertEqual(control.preferredID, "ex.food.dinner")
    }
}
