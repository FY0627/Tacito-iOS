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
