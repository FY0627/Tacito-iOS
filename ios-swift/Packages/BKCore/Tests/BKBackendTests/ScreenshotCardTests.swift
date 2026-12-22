import BKModel
import XCTest
@testable import BKBackend

extension CategoryLearningTests {
    func testScreenshotCardCommitsOnlyAnUnchangedPendingRecord() async throws {
        let backend = try await makeBackend()
        let item = try await spend(backend, at: "松林商店")
        let original = try await backend.recordDetail(id: XCTUnwrap(item.recordID))
        let lunch = try await category(backend, "午餐")
        let breakfast = try await category(backend, "早餐")
        XCTAssertNil(original.row.record.categoryID)

        var different = original
        different.row.record.amountMinor += 1
        let stale = try await backend.confirmCardCategory(for: different, categoryID: lunch.id)
        let missing = try await backend.confirmCardCategory(for: original, categoryID: "not-a-category")
        XCTAssertFalse(stale)
        XCTAssertFalse(missing)
        let saved = try await backend.confirmCardCategory(for: original, categoryID: lunch.id)
        let repeated = try await backend.confirmCardCategory(for: original, categoryID: breakfast.id)
        XCTAssertTrue(saved)
        XCTAssertFalse(repeated)
        let rows = try await backend.records()
        XCTAssertEqual(rows.map(\.record.categoryID), [lunch.id])
        XCTAssertEqual(rows.map(\.record.amountMinor), [original.row.record.amountMinor])
    }
}

extension CategoryLearningTests {
    func testMergedScreenshotOnlyPromptsOnFirstCapture() {
        func input(_ id: String, _ source: SourceKind) -> RecordEvidence {
            RecordEvidence(ingestID: id, source: source, sender: nil, receivedAt: nil, processedAt: Date(), rawText: nil)
        }
        let merged = [input("sms", .sms), input("a", .screenshot)]
        XCTAssertTrue(DiagnosticDelivery.firstScreenshot(merged, ingestID: "a"))
        XCTAssertFalse(DiagnosticDelivery.firstScreenshot(merged, ingestID: "b"))
        XCTAssertFalse(DiagnosticDelivery.firstScreenshot(merged + [input("b", .screenshot)], ingestID: "b"))
    }

    func testPendingPromptRoutingAndFallback() {
        for all in [true, false] {
            for mode in [PendingPrompt.IslandMode.all, .reminder] {
                for delivery in [PendingPrompt.Delivery.off, .island, .summary] {
                    let prompt = PendingPrompt(delivery: delivery, islandMode: mode)
                    XCTAssertEqual(prompt.route(screenshot: true, ordinaryAll: all), delivery)
                    XCTAssertEqual(prompt.route(screenshot: false, ordinaryAll: all),
                                   all && delivery == .island ? .island : .off)
                }
            }
        }
        XCTAssertFalse(DiagnosticDelivery.cardWasShown(elapsed: .milliseconds(999)))
        XCTAssertTrue(DiagnosticDelivery.cardWasShown(elapsed: .seconds(1)))
    }
}

extension IngestTests {
    func testScreenshotCardCannotOverwriteMergedEvidence() async throws {
        let backend = try makeBackend()
        try await addAccount(backend, last4: "0427")
        let first = try await backend.ingest(IngestRequest(text: purchase, source: .sms, sender: "95555"))
        let id = try XCTUnwrap(first.items.first?.recordID)
        let snapshot = try await backend.recordDetail(id: id)
        let merged = try await backend.ingest(IngestRequest(text: purchase + "  ", source: .sms, sender: "95555"))
        XCTAssertEqual(merged.items.first?.result, .merged)
        let latest = try await backend.recordDetail(id: id)
        XCTAssertEqual(snapshot.row.record, latest.row.record)
        XCTAssertNotEqual(snapshot.evidence.count, latest.evidence.count)
        let saved = try await backend.confirmCardCategory(for: snapshot, categoryID: "ex.food")
        XCTAssertFalse(saved)
        let final = try await backend.recordDetail(id: id)
        XCTAssertNil(final.row.record.categoryID)
    }
}

extension CategoryLearningTests {
    func testScreenshotCardDeletedRecordAndIndependentSelections() async throws {
        let backend = try await makeBackend()
        let first = try await spend(backend, at: "小风车商铺")
        let second = try await spend(backend, at: "海星小铺")
        let a = try await backend.recordDetail(id: XCTUnwrap(first.recordID))
        let b = try await backend.recordDetail(id: XCTUnwrap(second.recordID))
        let lunch = try await category(backend, "午餐")
        let before = try await backend.records()
        _ = try await backend.previewSuggestions(a.row.record)
        let after = try await backend.records()
        XCTAssertEqual(before.map(\.record), after.map(\.record))
        try await backend.deleteRecord(id: a.row.id)
        let stale = try await backend.confirmCardCategory(for: a, categoryID: lunch.id)
        let saved = try await backend.confirmCardCategory(for: b, categoryID: lunch.id)
        XCTAssertFalse(stale)
        XCTAssertTrue(saved)
        let remaining = try await backend.records()
        XCTAssertEqual(remaining.map(\.id), [b.row.id])
        XCTAssertEqual(remaining.first?.record.categoryID, lunch.id)
    }
}

extension ScreenshotTests {
    func testScreenshotCardUsesOriginalIngestAndPreservesBalance() async throws {
        let backend = try makeBackend()
        let wallet = try await addWechat(backend)
        let result = try await backend.ingestScreenshot(text: wechatDetail, capturedAt: now)
        let id = try XCTUnwrap(result.items.first?.recordID)
        let detail = try await backend.recordDetail(id: id)
        XCTAssertTrue(DiagnosticDelivery.firstScreenshot(detail.evidence, ingestID: result.ingestID))
        let before = try await backend.receiptBalance(accountID: wallet.id)
        let saved = try await backend.confirmCardCategory(for: detail, categoryID: "ex.food")
        XCTAssertTrue(saved)
        let after = try await backend.receiptBalance(accountID: wallet.id)
        XCTAssertEqual(before, after)
        let rows = try await backend.records()
        XCTAssertEqual(rows.map(\.id), [id])
        XCTAssertEqual(rows.first?.record.categoryID, "ex.food")
    }
}
