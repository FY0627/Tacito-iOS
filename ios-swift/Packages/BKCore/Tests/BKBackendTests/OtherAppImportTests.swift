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
        let ledger = ForeignLedger(app: .qianwan, entries: [expense("1", 100, "测试账户", "测试大类"), transfer("2", 100, from: "测试账户", to: "现金")],
                                   accounts: [ForeignAccount(name: "测试账户", cardType: nil, flows: [ForeignAccount.Flow(time: day(1), amountMinor: 5_000)])])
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
        let openings = try await backend.database.read { try $0.scalarInt("SELECT COUNT(*) FROM opening_balances", []) }
        XCTAssertEqual(openings, 0, "导入时存的余额也撤回了（import-balance R03）")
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

    // MARK: 导入时存余额（计划 import-balance）

    /// 能往后拨的时间：导入、整理、再记一笔各在不同的时刻
    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Date
        init(_ value: Date) { self.value = value }
        var now: Date {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    func makeBackend(_ clock: Clock) throws -> LedgerBackend {
        try LedgerBackend.inMemory(calendar: ParserSampleTests.calendar, clock: { clock.now })
    }

    /// 千万记账的一个账户：每笔流水（第几天、带正负的金额，nil 是认不出的）
    func qianwan(_ name: String, type: CardType? = nil, flows: [(Int, Int64?)]) -> ForeignAccount {
        ForeignAccount(name: name, cardType: type, flows: flows.map { ForeignAccount.Flow(time: day($0.0), amountMinor: $0.1) })
    }

    /// 甲：期初 100（余额变更，不导），2 日收入 20
    var jia: ForeignLedger {
        ForeignLedger(app: .qianwan, entries: [income("1", 2_000, "甲", "职业收入", "工资", day: 2)], accounts: [qianwan("甲", flows: [(1, 10_000), (2, 2_000)])])
    }

    func tidy(_ backend: LedgerBackend, _ name: String, balance: Int64?) async throws {
        let account = try await account(backend, name)
        try await backend.tidyImportedAccount(id: account.id, ImportedAccountTidy(name: name, cardType: account.cardType, last4: "", balanceMinor: balance))
    }

    func testReceiptBalanceAgreesWithWalletAndDistinguishesUnknownFromZero() async throws {
        let backend = try makeBackend(Clock(day(20)))
        _ = try await backend.importOtherApp(jia, currency: .cny)
        let id = try await account(backend, "甲").id
        let original = try await backend.receiptBalance(accountID: id)
        let wallet = try await backend.balanceSummaries()[id]?.display
        XCTAssertEqual(original, wallet)
        XCTAssertEqual(original?.ledgerDerivedMinor, 12_000)
        try await backend.setOpeningBalance(accountID: id, amountMinor: nil)
        let missing = try await backend.receiptBalance(accountID: id)
        XCTAssertNil(missing?.ledgerDerivedMinor)
        try await backend.setOpeningBalance(accountID: id, amountMinor: 0)
        let zero = try await backend.receiptBalance(accountID: id)
        XCTAssertEqual(zero?.ledgerDerivedMinor, 0)
    }

    /// R03 验收 1：不开整理页就是千万记账的数；整理时没改的不动它；之后记的一笔照常加减
    func testBalanceIsSavedWhenImported() async throws {
        let clock = Clock(day(20))
        let backend = try makeBackend(clock)
        let summary = try await backend.importOtherApp(jia, currency: .cny)
        XCTAssertEqual(summary.newAccounts.first?.balanceMinor, 12_000)
        let imported = try await balance(backend, "甲")
        XCTAssertEqual(imported, 12_000, "直接退出、跳过整理页也在")

        clock.now = day(21)
        try await tidy(backend, "甲", balance: nil)
        let tidied = try await balance(backend, "甲")
        XCTAssertEqual(tidied, 12_000, "整理页没改余额：不另写")

        clock.now = day(22)
        let id = try await account(backend, "甲").id
        try await backend.addRecord(ManualEntry(type: .expense, accountID: id, amountMinor: 500, currency: .cny, time: day(22)))
        let spent = try await balance(backend, "甲")
        XCTAssertEqual(spent, 11_500)
    }

    /// R02、R03 验收 2：合计 0 存 0、负数存负数；认不出的一笔、钱迹的账户不存，同一次导入的别的账户照样存
    func testOnlyTheTwoUnknownCasesStayEmpty() async throws {
        let backend = try makeBackend(Clock(day(20)))
        let ledger = ForeignLedger(app: .qianwan, entries: [
            expense("1", 3_000, "乙", "食品酒水", day: 2),
            expense("2", 100, "丙", "食品酒水", day: 3),
            expense("3", 100, "戊", "食品酒水", day: 3),
        ], accounts: [
            qianwan("乙", flows: [(1, 3_000), (2, -3_000)]),
            qianwan("丙", type: .credit, flows: [(1, -4_900), (3, -100)]),
            qianwan("戊", flows: [(1, 1_000), (2, nil), (3, -100)]),
        ])
        let summary = try await backend.importOtherApp(ledger, currency: .cny)
        let saved = Dictionary(uniqueKeysWithValues: summary.newAccounts.map { ($0.name, $0.balanceMinor) })
        let expected: [String: Int64?] = ["乙": 0, "丙": -5_000, "戊": nil]
        XCTAssertEqual(saved, expected)
        let zero = try await balance(backend, "乙")
        XCTAssertEqual(zero, 0)
        let debt = try await balance(backend, "丙")
        XCTAssertEqual(debt, -5_000)
        let unknown = try await account(backend, "戊")
        XCTAssertLessThan(try XCTUnwrap(unknown.openingBalance(.cny)).at, day(20), "没存校准余额：照旧从这份账最早一笔前起算")

        let qianji = ForeignLedger(app: .qianji, entries: [expense("1", 100, "丁", "三餐", day: 3)])
        let other = try await backend.importOtherApp(qianji, currency: .cny)
        XCTAssertEqual(other.newAccounts.map(\.name), ["丁"])
        XCTAssertNil(other.newAccounts.first?.balanceMinor, "钱迹没有期初余额")
        let ding = try await account(backend, "丁")
        XCTAssertLessThan(try XCTUnwrap(ding.openingBalance(.cny)).at, day(20))
    }

    /// R03 验收 3：手填过的，重复导入不覆盖
    func testReimportKeepsTheBalanceFilledByHand() async throws {
        let clock = Clock(day(20))
        let backend = try makeBackend(clock)
        _ = try await backend.importOtherApp(jia, currency: .cny)
        clock.now = day(21)
        try await tidy(backend, "甲", balance: 9_999)
        clock.now = day(22)
        let again = try await backend.importOtherApp(jia, currency: .cny)
        XCTAssertTrue(again.newAccounts.isEmpty)
        let kept = try await balance(backend, "甲")
        XCTAssertEqual(kept, 9_999)
    }

    /// R03 验收 4：比导入晚的一笔只减一次
    func testRecordLaterThanTheImportCountsOnce() async throws {
        let backend = try makeBackend(Clock(day(20)))
        let ledger = ForeignLedger(app: .qianwan, entries: [expense("1", 700, "甲", "食品酒水", day: 25)], accounts: [qianwan("甲", flows: [(1, 10_000), (25, -700)])])
        let summary = try await backend.importOtherApp(ledger, currency: .cny)
        XCTAssertEqual(summary.newAccounts.first?.balanceMinor, 10_000, "导入那一刻还没到 25 日")
        let after = try await balance(backend, "甲")
        XCTAssertEqual(after, 9_300)
    }

    /// R03 验收 5：没导的（余额变更、配不上的转账、开始用 Tacito 以后没勾的）照样算进余额
    func testRowsNotImportedStillCountInTheBalance() async throws {
        let backend = try makeBackend(Clock(day(20)))
        let full = ForeignLedger(app: .qianwan, entries: [
            income("1", 2_000, "甲", "职业收入", "工资", day: 2),
            expense("3", 800, "甲", "食品酒水", day: 4),
        ], accounts: [qianwan("甲", flows: [(1, 10_000), (2, 2_000), (3, -3_000), (4, -800)])])
        let preview = OtherAppPreview(ledger: full, summary: OtherAppImportSummary(app: .qianwan, imported: 0, alreadyImported: 0, skipped: [], newAccounts: [], newCategories: 0),
                                      startedAt: day(3), later: [LaterEntry(id: 1, entry: full.entries[1])])
        _ = try await backend.importOtherApp(preview.ledgerToImport(checked: []), currency: .cny)
        let rows = try await backend.records(limit: 10).count
        XCTAssertEqual(rows, 1, "4 日那笔没勾")
        let saved = try await balance(backend, "甲")
        XCTAssertEqual(saved, 8_200, "千万记账显示的数")
    }

    /// R03 验收 6：撤销后再导、导出再导入，金额和笔数都对
    func testUndoAndBackupKeepTheSavedBalance() async throws {
        let backend = try makeBackend(Clock(day(20)))
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: copy) }
        try await backend.saveDatabaseCopy(to: copy)
        _ = try await backend.importOtherApp(jia, currency: .cny)
        _ = try await backend.importDatabase(at: copy, mode: .replace, keepFaceImage: { _ in true })
        let none = try await backend.accounts()
        XCTAssertTrue(none.isEmpty)
        _ = try await backend.importOtherApp(jia, currency: .cny)
        let again = try await balance(backend, "甲")
        XCTAssertEqual(again, 12_000)

        let zip = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: zip) }
        _ = try await backend.exportData(to: zip)
        let target = try makeBackend(Clock(day(23)))
        _ = try await target.importBackup(archive: try Data(contentsOf: zip), mode: .replace, keepFaceImage: { _ in true })
        let restored = try await balance(target, "甲")
        XCTAssertEqual(restored, 12_000)
        let count = try await target.records(limit: 10).count
        XCTAssertEqual(count, 1)
    }

    /// R04：整理页存了的显示现在的余额，没存的空着；后来填了就有
    func testTidyPageShowsTheSavedBalance() async throws {
        let clock = Clock(day(20))
        let backend = try makeBackend(clock)
        _ = try await backend.importOtherApp(jia, currency: .cny)
        _ = try await backend.importOtherApp(ForeignLedger(app: .qianji, entries: [expense("1", 100, "丁", "三餐", day: 3)]), currency: .cny)
        func shown(_ name: String) async throws -> Int64? {
            let account = try await account(backend, name)
            return ImportedAccount.savedBalance(of: account, balances: try await backend.balanceSummaries()[account.id])
        }
        let jia = try await shown("甲")
        XCTAssertEqual(jia, 12_000)
        let ding = try await shown("丁")
        XCTAssertNil(ding, "钱迹的：卡上是导入流水的合计（-100），不当余额显示")

        clock.now = day(21)
        let id = try await account(backend, "甲").id
        try await backend.addRecord(ManualEntry(type: .expense, accountID: id, amountMinor: 500, currency: .cny, time: day(21)))
        let spent = try await shown("甲")
        XCTAssertEqual(spent, 11_500, "再打开读最新的，不是导入时的数")
        try await tidy(backend, "丁", balance: 3_000)
        let filled = try await shown("丁")
        XCTAssertEqual(filled, 3_000)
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

extension OtherAppImportTests {
    func testRecoveredBalancesRespectCalibration() async throws {
        let backend = try makeBackend(Clock(day(20)))
        let file = ForeignLedger(app: .qianwan, entries: [
            income("1", 2000, "甲", "职业收入", day: 2), expense("2", 500, "甲", "其他", day: 21),
            income("3", 2000, "乙", "职业收入", day: 2), expense("4", 300, "乙", "其他", day: 21)
        ], accounts: [qianwan("甲", flows: [(1, 10000), (2, 2000), (21, -500)]), qianwan("乙", flows: [(2, 2000), (21, -300)])])
        _ = try await backend.importOtherApp(file, currency: .cny)
        try await backend.deleteAccount(id: try await account(backend, "甲").id)
        for row in try await backend.records() { try await backend.deleteRecord(id: row.record.id) }
        let b = try await account(backend, "乙")
        try await backend.setOpeningBalance(accountID: b.id, amountMinor: 8000)
        let preview = try await backend.previewOtherApp(file, currency: .cny)
        let summary = try await backend.importSelection(preview, checked: [], recovering: preview.selectableRecovery, currency: .cny)
        XCTAssertEqual(summary.recovered, 4)
        XCTAssertEqual(summary.newAccounts.map(\.balanceMinor), [12000])
        let aTotal = try await balance(backend, "甲")
        let bTotal = try await balance(backend, "乙")
        XCTAssertEqual(aTotal, 11500)
        XCTAssertEqual(bTotal, 7700)
        let stats = try await backend.stats(from: nil, to: nil)
        XCTAssertEqual(stats.currencies.first?.incomeMinor, 4000)
        XCTAssertEqual(stats.currencies.first?.expenseMinor, 800)
    }
}
