import BKModel
import XCTest
@testable import BKBackend

extension CategoryLearningTests {
    func testScreenshotCardCommitsOnlyAnUnchangedPendingRecord() async throws {
        let backend = try await makeBackend()
        let item = try await spend(backend, at: "松林商店")
        let original = try await record(backend, item.recordID).record
        let lunch = try await category(backend, "午餐")
        let breakfast = try await category(backend, "早餐")
        XCTAssertNil(original.categoryID)

        var different = original
        different.amountMinor += 1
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
        XCTAssertEqual(rows.map(\.record.amountMinor), [original.amountMinor])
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
