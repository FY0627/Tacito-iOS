import Foundation
import XCTest
@testable import BKBackend
import BKModel

/// 搬旧账 R10（问题 17）：开始用 Tacito 以后的几笔不跟着导，Tacito 里可能记过的默认不勾。账户、金额都是编的
final class OtherAppLaterTests: XCTestCase {
    private let start = ParserSampleTests.reference.addingTimeInterval(-10 * 86_400)
    private let day: TimeInterval = 86_400

    func makeBackend() throws -> LedgerBackend {
        try LedgerBackend.inMemory(calendar: ParserSampleTests.calendar, clock: { ParserSampleTests.reference })
    }

    func entry(_ id: String, _ kind: ForeignEntry.Kind = .expense, at time: Date, _ amount: Int64, to: String? = nil) -> ForeignEntry {
        ForeignEntry(originalID: id, kind: kind, time: time, amountMinor: amount, account: "现金", toAccount: to, group: kind == .income ? "工资" : "三餐")
    }

    func preview(_ backend: LedgerBackend, _ ledger: ForeignLedger) async throws -> OtherAppPreview {
        try await backend.previewOtherApp(ledger, currency: .cny)
    }

    /// Tacito 里手动记的第一笔：这一刻就是「开始用 Tacito」
    @discardableResult
    func startUsing(_ backend: LedgerBackend, type: EntryType = .expense, at time: Date, _ amount: Int64) async throws -> Account {
        let accounts = try await backend.accounts()
        let cash: Account
        if let existing = accounts.first(where: { $0.name == "钱包" }) {
            cash = existing
        } else {
            cash = try await backend.addAccount(.pocket(name: "钱包", type: .cash, currency: .cny, paletteID: "ocean"))
        }
        try await backend.addRecord(ManualEntry(type: type, accountID: cash.id, amountMinor: amount, currency: .cny, time: time))
        return cash
    }

    func testNoSplitWhenTacitoOnlyHasImports() async throws {
        let backend = try makeBackend()
        _ = try await backend.importOtherApp(ForeignLedger(app: .qianji, entries: [entry("1", at: start, 100)]), currency: .cny)
        let ledger = ForeignLedger(app: .qianji, entries: [entry("2", at: start.addingTimeInterval(day), 200)])
        let found = try await preview(backend, ledger)
        XCTAssertNil(found.startedAt, "Tacito 里只有导入的：新用户，不分段")
        XCTAssertEqual(found.later, [])
        XCTAssertEqual(found.summary.imported, 1)
    }

    func testSplitsAtTheFirstOwnRecord() async throws {
        let backend = try makeBackend()
        try await startUsing(backend, at: start, 99_00)
        let ledger = ForeignLedger(app: .qianji, entries: [
            entry("before", at: start.addingTimeInterval(-1), 100),
            entry("at", at: start, 200),
            entry("after", at: start.addingTimeInterval(3 * day), 300),
        ])
        let found = try await preview(backend, ledger)
        XCTAssertEqual(found.startedAt, start)
        XCTAssertEqual(found.later.map(\.entry.originalID), ["at", "after"], "那一刻（含）以后的不跟着导")
        XCTAssertEqual(found.summary.imported, 1, "以前的照常导")
        XCTAssertTrue(found.later.allSatisfy(\.checkedByDefault))
    }

    /// 「可能记过」：金额、方向一样，前后 24 小时以内，不算导入的流水。每个条件一笔刚好对上、一笔刚好对不上
    func testPossibleDuplicates() async throws {
        let backend = try makeBackend()
        let base = start.addingTimeInterval(5 * day)
        try await startUsing(backend, at: start, 1)
        try await startUsing(backend, at: base, 50_00)
        try await startUsing(backend, type: .income, at: base.addingTimeInterval(2 * day), 70_00)
        // 导入的一笔金额、时间都对得上，也不算
        _ = try await backend.importOtherApp(ForeignLedger(app: .qianwan, entries: [entry("q", at: base.addingTimeInterval(5 * day), 80_00)]), currency: .cny)

        let ledger = ForeignLedger(app: .qianji, entries: [
            entry("same", at: base.addingTimeInterval(day), 50_00),
            entry("amount", at: base, 50_01),
            entry("direction", .income, at: base, 50_00),
            entry("edge", at: base.addingTimeInterval(-day), 50_00),
            entry("late", at: base.addingTimeInterval(day + 1), 50_00),
            entry("income", .income, at: base.addingTimeInterval(day), 70_00),
            entry("imported", at: base.addingTimeInterval(5 * day), 80_00),
        ])
        let found = try await preview(backend, ledger)
        let flagged = Dictionary(uniqueKeysWithValues: found.later.map { ($0.entry.originalID ?? "", $0.possibleDuplicate) })
        XCTAssertEqual(flagged["same"]??.time, base)
        XCTAssertEqual(flagged["edge"]??.time, base, "刚好 24 小时还算")
        XCTAssertEqual(flagged["income"]??.time, base.addingTimeInterval(2 * day))
        XCTAssertNil(flagged["amount"] ?? nil, "金额差一分")
        XCTAssertNil(flagged["direction"] ?? nil, "方向不一样")
        XCTAssertNil(flagged["late"] ?? nil, "差 24 小时零 1 秒")
        XCTAssertNil(flagged["imported"] ?? nil, "导入的流水不算")
        XCTAssertEqual(found.later.filter(\.checkedByDefault).compactMap(\.entry.originalID).sorted(), ["amount", "direction", "imported", "late"])
    }

    /// 真机 K4：手动记的第一笔比别家记的时间晚一点。开始以前 24 小时以内、Tacito 里可能记过的也列出来、不勾；别的照常导
    func testFlagsEntriesJustBeforeTheStart() async throws {
        let backend = try makeBackend()
        try await startUsing(backend, at: start, 50_00)
        let ledger = ForeignLedger(app: .qianji, entries: [
            entry("dup", at: start.addingTimeInterval(-3600), 50_00),
            entry("other", at: start.addingTimeInterval(-3600), 60_00),
            entry("edge", at: start.addingTimeInterval(-day), 50_00),
            entry("far", at: start.addingTimeInterval(-day - 1), 50_00),
        ])
        let found = try await preview(backend, ledger)
        XCTAssertEqual(found.later.compactMap(\.entry.originalID), ["dup", "edge"])
        XCTAssertEqual(found.later.first?.possibleDuplicate?.time, start)
        XCTAssertFalse(found.later.contains(where: \.checkedByDefault))
        XCTAssertEqual(found.summary.imported, 2, "对不上的、早过 24 小时的照常导")
    }

    func testTransfersMatchTransfers() async throws {
        let backend = try makeBackend()
        let cash = try await startUsing(backend, at: start, 1)
        let card = try await backend.addAccount(.pocket(name: "零钱", type: .wallet, currency: .cny, paletteID: "ocean"))
        try await backend.addRecord(ManualEntry(type: .transfer, accountID: cash.id, toAccountID: card.id, amountMinor: 300_00, currency: .cny, time: start.addingTimeInterval(day)))
        let ledger = ForeignLedger(app: .qianji, entries: [
            entry("t", .transfer, at: start.addingTimeInterval(day + 3600), 300_00, to: "微信"),
            entry("e", at: start.addingTimeInterval(day + 3600), 300_00),
        ])
        let found = try await preview(backend, ledger)
        XCTAssertNotNil(found.later.first { $0.entry.originalID == "t" }?.possibleDuplicate, "转账对转账")
        XCTAssertNil(found.later.first { $0.entry.originalID == "e" }?.possibleDuplicate, "转账不算支出")
    }

    func testImportsOnlyCheckedAndKeepsTheRestForNextTime() async throws {
        let backend = try makeBackend()
        try await startUsing(backend, at: start, 50_00)
        let ledger = ForeignLedger(app: .qianji, entries: [
            entry("old", at: start.addingTimeInterval(-day), 10_00),
            entry("dup", at: start.addingTimeInterval(3600), 50_00),
            entry("new1", at: start.addingTimeInterval(2 * day), 20_00),
            entry("new2", at: start.addingTimeInterval(3 * day), 30_00),
        ])
        let first = try await preview(backend, ledger)
        XCTAssertEqual(first.later.compactMap(\.entry.originalID), ["dup", "new1", "new2"])
        XCTAssertNotNil(first.later.first { $0.entry.originalID == "dup" }?.possibleDuplicate)
        let checked = Set(first.later.filter { $0.entry.originalID == "new1" }.map(\.id))
        let summary = try await backend.importOtherApp(first.ledgerToImport(checked: checked), currency: .cny)
        XCTAssertEqual(summary.imported, 2, "以前的一笔 + 勾上的一笔")
        let rows = try await backend.records(limit: 20)
        XCTAssertEqual(rows.filter { $0.record.source == .imported }.map(\.record.amountMinor).sorted(), [10_00, 20_00])

        let again = try await preview(backend, ledger)
        XCTAssertEqual(again.later.compactMap(\.entry.originalID), ["dup", "new2"], "没勾的不记编号，再导还在")
        XCTAssertFalse(again.later.first { $0.entry.originalID == "dup" }?.checkedByDefault ?? true, "还是不勾")
        XCTAssertEqual(again.summary.imported, 0)
        XCTAssertEqual(again.summary.alreadyImported, 2)
    }

    func testRepeatedIDsFollowTheFirst() async throws {
        let backend = try makeBackend()
        try await startUsing(backend, at: start, 1)
        let ledger = ForeignLedger(app: .qianji, entries: [
            entry("x", at: start.addingTimeInterval(day), 20_00),
            entry("x", at: start.addingTimeInterval(day), 20_00),
        ])
        let found = try await preview(backend, ledger)
        XCTAssertEqual(found.later.count, 1)
        XCTAssertEqual(found.later.first?.repeats, [1])
        XCTAssertEqual(found.ledgerToImport(checked: []).entries.count, 0, "没勾：重复的那笔也不导")
        let summary = try await backend.importOtherApp(found.ledgerToImport(checked: [0]), currency: .cny)
        XCTAssertEqual(summary.imported, 1)
        XCTAssertEqual(summary.alreadyImported, 1)
    }
}

extension OtherAppLaterTests {
    func testRecoveryUsesIndependentSelectionAndDuplicateWindow() async throws {
        let backend = try makeBackend()
        var foreign = entry("foreign", at: start, 500)
        foreign.currency = .usd
        var ledger = ForeignLedger(app: .qianji, entries: [
            entry("early", at: start.addingTimeInterval(-day), 500),
            entry("late", at: start.addingTimeInterval(day), 500),
            entry("outside", at: start.addingTimeInterval(-day - 1), 500),
            foreign, entry("different", at: start, 501), entry("in", .income, at: start, 500)
        ])
        _ = try await backend.importOtherApp(ledger, currency: .cny)
        for row in try await backend.records() { try await backend.deleteRecord(id: row.record.id) }
        try await startUsing(backend, at: start, 500)
        ledger.entries.append(entry("new", at: start, 100))
        let found = try await preview(backend, ledger)
        XCTAssertEqual(found.later.map(\.entry.originalID), ["new"])
        XCTAssertEqual(found.recoverable.count, 6)
        XCTAssertEqual(found.recoverable.filter { $0.possibleDuplicate != nil }.map(\.entry.originalID), ["early", "late"])
        XCTAssertEqual(found.selectableRecovery.count, 4)
        let trial = try await backend.previewSelection(found, checked: [6], recovering: found.selectableRecovery, currency: .cny)
        XCTAssertEqual(trial.imported, 1)
        XCTAssertEqual(trial.recovered, 4)
        let cleared = try await backend.previewSelection(found, checked: [6], recovering: [], currency: .cny)
        XCTAssertEqual(cleared.imported, 1)
        XCTAssertEqual(cleared.recovered, 0)
    }
}
