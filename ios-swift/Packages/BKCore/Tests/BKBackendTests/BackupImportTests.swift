import Foundation
import XCTest
@testable import BKBackend
import BKDatabase
import BKModel

/// 导入导出的 zip（ADR 0019）：覆盖、增量、撤销、读不了的文件。商户、尾号、金额都是假的。
final class BackupImportTests: XCTestCase {
    func makeBackend() async throws -> (LedgerBackend, Account) {
        let backend = try LedgerBackend.inMemory(calendar: ParserSampleTests.calendar, clock: { ParserSampleTests.reference })
        let account = try await backend.addAccount(AccountDraft(name: "", bankID: "boc", bankName: "中国银行", last4: "8810", cardType: .credit, currency: .cny, paletteID: "ocean"))
        return (backend, account)
    }

    @discardableResult
    func spend(_ backend: LedgerBackend, minute: Int, at merchant: String) async throws -> String {
        let text = "您尾号8810的信用卡10月20日12:\(String(format: "%02d", minute))消费人民币\(10 + minute).00元，商户：\(merchant)。【中国银行】"
        let result = try await backend.ingest(IngestRequest(text: text, source: .sms, receivedAt: ParserSampleTests.reference.addingTimeInterval(Double(minute) * 60)))
        return try XCTUnwrap(result.items.first?.recordID)
    }

    func archive(_ backend: LedgerBackend) async throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try await backend.exportData(to: url)
        return try Data(contentsOf: url)
    }

    func counterparties(_ backend: LedgerBackend) async throws -> [String] {
        try await backend.records(limit: 100).compactMap(\.record.counterparty).sorted()
    }

    func testReplaceSwapsEverythingForTheBackup() async throws {
        let (source, _) = try await makeBackend()
        try await spend(source, minute: 1, at: "测试早餐")
        try await spend(source, minute: 2, at: "测试午餐")
        let zip = try await archive(source)

        let target = try LedgerBackend.inMemory(calendar: ParserSampleTests.calendar, clock: { ParserSampleTests.reference })
        _ = try await target.addAccount(AccountDraft(name: "", bankID: "icbc", bankName: "工商银行", last4: "9999", cardType: .debit, currency: .cny, paletteID: "crimson"))
        let info = try await target.backupInfo(archive: zip)
        XCTAssertEqual(info.records, 2)
        XCTAssertEqual(info.accounts, 1)

        let summary = try await target.importBackup(archive: zip, mode: .replace, keepFaceImage: { _ in false })
        XCTAssertEqual(summary.records, 2)
        let accounts = try await target.accounts()
        XCTAssertEqual(accounts.map(\.last4), ["8810"], "原来的工行卡没了，全部换成备份里的")
        let names = try await counterparties(target)
        XCTAssertEqual(names, ["测试午餐", "测试早餐"].sorted())
    }

    func testMergeAddsOnlyWhatIsMissing() async throws {
        let (source, _) = try await makeBackend()
        try await spend(source, minute: 1, at: "测试早餐")
        try await spend(source, minute: 2, at: "测试午餐")
        let pet = try await source.addCategory(CategoryDraft(type: .expense, parentID: nil, name: "宠物", symbol: "pawprint"))
        let food = try await spend(source, minute: 3, at: "测试猫粮")
        try await source.setCategory(recordID: food, categoryID: pet.id)
        let zip = try await archive(source)

        // 另一台手机（或重装后）：同一张卡重新添加过（编号不同），同一条通知也记过，还有自己的一笔
        let (target, card) = try await makeBackend()
        try await spend(target, minute: 1, at: "测试早餐")
        try await spend(target, minute: 4, at: "测试晚餐")
        let localPet = try await target.addCategory(CategoryDraft(type: .expense, parentID: nil, name: "宠物", symbol: "pawprint"))

        let summary = try await target.importBackup(archive: zip, mode: .merge, keepFaceImage: { _ in true })
        XCTAssertEqual(summary.records, 2, "午餐和猫粮是新的")
        XCTAssertEqual(summary.existingRecords, 1, "早餐是同一条通知，不再加")
        XCTAssertEqual(summary.accounts, 0)
        XCTAssertEqual(summary.existingAccounts, 1)
        XCTAssertEqual(summary.categories, 0, "同名的「宠物」就是这里的那个")

        let accounts = try await target.accounts()
        XCTAssertEqual(accounts.map(\.id), [card.id], "同一家银行、同一个尾号、同一种卡就是同一张")
        let rows = try await target.records(limit: 100)
        XCTAssertEqual(rows.count, 4)
        XCTAssertTrue(rows.allSatisfy { $0.record.accountID == card.id })
        XCTAssertEqual(rows.first { $0.record.counterparty == "测试猫粮" }?.record.categoryID, localPet.id)

        let again = try await target.importBackup(archive: zip, mode: .merge, keepFaceImage: { _ in true })
        XCTAssertEqual(again.records, 0, "再导入一次什么也不加")
        let count = try await target.records(limit: 100).count
        XCTAssertEqual(count, 4)
    }

    func testCopyTakenBeforeImportUndoesIt() async throws {
        let (source, _) = try await makeBackend()
        try await spend(source, minute: 1, at: "测试早餐")
        let zip = try await archive(source)

        let (target, _) = try await makeBackend()
        try await spend(target, minute: 5, at: "测试晚餐")
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: copy) }
        try await target.saveDatabaseCopy(to: copy)
        _ = try await target.importBackup(archive: zip, mode: .replace, keepFaceImage: { _ in true })
        let replaced = try await counterparties(target)
        XCTAssertEqual(replaced, ["测试早餐"])

        _ = try await target.importDatabase(at: copy, mode: .replace, keepFaceImage: { _ in true })
        let restored = try await counterparties(target)
        XCTAssertEqual(restored, ["测试晚餐"])
    }

    func testUnreadableAndNewerBackupsAreRefused() async throws {
        let (target, _) = try await makeBackend()
        do {
            _ = try await target.importBackup(archive: Data("不是 zip".utf8), mode: .merge, keepFaceImage: { _ in true })
            XCTFail("不是 zip")
        } catch {
            XCTAssertEqual(error as? BackendError, .backupUnreadable)
        }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let newer = try SQLiteConnection(path: url.path)
            try Migrations.migrate(newer)
            try newer.setUserVersion(Migrations.latestVersion + 1)
        }
        do {
            _ = try await target.importDatabase(at: url, mode: .replace, keepFaceImage: { _ in true })
            XCTFail("比 App 新的备份")
        } catch {
            XCTAssertEqual(error as? BackendError, .backupTooNew)
        }
        let count = try await target.records(limit: 10).count
        XCTAssertEqual(count, 0, "导入失败什么也不改")
    }
}

extension BackupImportTests {
    func testInterestBackupRemapsAccountAndKeepsNewerReading() async throws {
        let (source, account) = try await makeBackend()
        let when = ParserSampleTests.reference
        try source.database.writeSync { db in
            try db.run("INSERT INTO interest_readings VALUES (?, 'fund', 1230, ?)", [account.id, when])
            try ScreenChoiceDAO.pick(db, pageKey: "interest:fund", field: .account, value: account.id, rich: true, at: when)
        }
        let zip = try await archive(source)
        for mode in [ImportMode.replace, .merge] {
            let (target, local) = try await makeBackend()
            let id = mode == .merge ? local.id : account.id
            _ = try await target.importBackup(archive: zip, mode: mode, keepFaceImage: { _ in false })
            try target.database.readSync { db in
                XCTAssertEqual(try db.scalarInt("SELECT total_minor FROM interest_readings WHERE account_id = ?", [id]), 1230)
                XCTAssertEqual(try db.queryOne("SELECT captured_at FROM interest_readings") { $0.date(0) }, when)
                XCTAssertEqual(try ScreenChoiceDAO.find(db, pageKey: "interest:fund", field: .account)?.value, id)
            }
            try target.database.writeSync { db in
                _ = try db.run("UPDATE interest_readings SET total_minor = 1290, captured_at = captured_at + 1")
            }
            _ = try await target.importBackup(archive: zip, mode: .merge, keepFaceImage: { _ in false })
            XCTAssertEqual(try target.database.readSync { try InterestReadingDAO.latest($0, accountID: id, product: "fund")?.totalMinor }, 1290)
        }
    }
}

extension BackupImportTests {
    func testRecoveryMergeBothWaysAndPartialTransferRollback() async throws {
        let before = try LedgerBackend.inMemory()
        let ledger = ForeignLedger(app: .qianji, entries: [
            ForeignEntry(originalID: "1", kind: .expense, time: ParserSampleTests.reference, amountMinor: 250, account: "甲"),
            ForeignEntry(originalID: "2", kind: .transfer, time: ParserSampleTests.reference, amountMinor: 3000, account: "甲", toAccount: "乙", feeMinor: 100)
        ])
        _ = try await before.importOtherApp(ledger, currency: .cny)
        let old = try await archive(before)
        let restored = try LedgerBackend.inMemory()
        _ = try await restored.importBackup(archive: old, mode: .replace, keepFaceImage: { _ in false })
        for row in try await restored.records() { try await restored.deleteRecord(id: row.record.id) }
        var editedFile = ledger
        for i in editedFile.entries.indices { editedFile.entries[i].note = "本机修改" }
        let preview = try await restored.previewOtherApp(editedFile, currency: .cny)
        let result = try await restored.importSelection(preview, checked: [], recovering: preview.selectableRecovery, currency: .cny)
        XCTAssertEqual(result.recovered, 2)
        let stats = try await restored.stats(from: nil, to: nil)
        XCTAssertEqual(stats.currencies.first?.expenseMinor, 350)
        XCTAssertEqual(stats.currencies.first?.transferMinor, 3000)
        let newer = try await archive(restored)
        let empty = try LedgerBackend.inMemory()
        _ = try await empty.importBackup(archive: newer, mode: .replace, keepFaceImage: { _ in false })
        let copied = try await empty.stats(from: nil, to: nil)
        // 转入、转出金额相同，统计同额时的顺序不固定，按类型核对。
        let original = try XCTUnwrap(stats.currencies.first)
        let copy = try XCTUnwrap(copied.currencies.first)
        XCTAssertEqual(copy.recordCount, 4)
        XCTAssertEqual(copy.expenseMinor, 350)
        XCTAssertEqual(copy.transferMinor, 3000)
        XCTAssertEqual(copy.byKind.sorted { $0.kind.rawValue < $1.kind.rawValue },
                       original.byKind.sorted { $0.kind.rawValue < $1.kind.rawValue })
        XCTAssertEqual(copy.expenseCategories, original.expenseCategories)
        for (target, zip) in [(before, newer), (restored, old)] {
            for _ in 1...2 {
                let added = try await target.importBackup(archive: zip, mode: .merge, keepFaceImage: { _ in false })
                XCTAssertEqual(added.records, 0)
                XCTAssertEqual(added.existingRecords, 4)
            }
            let counts = try await target.database.read { db in
                try ["records", "record_evidence", "ingests"].map { try db.scalarInt("SELECT COUNT(*) FROM " + $0) }
            }
            XCTAssertEqual(counts, [4, 4, 2])
        }
        let edited = try await restored.database.read { try $0.scalarInt("SELECT COUNT(*) FROM records WHERE note = '本机修改'") }
        XCTAssertEqual(edited, 3, "手续费没有主账的备注")
        let half = try await before.database.read { try $0.queryOne("SELECT id FROM records WHERE part_index = 2") { $0.string(0) } }
        try await before.deleteRecord(id: XCTUnwrap(half))
        _ = try await before.addAccount(.pocket(name: "不应写入", type: .wallet, currency: .cny, paletteID: "ocean"))
        let partial = try await archive(before)
        do {
            _ = try await restored.importBackup(archive: partial, mode: .merge, keepFaceImage: { _ in false })
            XCTFail("转账缺一边必须回滚")
        } catch {}
        let names = try await restored.accounts().map(\.name)
        XCTAssertFalse(names.contains("不应写入"))
    }
}

extension BackupImportTests {
    func testRestoredRowsFromDifferentSourcesAreNotMatchedByAmount() async throws {
        let a = try LedgerBackend.inMemory()
        let b = try LedgerBackend.inMemory()
        for (backend, id) in [(a, "one"), (b, "two")] {
            let file = ForeignLedger(app: .qianji, entries: [
                ForeignEntry(originalID: id, kind: .expense, time: ParserSampleTests.reference, amountMinor: 100, account: "甲")
            ])
            _ = try await backend.importOtherApp(file, currency: .cny)
            for row in try await backend.records() { try await backend.deleteRecord(id: row.record.id) }
            let preview = try await backend.previewOtherApp(file, currency: .cny)
            _ = try await backend.importSelection(preview, checked: [], recovering: preview.selectableRecovery, currency: .cny)
        }
        let zip = try await archive(b)
        for expected in [1, 0] {
            let result = try await a.importBackup(archive: zip, mode: .merge, keepFaceImage: { _ in false })
            XCTAssertEqual(result.records, expected)
        }
        let records = try await a.records()
        XCTAssertEqual(records.count, 2)
    }
}
