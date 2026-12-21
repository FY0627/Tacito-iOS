import Foundation
import XCTest
@testable import BKBackend
import BKDatabase
import BKModel

extension ScreenshotTests {
    func box(_ text: String, _ x: Double, _ y: Double, width: Double = 0.20) -> ScreenTextLine {
        ScreenTextLine(text: text, x: x, y: y, width: width, height: 0.019)
    }

    func incomePage(_ amount: String, _ product: InterestProduct = .alipay) -> [ScreenTextLine] {
        let header = [box(product.rawValue, 0.4, 0.1), box("800.00", 0.4, 0.2)]
        switch product {
        case .alipay:
            return header + [box("昨日收益（元）", 0.1, 0.35), box("累计收益（元）", 0.4, 0.35),
                             box("+0.06", 0.1, 0.39), box(amount, 0.4, 0.39)]
        case .wechat:
            return header + [box("7日年化收益率", 0.1, 0.35), box("累计收益＞", 0.65, 0.35),
                             box("1.23%", 0.1, 0.39), box(amount, 0.65, 0.39), box("昨日 ¥0.03", 0.65, 0.43)]
        case .bank:
            return header + [box(amount, 0.1, 0.4), box("1.23%", 0.6, 0.4),
                             box("累计收益 (元)", 0.1, 0.44), box("综合7日年化 ①", 0.6, 0.44), box("从他行转入", 0.1, 0.6)]
        }
    }

    func testInterestReading() {
        for product in InterestProduct.allCases {
            let rows = incomePage("+1,234.56", product)
            XCTAssertEqual(InterestPage.read(rows), .value(product, 123456))
            for bad in ["***", "1.25%", "1,00.00", "12.3", "12.3O", "-2.00", ""] {
                XCTAssertEqual(InterestPage.read(incomePage(bad, product)), .unreadable)
            }
        }
        XCTAssertEqual(InterestPage.read(incomePage("￥0.00", .wechat)), .value(.wechat, 0))
        XCTAssertEqual(InterestPage.read(incomePage("10.00") + [box("11.00", 0.45, 0.39)]), .unreadable)
        XCTAssertEqual(InterestPage.read(incomePage("10.00", .bank) + [box("管理", 0.85, 0.1)]), .value(.bank, 1000))
        var ad = incomePage("10.00", .bank)
        ad[0].text = "开通" + InterestProduct.bank.rawValue
        XCTAssertEqual(InterestPage.read(ad), .unreadable)
        XCTAssertNil(InterestPage.read([box("支付成功", 0.3, 0.1), box("10.00", 0.3, 0.2)]))
    }

    func testInterestCandidates() async throws {
        let backend = try makeBackend()
        let card = try await addCard(backend)
        let credit = try await addCard(backend, last4: "1234", type: .credit)
        let other = try await addCard(backend, last4: "5678", bank: "icbc", bankName: "工商银行")
        let wallet = try await addWechat(backend)
        let accounts = [wallet, card, credit, other]
        XCTAssertEqual(InterestProduct.bank.candidates(accounts), [card])
        XCTAssertEqual(InterestProduct.wechat.candidates(accounts), [wallet])
        XCTAssertTrue(InterestProduct.alipay.candidates(accounts).isEmpty)
        var second = try await addCard(backend, last4: "5679")
        XCTAssertEqual(InterestProduct.bank.candidates(accounts + [second]), [card, second])
        second.archived = true
        XCTAssertEqual(InterestProduct.bank.candidates(accounts + [second]), [card])
    }
}

extension ScreenshotTests {
    @discardableResult
    func capture(_ backend: LedgerBackend, _ amount: String, _ minute: Int, _ product: InterestProduct = .alipay) async throws -> IngestResult {
        try await backend.ingestScreenshot(lines: incomePage(amount, product), capturedAt: now.addingTimeInterval(Double(minute) * 60), activeCapture: true)
    }

    func testInterestOnlyAdvancesForNewerGrowth() async throws {
        let backend = try makeBackend()
        let wallet = try await addAlipay(backend)
        let start = try await capture(backend, "10.00", 0)
        XCTAssertTrue(start.interestWithoutEntry)
        XCTAssertTrue(start.items.isEmpty)
        let earned = try await capture(backend, "12.30", 1)
        XCTAssertEqual(earned.recordedCount, 1)
        XCTAssertEqual(earned.items.first?.amountMinor, 230)
        for (value, minute) in [("12.30", 2), ("2.30", 3), ("12.30", 4), ("99.00", 0), ("12.80", 1)] {
            let skipped = try await capture(backend, value, minute)
            XCTAssertTrue(skipped.interestWithoutEntry)
            XCTAssertEqual(skipped.recordedCount, 0)
        }
        try await capture(backend, "12.80", 5)
        let records = try await backend.records(limit: 10).map(\.record)
        XCTAssertEqual(records.map(\.amountMinor), [50, 230])
        XCTAssertTrue(records.allSatisfy {
            $0.kind == .interestIncome && $0.direction == .inflow && $0.categoryID == "in.interest" && $0.accountID == wallet.id
        })
    }

    func testInterestRejectsImportedTextAndMissingAmount() async throws {
        let backend = try makeBackend()
        try await addWechat(backend)
        try await capture(backend, "0.00", 0, .wechat)
        let rows = incomePage("100.00", .wechat)
        let album = try await backend.ingestScreenshot(lines: rows, capturedAt: at(17, 0))
        let text = try await backend.ingestScreenshot(text: ScreenLayout.text(rows), capturedAt: at(17, 1))
        let missing = try await capture(backend, "***", 2, .wechat)
        for result in [album, text, missing] {
            XCTAssertEqual(result.recordedCount + result.pendingCount, 0)
            XCTAssertFalse(result.interestWithoutEntry)
        }
        let next = try await capture(backend, "0.08", 3, .wechat)
        XCTAssertEqual(next.items.first?.amountMinor, 8)
    }

    func testInterestWaitingForAccountAndRememberedChoice() async throws {
        let backend = try makeBackend()
        let result = try await capture(backend, "10.00", 0, .bank)
        XCTAssertEqual(result.pendingCount, 1)
        let credit = try await addCard(backend, last4: "1234", type: .credit)
        let card = try await addCard(backend)
        let pending = try await backend.pendingCount()
        XCTAssertEqual(pending, 0)
        let same = try await capture(backend, "10.00", 1, .bank)
        XCTAssertTrue(same.interestWithoutEntry)
        try await addCard(backend, last4: "8181")
        let ambiguous = try await capture(backend, "10.50", 2, .bank)
        XCTAssertEqual(ambiguous.pendingCount, 1)
        let items = try await backend.openPendingItems()
        let item = try XCTUnwrap(items.first)
        do {
            try await backend.confirmPending(id: item.id, accountID: credit.id)
            XCTFail("信用卡不能收这笔收益")
        } catch BackendError.accountNotACandidate {}
        try await backend.confirmPending(id: item.id, accountID: card.id)
        let next = try await capture(backend, "11.00", 3, .bank)
        XCTAssertEqual(next.recordedCount, 1)
        let records = try await backend.records(limit: 10).map(\.record)
        XCTAssertEqual(records.map(\.amountMinor), [50, 50])
        XCTAssertEqual(records.map(\.accountID), [card.id, card.id])
        XCTAssertEqual(records.last?.effectiveAt, now.addingTimeInterval(120))
    }

    func testInterestRollbackAndRetry() async throws {
        let backend = try makeBackend()
        try await addAlipay(backend)
        try await capture(backend, "0.00", 0)
        try backend.database.writeSync { try $0.execute("""
            CREATE TRIGGER reject_interest BEFORE INSERT ON records BEGIN SELECT RAISE(ABORT, 'test'); END;
            """) }
        do {
            try await capture(backend, "2.50", 1)
            XCTFail("流水应写入失败")
        } catch {}
        try backend.database.writeSync { try $0.execute("DROP TRIGGER reject_interest") }
        let retry = try await capture(backend, "2.50", 1)
        XCTAssertEqual(retry.items.first?.amountMinor, 250)
        let again = try await capture(backend, "2.50", 2)
        XCTAssertEqual(again.recordedCount, 0)
    }
}

extension ScreenshotTests {
    func testInterestDoesNotSwitchAwayFromArchivedChoice() async throws {
        let backend = try makeBackend()
        let first = try await addCard(backend)
        let second = try await addCard(backend, last4: "8877")
        try await capture(backend, "1.00", 0, .bank)
        let pending = try await backend.openPendingItems()
        try await backend.confirmPending(id: XCTUnwrap(pending.first).id, accountID: first.id)
        try await backend.setArchived(accountID: first.id, archived: true)
        let next = try await capture(backend, "2.00", 1, .bank)
        XCTAssertEqual(next.pendingCount, 1)
        let waiting = try await backend.openPendingItems()
        XCTAssertEqual(waiting.first?.candidateAccountIDs, [second.id])
        try await backend.confirmPending(id: XCTUnwrap(waiting.first).id, accountID: second.id)
        let forSecond = try await capture(backend, "2.01", 2, .bank)
        XCTAssertEqual(forSecond.items.first?.amountMinor, 1)
        let records = try await backend.records()
        XCTAssertEqual(records.map(\.record.accountID), [second.id])
    }

    func testInterestSeparateFromSameValueReceiptAndBackup() async throws {
        let backend = try makeBackend()
        let wallet = try await addWechat(backend)
        try await capture(backend, "5.00", 0, .wechat)
        try await capture(backend, "5.50", 1, .wechat)
        let text = wechatTransferIn.replacingOccurrences(of: "88.00", with: "0.50")
            .replacingOccurrences(of: "09:10:00", with: "16:01:00")
        let receipt = try await backend.ingestScreenshot(text: text, capturedAt: now.addingTimeInterval(60))
        XCTAssertEqual(receipt.recordedCount, 1)
        let balance = try await backend.balanceSummaries()[wallet.id]?.primary
        XCTAssertEqual(balance?.ledgerDerivedMinor, 100)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        defer { try? FileManager.default.removeItem(at: file) }
        _ = try await backend.exportData(to: file)
        let restored = try makeBackend()
        _ = try await restored.importBackup(archive: Data(contentsOf: file), mode: .replace, keepFaceImage: { _ in false })
        let same = try await capture(restored, "5.50", 2, .wechat)
        XCTAssertTrue(same.interestWithoutEntry)
        let more = try await capture(restored, "5.99", 3, .wechat)
        XCTAssertEqual(more.items.first?.amountMinor, 49)
    }

    func testInterestWalletAddedAfterTwoScreenshots() async throws {
        let backend = try makeBackend()
        try await capture(backend, "1.00", 0)
        try await capture(backend, "1.30", 1)
        try await addAlipay(backend)
        let records = try await backend.records()
        XCTAssertEqual(records.map(\.record.amountMinor), [30])
        let pending = try await backend.pendingCount()
        XCTAssertEqual(pending, 0)
    }

    func testInterestHonorsScreenTemplate() async throws {
        let backend = try makeBackend()
        let wallet = try await addAlipay(backend)
        let lines = incomePage("1.23")
        let template = try ScreenTemplates.build(text: ScreenLayout.text(lines), picks: [.amount: .init(row: 1, column: 0)]).get()
        _ = try await backend.saveScreenTemplate(ScreenTemplate(
            id: UUID().uuidString, name: "示例", anchors: template.anchors, fields: template.fields,
            kind: .income, direction: .inflow, accountID: wallet.id, createdAt: now
        ))
        let result = try await capture(backend, "1.23", 0)
        XCTAssertEqual(result.diagnostics.template, .screenTemplate)
        XCTAssertEqual(result.recordedCount, 1)
        XCTAssertEqual(try backend.database.readSync { try $0.scalarInt("SELECT COUNT(*) FROM interest_readings") }, 0)
    }
}

extension ScreenshotTests {
    func testInterestNoteDatesAndEditing() async throws {
        let backend = try makeBackend()
        try await addAlipay(backend)
        func shot(_ digits: String, _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 9) async throws -> IngestResult {
            let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
            return try await backend.ingestScreenshot(lines: incomePage(digits), capturedAt: date, activeCapture: true)
        }
        _ = try await shot("10.00", 2026, 12, 1)
        _ = try await shot("10.00", 2026, 12, 3)
        let first = try await shot("12.30", 2026, 12, 5)
        let firstRecord = try await backend.records()[0].record
        XCTAssertEqual(firstRecord.note, "余额宝 12/1–12/5")
        try await backend.updateNote(recordID: XCTUnwrap(first.items.first?.recordID), note: "自定义")
        let second = try await shot("12.80", 2026, 12, 5, 10)
        XCTAssertEqual(second.items.first?.amountMinor, 50)
        _ = try await shot("13.00", 2027, 1, 1)
        let rows = try await backend.records()
        XCTAssertEqual(rows.map(\.record.note), ["余额宝 2026/12/5–2027/1/1", "余额宝 12/5", "自定义"])
    }

    func testInterestNoteProductNames() async throws {
        let backend = try makeBackend()
        try await addWechat(backend)
        try await addCard(backend)
        for product in [InterestProduct.bank, .wechat] {
            try await capture(backend, "1.00", 0, product)
            try await capture(backend, "1.01", 1, product)
        }
        let rows = try await backend.records()
        XCTAssertEqual(Set(rows.map(\.record.note)), ["零钱通 10/24", "活期收益 10/24"])
    }
}
