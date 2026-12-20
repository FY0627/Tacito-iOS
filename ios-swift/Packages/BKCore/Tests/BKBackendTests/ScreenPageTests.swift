import Foundation
import XCTest
@testable import BKBackend
import BKDatabase
import BKModel

/// 截图按版面读、入账时存位置（截图计划 R03）。页面上的字都是编的
final class ScreenPageTests: XCTestCase {
    private let calendar = ParserSampleTests.calendar
    private let start = Date(timeIntervalSince1970: 1_796_870_000)

    private func line(_ text: String, x: Double = 0.1, y: Double, h: Double = 0.02, w: Double = 0.4) -> ScreenTextLine {
        ScreenTextLine(text: text, x: x, y: y, width: w, height: h)
    }

    /// 微信付款成功页：状态栏里有灵动岛上显示的金额，上面一块是 App 自己在灵动岛上的提醒（也有金额）
    private var paymentLines: [ScreenTextLine] {
        [
            line("9:41", y: 0.025, h: 0.018, w: 0.1), line("¥35.00", x: 0.4, y: 0.024, h: 0.016, w: 0.15), line("5G 80", x: 0.8, y: 0.025, h: 0.015, w: 0.1),
            line("刚刚记了一笔", x: 0.3, y: 0.07, h: 0.018), line("待分类", x: 0.3, y: 0.095, h: 0.016), line("¥7.30", x: 0.7, y: 0.08, h: 0.02, w: 0.12),
            line("支付成功", x: 0.35, y: 0.2, h: 0.025), line("示例面馆", x: 0.35, y: 0.25, h: 0.02),
            line("¥23.00", x: 0.3, y: 0.3, h: 0.05), line("完成", x: 0.4, y: 0.85, h: 0.02),
        ]
    }

    func testStatusBarAndIslandAreNotPartOfThePage() {
        let page = ScreenPage(text: ScreenLayout.text(paymentLines), lines: paymentLines)
        let texts = page.rows.flatMap { $0.map(\.text) }
        XCTAssertFalse(texts.contains("9:41"), "状态栏去掉")
        XCTAssertFalse(texts.contains("¥35.00"), "灵动岛上别的金额去掉")
        XCTAssertFalse(texts.contains("刚刚记了一笔") || texts.contains("¥7.30"), "App 自己在灵动岛上的提醒去掉")
        XCTAssertEqual(page.bigAmount()?.digits, "23.00")

        let reading = ScreenshotParser.parse(ScreenLayout.text(paymentLines), lines: paymentLines, referenceDate: start, calendar: calendar, sender: "微信支付")
        XCTAssertEqual(reading.message.events.first?.draft.amount.digits, "23.00")
        XCTAssertEqual(reading.message.events.first?.draft.direction, .outflow)
    }

    /// 贴边按钮和商户同一行，帧率在金额上面。两种都可能被当成商户。
    func testFloatingControlsAndFrameRateAreNotPaymentDetails() throws {
        let lines = paymentLines + [
            line("客服", x: 0.89, y: 0.25, w: 0.09),
            line("59.9 FPS", x: 0.01, y: 0.28, h: 0.014, w: 0.16),
            line("返回顶部", x: 0.81, y: 0.75, w: 0.17),
            line("在線客服", x: 0.02, y: 0.80, w: 0.17),
        ]
        let text = ScreenLayout.text(lines)
        let clean = ScreenPage(text: ScreenLayout.text(paymentLines), lines: paymentLines)
        let page = ScreenPage(text: text, lines: lines)
        XCTAssertEqual(page.rows, clean.rows)
        XCTAssertEqual(page.text, clean.text)
        let reading = ScreenshotParser.parse(text, lines: lines, referenceDate: start, calendar: calendar, sender: "微信支付")
        let draft = try XCTUnwrap(reading.message.events.first?.draft)
        XCTAssertEqual(draft.counterparty, "示例面馆")
        XCTAssertEqual(draft.amount.digits, "23.00")
        XCTAssertEqual(draft.direction, .outflow)
        XCTAssertEqual(ScreenPage(text: text, lines: nil).text, text)
    }

    func testFrameRateDoesNotBecomeTheBiggestAmount() {
        let payment = [line("¥12.00", x: 0.38, y: 0.30, h: 0.025, w: 0.24)]
        for display in [
            [line("FPS 60.00", x: 0.01, y: 0.20, h: 0.03, w: 0.20)],
            [line("帧率：120", x: 0.82, y: 0.20, w: 0.16)],
            [line("６０ ｆｐｓ", x: 0.81, y: 0.20, w: 0.17)],
            [line("59.94", x: 0.79, y: 0.20, h: 0.03, w: 0.11), line("fps", x: 0.91, y: 0.20, h: 0.03, w: 0.08)],
            [line("FPS:", x: 0.01, y: 0.20, w: 0.08), line("60", x: 0.10, y: 0.20, w: 0.06)],
        ] {
            let lines = payment + display
            let page = ScreenPage(text: ScreenLayout.text(lines), lines: lines)
            XCTAssertEqual(page.text, "¥12.00")
            XCTAssertEqual(page.bigAmount()?.digits, "12.00")
        }
    }

    func testEdgeAloneDoesNotMakeAnOverlay() {
        let lines = [
            line("60.00", x: 0.84, y: 0.20, w: 0.14),
            line("交易卡号", x: 0.02, y: 0.30, w: 0.16), line("1234", x: 0.88, y: 0.30, w: 0.10),
            line("客服小店", x: 0.01, y: 0.40, w: 0.17), line("FPS商店", x: 0.82, y: 0.40, w: 0.16),
            line("客服", x: 0.45, y: 0.50, w: 0.10), line("60 FPS", x: 0.4, y: 0.60, w: 0.20),
            line("FPS", x: 0.02, y: 0.70, w: 0.08), line("23.00", x: 0.84, y: 0.70, w: 0.14),
            line("FPS 60", x: 0.78, y: 0.80, w: 0.13), line("1", x: 0.92, y: 0.80, w: 0.05),
            line("FPS", x: 0.01, y: 0.90, w: 0.07), line("¥23.00", x: 0.09, y: 0.90, w: 0.15),
        ]
        XCTAssertEqual(ScreenPage.pageOnly(lines), lines)
    }

    /// 金额取字最大的：上面小字的「优惠 ¥7.30」那段不是这笔的金额
    func testBiggestAmountWins() {
        let lines = [
            line("支付成功", x: 0.35, y: 0.12, h: 0.025), line("¥7.30", x: 0.6, y: 0.16, h: 0.015, w: 0.1),
            line("¥23.00", x: 0.3, y: 0.22, h: 0.05), line("支付方式", y: 0.4), line("零钱", x: 0.6, y: 0.4),
        ]
        let page = ScreenPage(text: ScreenLayout.text(lines), lines: lines)
        XCTAssertEqual(page.bigAmount()?.digits, "23.00")
        let reading = ScreenshotParser.parse(ScreenLayout.text(lines), lines: lines, referenceDate: start, calendar: calendar)
        XCTAssertEqual(reading.message.events.first?.draft.amount.digits, "23.00")
        // 只有文字时还是从上往下第一个
        XCTAssertEqual(ScreenPage(text: ScreenLayout.text(lines), lines: nil).bigAmount()?.digits, "7.30")
    }

    /// 截图入账时位置跟原文一起存（坐标 4 位小数），一起过期清掉；导出的「原始通知」最后一列是它
    func testLinesStoredWithRawTextAndPurgedTogether() async throws {
        let clock = ScreenshotSampleTests.Clock()
        clock.now = start
        let backend = LedgerBackend(database: try Database.inMemory(), calendar: calendar, clock: { clock.now })
        _ = try await backend.addAccount(AccountDraft(
            name: "微信支付", bankID: "wechatpay", bankName: "微信支付", last4: "0000", cardType: .wallet, currency: .cny, paletteID: "jade"
        ))
        try await backend.setRawRetentionDays(7)
        var lines = paymentLines
        lines[6].x = 0.351234567
        lines.append(line("60 FPS", x: 0.01, y: 0.28, w: 0.14))
        let result = try await backend.ingestScreenshot(lines: lines, capturedAt: start, iconApp: "wechatpay")
        XCTAssertEqual(result.recordedCount, 1)
        let recorded = try await backend.records()
        XCTAssertEqual(recorded.first?.record.amountMinor, 2_300)
        XCTAssertEqual(recorded.first?.record.counterparty, "示例面馆")

        let log = try await backend.ingestLog()
        let entry = try XCTUnwrap(log.first)
        let stored = try XCTUnwrap(ScreenLines.decode(entry.rawLayout))
        XCTAssertEqual(stored.count, lines.count, "整张截图的字都存，按版面读时再去掉状态栏")
        XCTAssertEqual(stored.last?.text, "60 FPS")
        XCTAssertEqual(entry.rawText, ScreenLayout.text(lines))
        XCTAssertEqual(stored[6].x, 0.3512)
        XCTAssertEqual(stored[6].text, "支付成功")
        XCTAssertEqual(DataExport.ingestRow(entry, date: { _ in "" }).last, entry.rawLayout)

        clock.now = start.addingTimeInterval(8 * 86_400)
        let count = try await backend.purgeExpiredRawContent()
        XCTAssertEqual(count, 1)
        let after = try await backend.ingestLog()
        let purged = try XCTUnwrap(after.first)
        XCTAssertNil(purged.rawText)
        XCTAssertNil(purged.rawLayout)
    }

    /// 导出「没认出的截图」：每张读出的字和位置（4 位小数），不带图片；一张都没有时不放这个文件
    func testUnrecognizedScreenshotsExportHasTextAndPositionsOnly() throws {
        XCTAssertNil(BackupExtras.unrecognizedScreenshots([]))
        var lines = paymentLines
        lines[8].height = 0.0512345
        let item = BackupExtras.UnrecognizedScreenshot(id: "s1", savedAt: start, capturedAt: nil, iconApp: "wechatpay", ingestID: nil, lines: lines)
        let data = try XCTUnwrap(BackupExtras.unrecognizedScreenshots([item]))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(Set(json[0].keys), ["id", "savedAt", "iconApp", "text", "lines"])
        XCTAssertEqual(json[0]["text"] as? String, ScreenLayout.text(lines))
        let stored = try XCTUnwrap(json[0]["lines"] as? [[String: Any]])
        XCTAssertEqual(stored[8]["height"] as? Double, 0.0512)
    }

    /// 快捷指令交的字没有位置：不存，照常按文字读
    func testTextOnlyScreenshotHasNoLayout() async throws {
        let backend = LedgerBackend(database: try Database.inMemory(), calendar: calendar, clock: { [start] in start })
        _ = try await backend.addAccount(AccountDraft(
            name: "微信支付", bankID: "wechatpay", bankName: "微信支付", last4: "0000", cardType: .wallet, currency: .cny, paletteID: "jade"
        ))
        _ = try await backend.ingestScreenshot(text: ScreenLayout.text(paymentLines), capturedAt: start, iconApp: "wechatpay")
        let log = try await backend.ingestLog()
        let entry = try XCTUnwrap(log.first)
        XCTAssertNotNil(entry.rawText)
        XCTAssertNil(entry.rawLayout)
    }
}
