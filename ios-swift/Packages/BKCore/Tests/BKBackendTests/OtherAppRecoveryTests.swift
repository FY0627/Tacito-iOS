import Foundation
import XCTest
@testable import BKBackend
import BKDatabase
import BKModel

final class OtherAppRecoveryTests: XCTestCase {
    let time = ParserSampleTests.reference
    func item(_ id: String, _ amount: Int64 = 100, account: String = "甲") -> ForeignEntry {
        ForeignEntry(originalID: id, kind: .expense, time: time, amountMinor: amount, account: account)
    }

    func missing(_ backend: LedgerBackend) async throws -> Set<String> {
        try await backend.database.read { db in
            Set(try IngestDAO.deletedImports(db).keys)
        }
    }

    func testOnlyFullyDeletedSourcesSurviveReopen() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let first = ForeignLedger(app: .qianji, entries: (1...100).map { item(String($0)) })
        var later = first
        later.entries += (101...105).map { item(String($0), 200) }
        do {
            let backend = try LedgerBackend.open(at: url)
            let result = try await backend.importOtherApp(first, currency: .cny)
            try await backend.deleteAccount(id: XCTUnwrap(result.newAccounts.first?.id))
            let accountOnly = try await missing(backend)
            XCTAssertTrue(accountOnly.isEmpty)
            for row in try await backend.records(limit: 150) { try await backend.deleteRecord(id: row.record.id) }
            let added = try await backend.importOtherApp(later, currency: .cny)
            XCTAssertEqual(added.imported, 5)
        }
        let reopened = try LedgerBackend.open(at: url)
        let absent = try await missing(reopened)
        XCTAssertEqual(absent, Set((1...100).map { OtherAppImport.fingerprint(app: .qianji, originalID: String($0)) }))
    }

    func testPartialTransferFeeAndEvidenceProtectSource() async throws {
        let backend = try LedgerBackend.inMemory()
        let transfer = ForeignEntry(originalID: "t", kind: .transfer, time: time, amountMinor: 3000, account: "甲", toAccount: "乙", feeMinor: 100)
        _ = try await backend.importOtherApp(ForeignLedger(app: .qianwan, entries: [transfer, item("other")]), currency: .cny)
        let fp = OtherAppImport.fingerprint(app: .qianwan, originalID: "t")
        let parts = try await backend.database.read { db in
            try db.query("SELECT id FROM records WHERE ingest_id = (SELECT id FROM ingests WHERE fingerprint = ?) ORDER BY part_index", [fp]) { $0.string(0) }
        }
        XCTAssertEqual(parts.count, 3)
        for index in [0, 2] {
            try await backend.deleteRecord(id: parts[index])
            let absent = try await missing(backend)
            XCTAssertTrue(absent.isEmpty)
        }
        try await backend.deleteRecord(id: parts[1])
        let deleted = try await missing(backend)
        XCTAssertEqual(deleted, [fp])
        try await backend.database.write { db in
            let source = try XCTUnwrap(IngestDAO.exists(db, fingerprint: fp))
            let remaining = try XCTUnwrap(db.queryOne("SELECT id FROM records") { $0.string(0) })
            try RecordDAO.addEvidence(db, recordID: remaining, ingestID: source, source: .imported, at: ParserSampleTests.reference)
        }
        let stillLinked = try await missing(backend)
        XCTAssertTrue(stillLinked.isEmpty)
    }
}

extension OtherAppRecoveryTests {
    func erase(_ backend: LedgerBackend, _ ledger: ForeignLedger) async throws {
        _ = try await backend.importOtherApp(ledger, currency: .cny)
        for row in try await backend.records(limit: 200) { try await backend.deleteRecord(id: row.record.id) }
    }

    func testSelectionDryRunAndConflicts() async throws {
        let backend = try LedgerBackend.inMemory()
        let ledger = ForeignLedger(app: .qianji, entries: [item("1"), item("2")])
        try await erase(backend, ledger)
        var file = ledger
        file.entries += [item("1"), item("2", 80)]
        let preview = try await backend.previewOtherApp(file, currency: .cny)
        XCTAssertEqual(preview.recoverable.map(\.entry), [item("1")])
        XCTAssertEqual(preview.summary.skipped.count, 2)
        XCTAssertEqual(preview.summary.alreadyImported, 0)
        XCTAssertEqual(preview.summary.imported, 0)
        XCTAssertEqual(preview.summary.recovered, 0)
        let trial = try await backend.previewSelection(preview, checked: [], recovering: preview.selectableRecovery, currency: .cny)
        XCTAssertEqual(trial.imported, 0)
        XCTAssertEqual(trial.recovered, 1)
        XCTAssertEqual(trial.skipped.count, 2)
        let absent = try await missing(backend)
        XCTAssertEqual(absent.count, 2)
        let rows = try await backend.records()
        XCTAssertTrue(rows.isEmpty)
        let other = try await backend.previewOtherApp(ForeignLedger(app: .qianwan, entries: [item("1")]), currency: .cny)
        XCTAssertEqual(other.summary.imported, 1)
        XCTAssertTrue(other.recoverable.isEmpty)
    }
}

extension OtherAppRecoveryTests {
    func testSelectedRecoveryUndoAndRepeat() async throws {
        let backend = try LedgerBackend.inMemory()
        let first = ForeignLedger(app: .qianji, entries: (1...100).map { item(String($0)) })
        let original = try await backend.importOtherApp(first, currency: .cny)
        try await backend.deleteAccount(id: XCTUnwrap(original.newAccounts.first?.id))
        for row in try await backend.records(limit: 150) { try await backend.deleteRecord(id: row.record.id) }
        var file = first
        file.entries += (101...105).map { item(String($0), 200) }
        _ = try await backend.importOtherApp(file, currency: .cny)
        let keep = try await backend.records().map(\.record)
        XCTAssertEqual(keep.count, 5)
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: copy) }
        try await backend.saveDatabaseCopy(to: copy)
        let selection = try await backend.previewOtherApp(file, currency: .cny)
        XCTAssertEqual(selection.summary.alreadyImported, 5)
        XCTAssertEqual(selection.summary.imported, 0)
        let one = try XCTUnwrap(selection.recoverable.first)
        let added = try await backend.importSelection(selection, checked: [], recovering: [one.id], currency: .cny)
        XCTAssertEqual(added.recovered, 1)
        let oneAgain = try await backend.importSelection(selection, checked: [], recovering: [one.id], currency: .cny)
        XCTAssertEqual(oneAgain.recovered, 0)
        let six = try await backend.stats(from: nil, to: nil)
        XCTAssertEqual(six.currencies.first?.expenseMinor, 1100)
        let remaining = try await backend.importSelection(selection, checked: [], recovering: selection.selectableRecovery, currency: .cny)
        XCTAssertEqual(remaining.recovered, 99, "过期的预览也不能导入两次")
        let rows = try await backend.records(limit: 150).map(\.record)
        XCTAssertEqual(rows.count, 105)
        for record in keep { XCTAssertTrue(rows.contains(record)) }
        let total = try await backend.stats(from: nil, to: nil)
        XCTAssertEqual(total.currencies.first?.expenseMinor, 11000)
        let again = try await backend.previewOtherApp(file, currency: .cny)
        XCTAssertTrue(again.recoverable.isEmpty)
        XCTAssertEqual(again.summary.alreadyImported, 105)
        _ = try await backend.importDatabase(at: copy, mode: .replace, keepFaceImage: { _ in true })
        let restored = try await backend.records().map(\.record)
        XCTAssertEqual(restored, keep)
        let all = try await backend.importSelection(selection, checked: [], recovering: selection.selectableRecovery, currency: .cny)
        XCTAssertEqual(all.recovered, 100)
        _ = try await backend.importDatabase(at: copy, mode: .replace, keepFaceImage: { _ in true })
        let expense = try await backend.stats(from: nil, to: nil).currencies.first?.expenseMinor
        XCTAssertEqual(expense, 1000)
    }

    func testStaleSourceAndSecondLegFailureLeaveLedgerUntouched() async throws {
        let backend = try LedgerBackend.inMemory()
        var ledger = ForeignLedger(app: .qianji, entries: [
            ForeignEntry(originalID: "t", kind: .transfer, time: time, amountMinor: 3000, account: "甲", toAccount: "乙", feeMinor: 100)
        ])
        try await erase(backend, ledger)
        ledger.entries.insert(item("new", account: "不应保留"), at: 0)
        let preview = try await backend.previewOtherApp(ledger, currency: .cny)
        try await backend.database.write { db in
            try db.execute("""
            CREATE TEMP TRIGGER stop_second BEFORE INSERT ON records WHEN NEW.part_index = 2
            BEGIN SELECT RAISE(ABORT, 'stop'); END;
            """)
        }
        do {
            _ = try await backend.importSelection(preview, checked: [], recovering: preview.selectableRecovery, currency: .cny)
            XCTFail("转入失败应整体撤回")
        } catch {}
        let counts = try await backend.database.read { db in
            try ["ingests", "records", "record_evidence", "accounts"].map { try db.scalarInt("SELECT COUNT(*) FROM " + $0) }
        }
        XCTAssertEqual(counts, [1, 0, 0, 2])
        try await backend.database.write { try $0.execute("DROP TRIGGER stop_second; DELETE FROM ingests;") }
        do {
            _ = try await backend.importSelection(preview, checked: [], recovering: preview.selectableRecovery, currency: .cny)
            XCTFail("预览后来源消失应重新选择")
        } catch OtherAppRecoveryError.staleSelection {}
        let empty = try await backend.records()
        XCTAssertTrue(empty.isEmpty)
    }
}
