import Foundation
import XCTest
@testable import BKBackend
import BKDatabase
import BKModel

extension IngestTests {
    private func notice(_ n: Int, title: String = "示例个人理财", source: SourceKind = .auto, sender: String? = nil) -> IngestRequest {
        let code = n == 1 ? "AB100Z000001" : "XY200Q00000\(n)"
        let body = "HKD\(10 + n).35已成功于2026-10-2\(3+n) 16:0\(n)转账至户口 / 识别代号+86-130000\(n)****。[交易号码: \(code)] 查看详情。"
        return IngestRequest(text: title.isEmpty ? body : title + "\n" + body, source: source, sender: sender,
                             receivedAt: now.addingTimeInterval(Double(n * 60)))
    }

    private func exampleCard(_ backend: LedgerBackend, _ tail: String = "0004") async throws -> Account {
        try await addAccount(backend, bank: "example", bankName: "示例银行", last4: tail, currency: .hkd)
    }

    private func choose(_ backend: LedgerBackend, _ request: IngestRequest, _ card: Account) async throws {
        let result = try await backend.ingest(request)
        XCTAssertEqual(result.items.first?.result, .pending(.missingCardTail))
        let items = try await backend.openPendingItems()
        let item = try XCTUnwrap(items.first { $0.ingestID == result.ingestID })
        try await backend.confirmPending(id: item.id, accountID: card.id)
    }

    func testMessageChoiceRemembersOnceAndAsksWhenAnotherCardAppears() async throws {
        let b = try makeBackend()
        let card = try await exampleCard(b)
        try await choose(b, notice(1), card)
        let next = try await b.ingest(notice(2))
        XCTAssertEqual(next.recordedCount, 1, next.summary)
        XCTAssertEqual(next.items.first?.amountMinor, 1235)
        let other = try await exampleCard(b, "0005")
        let third = try await b.ingest(notice(3))
        XCTAssertEqual(third.pendingCount, 1)
        let balances = try await b.balanceSummaries()
        XCTAssertEqual(balances[card.id]?.primary?.ledgerDerivedMinor, -2370)
        XCTAssertEqual(balances[other.id]?.primary?.ledgerDerivedMinor, 0)
    }

    func testMessageChoiceCorrectionFollowsTheEditedRecord() async throws {
        let b = try makeBackend()
        let a = try await exampleCard(b)
        try await choose(b, notice(1), a)
        let next = try await b.ingest(notice(2))
        let id = try XCTUnwrap(next.items.first?.recordID)
        let second = try await exampleCard(b, "0005")
        let r = try await b.recordDetail(id: id).row.record
        try await b.updateRecord(id: id, RecordEdit(accountID: second.id, amountMinor: r.amountMinor, currency: r.currency,
            direction: r.direction, kind: r.kind, counterparty: r.counterparty, time: nil, note: r.note))
        let ambiguous = try await b.ingest(notice(3))
        XCTAssertEqual(ambiguous.pendingCount, 1)
        let balances = try await b.balanceSummaries()
        XCTAssertEqual(balances[a.id]?.primary?.ledgerDerivedMinor, -1135)
        XCTAssertEqual(balances[second.id]?.primary?.ledgerDerivedMinor, -1235)
        try await b.setArchived(accountID: a.id, archived: true)
        let third = try await b.ingest(notice(4))
        let last = try await b.recordDetail(id: XCTUnwrap(third.items.first?.recordID))
        XCTAssertEqual(last.row.record.accountID, second.id)
        let rows = try await b.records(accountID: second.id)
        XCTAssertEqual(rows.map(\.record.amountMinor).sorted(), [1235, 1435])
    }

    func testMessageChoiceSeparatesSendersAndRequiresSource() async throws {
        for source in [SourceKind.sms, .email, .notification] {
            let b = try makeBackend()
            let a = try await exampleCard(b)
            let sender = source == .email ? "account@example.invalid" : "示例个人理财"
            try await choose(b, notice(1, title: "", source: source, sender: sender), a)
            let good = try await b.ingest(notice(2, title: "", source: source, sender: sender))
            XCTAssertEqual(good.recordedCount, 1, good.summary)
            let different = try await b.ingest(notice(3, title: "", source: source, sender: "另一家银行"))
            XCTAssertEqual(different.pendingCount, 1)
        }
        let b = try makeBackend()
        let a = try await exampleCard(b)
        try await choose(b, notice(1, title: ""), a)
        let noSender = try await b.ingest(notice(2, title: ""))
        XCTAssertEqual(noSender.pendingCount, 1)
    }

    func testMessageChoiceBackupRemapsAccount() async throws {
        let source = try makeBackend()
        let a = try await exampleCard(source)
        try await choose(source, notice(1), a)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try await source.exportData(to: url)
        let zip = try Data(contentsOf: url)
        for mode in [ImportMode.replace, .merge] {
            let target = try makeBackend()
            let local = try await exampleCard(target)
            XCTAssertNotEqual(local.id, a.id)
            _ = try await target.importBackup(archive: zip, mode: mode, keepFaceImage: { _ in false })
            let result = try await target.ingest(notice(2))
            XCTAssertEqual(result.recordedCount, 1, result.summary)
            let rows = try await target.records()
            XCTAssertEqual(rows.count, 2)
            XCTAssertEqual(Set(rows.map(\.record.accountID)), [mode == .replace ? a.id : local.id])
        }
    }

    func testMessageChoiceDoesNotOverrideBindingTailOrTemplate() async throws {
        let b = try makeBackend()
        let a = try await exampleCard(b)
        let other = try await addAccount(b, last4: "8484", currency: .hkd)
        try await choose(b, notice(1), a)
        var bound = notice(2)
        bound.boundAccountID = other.id
        let result = try await b.ingest(bound)
        XCTAssertEqual(result.pendingCount, 1)
        var tail = notice(3)
        tail.text = tail.text.replacingOccurrences(of: "HKD", with: "您尾号8484的账户HKD")
        let explicit = try await b.ingest(tail)
        XCTAssertEqual(explicit.items.first?.cardTail, "8484")
        let text = MessageParser.cleaned(notice(1).text, source: .auto)
        let pieces = try MessageTemplates.build(sample: text, amount: (text as NSString).range(of: "11.35"),
                                               cardTail: nil, counterparty: nil).get()
        _ = try await b.saveTemplate(MessageTemplate(id: UUID().uuidString, name: "测试", pieces: pieces,
            kind: .transferOut, direction: .outflow, createdAt: now, accountID: other.id))
        let templated = try await b.ingest(notice(4))
        XCTAssertEqual(templated.items.first?.cardTail, "8484")
    }

    func testMessageChoiceArchivedOrDeletedCardIsNotUsed() async throws {
        for delete in [false, true] {
            let b = try makeBackend()
            let a = try await exampleCard(b)
            try await choose(b, notice(1), a)
            if delete { try await b.deleteAccount(id: a.id) }
            else { try await b.setArchived(accountID: a.id, archived: true) }
            let result = try await b.ingest(notice(2))
            XCTAssertEqual(result.pendingCount, 1)
        }
    }

    func testMessageChoiceKeepsDistinctPaymentsAndPairsTransfers() async throws {
        let b = try makeBackend()
        let a = try await exampleCard(b)
        let other = try await addAccount(b, last4: "8484", currency: .hkd)
        try await choose(b, notice(1), a)
        let first = try await b.ingest(notice(2))
        XCTAssertEqual(first.recordedCount, 1)
        let incoming = try await b.ingest(IngestRequest(text: "您尾号8484账户2026-10-25 16:03转入HKD12.35。",
            source: .sms, receivedAt: now.addingTimeInterval(180)))
        XCTAssertEqual(incoming.diagnostics.parts.first?.transfer, .paired)
        var another = notice(2)
        another.text = another.text.replacingOccurrences(of: "XY200Q000002", with: "XX300M000003")
        let second = try await b.ingest(another)
        XCTAssertEqual(second.recordedCount, 1)
        let balances = try await b.balanceSummaries()
        XCTAssertEqual(balances[a.id]?.primary?.ledgerDerivedMinor, -3605)
        XCTAssertEqual(balances[other.id]?.primary?.ledgerDerivedMinor, 1235)
    }

    func testMessageChoiceStillMergesSameOrderFromSMS() async throws {
        let b = try makeBackend()
        let a = try await exampleCard(b)
        try await choose(b, notice(1), a)
        _ = try await b.ingest(notice(2))
        let sms = try await b.ingest(IngestRequest(text: "您尾号0004账户2026-10-25 16:02转出HKD12.35。",
            source: .sms, receivedAt: now.addingTimeInterval(130)))
        XCTAssertEqual(sms.mergedCount, 1)
        let rows = try await b.records()
        XCTAssertEqual(rows.count, 2)
    }

    func testMessageChoiceRecipientIsNotThePayersCard() async throws {
        let b = try makeBackend()
        let a = try await exampleCard(b)
        _ = try await addAccount(b, last4: "8484", currency: .hkd)
        try await choose(b, notice(1), a)
        var changed = notice(2)
        changed.text = changed.text.replacingOccurrences(of: "+86-1300002****", with: "+852-****8484")
        let result = try await b.ingest(changed)
        XCTAssertEqual(result.items.first?.cardTail, a.last4)
        XCTAssertEqual(result.recordedCount, 1)
    }

    func testMessageChoiceTitleSeparateAndInline() async throws {
        let b = try makeBackend()
        let a = try await exampleCard(b)
        try await choose(b, notice(1, source: .notification), a)
        let result = try await b.ingest(notice(2, title: "", source: .notification, sender: "示例个人理财"))
        XCTAssertEqual(result.recordedCount, 1)
        let conflict = try await b.ingest(notice(3, source: .notification, sender: "另一家银行"))
        XCTAssertEqual(conflict.pendingCount, 1)
        let items = try await b.openPendingItems()
        try await b.confirmPending(id: XCTUnwrap(items.first?.id), accountID: a.id)
        let stillConflicting = try await b.ingest(notice(4, source: .notification, sender: "另一家银行"))
        XCTAssertEqual(stillConflicting.pendingCount, 1)
    }

    func testMessageChoiceConfirmationRollsBackWithLedger() async throws {
        let b = try makeBackend()
        let a = try await exampleCard(b)
        _ = try await b.ingest(notice(1))
        let original = try await b.openPendingItems()
        let id = try XCTUnwrap(original.first?.id)
        try await b.database.write { db in
            try db.execute("""
                CREATE TRIGGER fail_choice BEFORE UPDATE OF message_choice_key ON records
                BEGIN SELECT RAISE(ABORT, 'test rollback'); END;
                """)
        }
        do {
            try await b.confirmPending(id: id, accountID: a.id)
            XCTFail("模拟写入失败应回滚")
        } catch is SQLiteError {}
        let open = try await b.openPendingItems()
        let count = try await b.recordCount()
        let balances = try await b.balanceSummaries()
        let choices = try await b.database.read { try $0.scalarInt("SELECT COUNT(*) FROM message_account_choices") }
        XCTAssertEqual(open.map(\.id), [id])
        XCTAssertEqual(count, 0)
        XCTAssertEqual(balances[a.id]?.primary?.ledgerDerivedMinor, 0)
        XCTAssertEqual(choices, 0)
    }

    func testMessageChoiceFollowsCorrectionWithoutChangingOlderRecords() async throws {
        let b = try makeBackend()
        let a = try await exampleCard(b)
        let other = try await addAccount(b, last4: "8484", currency: .hkd)
        try await choose(b, notice(1), a)
        let next = try await b.ingest(notice(2))
        let record = try await b.recordDetail(id: XCTUnwrap(next.items.first?.recordID)).row.record
        try await b.updateRecord(id: record.id, RecordEdit(accountID: other.id, amountMinor: record.amountMinor,
            currency: record.currency, direction: record.direction, kind: record.kind, counterparty: record.counterparty,
            time: nil, note: record.note))
        let result = try await b.ingest(notice(3))
        XCTAssertEqual(result.items.first?.cardTail, "8484")
        let balances = try await b.balanceSummaries()
        XCTAssertEqual(balances[a.id]?.primary?.ledgerDerivedMinor, -1135)
        XCTAssertEqual(balances[other.id]?.primary?.ledgerDerivedMinor, -2570)
    }
}
