import Foundation
import XCTest
@testable import BKBackend
import BKModel

/// 搬旧账 R07 的后台：选了文件先看是什么、导了会怎样；「整理账户」页存账户。账户、金额、尾号都是编的
final class OtherAppInspectTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("inspect-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    func makeBackend() throws -> LedgerBackend {
        try LedgerBackend.inMemory(calendar: ParserSampleTests.calendar, clock: { ParserSampleTests.reference })
    }

    func qianwanFile() throws -> Data {
        try OtherAppFixtures.qianwan(folder.appendingPathComponent("\(UUID().uuidString).db"), QianwanReaderTests.sample)
    }

    func otherApp(_ kind: ImportFileKind) throws -> OtherAppPreview {
        guard case .otherApp(let preview) = kind else { throw XCTSkip("不是别家的文件：\(kind)") }
        return preview
    }

    func testPreviewDoesNotTouchTheLedger() async throws {
        let backend = try makeBackend()
        let preview = try otherApp(try await backend.inspectImport(try qianwanFile(), currency: .cny))
        XCTAssertEqual(preview.ledger.app, .qianwan)
        XCTAssertEqual(preview.summary.imported, 9)
        XCTAssertEqual(preview.summary.skipped.count, 4)
        XCTAssertEqual(preview.summary.newAccounts.count, 3)
        XCTAssertGreaterThan(preview.summary.newCategories, 0)
        XCTAssertEqual(preview.accounts, 3)
        XCTAssertEqual(preview.firstDate, Date(timeIntervalSince1970: Double(QianwanReaderTests.ms(2)) / 1000))
        let records = try await backend.records(limit: 10).count
        XCTAssertEqual(records, 0, "只是看看，不导")
        let accounts = try await backend.accounts().count
        XCTAssertEqual(accounts, 0)

        _ = try await backend.importOtherApp(preview.ledger, currency: .cny)
        let again = try otherApp(try await backend.inspectImport(try qianwanFile(), currency: .cny))
        XCTAssertEqual(again.summary.imported, 0, "都导入过了")
        XCTAssertEqual(again.summary.alreadyImported, 9)
    }

    func testRecoveryPreviewFromFilePreservesBalancesAndSkippedRows() async throws {
        let backend = try makeBackend()
        let file = try qianwanFile()
        let first = try otherApp(try await backend.inspectImport(file, currency: .cny))
        let once = try await backend.importOtherApp(first.ledger, currency: .cny)
        for account in once.newAccounts { try await backend.deleteAccount(id: account.id) }
        for row in try await backend.records() { try await backend.deleteRecord(id: row.record.id) }
        let preview = try otherApp(try await backend.inspectImport(file, currency: .cny))
        XCTAssertEqual(preview.recoverable.count, 9)
        XCTAssertEqual(preview.summary.imported, 0)
        XCTAssertEqual(preview.summary.alreadyImported, 0)
        XCTAssertEqual(preview.summary.skipped, first.summary.skipped)
        let trial = try await backend.previewSelection(preview, checked: [], recovering: preview.selectableRecovery, currency: .cny)
        XCTAssertEqual(trial.recovered, 9)
        XCTAssertEqual(trial.newAccounts.map(\.balanceMinor), once.newAccounts.map(\.balanceMinor))
        let accounts = try await backend.accounts()
        XCTAssertTrue(accounts.isEmpty)
    }

    func testBackupAndUnrecognizedFiles() async throws {
        let backend = try makeBackend()
        let url = folder.appendingPathComponent("备份.zip")
        _ = try await backend.exportData(to: url)
        guard case .backup = try await backend.inspectImport(try Data(contentsOf: url), currency: .cny) else { return XCTFail("Tacito 的备份照旧") }

        let unrecognized = try await backend.inspectImport(Data("随便写的字\n一行\n".utf8), currency: .cny)
        XCTAssertEqual(unrecognized, .unrecognized)
        let otherZip = OtherAppFixtures.xlsx([(name: "Sheet1", rows: [["交易时间", "金额"], ["2026-12-01", "3"]])])
        let notQianji = try await backend.inspectImport(otherZip, currency: .cny)
        XCTAssertEqual(notQianji, .unrecognized)
        let broken = try await backend.inspectImport(Data([0x50, 0x4B, 0x03, 0x04, 0x00]), currency: .cny)
        XCTAssertEqual(broken, .unrecognized)
    }

    func testTidyAccount() async throws {
        let backend = try makeBackend()
        let ledger = ForeignLedger(app: .qianji, entries: [
            ForeignEntry(originalID: "1", kind: .expense, time: ParserSampleTests.reference.addingTimeInterval(-86_400), amountMinor: 3_000,
                         account: "中国银行信用卡", group: "三餐"),
            ForeignEntry(originalID: "2", kind: .expense, time: ParserSampleTests.reference.addingTimeInterval(-86_400), amountMinor: 1_000,
                         account: "现金", group: "三餐"),
        ])
        let summary = try await backend.importOtherApp(ledger, currency: .cny)
        let card = try XCTUnwrap(summary.newAccounts.first { $0.name == "中国银行信用卡" })
        XCTAssertEqual(card.cardType, .credit)
        let cash = try XCTUnwrap(summary.newAccounts.first { $0.name == "现金" })

        // 尾号还没填：这张卡的短信对不上，进待处理
        let text = "您尾号8810的信用卡10月24日15:00消费人民币31.00元，商户：测试早餐。【中国银行】"
        _ = try await backend.ingest(IngestRequest(text: text, source: .sms, receivedAt: ParserSampleTests.reference.addingTimeInterval(-3600)))
        let waiting = try await backend.pendingCount()
        XCTAssertEqual(waiting, 1)

        do {
            try await backend.tidyImportedAccount(id: card.id, ImportedAccountTidy(name: "", cardType: .credit, last4: "88", balanceMinor: nil))
            XCTFail("尾号要 4 位数字")
        } catch {
            XCTAssertEqual(error as? BackendError, .invalidAccount(.invalidLast4))
        }
        try await backend.tidyImportedAccount(id: card.id, ImportedAccountTidy(name: " 测试信用卡 ", cardType: .credit, last4: "8810", balanceMinor: -50_000))
        try await backend.tidyImportedAccount(id: cash.id, ImportedAccountTidy(name: "", cardType: .debit, last4: "1234", balanceMinor: 20_000))

        let accounts = try await backend.accounts()
        let updated = try XCTUnwrap(accounts.first { $0.id == card.id })
        XCTAssertEqual(updated.name, "测试信用卡")
        XCTAssertEqual(updated.last4, "8810")
        let pocket = try XCTUnwrap(accounts.first { $0.id == cash.id })
        XCTAssertEqual(pocket.name, "现金", "空着不改名字")
        XCTAssertEqual(pocket.cardType, .cash, "现金不变成银行卡")
        XCTAssertEqual(pocket.last4, Account.placeholderLast4, "现金没有尾号")

        let pending = try await backend.pendingCount()
        XCTAssertEqual(pending, 0, "填了尾号：待处理里这张卡的短信记上了")
        let balances = try await backend.balanceSummaries()
        XCTAssertEqual(balances[card.id]?.items.first?.ledgerDerivedMinor, -50_000, "填的是现在的余额：导入的旧账、刚记上的那条（在这之前收到的）都不改它")
        XCTAssertEqual(balances[cash.id]?.items.first?.ledgerDerivedMinor, 20_000)

        let other = try await backend.addAccount(AccountDraft(
            name: "", bankID: "boc", bankName: "中国银行", last4: "6666", cardType: .credit, currency: .cny, paletteID: "ocean"
        ))
        XCTAssertNotEqual(other.id, card.id)
        do {
            try await backend.tidyImportedAccount(id: card.id, ImportedAccountTidy(name: "", cardType: .credit, last4: "6666", balanceMinor: nil))
            XCTFail("同一家银行、同一种卡、同一个尾号已经有了")
        } catch {
            XCTAssertEqual(error as? BackendError, .invalidAccount(.duplicateAccount))
        }
    }

    // 同一份千万记账账本。甲卡只有收入，乙卡只接收微信转账，银行卡都没有消费。
    private func cardFile(withCardEntries: Bool, extraPayment: Bool = false) throws -> Data {
        var sql = """
        INSERT INTO AccountNames (account, type, money) VALUES ('微信', NULL, 0), ('甲卡', 'bank', 100), ('乙卡', 'bank', 200);
        INSERT INTO BillRecord (id, account, money, categoryName, type, isDelete, transactionTimestamp) VALUES
        (1, '微信', 10, '餐饮', 1, 0, \(QianwanReaderTests.ms(1))),
        (2, '乙卡', 200, '余额变更', 3, 0, \(QianwanReaderTests.ms(2)));
        """
        if withCardEntries {
            sql += QianwanReaderTests.bills([
                (3, "甲卡", "100", "", "工资", 2, 0, 3, "NULL", "NULL"),
                (4, "微信", "-20", "", "转账", 3, 0, 4, "NULL", "NULL"),
                (5, "乙卡", "20", "", "转账", 3, 0, 4, "NULL", "NULL"),
            ])
        }
        if extraPayment {
            sql += QianwanReaderTests.bills([(6, "微信", "8", "", "餐饮", 1, 0, 5, "NULL", "NULL")])
        }
        return try OtherAppFixtures.qianwan(folder.appendingPathComponent("cards.db"), sql)
    }

    func testBalanceAloneDoesNotCreateCards() async throws {
        let backend = try LedgerBackend.inMemory(clock: { QianwanReaderTests.importedAt })
        let file = try cardFile(withCardEntries: false)
        let preview = try otherApp(try await backend.inspectImport(file, currency: .cny))
        XCTAssertEqual(preview.summary.newAccounts.map(\.name), ["微信"])
        let result = try await backend.importSelection(preview, checked: [], recovering: [], currency: .cny)
        XCTAssertEqual(result.newAccounts.map(\.name), ["微信"], "甲卡只有账户资料，乙卡只有余额变更")
        let accounts = try await backend.accounts()
        XCTAssertEqual(accounts.map(\.name), ["微信"])
    }

    func testQianwanReimportAfterDeletingCardsAndRecords() async throws {
        try await checkCardReimport(file: cardFile(withCardEntries: true),
                                    later: cardFile(withCardEntries: true, extraPayment: true),
                                    incomeBalance: 10_000, transferBalance: 22_000)
    }

    func testQianjiReimportAfterDeletingCardsAndRecords() async throws {
        func file(extraPayment: Bool) -> Data {
            var rows = [
                ["ID": "1", "时间": "2026-11-01 09:00:00", "类型": "支出", "金额": "10", "账户1": "微信"],
                ["ID": "3", "时间": "2026-11-01 11:00:00", "类型": "收入", "金额": "100", "账户1": "甲卡"],
                ["ID": "4", "时间": "2026-11-01 12:00:00", "类型": "转账", "金额": "20", "账户1": "微信", "账户2": "乙卡"],
            ]
            if extraPayment {
                rows.append(["ID": "6", "时间": "2026-11-01 13:00:00", "类型": "支出", "金额": "8", "账户1": "微信"])
            }
            let sheet = [OtherAppFixtures.qianjiExportHeader] + rows.map { OtherAppFixtures.qianjiRow($0) }
            return OtherAppFixtures.xlsx([(name: "账单", rows: sheet)])
        }
        try await checkCardReimport(file: file(extraPayment: false), later: file(extraPayment: true),
                                    incomeBalance: nil, transferBalance: nil)
    }

    private func checkCardReimport(file: Data, later: Data, incomeBalance: Int64?, transferBalance: Int64?) async throws {
        let backend = try LedgerBackend.inMemory(clock: { QianwanReaderTests.importedAt })
        let first = try otherApp(try await backend.inspectImport(file, currency: .cny))
        let original = try await backend.importSelection(first, checked: [], recovering: [], currency: .cny)
        XCTAssertEqual(Set(original.newAccounts.map(\.name)), ["微信", "甲卡", "乙卡"])
        XCTAssertEqual(original.newAccounts.first { $0.name == "甲卡" }?.balanceMinor, incomeBalance)
        XCTAssertEqual(original.newAccounts.first { $0.name == "乙卡" }?.balanceMinor, transferBalance)
        for account in original.newAccounts { try await backend.deleteAccount(id: account.id) }
        for row in try await backend.records() { try await backend.deleteRecord(id: row.record.id) }

        let same = try otherApp(try await backend.inspectImport(file, currency: .cny))
        XCTAssertEqual(same.summary.imported, 0)
        XCTAssertTrue(same.summary.newAccounts.isEmpty)
        XCTAssertEqual(same.recoverable.count, 3)

        let preview = try otherApp(try await backend.inspectImport(later, currency: .cny))
        XCTAssertEqual(preview.summary.newAccounts.map(\.name), ["微信"])
        let added = try await backend.importSelection(preview, checked: [], recovering: [], currency: .cny)
        XCTAssertEqual(added.imported, 1)
        let accounts = try await backend.accounts()
        XCTAssertEqual(accounts.map(\.name), ["微信"])

        let again = try otherApp(try await backend.inspectImport(later, currency: .cny))
        let restored = try await backend.importSelection(again, checked: [], recovering: again.selectableRecovery, currency: .cny)
        XCTAssertEqual(restored.recovered, 3)
        XCTAssertEqual(Set(restored.newAccounts.map(\.name)), ["甲卡", "乙卡"])
        XCTAssertEqual(restored.newAccounts.first { $0.name == "甲卡" }?.balanceMinor, incomeBalance)
        XCTAssertEqual(restored.newAccounts.first { $0.name == "乙卡" }?.balanceMinor, transferBalance)
        let active = try await backend.accounts()
        XCTAssertEqual(active.count, 3)
        let rows = try await backend.records()
        XCTAssertEqual(rows.count, 5, "两笔微信消费、一笔收入、转账两边各一笔")
    }

    func testSameBankCardsWithoutTailAreBothCreated() async throws {
        let backend = try makeBackend()
        let entries = ["招商银行储蓄卡", "招商银行工资卡"].enumerated().map { index, name in
            ForeignEntry(originalID: String(index), kind: .expense, time: ParserSampleTests.reference, amountMinor: 100, account: name, group: "三餐")
        }
        _ = try await backend.importOtherApp(ForeignLedger(app: .qianji, entries: entries), currency: .cny)
        let accounts = try await backend.accounts()
        XCTAssertEqual(accounts.map(\.name).sorted(), ["招商银行储蓄卡", "招商银行工资卡"])
        XCTAssertEqual(accounts.filter { $0.bankID == "cmb" }.count, 1, "第二张先不填银行：不然两张都没尾号算重复，卡片信息里改不了")
    }
}
