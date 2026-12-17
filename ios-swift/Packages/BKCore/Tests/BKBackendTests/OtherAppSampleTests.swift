import Foundation
import XCTest
@testable import BKBackend

/// 用户从别家 App 导出的真样本（计划 R02、R04、R05 的验收）。样本只在本机：工作区根目录的 `import-samples/<App 名>/`，
/// 哪个仓库都不进；`check-local.sh` 看到有就挂进来，设 `OTHER_APP_SAMPLES_DIR`。没有就跳过。
/// 断言里只写样本里编的账户名和金额（样本清单让用户编的），不写真账。
final class OtherAppSampleTests: XCTestCase {
    private var samples: URL!
    private var folder: URL!

    override func setUpWithError() throws {
        guard let dir = ProcessInfo.processInfo.environment["OTHER_APP_SAMPLES_DIR"], !dir.isEmpty else {
            throw XCTSkip("没有本机样本（OTHER_APP_SAMPLES_DIR）")
        }
        samples = URL(fileURLWithPath: dir)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("other-samples-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    /// 某家样本文件夹里的文件（没有就跳过）
    func files(_ app: String) throws -> [URL] {
        let dir = samples.appendingPathComponent(app)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        let urls = names.filter { !$0.hasPrefix(".") }.sorted().map { dir.appendingPathComponent($0) }
        if urls.isEmpty { throw XCTSkip("没有\(app)的样本") }
        return urls
    }

    func recognize(_ url: URL) throws -> OtherAppFile? {
        OtherAppFile.recognize(try ForeignFile.read(url, work: folder.appendingPathComponent(UUID().uuidString + ".db")))
    }

    func testQianwanSamplesAreRecognized() throws {
        for url in try files("千万记账") where url.pathExtension == "db" {
            XCTAssertEqual(try recognize(url)?.app, .qianwan, url.lastPathComponent)
        }
    }

    /// R05 验收：12 笔（10 笔收支、2 笔转账）导入，4 笔余额变更不导；整理账户页的余额和用户 12-17 在千万记账里看到的一样；
    /// 分类只多一个大类（用户自己加的测试大类）
    func testQianwanSampleImports() async throws {
        for url in try files("千万记账") where url.pathExtension == "db" {
            guard case .qianwan(let db) = try recognize(url) else { return XCTFail("没认出 \(url.lastPathComponent)") }
            let ledger = try QianwanReader.read(db, currency: .cny)
            let backend = try LedgerBackend.inMemory(calendar: ParserSampleTests.calendar, clock: { ParserSampleTests.reference })
            let before = try await backend.categories().filter(\.isTopLevel).count
            let summary = try await backend.importOtherApp(ledger, currency: .cny)
            XCTAssertEqual(summary.imported, 12)
            XCTAssertEqual(ledger.entries.filter { $0.kind == .transfer }.count, 2)
            XCTAssertEqual(summary.skipped.map(\.type), Array(repeating: "余额变更", count: 4))
            let balances = Dictionary(uniqueKeysWithValues: summary.newAccounts.map { ($0.name, $0.balanceMinor) })
            XCTAssertEqual(balances, ["现金": 47_750, "微信": 76_266, "支付宝": 96_500, "测试储蓄卡0001": 504_321, "测试信用卡0002": -16_000])
            XCTAssertEqual(summary.newAccounts.first { $0.name == "测试储蓄卡0001" }?.last4, "0001")
            let after = try await backend.categories().filter(\.isTopLevel).count
            XCTAssertEqual(after - before, 1)
        }
    }

    /// R04 验收：13 行全认出、全导入；加上建账户时在钱迹里填的初始余额，余额和用户 12-17 在钱迹里看到的一样
    func testQianjiSampleImports() async throws {
        for url in try files("钱迹") where url.pathExtension == "xlsx" {
            guard let file = try recognize(url), file.app == .qianji else { return XCTFail("没认出 \(url.lastPathComponent)") }
            let ledger = try file.ledger(currency: .cny, calendar: ParserSampleTests.calendar)
            XCTAssertEqual(ledger.entries.count, 13)
            XCTAssertTrue(ledger.skipped.isEmpty)
            let backend = try LedgerBackend.inMemory(calendar: ParserSampleTests.calendar, clock: { ParserSampleTests.reference })
            let summary = try await backend.importOtherApp(ledger, currency: .cny)
            XCTAssertEqual(summary.imported, 13)
            let opening: [String: Int64] = ["现金": 50_000, "测试储蓄卡": 1_000_000, "微信": 20_000, "测试信用卡": 0, "支付宝": 0, "未选账户": 0]
            let balances = try await backend.balanceSummaries()
            var got: [String: Int64] = [:]
            for account in try await backend.accounts() {
                got[account.name] = (balances[account.id]?.items.first?.ledgerDerivedMinor ?? 0) + (opening[account.name] ?? 0)
            }
            XCTAssertEqual(got, ["现金": 47_750, "测试储蓄卡": 484_331, "支付宝": 96_400, "微信": 69_600, "测试信用卡": 3_990, "未选账户": 6_666])
        }
    }

    func testQianjiSamplesAreRecognized() throws {
        for url in try files("钱迹") where url.pathExtension == "xlsx" {
            guard case .qianji(let sheet) = try recognize(url) else { return XCTFail("没认出 \(url.lastPathComponent)") }
            XCTAssertTrue(sheet.hasID)
            XCTAssertFalse(sheet.rows.isEmpty)
        }
    }
}
