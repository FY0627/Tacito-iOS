import Foundation
import XCTest
@testable import BKBackend
import BKDatabase
import BKModel

/// 截图计划 R01「改一次就记住」：截图进了待处理，用户选了账户或收支，同一种页面下次直接记。
/// 页面文字照微信、银行 App 的版式自己写的：商户、人名、单号都是编的
final class ScreenChoiceTests: XCTestCase {
    var calendar: Calendar { ParserSampleTests.calendar }
    let now = ParserSampleTests.reference // 2026-10-24 16:00 +08:00

    func makeBackend() throws -> LedgerBackend {
        let now = self.now
        return LedgerBackend(database: try Database.inMemory(), calendar: calendar, clock: { now })
    }

    func at(_ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 24, hour: hour, minute: minute))!
    }

    func wallet(_ backend: LedgerBackend, _ name: String, _ provider: String = "wechatpay") async throws -> Account {
        try await backend.addAccount(.pocket(name: name, type: .wallet, currency: .cny, paletteID: "jade", walletID: provider))
    }

    /// 微信账单详情（零钱付）：标签多。金额、商户、时间、单号每张都不一样
    func wechatDetail(_ n: Int) -> String {
        """
        15:0\(n)
        <
        示例商店\(n)号
        -1\(n).00
        当前状态  支付成功
        支付时间  2026年10月24日 14:3\(n):45
        商品  示例商店消费
        商户全称  示例连锁\(n)有限公司
        收单机构  财付通支付科技有限公司
        支付方式  零钱
        交易单号  42000000002026102400000000\(n)\(n)
        商户单号  2026102400000\(n)
        """
    }

    /// 扫码付款后的成功页：只有「支付成功」、金额、商家，字很少
    func success(_ n: Int) -> String {
        """
        14:3\(n)
        支付成功
        ¥\(n)2.00
        示例小店\(n)
        完成
        """
    }

    /// 银行 App 的交易详情：交易类型写的是「网联」，看不出收支
    func bankDetail(_ n: Int) -> String {
        """
        详情
        ¥\(n)8.00
        您尾号为0427的储蓄账户最新交易提醒：
        交易币种：  人民币
        交易时间：  2026/10/24 14:3\(n):08
        交易类型：  网联
        交易金额：  \(n)8.00
        交易对象：  示例公司\(n)
        """
    }

    /// 银行 App 的换汇页（照众安的版式编的）：页面上没有银行名称和卡号，交易编号、金额、时间每张不一样
    func exchange(_ n: Int) -> String {
        """
        23:4\(n)
        X  全部动态
        USD 兑换 HKD  +HKD 3\(n).02
        今天 23:3\(n)  -USD \(n).00
        货币兑换成功
        今天 23:3\(n)
        USD 兑换为 HKD
        \(n).00  3\(n).02
        卖出 (USD)  买入 (HKD)
        兑换汇率  1HKD = 0.128137USD
        交易编号  20260000000000000000\(n)\(n)
        时间  10 月 2\(n) 日 23:3\(n)
        外汇  活期存款
        """
    }

    func afterExchange(_ n: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 20 + n, hour: 23, minute: 40 + n))!
    }

    /// 港币卡，另有美元
    func hkCard(_ backend: LedgerBackend, _ bankID: String, _ bankName: String, _ last4: String) async throws -> Account {
        try await backend.addAccount(AccountDraft(
            name: "", bankID: bankID, bankName: bankName, last4: last4, cardType: .debit, currency: .hkd, paletteID: "ocean", extraCurrencies: [.usd]
        ))
    }

    func pending(_ backend: LedgerBackend) async throws -> PendingItem {
        let items = try await backend.openPendingItems()
        return try XCTUnwrap(items.first)
    }

    /// 标签多的页面：第一次进待处理，选了以后第二次直接记到选的账户；改了第二笔的账户，第三次按新的记
    func testDetailPageRemembersTheChosenWalletAndFollowsEdits() async throws {
        let backend = try makeBackend()
        let main = try await wallet(backend, "微信零钱")
        let second = try await wallet(backend, "微信小号")

        let first = try await backend.ingestScreenshot(text: wechatDetail(1), capturedAt: at(15, 1))
        XCTAssertEqual(first.pendingCount, 1, first.summary)
        let item = try await pending(backend)
        XCTAssertEqual(item.reason, .ambiguousAccount)
        try await backend.confirmPending(id: item.id, accountID: second.id)

        let again = try await backend.ingestScreenshot(text: wechatDetail(2), capturedAt: at(15, 2))
        XCTAssertEqual(again.recordedCount, 1, "同一种页面直接记：\(again.summary)")
        let recordID = try XCTUnwrap(again.items.first?.recordID)
        var record = try await backend.recordDetail(id: recordID).row.record
        XCTAssertEqual(record.accountID, second.id)

        // 用户在详情里把这笔改到另一个钱包：记住的也跟着改
        try await backend.updateRecord(id: recordID, RecordEdit(
            accountID: main.id, amountMinor: record.amountMinor, currency: record.currency, direction: record.direction, kind: record.kind,
            counterparty: record.counterparty, time: nil, note: record.note
        ))
        let third = try await backend.ingestScreenshot(text: wechatDetail(3), capturedAt: at(15, 3))
        XCTAssertEqual(third.recordedCount, 1, third.summary)
        record = try await backend.recordDetail(id: try XCTUnwrap(third.items.first?.recordID)).row.record
        XCTAssertEqual(record.accountID, main.id, "按改过的记")
    }

    /// 字很少的页面（「支付成功」）：连续选 3 次同一个才记住；中间选了别的重新数
    func testFewWordsPageNeedsThreeSameChoices() async throws {
        let backend = try makeBackend()
        let wechat = try await wallet(backend, "微信零钱")
        let alipay = try await wallet(backend, "支付宝余额", "alipay")
        var n = 0
        func shot() async throws -> IngestResult {
            n += 1
            return try await backend.ingestScreenshot(text: success(n), capturedAt: at(14, 30 + n))
        }
        for choice in [wechat, alipay, wechat, wechat] {
            let result = try await shot()
            XCTAssertEqual(result.pendingCount, 1, "第 \(n) 张：\(result.summary)")
            try await backend.confirmPending(id: try await pending(backend).id, accountID: choice.id)
        }
        // 第 3 张选了别的，到第 4 张只连着选了两次微信：还要问
        var result = try await shot()
        XCTAssertEqual(result.pendingCount, 1, "第 \(n) 张：\(result.summary)")
        try await backend.confirmPending(id: try await pending(backend).id, accountID: wechat.id)
        result = try await shot()
        XCTAssertEqual(result.recordedCount, 1, "连续选了 3 次微信：\(result.summary)")
        let record = try await backend.recordDetail(id: try XCTUnwrap(result.items.first?.recordID)).row.record
        XCTAssertEqual(record.accountID, wechat.id)
    }

    /// 看不出收支的页面：选了「支出」以后，同一种页面直接记成支出
    func testChosenDirectionIsRemembered() async throws {
        let backend = try makeBackend()
        let card = try await backend.addAccount(AccountDraft(name: "", bankID: "cmb", bankName: "招商银行", last4: "0427", cardType: .debit, currency: .cny, paletteID: "ocean"))
        let first = try await backend.ingestScreenshot(text: bankDetail(1), capturedAt: at(14, 32))
        XCTAssertEqual(first.pendingCount, 1, first.summary)
        let item = try await pending(backend)
        XCTAssertEqual(item.reason, .uncertainKind)
        try await backend.confirmPending(id: item.id, accountID: card.id, direction: .outflow)

        let again = try await backend.ingestScreenshot(text: bankDetail(2), capturedAt: at(14, 33))
        XCTAssertEqual(again.recordedCount, 1, again.summary)
        let record = try await backend.recordDetail(id: try XCTUnwrap(again.items.first?.recordID)).row.record
        XCTAssertEqual(record.direction, .outflow)
        XCTAssertEqual(record.accountID, card.id)
    }

    /// 记住的进备份：导出再导入（覆盖、增量都算），同一种页面照样直接记
    func testRememberedChoiceSurvivesBackup() async throws {
        let backend = try makeBackend()
        _ = try await wallet(backend, "微信零钱")
        let second = try await wallet(backend, "微信小号")
        _ = try await backend.ingestScreenshot(text: wechatDetail(1), capturedAt: at(15, 1))
        try await backend.confirmPending(id: try await pending(backend).id, accountID: second.id)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try await backend.exportData(to: url)
        let zip = try Data(contentsOf: url)
        for mode in [ImportMode.replace, .merge] {
            let target = try makeBackend()
            _ = try await target.importBackup(archive: zip, mode: mode, keepFaceImage: { _ in false })
            let result = try await target.ingestScreenshot(text: wechatDetail(2), capturedAt: at(15, 2))
            XCTAssertEqual(result.recordedCount, 1, "\(mode)：\(result.summary)")
            let record = try await target.recordDetail(id: try XCTUnwrap(result.items.first?.recordID)).row.record
            XCTAssertEqual(record.accountID, second.id, "\(mode)")
        }
    }

    /// 记住的账户删掉了：照常进待处理，不记到删掉的账户上
    func testDeletedAccountIsNotUsed() async throws {
        let backend = try makeBackend()
        _ = try await wallet(backend, "微信零钱")
        _ = try await wallet(backend, "微信大号")
        let second = try await wallet(backend, "微信小号")
        _ = try await backend.ingestScreenshot(text: wechatDetail(1), capturedAt: at(15, 1))
        try await backend.confirmPending(id: try await pending(backend).id, accountID: second.id)
        try await backend.deleteAccount(id: second.id)
        let again = try await backend.ingestScreenshot(text: wechatDetail(2), capturedAt: at(15, 2))
        XCTAssertEqual(again.pendingCount, 1, again.summary)
    }

    /// 换汇页（截图计划 R05）：两个账户都有这两个币种时问一次；选了一笔，另一笔跟着记到同一个账户，配成换汇。
    /// 同一种页面下次直接记到那个账户
    func testExchangeAsksOnceThenRemembers() async throws {
        let backend = try makeBackend()
        let za = try await hkCard(backend, "zabank", "众安银行", "0106")
        _ = try await hkCard(backend, "hangseng", "恒生银行", "0427")

        let first = try await backend.ingestScreenshot(text: exchange(1), capturedAt: afterExchange(1))
        XCTAssertEqual(first.pendingCount, 2, first.summary)
        try await backend.confirmPending(id: try await pending(backend).id, accountID: za.id)
        let left = try await backend.openPendingItems()
        XCTAssertTrue(left.isEmpty, "选一次就够：\(left.map(\.reason))")
        var rows = try await backend.records(accountID: za.id).map(\.record)
        XCTAssertEqual(rows.count, 2)
        let sold = try XCTUnwrap(rows.first { $0.direction == .outflow })
        let bought = try XCTUnwrap(rows.first { $0.direction == .inflow })
        XCTAssertEqual(sold.currency, .usd)
        XCTAssertEqual(sold.amountMinor, 1_00)
        XCTAssertEqual(bought.currency, .hkd)
        XCTAssertEqual(bought.amountMinor, 31_02)
        XCTAssertNotNil(sold.transferGroupID)
        XCTAssertEqual(sold.transferGroupID, bought.transferGroupID, "卖出、买入配成同卡换汇")

        let again = try await backend.ingestScreenshot(text: exchange(2), capturedAt: afterExchange(2))
        XCTAssertEqual(again.recordedCount, 2, "同一种页面直接记：\(again.summary)")
        rows = try await backend.records(accountID: za.id).map(\.record)
        XCTAssertEqual(rows.count, 4)
        let pair = rows.filter { $0.amountMinor == 2_00 || $0.amountMinor == 32_02 }
        XCTAssertEqual(pair.count, 2)
        XCTAssertNotNil(pair[0].transferGroupID)
        XCTAssertEqual(pair[0].transferGroupID, pair[1].transferGroupID)
    }

    /// 换汇页不和别的页面算成一种：标签一样，换汇页另算
    func testExchangePageIsItsOwnKind() {
        func kind(_ text: String) -> ScreenKind {
            let reading = ScreenshotParser.parse(text, referenceDate: now, calendar: calendar)
            return ScreenKind.of(text: text, lines: nil, reading: reading, sender: nil)
        }
        XCTAssertEqual(kind(exchange(1)), kind(exchange(2)))
        XCTAssertTrue(kind(exchange(1)).rich)
        XCTAssertTrue(kind(exchange(1)).key.contains("换汇"), kind(exchange(1)).key)
    }

    /// 同一种页面按标签和 App 认，不看金额、商户、时间、单号；标签不一样的是另一种页面
    func testPageKindIgnoresValues() {
        func kind(_ text: String) -> ScreenKind {
            let reading = ScreenshotParser.parse(text, referenceDate: now, calendar: calendar)
            return ScreenKind.of(text: text, lines: nil, reading: reading, sender: nil)
        }
        XCTAssertEqual(kind(wechatDetail(1)), kind(wechatDetail(2)))
        XCTAssertTrue(kind(wechatDetail(1)).rich)
        XCTAssertEqual(kind(success(1)), kind(success(2)))
        XCTAssertFalse(kind(success(1)).rich, "字很少的页面")
        XCTAssertNotEqual(kind(wechatDetail(1)), kind(success(1)))
        XCTAssertNotEqual(kind(wechatDetail(1)), kind(wechatDetail(1).replacingOccurrences(of: "商户全称", with: "收款方全称")))
        // 有的交易才有的标签（服务费、备注）不算：有没有都是同一种页面
        XCTAssertEqual(kind(wechatDetail(1)), kind(wechatDetail(2) + "\n服务费  ¥0.10\n备注  示例备注"))
    }
}
