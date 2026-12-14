import Foundation
import XCTest
@testable import BKBackend
import BKDatabase
import BKModel

/// 导出全部数据：一个 zip，里面每种数据一个 CSV 和一份数据库副本。商户、尾号、卡号、金额都是假的。
final class DataExportTests: XCTestCase {
    func temporaryURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent(name)
    }

    func testZipRoundTripKeepsChineseNames() throws {
        let entries = [
            ZipStore.Entry(name: "Tacito 数据/流水.csv", data: Data("时间,金额\r\n".utf8)),
            ZipStore.Entry(name: "Tacito 数据/空.txt", data: Data()),
        ]
        let zip = ZipStore.archive(entries, modified: ParserSampleTests.reference, calendar: ParserSampleTests.calendar)
        XCTAssertEqual(try ZipStore.entries(zip), entries)
        XCTAssertThrowsError(try ZipStore.entries(Data("不是 zip".utf8)))
        var damaged = zip
        // 第一个文件内容里的一个字节（本地文件头 30 字节，后面是文件名）
        damaged[30 + Data(entries[0].name.utf8).count + 2] ^= 0xFF
        XCTAssertThrowsError(try ZipStore.entries(damaged), "内容对不上校验码")
    }

    func testExportWritesEveryKindOfData() async throws {
        let backend = try LedgerBackend.inMemory(calendar: ParserSampleTests.calendar, clock: { ParserSampleTests.reference })
        let account = try await backend.addAccount(AccountDraft(
            name: "", bankID: "boc", bankName: "中国银行", last4: "8810", cardType: .credit, currency: .cny, paletteID: "ocean", openingBalanceMinor: 100_000
        ))
        try await backend.updateCardInfo(accountID: account.id, name: "", cardNumber: "6200000000008810")
        let text = "您尾号8810的信用卡10月20日12:01消费人民币11.00元，商户：财付通-测试外卖。【中国银行】"
        let result = try await backend.ingest(IngestRequest(text: text, source: .sms, receivedAt: ParserSampleTests.reference))
        let id = try XCTUnwrap(result.items.first?.recordID)
        let categories = try await backend.categories()
        let lunch = try XCTUnwrap(categories.first { $0.name == "午餐" })
        try await backend.setCategory(recordID: id, categoryID: lunch.id, note: #"午饭, 和"同事""#)
        let row = try await backend.recordDetail(id: id).row
        _ = try await backend.saveScreenTemplate(ScreenTemplate(
            id: "st", name: "示例钱包", anchors: ["付款成功", "付款方式"],
            fields: [ScreenTemplateField(role: .amount, anchor: "付款成功", place: .below), ScreenTemplateField(role: .cardTail, anchor: "付款方式", place: .right)],
            kind: .purchase, direction: .outflow, accountID: nil, createdAt: ParserSampleTests.reference
        ))

        let url = temporaryURL("Tacito 数据 2026-10-20.zip")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let summary = try await backend.exportData(to: url)
        XCTAssertEqual(summary.records, 1)
        XCTAssertEqual(summary.accounts, 1)
        XCTAssertEqual(summary.files, ["流水.csv", "账户.csv", "余额.csv", "分类.csv", "学到的分类.csv", "识别模板.csv", "截图模板.csv", "汇率.csv", "待处理.csv", "原始通知.csv", "通知里的余额.csv"])

        let entries = try ZipStore.entries(try Data(contentsOf: url))
        XCTAssertEqual(entries.map(\.name), (summary.files + [DataExport.backupName]).map { "Tacito 数据 2026-10-20/\($0)" })
        func read(_ name: String) throws -> [String] {
            let data = try XCTUnwrap(entries.first { $0.name.hasSuffix("/" + name) }?.data)
            XCTAssertEqual(Array(data.prefix(3)), [0xEF, 0xBB, 0xBF], "\(name) 带 BOM，Excel 才认得出中文")
            return String(decoding: data.dropFirst(3), as: UTF8.self).components(separatedBy: "\r\n")
        }

        let records = try read("流水.csv")
        XCTAssertEqual(records.count, 3, "表头、一笔、最后的空行")
        XCTAssertEqual(records[0], DataExport.recordHeader.joined(separator: ","))
        let counterparty = row.record.counterparty ?? ""
        XCTAssertTrue(
            records[1].hasPrefix(#"\#(id),"#) && records[1].contains(
                #",支出,饮食,午餐,-11.00,CNY,中国银行 ·8810,,\#(counterparty),"午饭, 和""同事""",消费,已入账,短信,,,"#
            ),
            records[1]
        )
        XCTAssertTrue(records[1].hasSuffix(",\(row.record.ingestID)"), "原始通知的编号对得上原始通知.csv")
        XCTAssertNotNil(records[1].range(of: #"^[^,]+,\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2},"#, options: .regularExpression), "时间写到秒")

        let accounts = try read("账户.csv")
        XCTAssertTrue(accounts[1].hasPrefix("\(account.id),中国银行 ·8810,"), accounts[1])
        XCTAssertTrue(accounts[1].contains(",中国银行,8810,6200000000008810,,\(CardType.credit.displayName),CNY,,ocean,使用中,"), accounts[1])

        let balances = try read("余额.csv")
        XCTAssertTrue(balances[1].hasPrefix("\(account.id),中国银行 ·8810,CNY,1000.00,"), balances[1])

        let learned = try read("学到的分类.csv")
        XCTAssertTrue(learned[1].hasPrefix("支出,测试外卖,饮食 · 午餐,1,1,"), learned[1])

        let ingests = try read("原始通知.csv")
        XCTAssertTrue(ingests[1].hasPrefix("\(row.record.ingestID),短信,"), ingests[1])
        XCTAssertTrue(ingests[1].hasSuffix(",\(text),"), "原文后面是字的位置，短信没有")

        let screenTemplates = try read("截图模板.csv")
        XCTAssertTrue(
            screenTemplates[1].hasPrefix("示例钱包,付款成功 · 付款方式,「付款成功」下面,「付款方式」右边,,支出,\(TransactionKind.purchase.displayName),按截图上的卡号,,"),
            screenTemplates[1]
        )

        let categoryLines = try read("分类.csv")
        XCTAssertTrue(categoryLines.contains { $0.hasPrefix("\(lunch.id),支出,饮食,午餐,") })
    }

    func testEscapingOnlyWhenNeeded() {
        XCTAssertEqual(DataExport.escape("午餐"), "午餐")
        XCTAssertEqual(DataExport.escape("a,b"), #""a,b""#)
        XCTAssertEqual(DataExport.escape(#"说"好""#), #""说""好""""#)
        XCTAssertEqual(DataExport.escape("两\n行"), "\"两\n行\"")
    }

    func testExtrasTravelWithTheBackup() async throws {
        let backend = try LedgerBackend.inMemory(calendar: ParserSampleTests.calendar, clock: { ParserSampleTests.reference })
        let photo = Data([0xFF, 0xD8, 0xFF, 0x01, 0x02])
        let settings = Data(#"{"primaryCurrency":"HKD"}"#.utf8)
        let url = temporaryURL("Tacito 数据 2026-10-20.zip")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        _ = try await backend.exportData(to: url, extras: [
            BackupExtras.faceImagePath("A1B2"): photo,
            BackupExtras.settingsName: settings,
        ])

        let zip = try Data(contentsOf: url)
        let names = try ZipStore.entries(zip).map(\.name)
        XCTAssertTrue(names.contains("Tacito 数据 2026-10-20/卡面图片/A1B2.jpg"))
        XCTAssertTrue(names.contains("Tacito 数据 2026-10-20/设置.json"))

        let files = try BackupExtras.files(in: zip)
        XCTAssertEqual(Set(files.keys), ["卡面图片/A1B2.jpg", "设置.json"], "CSV 和数据库副本不算")
        XCTAssertEqual(BackupExtras.faceImages(files), ["A1B2": photo])
        XCTAssertEqual(files[BackupExtras.settingsName], settings)

        let info = try await backend.backupInfo(archive: zip)
        XCTAssertEqual(info.faceImages, 1)
        XCTAssertTrue(info.hasSettings)
    }

    /// 导出时只勾了一部分：没勾的不在 zip 里；没有账本的 zip 只能导入卡面图片、设置
    func testExportOnlyChosenParts() async throws {
        let backend = try LedgerBackend.inMemory(calendar: ParserSampleTests.calendar, clock: { ParserSampleTests.reference })
        let url = temporaryURL("Tacito 数据 2026-10-21.zip")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        _ = try await backend.exportData(to: url, parts: .database)
        var names = try ZipStore.entries(try Data(contentsOf: url)).map(\.name)
        XCTAssertEqual(names, ["Tacito 数据 2026-10-21/\(DataExport.backupName)"], "只要账本时不写 CSV")

        let summary = try await backend.exportData(to: url, parts: .tables)
        names = try ZipStore.entries(try Data(contentsOf: url)).map(\.name)
        XCTAssertEqual(names.count, summary.files.count)
        XCTAssertFalse(names.contains { $0.hasSuffix(DataExport.backupName) }, "只要表格时不放数据库副本")

        let settings = Data(#"{"primaryCurrency":"HKD"}"#.utf8)
        _ = try await backend.exportData(to: url, parts: [], extras: [BackupExtras.settingsName: settings])
        let zip = try Data(contentsOf: url)
        XCTAssertEqual(try ZipStore.entries(zip).map(\.name), ["Tacito 数据 2026-10-21/设置.json"])
        let info = try await backend.backupInfo(archive: zip)
        XCTAssertFalse(info.hasLedger)
        XCTAssertTrue(info.hasSettings)
        XCTAssertEqual(info.records, 0)

        _ = try await backend.exportData(to: url, parts: .tables)
        do {
            _ = try await backend.backupInfo(archive: try Data(contentsOf: url))
            XCTFail("只有 CSV 的 zip 没有能导入的东西")
        } catch BackendError.backupUnreadable {}
    }

    func testFaceImagesIgnoreOddNames() {
        let files: [String: Data] = [
            "卡面图片/ok.jpg": Data([1]),
            "卡面图片/../evil.jpg": Data([2]),
            "卡面图片/sub/x.jpg": Data([3]),
            "卡面图片/note.txt": Data([4]),
        ]
        XCTAssertEqual(Array(BackupExtras.faceImages(files).keys), ["ok"])
    }

    func testOldBackupHasNoExtras() async throws {
        let backend = try LedgerBackend.inMemory(calendar: ParserSampleTests.calendar, clock: { ParserSampleTests.reference })
        let url = temporaryURL("Tacito 数据.zip")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        _ = try await backend.exportData(to: url)
        let zip = try Data(contentsOf: url)
        XCTAssertTrue(try BackupExtras.files(in: zip).isEmpty)
        let info = try await backend.backupInfo(archive: zip)
        XCTAssertEqual(info.faceImages, 0)
        XCTAssertFalse(info.hasSettings)
    }
}
