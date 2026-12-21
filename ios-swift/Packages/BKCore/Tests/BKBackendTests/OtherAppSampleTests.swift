import Foundation
import XCTest
@testable import BKBackend
import BKModel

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
            // 样本是 12-17 导出的：导入那一刻放在那以后（import-balance R01 只加到导入那一刻）
            let backend = try LedgerBackend.inMemory(calendar: ParserSampleTests.calendar, clock: { ParserSampleTests.reference.addingTimeInterval(60 * 86_400) })
            let before = try await backend.categories().filter(\.isTopLevel).count
            let summary = try await backend.importOtherApp(ledger, currency: .cny)
            XCTAssertEqual(summary.imported, 12)
            XCTAssertEqual(ledger.entries.filter { $0.kind == .transfer }.count, 2)
            XCTAssertEqual(summary.skipped.map(\.type), Array(repeating: "余额变更", count: 4))
            // 卡上的余额（导入时存的校准余额，加上比导入晚的那笔现金 0.01）和千万记账显示的一样（import-balance R03）
            let summaries = try await backend.balanceSummaries()
            let balances = Dictionary(uniqueKeysWithValues: summary.newAccounts.map { ($0.name, summaries[$0.id]?.primary?.ledgerDerivedMinor) })
            XCTAssertEqual(balances, ["现金": 47_750, "微信": 76_266, "支付宝": 96_500, "测试储蓄卡0001": 504_321, "测试信用卡0002": -16_000])
            XCTAssertEqual(summary.newAccounts.first { $0.name == "现金" }?.balanceMinor, 47_751, "存的是导入那一刻的：2027 年那笔还没算")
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

    /// 真机 K4：空账本加一个微信账户，手动记一笔，再选钱迹的样本。文件里金额、方向一样，前后 24 小时以内的那笔标「可能记过」、不勾，
    /// 不管它比手动这笔早还是晚
    func testQianjiSampleFlagsWhatWasRecordedByHand() async throws {
        let calendar = ParserSampleTests.calendar
        func at(_ day: Int, _ hour: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }
        let cases: [(type: EntryType, amount: Int64, time: Date, flagged: String)] = [
            (.income, 888_888, at(17, 9), "工资"),
            (.income, 888_888, at(17, 22), "工资"),
            (.expense, 4_00, at(18, 10), "交通"),
        ]
        for url in try files("钱迹") where url.pathExtension == "xlsx" {
            for c in cases {
                let now = at(18, 12)
                let backend = try LedgerBackend.inMemory(calendar: calendar, clock: { now })
                let wechat = try await backend.addAccount(.pocket(name: "微信", type: .wallet, currency: .cny, paletteID: "ocean"))
                try await backend.addRecord(ManualEntry(type: c.type, accountID: wechat.id, amountMinor: c.amount, currency: .cny, time: c.time))
                guard case .otherApp(let preview) = try await backend.inspectImport(try Data(contentsOf: url), currency: .cny) else {
                    return XCTFail("没认出 \(url.lastPathComponent)")
                }
                let flagged = preview.later.filter { $0.possibleDuplicate != nil }.map(\.entry.group)
                XCTAssertEqual(flagged, [c.flagged], "\(c.type) \(c.amount) \(c.time)")
                XCTAssertEqual(preview.summary.imported + preview.later.count, 13, "\(c.time)")
            }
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
