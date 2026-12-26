import Foundation
import XCTest
@testable import BKBackend
import BKDatabase
import BKModel

/// 校准余额时差额记成「没记上」（计划 balance-gap）。账户、商户、金额都是编的。
final class BalanceGapTests: XCTestCase {
    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var current: Date
        init(_ date: Date) { current = date }
        var now: Date {
            get { lock.withLock { current } }
            set { lock.withLock { current = newValue } }
        }
    }

    var calendar: Calendar { ParserSampleTests.calendar }

    /// 2026 年某月某日中午
    func day(_ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: month == 1 ? 2027 : 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    /// 微信钱包 12-01 校准为 600，12-10 花了 65，账上 535；现在是 12-26
    struct Ledger {
        let backend: LedgerBackend
        let clock: Clock
        let wallet: Account
    }

    func makeLedger() async throws -> Ledger {
        let clock = Clock(day(12, 1))
        let backend = LedgerBackend(database: try Database.inMemory(), calendar: calendar, clock: { clock.now })
        let wallet = try await backend.addAccount(.pocket(
            name: "微信支付", type: .wallet, currency: .cny, paletteID: "jade", openingBalanceMinor: 600_00, walletID: "wechatpay"
        ))
        let ledger = Ledger(backend: backend, clock: clock, wallet: wallet)
        clock.now = day(12, 10)
        try await spend(ledger, 65_00, at: day(12, 10))
        clock.now = day(12, 26)
        return ledger
    }

    @discardableResult
    func spend(_ ledger: Ledger, _ minor: Int64, at time: Date, account: Account? = nil, currency: CurrencyCode = .cny) async throws -> String {
        let food = try await ledger.backend.categories().first { $0.name == "饮食" }
        let ids = try await ledger.backend.addRecord(ManualEntry(
            type: .expense, accountID: (account ?? ledger.wallet).id, amountMinor: minor, currency: currency, categoryID: food?.id, time: time
        ))
        return try XCTUnwrap(ids.first)
    }

    func edit(_ account: Account, _ balances: [CurrencyCode: Int64?], type: CardType? = nil, currency: CurrencyCode? = nil, extras: [CurrencyCode]? = nil) -> AccountEdit {
        AccountEdit(
            name: account.name, cardType: type ?? account.cardType, currency: currency ?? account.currency, extraCurrencies: extras ?? account.extraCurrencies,
            cardNumber: nil, accountNumber: nil,
            openingBalanceChanges: balances.map { OpeningBalanceChange(currency: $0.key, amountMinor: $0.value) }
        )
    }

    func calibrate(_ ledger: Ledger, _ minor: Int64) async throws {
        try await ledger.backend.updateAccount(id: ledger.wallet.id, edit(ledger.wallet, [.cny: minor]))
    }

    func balance(_ ledger: Ledger, _ account: Account? = nil, _ currency: CurrencyCode = .cny) async throws -> Int64? {
        try await ledger.backend.balanceSummaries()[(account ?? ledger.wallet).id]?.item(currency)?.ledgerDerivedMinor
    }

    /// 「没记上」的流水，早的在前
    func gaps(_ backend: LedgerBackend) async throws -> [RecordRow] {
        try await backend.records(limit: 200).filter { $0.record.source == .balanceGap }.sorted { $0.record.effectiveAt < $1.record.effectiveAt }
    }

    /// 「没记上」的金额，少的记负数
    func signedGaps(_ ledger: Ledger) async throws -> [Int64] {
        try await gaps(ledger.backend).map { $0.record.direction == .outflow ? -$0.record.amountMinor : $0.record.amountMinor }
    }

    func totals(_ ledger: Ledger, month: Int = 12) async throws -> (expense: Int64, income: Int64) {
        let from = calendar.date(from: DateComponents(year: month == 1 ? 2027 : 2026, month: month, day: 1))!
        let to = calendar.date(byAdding: .month, value: 1, to: from)!
        var expense: Int64 = 0, income: Int64 = 0
        for row in try await ledger.backend.records(limit: 200) where row.record.effectiveAt >= from && row.record.effectiveAt < to {
            switch row.record.entryType {
            case .expense: expense += row.record.isRefund ? -row.record.amountMinor : row.record.amountMinor
            case .income: income += row.record.amountMinor
            case .transfer: break
            }
        }
        return (expense, income)
    }

    // MARK: R01

    func testShortfallBecomesOneExpense() async throws {
        let ledger = try await makeLedger()
        let pending = try await ledger.backend.uncategorizedCount()
        try await calibrate(ledger, 500_00)

        let left = try await balance(ledger)
        XCTAssertEqual(left, 500_00)
        let rows = try await gaps(ledger.backend)
        XCTAssertEqual(rows.count, 1)
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.record.amountMinor, 35_00)
        XCTAssertEqual(row.record.direction, .outflow)
        XCTAssertEqual(row.record.entryType, .expense)
        XCTAssertEqual(row.record.effectiveAt, day(12, 26))
        XCTAssertNil(row.record.counterparty)
        XCTAssertEqual(row.category?.name, "没记上")
        let month = try await totals(ledger)
        XCTAssertEqual(month.expense, 100_00)
        let after = try await ledger.backend.uncategorizedCount()
        XCTAssertEqual(after, pending, "不进待分类")
        let stats = try await ledger.backend.stats(from: day(12, 1, 0), to: day(1, 1, 0))
        XCTAssertEqual(stats.currencies.first { $0.currency == .cny }?.expenseMinor, 100_00, "统计里也算进去")

        let detail = try await ledger.backend.recordDetail(id: row.id)
        XCTAssertEqual(detail.evidence.map(\.source), [.balanceGap])
        let log = try await ledger.backend.ingestLog()
        XCTAssertFalse(log.contains { $0.source == .balanceGap }, "不进接收日志")
    }

    func testSurplusBecomesIncome() async throws {
        let ledger = try await makeLedger()
        try await calibrate(ledger, 550_00)
        let rows = try await gaps(ledger.backend)
        XCTAssertEqual(rows.map(\.record.entryType), [.income])
        XCTAssertEqual(rows.map(\.record.amountMinor), [15_00])
        XCTAssertEqual(rows.first?.category?.name, "没记上")
        let left = try await balance(ledger)
        XCTAssertEqual(left, 550_00)
    }

    /// 上次校准填的也是 600：以前这样填存不上
    func testSameNumberAsLastCalibrationStillCounts() async throws {
        let ledger = try await makeLedger()
        try await calibrate(ledger, 600_00)
        let signed = try await signedGaps(ledger)
        XCTAssertEqual(signed, [65_00])
        let left = try await balance(ledger)
        XCTAssertEqual(left, 600_00)
    }

    func testNoGapIsRecordedWhenItCannotBeTrusted() async throws {
        let ledger = try await makeLedger()
        let backend = ledger.backend
        // 对得上
        try await calibrate(ledger, 535_00)
        // 从没填过余额（添加时没填，存的是 0）
        let cash = try await backend.addAccount(.pocket(name: "现金", type: .cash, currency: .cny, paletteID: "sunset"))
        ledger.clock.now = day(12, 26, 13)
        try await backend.updateAccount(id: cash.id, edit(cash, [.cny: 200_00]))
        let cashLeft = try await balance(ledger, cash)
        XCTAssertEqual(cashLeft, 200_00)
        // 信用卡
        let credit = try await backend.addAccount(AccountDraft(
            name: "", bankID: "boc", bankName: "中国银行", last4: "7315", cardType: .credit, currency: .cny, paletteID: "crimson", openingBalanceMinor: -100_00
        ))
        ledger.clock.now = day(12, 27)
        try await backend.updateAccount(id: credit.id, edit(credit, [.cny: -300_00]))
        let owed = try await balance(ledger, credit)
        XCTAssertEqual(owed, -300_00)
        // 没有汇率的外币
        try await spend(ledger, 10_00, at: day(12, 27), currency: .usd)
        ledger.clock.now = day(12, 28)
        try await calibrate(ledger, 400_00)
        // 同时改了主币种以外的币种
        ledger.clock.now = day(12, 29)
        try await backend.updateAccount(id: ledger.wallet.id, edit(ledger.wallet, [.cny: 390_00], extras: [.hkd]))
        // 停用的卡
        try await backend.setArchived(accountID: ledger.wallet.id, archived: true)
        ledger.clock.now = day(12, 30)
        try await backend.updateAccount(id: ledger.wallet.id, edit(ledger.wallet, [.cny: 380_00], extras: [.hkd]))

        let rows = try await gaps(backend)
        XCTAssertEqual(rows.count, 0)
        let left = try await balance(ledger)
        XCTAssertEqual(left, 380_00, "余额照样更新")
    }

    func testEditingOnlyTheNameLeavesTheBalanceAlone() async throws {
        let ledger = try await makeLedger()
        var change = edit(ledger.wallet, [:])
        change.name = "微信零钱"
        try await ledger.backend.updateAccount(id: ledger.wallet.id, change)
        let rows = try await gaps(ledger.backend)
        XCTAssertEqual(rows.count, 0)
        let left = try await balance(ledger)
        XCTAssertEqual(left, 535_00)
    }

    func testCorrectionsInOneMonthBecomeOneRecord() async throws {
        let ledger = try await makeLedger()
        try await calibrate(ledger, 500_00)
        try await spend(ledger, 20_00, at: day(12, 28, 9))
        ledger.clock.now = day(12, 28)
        try await calibrate(ledger, 470_00)

        var rows = try await gaps(ledger.backend)
        XCTAssertEqual(rows.map(\.record.amountMinor), [45_00])
        XCTAssertEqual(rows.first?.record.effectiveAt, day(12, 28))
        var month = try await totals(ledger)
        XCTAssertEqual(month.expense, 130_00)
        var left = try await balance(ledger)
        XCTAssertEqual(left, 470_00)

        // 多了 5：少的和多的相抵
        ledger.clock.now = day(12, 30)
        try await calibrate(ledger, 475_00)
        var signed = try await signedGaps(ledger)
        XCTAssertEqual(signed, [-40_00])
        month = try await totals(ledger)
        XCTAssertEqual(month.expense, 125_00)

        // 下个月另起一笔
        ledger.clock.now = day(1, 5)
        try await calibrate(ledger, 465_00)
        signed = try await signedGaps(ledger)
        XCTAssertEqual(signed, [-40_00, -10_00])
        left = try await balance(ledger)
        XCTAssertEqual(left, 465_00)

        // 同一个月里从少变成多：换成收入；正好抵掉就没有这笔
        ledger.clock.now = day(1, 6)
        try await calibrate(ledger, 495_00)
        rows = try await gaps(ledger.backend)
        XCTAssertEqual(rows.last?.record.entryType, .income)
        XCTAssertEqual(rows.last?.record.amountMinor, 20_00)
        XCTAssertEqual(rows.last?.category?.id, "sys.gap.income")
        ledger.clock.now = day(1, 7)
        try await calibrate(ledger, 475_00)
        signed = try await signedGaps(ledger)
        XCTAssertEqual(signed, [-40_00])
    }

    func testEachCurrencyGetsItsOwnRecord() async throws {
        let ledger = try await makeLedger()
        ledger.clock.now = day(12, 2)
        let card = try await ledger.backend.addAccount(AccountDraft(
            name: "", bankID: "hangseng", bankName: "恒生银行", last4: "0618", cardType: .debit, currency: .hkd, paletteID: "forest",
            openingBalanceMinor: 800_00, extraCurrencies: [.usd], extraOpeningBalances: [.usd: 90_00]
        ))
        ledger.clock.now = day(12, 26)
        try await ledger.backend.updateAccount(id: card.id, edit(card, [.hkd: 780_00, .usd: 95_00]))
        let rows = try await gaps(ledger.backend)
        XCTAssertEqual(Set(rows.map { "\($0.record.currency.rawValue) \($0.record.direction.rawValue) \($0.record.amountMinor)" }), [
            "HKD outflow 2000", "USD inflow 500",
        ])
        let hkd = try await balance(ledger, card, .hkd)
        let usd = try await balance(ledger, card, .usd)
        XCTAssertEqual(hkd, 780_00)
        XCTAssertEqual(usd, 95_00)
    }

    func testDeletingTheGapKeepsTheBalance() async throws {
        let ledger = try await makeLedger()
        try await calibrate(ledger, 500_00)
        let rows = try await gaps(ledger.backend)
        try await ledger.backend.deleteRecord(id: try XCTUnwrap(rows.first?.id))
        let left = try await balance(ledger)
        XCTAssertEqual(left, 500_00)
        let month = try await totals(ledger)
        XCTAssertEqual(month.expense, 65_00)
    }

    /// 3 小时内来一条同样金额的短信：照常记成新的一笔，不问是不是同一笔
    func testGapStaysOutOfAutomaticBookkeeping() async throws {
        let ledger = try await makeLedger()
        let backend = ledger.backend
        ledger.clock.now = day(12, 1)
        let card = try await backend.addAccount(AccountDraft(
            name: "", bankID: "cmb", bankName: "招商银行", last4: "0427", cardType: .debit, currency: .cny, paletteID: "ocean", openingBalanceMinor: 535_00
        ))
        ledger.clock.now = day(12, 26)
        try await backend.updateAccount(id: card.id, edit(card, [.cny: 500_00]))
        let similar = try await backend.similarRecords(to: ManualEntry(
            type: .expense, accountID: card.id, amountMinor: 35_00, currency: .cny, time: day(12, 26, 13)
        ))
        XCTAssertEqual(similar.count, 0, "「记一笔」不问是不是记过")

        ledger.clock.now = day(12, 26, 12, 10)
        let result = try await backend.ingest(IngestRequest(
            text: "【招商银行】您尾号0427的储蓄卡于12月26日12:10在测试面馆消费人民币35.00元。", source: .sms, receivedAt: day(12, 26, 12, 10)
        ))
        XCTAssertNotNil(result.items.first?.recordID)
        let pending = try await backend.pendingCount()
        XCTAssertEqual(pending, 0)
        let left = try await balance(ledger, card)
        XCTAssertEqual(left, 465_00)

        // 另一张卡收到 35：不和「没记上」配成转帐
        ledger.clock.now = day(12, 26, 12, 12)
        _ = try await backend.ingest(IngestRequest(
            text: "【招商银行】您尾号0427的储蓄卡于12月26日12:12转入人民币35.00元。", source: .sms, receivedAt: day(12, 26, 12, 12)
        ))
        let rows = try await gaps(backend)
        XCTAssertEqual(rows.map(\.record.amountMinor), [35_00])
        XCTAssertNil(rows.first?.record.transferGroupID)
    }

    func testGapCategoriesAreLocked() async throws {
        let ledger = try await makeLedger()
        let categories = try await ledger.backend.categories()
        let locked = categories.filter { $0.name == "没记上" }
        XCTAssertEqual(Set(locked.compactMap(\.autoKey)), [CategoryKey.gapExpense, CategoryKey.gapIncome])
        XCTAssertTrue(locked.allSatisfy(\.locked))
        for type in [CategoryType.expense, .income] {
            XCTAssertEqual(CategoryTree(categories).nodes(type).last?.category.name, "没记上", "排在最后")
        }
    }

    // MARK: R02 差额跟着变

    func testLateEntriesShrinkTheGap() async throws {
        let ledger = try await makeLedger()
        try await calibrate(ledger, 500_00)
        func expect(_ gap: [Int64], expense: Int64, _ step: String) async throws {
            let signed = try await signedGaps(ledger)
            XCTAssertEqual(signed, gap, step)
            let month = try await totals(ledger)
            XCTAssertEqual(month.expense, expense, step)
            XCTAssertEqual(month.income, 0, step)
            let left = try await balance(ledger)
            XCTAssertEqual(left, 500_00, step)
        }
        let fruit = try await spend(ledger, 12_00, at: day(12, 20))
        try await expect([-23_00], expense: 100_00, "补记 12")
        let dinner = try await spend(ledger, 30_00, at: day(12, 21))
        try await expect([], expense: 107_00, "补记得比差额多：停在 0，不反过来记收入")
        try await ledger.backend.deleteRecord(id: dinner)
        try await expect([-23_00], expense: 100_00, "删掉 30")
        try await ledger.backend.deleteRecord(id: fruit)
        try await expect([-35_00], expense: 100_00, "回到当初的数")
        let old = try await ledger.backend.records(limit: 10).first { $0.record.amountMinor == 65_00 }
        try await ledger.backend.deleteRecord(id: try XCTUnwrap(old?.id))
        try await expect([-35_00], expense: 35_00, "删旧账最多回到当初的数")
        let after = try await gaps(ledger.backend)
        let detail = try await ledger.backend.recordDetail(id: try XCTUnwrap(after.first?.id))
        XCTAssertEqual(detail.evidence.count, 1)
    }

    func testMergedCorrectionsShrinkOnTheirOwn() async throws {
        let ledger = try await makeLedger()
        try await calibrate(ledger, 500_00)
        try await spend(ledger, 20_00, at: day(12, 28, 9))
        ledger.clock.now = day(12, 28)
        try await calibrate(ledger, 470_00)
        try await spend(ledger, 12_00, at: day(12, 20))
        var signed = try await signedGaps(ledger)
        XCTAssertEqual(signed, [-33_00])
        let month = try await totals(ledger)
        XCTAssertEqual(month.expense, 130_00)
        // 第二段只差 10，补 50 也只抵 10；第一段的 23 不受影响
        try await spend(ledger, 50_00, at: day(12, 27))
        signed = try await signedGaps(ledger)
        XCTAssertEqual(signed, [-23_00])
        // 校准以后的新账不算
        ledger.clock.now = day(12, 29)
        try await spend(ledger, 5_00, at: day(12, 29))
        signed = try await signedGaps(ledger)
        XCTAssertEqual(signed, [-23_00])
        let left = try await balance(ledger)
        XCTAssertEqual(left, 465_00)
    }

    func testSurplusShrinksToo() async throws {
        let ledger = try await makeLedger()
        try await calibrate(ledger, 550_00)
        _ = try await ledger.backend.addRecord(ManualEntry(type: .income, accountID: ledger.wallet.id, amountMinor: 6_00, currency: .cny, time: day(12, 20)))
        let signed = try await signedGaps(ledger)
        XCTAssertEqual(signed, [9_00])
    }

    /// 短信、截图、待处理里选账户、改时间、改账户、导入旧账：都走同一处
    func testEveryPathShrinksTheGap() async throws {
        let ledger = try await makeLedger()
        let backend = ledger.backend
        ledger.clock.now = day(12, 1)
        let card = try await backend.addAccount(AccountDraft(
            name: "", bankID: "cmb", bankName: "招商银行", last4: "0427", cardType: .debit, currency: .cny, paletteID: "ocean", openingBalanceMinor: 600_00
        ))
        ledger.clock.now = day(12, 26)
        try await backend.updateAccount(id: card.id, edit(card, [.cny: 500_00]))
        try await calibrate(ledger, 435_00)
        func gap(_ account: Account) async throws -> Int64 {
            try await gaps(backend).filter { $0.record.accountID == account.id }.reduce(0) { $0 + ($1.record.direction == .outflow ? $1.record.amountMinor : -$1.record.amountMinor) }
        }
        var left = try await gap(card)
        XCTAssertEqual(left, 100_00)

        // 短信：收到的时间在校准以前
        _ = try await backend.ingest(IngestRequest(
            text: "【招商银行】您尾号0427的储蓄卡于12月20日12:10在测试面馆消费人民币11.00元。", source: .sms, receivedAt: day(12, 20, 12, 10)
        ))
        left = try await gap(card)
        XCTAssertEqual(left, 89_00, "短信")

        // 截图：页面上写了交易时间，按它算
        left = try await gap(ledger.wallet)
        XCTAssertEqual(left, 100_00)
        let shot = try await backend.ingestScreenshot(
            text: """
            15:02
            <
            测试小店
            -13.00
            当前状态  支付成功
            支付时间  2026年12月21日 14:30:45
            商品  测试小店消费
            支付方式  零钱
            交易单号  4200000000202612210000000001
            """, capturedAt: day(12, 26, 13)
        )
        XCTAssertNotNil(shot.items.first?.recordID)
        left = try await gap(ledger.wallet)
        XCTAssertEqual(left, 87_00, "截图")

        // 待处理里选账户：短信没写是哪张卡
        _ = try await backend.addAccount(AccountDraft(
            name: "", bankID: "cmb", bankName: "招商银行", last4: "5566", cardType: .debit, currency: .cny, paletteID: "ocean"
        ))
        _ = try await backend.ingest(IngestRequest(text: "【招商银行】您的储蓄卡于12月20日13:10在测试书店消费人民币3.00元。", source: .sms, receivedAt: day(12, 20, 13, 10)))
        left = try await gap(card)
        XCTAssertEqual(left, 89_00)
        let pending = try await backend.openPendingItems()
        XCTAssertEqual(pending.count, 1)
        try await backend.confirmPending(id: try XCTUnwrap(pending.first?.id), accountID: card.id)
        left = try await gap(card)
        XCTAssertEqual(left, 86_00, "待处理里选账户")

        // 新账改到校准以前
        ledger.clock.now = day(12, 27)
        let late = try await spend(ledger, 7_00, at: day(12, 27))
        left = try await gap(ledger.wallet)
        XCTAssertEqual(left, 87_00, "校准以后的新账不影响")
        try await backend.updateRecord(id: late, RecordEdit(
            accountID: ledger.wallet.id, amountMinor: 7_00, currency: .cny, direction: .outflow, kind: .purchase, counterparty: nil,
            time: day(12, 20), note: ""
        ))
        left = try await gap(ledger.wallet)
        XCTAssertEqual(left, 80_00, "改时间")

        // 从银行卡改到微信：银行卡那边长回去，微信这边减
        let moved = try await spend(ledger, 9_00, at: day(12, 22), account: card)
        left = try await gap(card)
        XCTAssertEqual(left, 77_00)
        try await backend.updateRecord(id: moved, RecordEdit(
            accountID: ledger.wallet.id, amountMinor: 9_00, currency: .cny, direction: .outflow, kind: .purchase, counterparty: nil, time: nil, note: ""
        ))
        left = try await gap(card)
        XCTAssertEqual(left, 86_00, "改账户：原来的")
        left = try await gap(ledger.wallet)
        XCTAssertEqual(left, 71_00, "改账户：新的")

        // 导入旧账
        _ = try await backend.importOtherApp(ForeignLedger(app: .qianji, entries: [ForeignEntry(
            originalID: "x1", kind: .expense, time: day(12, 23), amountMinor: 4_00, currency: .cny, account: "微信支付"
        )]), currency: .cny)
        left = try await gap(ledger.wallet)
        XCTAssertEqual(left, 67_00, "导入旧账")
        let shown = try await balance(ledger)
        XCTAssertEqual(shown, 435_00, "余额一直是校准的数")
    }

    func testTouchedGapStaysAsTheUserLeftIt() async throws {
        func changed(_ name: String, _ change: (Ledger, RecordRow) async throws -> Void) async throws {
            let ledger = try await makeLedger()
            try await calibrate(ledger, 500_00)
            let first = try await gaps(ledger.backend).first
            let row = try XCTUnwrap(first)
            try await change(ledger, row)
            let before = try? await ledger.backend.recordDetail(id: row.id).row.record
            try await spend(ledger, 12_00, at: day(12, 20))
            let after = try? await ledger.backend.recordDetail(id: row.id).row.record
            XCTAssertEqual(after, before, name)
            // 之后的修正另起一笔，不把原来的带回来
            ledger.clock.now = day(12, 27)
            let shown = try await balance(ledger)
            try await calibrate(ledger, try XCTUnwrap(shown) - 10_00)
            let fresh = try await gaps(ledger.backend).filter { $0.id != row.id }
            XCTAssertEqual(fresh.map(\.record.amountMinor), [10_00], name)
        }
        func editing(_ row: RecordRow, amount: Int64? = nil, time: Date? = nil, note: String = "") -> RecordEdit {
            RecordEdit(
                accountID: row.record.accountID, amountMinor: amount ?? row.record.amountMinor, currency: .cny, direction: row.record.direction, kind: row.record.kind,
                counterparty: nil, time: time, note: note, categoryID: row.record.categoryID, keepsCategory: true
            )
        }
        try await changed("改分类") { ledger, row in
            let food = try await ledger.backend.categories().first { $0.name == "饮食" }
            try await ledger.backend.setCategory(recordID: row.id, categoryID: try XCTUnwrap(food?.id))
        }
        try await changed("改金额") { ledger, row in try await ledger.backend.updateRecord(id: row.id, editing(row, amount: 40_00)) }
        try await changed("改时间") { ledger, row in try await ledger.backend.updateRecord(id: row.id, editing(row, time: self.day(12, 19))) }
        try await changed("删掉") { ledger, row in
            try await ledger.backend.deleteRecord(id: row.id)
            let left = try await self.balance(ledger)
            XCTAssertEqual(left, 500_00)
            let month = try await self.totals(ledger)
            XCTAssertEqual(month.expense, 65_00)
        }
        try await changed("合成转帐") { ledger, row in
            let cash = try await ledger.backend.addAccount(.pocket(name: "现金", type: .cash, currency: .cny, paletteID: "sunset"))
            let ids = try await ledger.backend.addRecord(ManualEntry(type: .income, accountID: cash.id, amountMinor: 35_00, currency: .cny, time: self.day(12, 26)))
            try await ledger.backend.mergeTransfer(recordID: row.id, with: try XCTUnwrap(ids.first))
        }
        try await changed("合成一单") { ledger, row in
            let other = try await self.spend(ledger, 8_00, at: self.day(12, 26, 11))
            try await ledger.backend.mergeOrder(recordIDs: [row.id, other])
        }
        try await changed("关联了退款") { ledger, row in
            let ids = try await ledger.backend.addRecord(ManualEntry(
                type: .expense, accountID: ledger.wallet.id, amountMinor: 2_00, currency: .cny, isRefund: true, time: self.day(12, 26, 13)
            ))
            try await ledger.backend.linkRefunds([try XCTUnwrap(ids.first)], to: row.id)
        }

        // 只改备注：照样减
        let ledger = try await makeLedger()
        try await calibrate(ledger, 500_00)
        let first = try await gaps(ledger.backend).first
        let row = try XCTUnwrap(first)
        try await ledger.backend.updateNote(recordID: row.id, note: "想不起来")
        try await ledger.backend.updateRecord(id: row.id, editing(row, note: "真想不起来"))
        try await spend(ledger, 12_00, at: day(12, 20))
        let after = try await gaps(ledger.backend).first
        XCTAssertEqual(after?.record.amountMinor, 23_00)
        XCTAssertEqual(after?.record.note, "真想不起来")
    }

    /// 时间段里有外币没汇率：先不动，有了汇率再算
    func testWaitsForTheExchangeRate() async throws {
        let ledger = try await makeLedger()
        try await calibrate(ledger, 500_00)
        try await spend(ledger, 1_00, at: day(12, 20), currency: .usd)
        var signed = try await signedGaps(ledger)
        XCTAssertEqual(signed, [-35_00])
        try await spend(ledger, 5_00, at: day(12, 21))
        signed = try await signedGaps(ledger)
        XCTAssertEqual(signed, [-35_00], "还有一笔算不出来")
        try await ledger.backend.saveExchangeRates(ExchangeRates(base: .usd, rates: ["USD": 1, "CNY": 7], updatedAt: day(12, 20), fetchedAt: day(12, 20)))
        signed = try await signedGaps(ledger)
        XCTAssertEqual(signed, [-23_00], "7 + 5")
    }

    func testDroppedCurrencyStopsFollowing() async throws {
        let ledger = try await makeLedger()
        ledger.clock.now = day(12, 2)
        let card = try await ledger.backend.addAccount(AccountDraft(
            name: "", bankID: "hangseng", bankName: "恒生银行", last4: "0618", cardType: .debit, currency: .hkd, paletteID: "forest",
            openingBalanceMinor: 800_00, extraCurrencies: [.usd], extraOpeningBalances: [.usd: 90_00]
        ))
        ledger.clock.now = day(12, 26)
        try await ledger.backend.updateAccount(id: card.id, edit(card, [.usd: 70_00]))
        try await ledger.backend.updateAccount(id: card.id, edit(card, [:], extras: []))
        try await spend(ledger, 5_00, at: day(12, 20), account: card, currency: .usd)
        let signed = try await signedGaps(ledger)
        XCTAssertEqual(signed, [-20_00])
    }

    /// 重算和那笔流水在同一个事务里：写入失败时账本整个回到原来
    func testFailedWriteLeavesTheLedgerUntouched() async throws {
        let ledger = try await makeLedger()
        try await calibrate(ledger, 500_00)
        struct Boom: Error {}
        do {
            try await ledger.backend.database.write { db in
                try db.run("UPDATE records SET amount_minor = 5000 WHERE amount_minor = 6500")
                throw Boom()
            }
            XCTFail("应该失败")
        } catch is Boom {}
        let signed = try await signedGaps(ledger)
        XCTAssertEqual(signed, [-35_00])
        let month = try await totals(ledger)
        XCTAssertEqual(month.expense, 100_00)
    }

    // MARK: 备份

    func archive(_ backend: LedgerBackend) async throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try await backend.exportData(to: url)
        return try Data(contentsOf: url)
    }

    /// 恢复、增量导入以后：余额和「没记上」都在，这个月再校准还是合成一笔
    func testRestoredBackupKeepsMergingIntoTheSameRecord() async throws {
        let ledger = try await makeLedger()
        try await calibrate(ledger, 500_00)
        let zip = try await archive(ledger.backend)
        for mode in [ImportMode.replace, .merge] {
            let clock = Clock(day(12, 27))
            let target = LedgerBackend(database: try Database.inMemory(), calendar: calendar, clock: { clock.now })
            _ = try await target.importBackup(archive: zip, mode: mode, keepFaceImage: { _ in true })
            let restored = Ledger(backend: target, clock: clock, wallet: ledger.wallet)
            var signed = try await signedGaps(restored)
            XCTAssertEqual(signed, [-35_00], "\(mode)")
            try await calibrate(restored, 490_00)
            signed = try await signedGaps(restored)
            XCTAssertEqual(signed, [-45_00], "\(mode)")
            try await spend(restored, 12_00, at: day(12, 20))
            signed = try await signedGaps(restored)
            XCTAssertEqual(signed, [-33_00], "\(mode)：还会自动减")
        }
    }

    /// 增量导入到已有的账户：那笔当普通流水留着，不和这里的合
    func testMergingIntoAnExistingAccountKeepsTheGapAsAPlainRecord() async throws {
        let ledger = try await makeLedger()
        try await calibrate(ledger, 500_00)
        let zip = try await archive(ledger.backend)
        let other = try await makeLedger()
        _ = try await other.backend.importBackup(archive: zip, mode: .merge, keepFaceImage: { _ in true })
        var signed = try await signedGaps(other)
        XCTAssertEqual(signed, [-35_00])
        other.clock.now = day(12, 28)
        let shown = try await balance(other)
        try await calibrate(other, try XCTUnwrap(shown) - 10_00)
        signed = try await signedGaps(other)
        XCTAssertEqual(signed, [-35_00, -10_00])
    }
}
