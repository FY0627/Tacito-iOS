import XCTest
@testable import BKBackend
import BKDatabase
import BKModel

/// 一笔账从钱包通知、短信、银行推送几个渠道进来（计划 multi-channel-orders R01–R05）。例子都是编的
extension IngestTests {
    /// Apple 钱包的交易通知：卡的名称一行、金额一行
    static let wallet48 = "招商银行股份有限公司\nCN¥48.00"
    /// 短信：写了交易时间和商户
    static let quickPay48 = "【招商银行】您账户0002于10月24日16:05在【财付通-示例小店】发生快捷支付扣款，人民币48.00"

    static func permutations<T>(_ items: [T]) -> [[T]] {
        guard items.count > 1 else { return [items] }
        return items.indices.flatMap { index -> [[T]] in
            var rest = items
            let first = rest.remove(at: index)
            return permutations(rest).map { [first] + $0 }
        }
    }

    func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0, calendar: Calendar = ParserSampleTests.calendar) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute, second: second))!
    }

    /// 一条一条交进去（隔 `gap` 秒），都不该进待处理
    func feed(_ backend: LedgerBackend, _ texts: [String], from start: Date, gap: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) async throws {
        for (index, text) in texts.enumerated() {
            let result = try await backend.ingest(IngestRequest(text: text, source: .auto, receivedAt: start.addingTimeInterval(Double(index) * gap)))
            XCTAssertEqual(result.pendingCount, 0, "第 \(index + 1) 条「\(text.prefix(12))」：\(result.summary)", file: file, line: line)
        }
    }

    func describe(_ rows: [RecordRow]) -> String {
        rows.map { "\($0.record.amountMinor)\($0.record.currency.rawValue) \($0.record.status.rawValue) \($0.record.counterparty ?? "-")" }.joined(separator: "，")
    }

    // MARK: R01 同一笔订单的几条消息合成一笔

    /// 账户是 16:00 添加的，例子都在这之后
    var later: Date { at(10, 24, 16, 5, 10) }

    /// 钱包通知、短信、推送各一条，六种先后顺序都是一笔，补上短信写的时间和商户
    func testThreeChannelsInAnyOrderAreOneRecord() async throws {
        for order in Self.permutations([Self.wallet48, Self.quickPay48, Self.cmbPush]) {
            let backend = try makeBackend()
            let account = try await cmbAccount(backend)
            try await feed(backend, order, from: later)
            let rows = try await backend.records(accountID: account.id)
            XCTAssertEqual(rows.count, 1, "\(order.map { $0.prefix(6) })：\(describe(rows))")
            guard let row = rows.first else { continue }
            XCTAssertEqual(row.record.amountMinor, 48_00)
            XCTAssertEqual(row.record.counterparty, "财付通-示例小店")
            XCTAssertEqual(row.record.transactionTime?.minute, 5)
            let detail = try await backend.recordDetail(id: row.id)
            XCTAssertEqual(detail.evidence.count, 3)
            let balance = try await cmbBalance(backend, account)
            XCTAssertEqual(balance, 52_00, "只扣一次")
        }
    }

    /// 同一分钟付了两笔一样多的钱：每个渠道各来两条，穿插着到。两笔，每笔三条
    func testSameChannelTwiceInterleavedIsTwoRecords() async throws {
        let orders = [
            [Self.quickPay48, Self.cmbPush, Self.quickPay48, Self.wallet48, Self.cmbPush, Self.wallet48],
            [Self.wallet48, Self.wallet48, Self.cmbPush, Self.cmbPush, Self.quickPay48, Self.quickPay48],
            [Self.cmbPush, Self.wallet48, Self.cmbPush, Self.quickPay48, Self.wallet48, Self.quickPay48],
        ]
        for order in orders {
            let backend = try makeBackend()
            let account = try await cmbAccount(backend)
            try await feed(backend, order, from: later, gap: 5)
            let rows = try await backend.records(accountID: account.id)
            XCTAssertEqual(rows.count, 2, describe(rows))
            for row in rows {
                let detail = try await backend.recordDetail(id: row.id)
                XCTAssertEqual(detail.evidence.count, 3, "每笔钱包、短信、推送各一条")
                XCTAssertEqual(row.record.counterparty, "财付通-示例小店")
            }
        }
    }

    /// 两家店同一分钟各付 48 元（两个渠道都写了商户、商户不一样）：两笔；之后两条推送各补一笔
    func testTwoMerchantsSameMinuteStayTwo() async throws {
        let backend = try makeBackend()
        let account = try await cmbAccount(backend)
        let shop = "您尾号0002的信用卡10月24日16:05在示例书店消费人民币48.00元【招商银行】"
        try await feed(backend, [Self.quickPay48, shop, Self.cmbPush, Self.cmbPush], from: later)
        let rows = try await backend.records(accountID: account.id)
        XCTAssertEqual(rows.count, 2, describe(rows))
        XCTAssertEqual(Set(rows.map { $0.record.counterparty ?? "-" }), ["财付通-示例小店", "示例书店"])
        for row in rows {
            let detail = try await backend.recordDetail(id: row.id)
            XCTAssertEqual(detail.evidence.count, 2)
        }
    }

    /// 都没写交易时间、收到的时间隔了 40 分钟：是两笔
    func testFarApartNoticesWithoutTimeStayTwo() async throws {
        let backend = try makeBackend()
        let account = try await cmbAccount(backend)
        try await feed(backend, [Self.cmbPush, Self.wallet48], from: later, gap: 40 * 60)
        let count = try await backend.recordCount(accountID: account.id)
        XCTAssertEqual(count, 2)
    }

    /// 短信晚了几个小时才转进来：短信写的交易时间（按银行所在地，东八区）和推送收到的时间对得上，合进那一笔
    func testLateMessageJoinsByWrittenTime() async throws {
        var east9 = Calendar(identifier: .gregorian)
        east9.timeZone = TimeZone(secondsFromGMT: 9 * 3600)!
        let now = self.now
        let backend = LedgerBackend(database: try Database.inMemory(), calendar: east9, clock: { now })
        let account = try await cmbAccount(backend)
        // 北京时间 16:05 是东九区 17:05
        _ = try await backend.ingest(IngestRequest(text: Self.cmbPush, source: .auto, receivedAt: at(10, 24, 16, 5, 20)))
        let late = try await backend.ingest(IngestRequest(text: Self.quickPay48, source: .auto, receivedAt: at(10, 24, 21, 0)))
        XCTAssertEqual(late.mergedCount, 1, late.summary)
        let rows = try await backend.records(accountID: account.id)
        XCTAssertEqual(rows.count, 1, describe(rows))
    }

    /// 自动记账的两条消息不再问「可能重复」：没写时间的两条，不同写法、收到的时间挨着，合成一笔
    func testMessagesNeverAskWhetherDuplicate() async throws {
        let backend = try makeBackend()
        try await addAccount(backend, last4: "0427")
        _ = try await backend.ingest(IngestRequest(text: "您尾号0427账户消费人民币12.00元【招商银行】", source: .auto))
        let weak = try await backend.ingest(IngestRequest(text: "招商银行：尾号0427账户消费12.00元", source: .auto))
        XCTAssertEqual(weak.outcome, .mergedDuplicate, weak.summary)
        let open = try await backend.openPendingItems()
        XCTAssertTrue(open.isEmpty)
    }

    // MARK: R02 写了冻结的就是冻结

    static let walletJPY = "招商银行股份有限公司\nJP¥1,000"

    /// 冻结短信、没写冻结的推送、钱包通知：谁先到都是一笔冻结，不扣余额
    func testHoldAndUnmarkedNoticesInAnyOrderAreOneHold() async throws {
        for order in Self.permutations([ParserSampleTests.cmbHold, Self.cmbPush, Self.walletJPY]) {
            let backend = try makeBackend()
            let account = try await cmbAccount(backend)
            try await feed(backend, order, from: at(10, 30, 10, 20, 30))
            let rows = try await backend.records(accountID: account.id)
            XCTAssertEqual(rows.count, 1, "\(order.map { $0.prefix(8) })：\(describe(rows))")
            guard let held = rows.first?.record else { continue }
            XCTAssertEqual(held.status, .hold)
            XCTAssertEqual(held.currency, .jpy)
            XCTAssertEqual(held.amountMinor, 1000)
            XCTAssertEqual(held.settlementMinor, 48_00)
            XCTAssertNotNil(held.counterparty)
            let detail = try await backend.recordDetail(id: held.id)
            XCTAssertEqual(detail.evidence.count, 3)
            let balance = try await cmbBalance(backend, account)
            XCTAssertEqual(balance, 100_00, "冻结不动余额")
        }
    }

    /// 没有冻结的消息：外币消费的短信、推送、钱包通知是一笔普通消费
    func testForeignPurchaseWithoutHoldIsOnePurchase() async throws {
        let sms = "您尾号0002账户10月30日10:20消费JPY1000.00（人民币48.00）【招商银行】"
        for order in Self.permutations([sms, Self.cmbPush, Self.walletJPY]) {
            let backend = try makeBackend()
            let account = try await cmbAccount(backend)
            try await feed(backend, order, from: at(10, 30, 10, 20, 30))
            let rows = try await backend.records(accountID: account.id)
            XCTAssertEqual(rows.count, 1, "\(order.map { $0.prefix(8) })：\(describe(rows))")
            XCTAssertEqual(rows.first?.record.status, .posted)
            XCTAssertEqual(rows.first?.record.currency, .jpy)
            XCTAssertEqual(rows.first?.record.settlementMinor, 48_00)
            let balance = try await cmbBalance(backend, account)
            XCTAssertEqual(balance, 52_00)
        }
    }

    /// 冻结十分钟后就正式扣款了：扣款短信不合进冻结，了结它；只扣一次
    func testCaptureSoonAfterHoldIsNotMergedIntoIt() async throws {
        let backend = try makeBackend()
        let account = try await cmbAccount(backend)
        let capture = ParserSampleTests.cmbCapture.replacingOccurrences(of: "10月31日10:20", with: "10月30日10:30")
        try await feed(backend, [ParserSampleTests.cmbHold, capture], from: at(10, 30, 10, 20, 30), gap: 600)
        let rows = try await backend.records(accountID: account.id)
        XCTAssertEqual(rows.count, 1, "了结的冻结收进扣款里：\(describe(rows))")
        XCTAssertEqual(rows.first?.record.status, .posted)
        let detail = try await backend.recordDetail(id: try XCTUnwrap(rows.first?.id))
        XCTAssertEqual(detail.closedHolds.count, 1)
        let balance = try await cmbBalance(backend, account)
        XCTAssertEqual(balance, 52_00)
    }

    // MARK: R03 扣款写了预授权时间：了结那个时间的那笔

    /// 冻结时只来了没写冻结的推送（记成了消费），第二天扣款短信写了预授权时间：那笔改成冻结、了结，只扣一次。
    /// 手机在东九区，银行写的是北京时间
    func testCaptureClosesPurchaseRecordedFromPushAlone() async throws {
        var east9 = Calendar(identifier: .gregorian)
        east9.timeZone = TimeZone(secondsFromGMT: 9 * 3600)!
        let pushes = [Self.cmbPush, "您绑定在Apple Pay上的账户0002（设备卡号0099）境外消费JPY1000.00"]
        for push in pushes {
            let now = self.now
            let backend = LedgerBackend(database: try Database.inMemory(), calendar: east9, clock: { now })
            let account = try await cmbAccount(backend)
            // 北京时间 10:20 收到推送 = 东九区 11:20
            _ = try await backend.ingest(IngestRequest(text: push, source: .auto, receivedAt: at(10, 30, 10, 20, 40)))
            let capture = try await backend.ingest(IngestRequest(text: ParserSampleTests.cmbCapture, source: .auto, receivedAt: at(10, 31, 10, 21)))
            XCTAssertEqual(capture.recordedCount, 1, capture.summary)
            let rows = try await backend.records(accountID: account.id)
            XCTAssertEqual(rows.count, 1, "\(push.suffix(12))：\(describe(rows))")
            let detail = try await backend.recordDetail(id: try XCTUnwrap(rows.first?.id))
            XCTAssertEqual(detail.closedHolds.count, 1, "推送那笔改成冻结、了结")
            let balance = try await cmbBalance(backend, account)
            XCTAssertEqual(balance, 52_00, "只扣一次")
        }
    }

    /// 那个时间的消费币种一样、金额不一样：不是这一笔，不动
    func testCaptureLeavesDifferentAmountPurchaseAlone() async throws {
        let backend = try makeBackend()
        let account = try await cmbAccount(backend)
        _ = try await backend.ingest(IngestRequest(text: "您绑定在Apple Pay上的账户0002（设备卡号0099）扣款人民币30.00", source: .auto, receivedAt: at(10, 30, 10, 20, 40)))
        _ = try await backend.ingest(IngestRequest(text: ParserSampleTests.cmbCapture, source: .auto, receivedAt: at(10, 31, 10, 21)))
        let rows = try await backend.records(accountID: account.id)
        XCTAssertEqual(rows.filter { $0.record.status == .posted }.count, 2, describe(rows))
    }

    /// 冻结的时间和扣款写的预授权时间差两分钟：也了结
    func testCaptureClosesHoldWithinThreeMinutes() async throws {
        let backend = try makeBackend()
        let account = try await cmbAccount(backend)
        _ = try await backend.ingest(IngestRequest(text: ParserSampleTests.cmbHold, source: .auto, receivedAt: at(10, 30, 10, 20, 30)))
        let capture = ParserSampleTests.cmbCapture.replacingOccurrences(of: "时间10月30日10:20", with: "时间10月30日10:22")
        _ = try await backend.ingest(IngestRequest(text: capture, source: .auto, receivedAt: at(10, 31, 10, 21)))
        let rows = try await backend.records(accountID: account.id)
        XCTAssertEqual(rows.count, 1, describe(rows))
        let balance = try await cmbBalance(backend, account)
        XCTAssertEqual(balance, 52_00)
    }

    // MARK: R04 扣款推送只写了人民币金额：按金额了结

    /// 第二天只来了「扣款人民币48.00」：这张卡上正好一笔冻结的实扣是 48，了结它；后来扣款短信到了，合进这笔扣款
    func testBareCapturePushClosesTheOnlyMatchingHold() async throws {
        let backend = try makeBackend()
        let account = try await cmbAccount(backend)
        _ = try await backend.ingest(IngestRequest(text: ParserSampleTests.cmbHold, source: .auto, receivedAt: at(10, 30, 10, 20, 30)))
        let push = try await backend.ingest(IngestRequest(text: Self.cmbPush, source: .auto, receivedAt: at(10, 31, 10, 20, 50)))
        XCTAssertEqual(push.recordedCount, 1, push.summary)
        var rows = try await backend.records(accountID: account.id)
        XCTAssertEqual(rows.count, 1, "冻结了结、收进扣款：\(describe(rows))")
        var balance = try await cmbBalance(backend, account)
        XCTAssertEqual(balance, 52_00)

        let sms = try await backend.ingest(IngestRequest(text: ParserSampleTests.cmbCapture, source: .auto, receivedAt: at(10, 31, 10, 21)))
        XCTAssertEqual(sms.mergedCount, 1, sms.summary)
        rows = try await backend.records(accountID: account.id)
        XCTAssertEqual(rows.count, 1, describe(rows))
        let detail = try await backend.recordDetail(id: try XCTUnwrap(rows.first?.id))
        XCTAssertEqual(detail.closedHolds.count, 1)
        XCTAssertEqual(detail.evidence.count, 2)
        balance = try await cmbBalance(backend, account)
        XCTAssertEqual(balance, 52_00, "只扣一次")
    }

    /// 两笔冻结的实扣都是 48：不猜是哪一笔，推送照常记成消费
    func testBareCapturePushLeavesTwoMatchingHoldsAlone() async throws {
        let backend = try makeBackend()
        let account = try await cmbAccount(backend)
        let other = ParserSampleTests.cmbHold.replacingOccurrences(of: "10月30日10:20", with: "10月30日12:05")
        _ = try await backend.ingest(IngestRequest(text: ParserSampleTests.cmbHold, source: .auto, receivedAt: at(10, 30, 10, 20, 30)))
        _ = try await backend.ingest(IngestRequest(text: other, source: .auto, receivedAt: at(10, 30, 12, 5, 30)))
        _ = try await backend.ingest(IngestRequest(text: Self.cmbPush, source: .auto, receivedAt: at(10, 31, 10, 20, 50)))
        let rows = try await backend.records(accountID: account.id)
        XCTAssertEqual(rows.filter { $0.record.status == .hold }.count, 2, describe(rows))
        XCTAssertEqual(rows.filter { $0.record.status == .posted }.count, 1)
    }

    // MARK: R05 钱包通知

    /// 这家银行有两张卡：钱包通知合进对得上的那笔；对不上的问是哪张卡
    func testWalletNoticeWithTwoCardsOfTheBank() async throws {
        let backend = try makeBackend()
        let account = try await cmbAccount(backend)
        let other = try await addAccount(backend, last4: "0003")
        _ = try await backend.ingest(IngestRequest(text: Self.cmbPush, source: .auto, receivedAt: now))
        let joined = try await backend.ingest(IngestRequest(text: Self.wallet48, source: .auto, receivedAt: now.addingTimeInterval(5)))
        XCTAssertEqual(joined.mergedCount, 1, joined.summary)
        let count = try await backend.recordCount(accountID: account.id)
        XCTAssertEqual(count, 1)

        let alone = try await backend.ingest(IngestRequest(text: "招商银行股份有限公司\nCN¥9.90", source: .auto, receivedAt: now.addingTimeInterval(60)))
        XCTAssertEqual(alone.pendingCount, 1, alone.summary)
        let open = try await backend.openPendingItems()
        let item = try XCTUnwrap(open.first)
        XCTAssertEqual(item.reason, .ambiguousAccount)
        XCTAssertEqual(Set(item.candidateAccountIDs), [account.id, other.id])
    }

    /// 钱包通知先到、在待处理里等选卡；选了卡，后到的短信已经记上的那笔合进去，不多记
    func testWalletNoticeConfirmedLaterJoinsTheRecord() async throws {
        let backend = try makeBackend()
        let account = try await cmbAccount(backend)
        _ = try await addAccount(backend, last4: "0003")
        _ = try await backend.ingest(IngestRequest(text: Self.wallet48, source: .auto, receivedAt: now))
        _ = try await backend.ingest(IngestRequest(text: Self.quickPay48, source: .auto, receivedAt: now.addingTimeInterval(5)))
        let open = try await backend.openPendingItems()
        let item = try XCTUnwrap(open.first)
        try await backend.confirmPending(id: item.id, accountID: account.id)
        let rows = try await backend.records(accountID: account.id)
        XCTAssertEqual(rows.count, 1, describe(rows))
        let detail = try await backend.recordDetail(id: try XCTUnwrap(rows.first?.id))
        XCTAssertEqual(detail.evidence.count, 2)
    }
}
