import Foundation
import XCTest
import BKDatabase
import BKModel
@testable import BKBackend

final class DiagnosticLogTests: XCTestCase {
    private func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private let sample = IngestRequest(
        text: "【招商银行】您尾号0427的储蓄卡于10月24日15:10在虚构商户甲消费人民币12.50元。",
        source: .sms, sender: "模拟发件人", subject: "模拟标题", messageID: "原始编号"
    )

    func testOrderAndLateUpdates() async throws {
        let dir = try folder()
        let log = DiagnosticLog(directory: dir)
        let first = log.begin(.sms, version: "0.1.0 (371)")
        let second = log.begin(.email, version: "0.1.0 (371)")
        await second.fail(.ledgerUnavailable)
        let result = try await LedgerBackend.inMemory().ingest(sample)
        await first.save(result)
        await first.finish([[.islandOff, .notificationSent]])
        let rows = try await DiagnosticLog(directory: dir).recent()
        XCTAssertEqual(rows.map(\.source), [.email, .sms])
        XCTAssertEqual(rows.last?.delivery, [[.islandOff, .notificationSent]])
        XCTAssertNil(rows.first?.delivery)
        for _ in 0..<499 { await log.begin(.screenshot, version: "1 (2)").fail(.imageUnreadable) }
        await first.finish([[.notificationOff]])
        let full = try await log.recent()
        XCTAssertEqual(full.count, 500)
        XCTAssertEqual(full.last?.source, .email)
        XCTAssertFalse(full.contains { $0.source == .sms })
    }

    func testSensitiveFieldsNeverReachLogOrShare() async throws {
        let dir = try folder()
        let log = DiagnosticLog(directory: dir)
        let backend = try LedgerBackend.inMemory()
        let ignored = try await backend.ingest(.init(text: "明天下午公园见", source: .sms))
        await log.begin(.sms, version: "1 (2)").save(ignored)
        let result = try await backend.ingest(sample)
        let ticket = log.begin(.sms, version: "模拟报错")
        await ticket.save(result)
        let rows = try await log.recent()
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.parts.first?.pending, .noMatchingAccount)
        let displays = rows.map { $0.rendered(localize: { $0 }) }
        let file = try await DiagnosticFiles.prepare(displays)
        defer { DiagnosticFiles.remove(file) }
        let text = try String(contentsOf: file.url, encoding: .utf8)
        XCTAssertEqual(text, displays.first?.text)
        XCTAssertEqual(file.url.lastPathComponent, "Tacito-Diagnostics.txt")
        XCTAssertTrue(text.contains(PendingReason.noMatchingAccount.displayName))
        XCTAssertTrue(text.contains("未记录通知结果"))
        let raw = try Data(contentsOf: dir.appendingPathComponent("diagnostics.sqlite"))
        for secret in ["模拟发件人", "模拟标题", "原始编号", "虚构商户甲", "12.50", "模拟报错", "尾号0427", "明天下午", try XCTUnwrap(result.ingestID)] {
            XCTAssertNil(raw.range(of: Data(secret.utf8)))
            XCTAssertFalse(text.contains(secret))
        }
    }

    func testInterleavedInputsAndInterruptedDelivery() async throws {
        let log = DiagnosticLog(directory: try folder())
        let backend = try LedgerBackend.inMemory()
        let result = try await backend.ingest(.init(text: "【招商银行】您尾号0001账户10月24日消费100.00元，手续费1.00元，服务费2.00元", source: .sms))
        XCTAssertEqual(result.items.count, 3)
        let first = log.begin(.sms, version: "1 (23)")
        let second = log.begin(.notification, version: "1 (24)")
        async let a: Void = first.save(result)
        async let b: Void = second.save(result)
        _ = await (a, b)
        let original = try await log.recent()
        XCTAssertEqual(original.count, 2)
        XCTAssertEqual(original.map(\.parts.count), [3, 3])
        await first.finish([[.notificationOff], [.activityDisabled, .notificationSent], [.activityUpdated]])
        let updated = try await log.recent()
        XCTAssertEqual(updated.map(\.source), [.notification, .sms])
        XCTAssertNil(updated[0].delivery)
        XCTAssertNil(original[1].delivery)
        let text = updated[1].rendered(localize: { $0 }).text
        XCTAssertTrue(text.contains("1 (23)"))
        XCTAssertTrue(text.contains("系统未允许实时活动 · 通知请求成功"))
        XCTAssertFalse(text.contains("未记录通知结果"))
        XCTAssertFalse(text.contains("100.00"))
    }

    func testBadDiagnosticFileCannotChangeLedger() async throws {
        let base = try folder()
        let dir = base.appendingPathComponent("broken")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("corrupt".utf8).write(to: dir.appendingPathComponent("diagnostics.sqlite"))
        let backend = try LedgerBackend.open(at: base.appendingPathComponent("ledger.sqlite"))
        _ = try await backend.addAccount(AccountDraft(name: "测试账户甲", bankID: "cmb", bankName: "招商银行", last4: "0427",
                                                      cardType: .debit, currency: .cny, paletteID: "ocean"))
        let result = try await backend.ingest(sample)
        XCTAssertEqual(result.diagnostics.parts.first?.category, .shortHistory)
        let broken = DiagnosticLog(directory: dir)
        let entry = broken.begin(.sms, version: "1 (2)")
        await entry.save(result)
        await entry.finish([[.notificationSent]])
        do {
            _ = try await broken.recent()
            XCTFail("读取损坏的库应提示失败")
        } catch {}
        let rows = try await backend.records()
        XCTAssertEqual(rows.map(\.record.amountMinor), [1250])
        let log = DiagnosticLog(directory: base.appendingPathComponent("diagnostics"))
        await log.begin(.sms, version: "1 (2)").save(result)
        let archive = base.appendingPathComponent("test.zip")
        _ = try await backend.exportData(to: archive)
        let data = try Data(contentsOf: archive)
        let entries = try ZipStore.entries(data)
        XCTAssertFalse(entries.contains { $0.name.lowercased().contains("diagnostic") })
        let backup = try XCTUnwrap(entries.first { $0.name.hasSuffix(".sqlite") })
        let copy = base.appendingPathComponent("backup.sqlite")
        try backup.data.write(to: copy)
        let tables = try SQLiteConnection(path: copy.path).query("SELECT name FROM sqlite_master WHERE type='table'") { $0.string(0) }
        XCTAssertFalse(tables.contains("diagnostics"))
        let before = try await log.recent()
        for mode in [ImportMode.merge, .replace] {
            _ = try await backend.importBackup(archive: data, mode: mode, keepFaceImage: { _ in false })
        }
        _ = try await backend.importDatabase(at: copy, mode: .replace, keepFaceImage: { _ in false })
        let after = try await log.recent()
        XCTAssertEqual(before.count, 1)
        XCTAssertEqual(before.map(\.id), after.map(\.id))
        let reopened = try LedgerBackend.open(at: base.appendingPathComponent("ledger.sqlite"))
        let newRows = try await reopened.records()
        XCTAssertEqual(newRows.map(\.record.amountMinor), [1250])
    }

    func testNotificationBranchesAndFallback() {
        let item = IngestItem(cardTail: nil, kind: .purchase, status: .posted, amountMinor: nil, currency: nil,
                              amountText: nil, result: .recorded, recordID: "local-only")
        let category = LedgerCategory(id: "local", type: .expense, parentID: nil, name: "测试", symbol: "star", sortOrder: 0)
        let choices = CategorySuggestions(groups: [.init(parent: category, children: [])])
        func skip(_ suggestions: CategorySuggestions?, failures: Bool = false, off: Bool = false) -> DiagnosticReason? {
            DiagnosticDelivery.skipActivity(failuresOnly: failures, islandOff: off, item: item, suggestions: suggestions, screenshot: false)
        }
        XCTAssertNil(skip(choices))
        XCTAssertEqual(skip(choices, failures: true), .failuresOnly)
        XCTAssertEqual(skip(choices, off: true), .islandOff)
        XCTAssertEqual(skip(nil), .suggestionsFailed)
        XCTAssertEqual(skip(CategorySuggestions()), .noChoices)
        XCTAssertEqual(skip(CategorySuggestions(autoCategory: category)), .hasCategory)
        for reason in [DiagnosticReason.activityDisabled, .activityFailed] {
            XCTAssertFalse(DiagnosticDelivery.accepted(reason))
        }
        for reason in [DiagnosticReason.activityStarted, .activityUpdated, .reminderStarted, .reminderUpdated] {
            XCTAssertTrue(DiagnosticDelivery.accepted(reason))
        }
    }

    func testFailureAndUnreadableScreenshot() async throws {
        let log = DiagnosticLog(directory: try folder())
        let backend = try LedgerBackend.inMemory()
        let result = try await backend.ingestScreenshot(text: "", capturedAt: nil)
        await log.begin(.screenshot, version: "1 (1)").save(result)
        await log.begin(.sms, version: "1 (1)").fail(.transactionFailed)
        let rows = try await log.recent()
        XCTAssertEqual(rows.map { $0.rendered(localize: { $0 }).summary }, ["入账操作失败", "截图没有认出付款"])
        XCTAssertTrue(rows.allSatisfy { $0.parts.isEmpty })
    }

    func testShareUsesOnlySafeFieldsAndFrozenSnapshot() async throws {
        let log = DiagnosticLog(directory: try folder())
        let item = IngestItem(cardTail: "9701", kind: .purchase, status: .posted, amountMinor: 8397265, currency: .usd,
                              amountText: "83972.65", result: .recorded, recordID: "private-id",
                              accountTitle: "虚构账户乙", counterparty: "虚构姓名丙")
        var result = IngestResult(ingestID: "private-ingest", outcome: .recorded, classification: .transaction,
                                  recordedCount: 1, mergedCount: 0, pendingCount: 0, summary: "私密描述", items: [item])
        result.diagnostics.parts = [DiagnosticPart(.recorded, category: .shortHistory)]
        let input = log.begin(.sms, version: "2.0 (123)")
        await input.save(result)
        await input.finish([[.activityDisabled, .notificationSent]])
        let snapshot = try await log.recent()
        let rows = snapshot.map { $0.rendered(localize: { $0 }) }
        await log.begin(.email, version: "2.1 (124)").fail(.transactionFailed)
        let share = try await DiagnosticFiles.prepare(rows)
        defer { DiagnosticFiles.remove(share) }
        let text = try String(contentsOf: share.url, encoding: .utf8)
        XCTAssertEqual(text, rows.first?.text)
        XCTAssertFalse(text.contains("2.1 (124)"))
        let encoded = try JSONEncoder().encode(snapshot)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [[String: Any]])
        XCTAssertEqual(Set(object[0].keys), ["id", "time", "source", "version", "classification", "decisions", "delivery"])
        XCTAssertFalse(text.contains(snapshot[0].id.uuidString))
        for secret in ["private-id", "private-ingest", "虚构账户乙", "虚构姓名丙", "私密描述", "8397265", "83972.65", "USD"] {
            XCTAssertNil(encoded.range(of: Data(secret.utf8)))
            XCTAssertFalse(text.contains(secret))
        }
        DiagnosticFiles.remove(share)
        let next = try await DiagnosticFiles.prepare(rows)
        defer { DiagnosticFiles.remove(next) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: share.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: next.url.path))
    }

    func testSeparateStoresAndFailedWrite() async throws {
        let base = try folder()
        let demo = DiagnosticLog(directory: base.appendingPathComponent("demo"))
        let regular = DiagnosticLog(directory: base.appendingPathComponent("regular"))
        let input = regular.begin(.sms, version: "1 (2)")
        let result = try await LedgerBackend.inMemory().ingest(sample)
        await input.save(result)
        await demo.begin(.screenshot, version: "1 (2)").fail(.imageUnreadable)
        await input.finish([[.activityFailed, .notificationSent]])
        let a = try await demo.recent()
        let b = try await regular.recent()
        XCTAssertEqual(a.map(\.source), [.screenshot])
        XCTAssertEqual(b.map(\.source), [.sms])
        XCTAssertNil(a.first?.delivery)
        XCTAssertEqual(b.first?.delivery, [[.activityFailed, .notificationSent]])
        let blocked = base.appendingPathComponent("file")
        try Data().write(to: blocked)
        let unavailable = DiagnosticLog(directory: blocked).begin(.email, version: "1 (2)")
        await unavailable.save(result)
        await unavailable.finish([[.noNotification]])
        XCTAssertEqual(try Data(contentsOf: blocked), Data())
    }

    func testLedgerRollbackPreservesErrorButNeverExportsIt() async throws {
        let log = DiagnosticLog(directory: try folder())
        let backend = try LedgerBackend.inMemory()
        _ = try await backend.addAccount(AccountDraft(name: "测试账户", bankID: "cmb", bankName: "招商银行", last4: "0427",
                                                      cardType: .debit, currency: .cny, paletteID: "ocean"))
        try await backend.database.write { db in
            try db.execute("""
                CREATE TEMP TRIGGER fail_sample AFTER INSERT ON records
                BEGIN SELECT RAISE(ABORT, 'private-error-detail'); END
                """)
        }
        let request = sample
        let input = log.begin(.sms, version: "1 (2)")
        do {
            _ = try await input.record { try await backend.ingest(request) }
            XCTFail("应把账本错误交回调用方")
        } catch {
            XCTAssertTrue(String(describing: error).contains("private-error-detail"))
        }
        let count = try await backend.recordCount()
        XCTAssertEqual(count, 0)
        let entries = try await log.recent()
        XCTAssertEqual(entries.count, 1)
        let displayed = entries[0].rendered(localize: { $0 })
        XCTAssertEqual(displayed.summary, "入账操作失败")
        XCTAssertFalse(displayed.text.contains("private-error-detail"))
        XCTAssertTrue(entries[0].parts.isEmpty)
    }
}
