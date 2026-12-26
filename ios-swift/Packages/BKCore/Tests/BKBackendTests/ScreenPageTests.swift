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

    private var interestNotice: [ScreenTextLine] {
        [
            line("服务号通知", y: 0.09), line("11:48", y: 0.13), line("招商银行", y: 0.17),
            line("交易提醒", y: 0.24),
            line("交易时间", y: 0.30, w: 0.2), line("2026年10月14日", x: 0.38, y: 0.30),
            line("交易类型", y: 0.34, w: 0.2), line("利息存入（尾号 1234）", x: 0.38, y: 0.34),
            line("交易金额", y: 0.38, w: 0.2), line("0.17", x: 0.38, y: 0.38),
            line("交易说明", y: 0.42, w: 0.2), line("查看结息明细", x: 0.38, y: 0.42),
        ]
    }

    private func interestDetail(_ time: String) -> String {
        """
        明细详情
        利息存入
        ¥0.17
        交易账户  招商银行 9999***1234
        交易时间  2026-10-14 \(time)
        记账日  2026-10-14
        账户余额  ¥321.17
        """
    }

    private func interestLedger(openedOn day: Int) async throws -> (LedgerBackend, Account) {
        let opened = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: 12)))
        let clock = ScreenshotSampleTests.Clock()
        clock.now = opened
        let backend = LedgerBackend(database: try Database.inMemory(), calendar: calendar, clock: { clock.now })
        let card = try await backend.addAccount(AccountDraft(
            name: "", bankID: "cmb", bankName: "招商银行", last4: "1234", cardType: .debit,
            currency: .cny, paletteID: "ocean", openingBalanceMinor: 32100
        ))
        clock.now = start
        return (backend, card)
    }

    func testInterestNoticeAndDetailInEitherOrderAcrossOpeningBalance() async throws {
        for opened in [13, 15] {
            for noticeFirst in [true, false] {
                let (backend, card) = try await interestLedger(openedOn: opened)
                for first in [true, false] {
                    let notice = first == noticeFirst
                    let result = notice
                        ? try await backend.ingestScreenshot(lines: interestNotice, capturedAt: start)
                        : try await backend.ingestScreenshot(text: interestDetail("03:15:23"), capturedAt: start)
                    XCTAssertEqual(first ? result.recordedCount : result.mergedCount, 1, result.summary)
                    let rows = try await backend.records()
                    XCTAssertEqual(rows.count, 1)
                    let record = try XCTUnwrap(rows.first?.record)
                    XCTAssertEqual(record.kind, .interestIncome)
                    XCTAssertEqual(record.transactionTime?.sortKey, first && notice ? "2026-10-14" : "2026-10-14T03:15:23")
                    XCTAssertEqual(calendar.component(.day, from: record.effectiveAt), 14)
                    let balances = try await backend.balanceSummaries()
                    XCTAssertEqual(balances[card.id]?.primary?.ledgerDerivedMinor, opened == 13 ? 32117 : 32100)
                    let detail = try await backend.recordDetail(id: record.id)
                    XCTAssertEqual(detail.evidence.count, first ? 1 : 2)
                }
                let again = try await backend.ingestScreenshot(text: interestDetail("03:15:23"), capturedAt: start)
                XCTAssertEqual(again.mergedCount, 1)
            }
        }
    }

    func testInterestNoticeUsesTailAndDoesNotGuessBetweenEqualCredits() async throws {
        let (backend, card) = try await interestLedger(openedOn: 13)
        _ = try await backend.addAccount(AccountDraft(
            name: "", bankID: "cmb", bankName: "招商银行", last4: "5678", cardType: .debit, currency: .cny, paletteID: "ocean"
        ))
        for time in ["03:15:23", "16:45:39"] {
            _ = try await backend.ingestScreenshot(text: interestDetail(time), capturedAt: start)
        }
        let notice = try await backend.ingestScreenshot(lines: interestNotice, capturedAt: start)
        XCTAssertEqual(notice.mergedCount, 0)
        XCTAssertEqual(notice.pendingCount, 1)
        let rows = try await backend.records()
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.filter { $0.record.transactionTime?.hasTime == true }.count, 2)
        let reading = ScreenshotParser.parse(ScreenLayout.text(interestNotice), lines: interestNotice, referenceDate: start, calendar: calendar)
        XCTAssertEqual(reading.message.events.first?.draft.cardTail, card.last4)
    }

    func testInterestDateOnlyNeverBorrowsAnotherDayOrConflictingReference() async throws {
        for detail in [
            interestDetail("23:59:20").replacingOccurrences(of: "10-14", with: "10-13"),
            interestDetail("03:15:23") + "\n交易编号  REF100001",
        ] {
            let (backend, _) = try await interestLedger(openedOn: 13)
            _ = try await backend.ingestScreenshot(text: detail, capturedAt: start)
            let text = ScreenLayout.text(interestNotice) + "\n交易编号  REF100002"
            let notice = try await backend.ingestScreenshot(text: text, capturedAt: start)
            XCTAssertEqual(notice.recordedCount, 1, notice.summary)
            let rows = try await backend.records()
            XCTAssertEqual(rows.count, 2)
            XCTAssertTrue(rows.contains { $0.record.transactionTime?.sortKey == "2026-10-14" })
        }
    }

    func testInterestNoticeRejectsInvalidDateAndUnrelatedDates() throws {
        for value in ["2026年2月30日", "未提供"] {
            let text = ScreenLayout.text(interestNotice).replacingOccurrences(of: "2026年10月14日", with: value)
                + "\n提醒日期  2026年10月15日"
            let reading = ScreenshotParser.parse(text, referenceDate: start, calendar: calendar)
            let draft = try XCTUnwrap(reading.message.events.first?.draft)
            XCTAssertNil(draft.transactionTime)
        }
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
