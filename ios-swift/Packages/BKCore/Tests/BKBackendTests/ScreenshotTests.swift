import Foundation
import XCTest
@testable import BKBackend
import BKDatabase
import BKModel

/// 付款页截图记账（ADR 0021）。页面文字照微信、支付宝的版式自己写的：商户、人名、单号都是编的，不是真实截图
final class ScreenshotTests: XCTestCase {
    var calendar: Calendar { ParserSampleTests.calendar }
    let now = ParserSampleTests.reference // 2026-10-24 16:00 +08:00

    func makeBackend() throws -> LedgerBackend {
        let now = self.now
        return LedgerBackend(database: try Database.inMemory(), calendar: calendar, clock: { now })
    }

    func at(_ hour: Int, _ minute: Int, _ second: Int = 0, day: Int = 24) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute, second: second))!
    }

    @discardableResult
    func addWechat(_ backend: LedgerBackend, name: String = "微信零钱") async throws -> Account {
        try await backend.addAccount(.pocket(name: name, type: .wallet, currency: .cny, paletteID: "jade", walletID: "wechatpay"))
    }

    @discardableResult
    func addAlipay(_ backend: LedgerBackend, name: String = "支付宝余额") async throws -> Account {
        try await backend.addAccount(.pocket(name: name, type: .wallet, currency: .cny, paletteID: "ocean", walletID: "alipay"))
    }

    @discardableResult
    func addCard(_ backend: LedgerBackend, last4: String = "0427", bank: String = "cmb", bankName: String = "招商银行", type: CardType = .debit) async throws -> Account {
        try await backend.addAccount(AccountDraft(name: "", bankID: bank, bankName: bankName, last4: last4, cardType: type, currency: .cny, paletteID: "ocean"))
    }

    // MARK: 页面

    /// 微信账单详情（零钱付）
    let wechatDetail = """
    15:02
    <
    示例便利店
    -12.00
    当前状态  支付成功
    支付时间  2026年10月24日 14:30:45
    商品  示例便利店消费
    商户全称  示例连锁管理有限公司
    收单机构  财付通支付科技有限公司
    支付方式  零钱
    交易单号  4200000000202610240000000001
    商户单号  20261024000001
    """

    /// 微信扫码付款后的成功页：没写用什么付的
    let wechatSuccess = """
    14:31
    支付成功
    ¥12.00
    示例便利店
    完成
    """

    /// 微信账单详情（银行卡付）
    let wechatCardDetail = """
    示例面馆
    -26.00
    当前状态  支付成功
    支付时间  2026年10月24日 14:30:45
    收单机构  财付通支付科技有限公司
    支付方式  招商银行储蓄卡(0427)
    交易单号  4200000000202610240000000002
    """

    /// 微信转账详情（转出）
    let wechatTransferOut = """
    转账-转给张三
    -100.00
    当前状态  对方已收钱
    转账时间  2026年10月24日 12:05:10
    收款时间  2026年10月24日 12:06:00
    支付方式  零钱
    转账单号  1000050000202610240000000003
    """

    /// 微信转账详情（收到）
    let wechatTransferIn = """
    转账-来自李四
    +88.00
    当前状态  已存入零钱
    转账时间  2026年10月24日 09:00:00
    收款时间  2026年10月24日 09:10:00
    转账单号  1000050000202610240000000004
    """

    /// 聊天里点开转账：转给别人、对方收了以后（照真机截图的版式，名字、金额、时间换过）
    let wechatTransferAccepted = """
    14:32
    71
    示例老板已收款
    ¥192.00
    转账时间  2026年10月24日 12:08:40
    收款时间  2026年10月24日 13:12:28
    账单详情
    """

    /// 聊天里点开转账：别人转给自己、收了以后
    let wechatTransferReceived = """
    21:19
    66
    你已收款，资金已存入零钱
    ¥339.00
    零钱余额
    转账时间  2026年10月24日 09:31:35
    收款时间  2026年10月24日 11:06:51
    账单详情
    """

    /// 聊天里领到的红包
    let wechatRedPacket = """
    王五的红包
    6.66元
    已存入零钱，可直接消费
    """

    /// 新版红包页：发红包的人下面一行是祝福语
    let wechatRedPacketWithGreeting = """
    示例阿明发出红包
    恭喜发财，大吉大利
    8.88元
    已存入零钱，可直接消费＞
    """

    /// 写成「发出的红包」的：钱存进了自己的零钱，是收到的
    let wechatRedPacketSentBy = """
    示例阿芳发出的红包
    恭喜发财，大吉大利
    5.20元
    已存入零钱，可直接消费＞
    """

    /// 自己发的红包，点开看谁领了：没有单独一行的大金额，写着「1个红包共10.00元」，下面是领的人和金额（截图计划 R05）
    let wechatRedPacketSentList = """
    10:09
    •••
    示例昵称发出的红包
    恭喜发财，大吉大利
    1个红包共10.00元
    示例阿强  10.00元
    10:09
    """

    /// 支付宝账单详情（余额付）
    let alipayDetail = """
    示例外卖
    -35.50
    交易成功
    支付时间  2026-10-24 11:45:20
    付款方式  余额
    商品说明  外卖订单
    收款方全称  示例科技有限公司
    账单分类  餐饮美食
    订单号  2026102422001400000000000005
    商家订单号  1700000000000000000
    """

    /// 支付宝用花呗付
    let alipayHuabei = """
    示例超市
    -58.00
    交易成功
    支付时间  2026-10-24 10:20:00
    付款方式  花呗
    订单号  2026102422001400000000000006
    """

    // MARK: 排成行

    func testLinesOnTheSameRowAreJoinedLeftToRight() {
        let lines = [
            ScreenTextLine(text: "零钱", x: 0.70, y: 0.502, width: 0.10, height: 0.02),
            ScreenTextLine(text: "-12.00", x: 0.40, y: 0.20, width: 0.20, height: 0.05),
            ScreenTextLine(text: "支付方式", x: 0.05, y: 0.50, width: 0.20, height: 0.02),
            ScreenTextLine(text: "示例便利店", x: 0.35, y: 0.12, width: 0.30, height: 0.03),
        ]
        XCTAssertEqual(ScreenLayout.rows(lines), ["示例便利店", "-12.00", "支付方式  零钱"])
    }

    func testRowsFromLinesAreRecorded() async throws {
        let backend = try makeBackend()
        let wallet = try await addWechat(backend)
        let lines = [
            ScreenTextLine(text: "示例便利店", x: 0.35, y: 0.10, width: 0.30, height: 0.03),
            ScreenTextLine(text: "-12.00", x: 0.40, y: 0.16, width: 0.20, height: 0.05),
            ScreenTextLine(text: "支付方式", x: 0.05, y: 0.40, width: 0.20, height: 0.02),
            ScreenTextLine(text: "零钱", x: 0.70, y: 0.401, width: 0.10, height: 0.02),
            ScreenTextLine(text: "支付时间", x: 0.05, y: 0.45, width: 0.20, height: 0.02),
            ScreenTextLine(text: "2026年10月24日 14:30:45", x: 0.50, y: 0.452, width: 0.40, height: 0.02),
        ]
        let result = try await backend.ingestScreenshot(lines: lines, capturedAt: now)
        XCTAssertEqual(result.recordedCount, 1, result.summary)
        let record = try await backend.records(accountID: wallet.id)[0].record
        XCTAssertEqual(record.counterparty, "示例便利店")
        XCTAssertEqual(record.amountMinor, 12_00)
    }

    // MARK: 认页面、入账

    func testWechatDetailIsRecordedToTheWechatWallet() async throws {
        let backend = try makeBackend()
        let wallet = try await addWechat(backend)
        let result = try await backend.ingestScreenshot(text: wechatDetail, capturedAt: now)
        XCTAssertEqual(result.recordedCount, 1, result.summary)
        let r = try await backend.records()[0].record
        XCTAssertEqual(r.accountID, wallet.id)
        XCTAssertEqual(r.amountMinor, 12_00)
        XCTAssertEqual(r.currency, .cny)
        XCTAssertEqual(r.direction, .outflow)
        XCTAssertEqual(r.kind, .purchase)
        XCTAssertEqual(r.counterparty, "示例便利店", "用页面标题，不用商户全称")
        XCTAssertEqual(r.source, .screenshot)
        XCTAssertEqual(r.bankReference, "4200000000202610240000000001")
        XCTAssertEqual(r.transactionTime?.sortKey, "2026-10-24T14:30:45")
        XCTAssertEqual(r.effectiveAt, at(14, 30, 45), "按页面上的交易时间排，不按截图的时间")
        let item = try XCTUnwrap(result.items.first)
        XCTAssertEqual(item.accountTitle, "微信零钱")
        XCTAssertEqual(item.counterparty, "示例便利店")
    }

    func testSuccessPageWithoutMethodGoesToTheOnlyWallet() async throws {
        let backend = try makeBackend()
        let wallet = try await addWechat(backend)
        let result = try await backend.ingestScreenshot(text: wechatSuccess, capturedAt: at(14, 31))
        XCTAssertEqual(result.recordedCount, 1, result.summary)
        let r = try await backend.records()[0].record
        XCTAssertEqual(r.accountID, wallet.id)
        XCTAssertEqual(r.counterparty, "示例便利店")
        XCTAssertEqual(r.amountMinor, 12_00)
        XCTAssertNil(r.transactionTime)
        XCTAssertEqual(r.effectiveAt, at(14, 31), "成功页没写时间：用截图的时间")
    }

    func testSuccessPageWithTwoWalletsAsksWhichOne() async throws {
        let backend = try makeBackend()
        let wechat = try await addWechat(backend)
        let alipay = try await addAlipay(backend)
        let result = try await backend.ingestScreenshot(text: wechatSuccess, capturedAt: at(14, 31))
        XCTAssertEqual(result.pendingCount, 1)
        let item = try await backend.openPendingItems()[0]
        XCTAssertEqual(item.reason, .ambiguousAccount)
        XCTAssertEqual(Set(item.candidateAccountIDs), [wechat.id, alipay.id])
        XCTAssertEqual(result.items.first?.accountTitle, "微信或支付宝", "没写卡：通知不写「未知尾号的卡」")
    }

    // MARK: 成功页对勾的颜色

    /// 新版微信扫码付款的成功页：只有「支付成功」、商家、金额和「返回商家」，对勾在标题左边被认成「•」
    /// （照真机截图的版式，商家、金额换过）
    let wechatMerchantSuccess = """
    15:16
    • 支付成功
    示例商家
    ¥0.02
    返回商家
    """

    func testSuccessPageWithTwoWalletsUsesTheCheckMarkColor() async throws {
        let backend = try makeBackend()
        let wechat = try await addWechat(backend)
        let alipay = try await addAlipay(backend)
        let unknown = ScreenshotParser.parse(wechatMerchantSuccess, referenceDate: now, calendar: calendar)
        XCTAssertNil(unknown.message.walletHint, "页面上没有只有一边才有的字")

        let green = try await backend.ingestScreenshot(text: wechatMerchantSuccess, capturedAt: at(15, 16), iconApp: "wechatpay")
        XCTAssertEqual(green.recordedCount, 1, green.summary)
        let r = try await backend.records()[0].record
        XCTAssertEqual(r.accountID, wechat.id, "对勾是绿的：微信")
        XCTAssertEqual(r.counterparty, "示例商家")
        XCTAssertEqual(r.amountMinor, 2)
        XCTAssertEqual(r.kind, .purchase)

        let blue = try await backend.ingestScreenshot(text: wechatSuccess, capturedAt: at(14, 31), iconApp: "alipay")
        XCTAssertEqual(blue.recordedCount, 1, blue.summary)
        let count = try await backend.recordCount(accountID: alipay.id)
        XCTAssertEqual(count, 1, "对勾是蓝的：支付宝")
    }

    func testPageWordsWinOverTheCheckMarkColor() {
        let reading = ScreenshotParser.parse(wechatTransferIn, referenceDate: now, calendar: calendar, sender: "支付宝")
        XCTAssertEqual(reading.message.walletHint, "wechatpay", "页面上写了零钱、转账单号")
    }

    func testCheckMarkColorIsKeptUntilTheWalletIsAdded() async throws {
        let backend = try makeBackend()
        let result = try await backend.ingestScreenshot(text: wechatMerchantSuccess, capturedAt: at(15, 16), iconApp: "wechatpay")
        XCTAssertEqual(result.pendingCount, 1)
        XCTAssertEqual(result.items.first?.accountTitle, "微信支付")
        try await addAlipay(backend)
        var count = try await backend.recordCount()
        XCTAssertEqual(count, 0, "加的是支付宝：不是它")
        let wechat = try await addWechat(backend)
        count = try await backend.recordCount(accountID: wechat.id)
        XCTAssertEqual(count, 1, "添加微信钱包后自动记上")
    }

    /// 一块 RGBA 图：白底，中间一个实心圆（对勾），旁边几笔黑字
    func iconPatch(_ color: (UInt8, UInt8, UInt8), size: Int = 120, radius: Int = 24) -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let i = (y * size + x) * 4
                let dx = x - size / 2, dy = y - size / 2
                if dx * dx + dy * dy <= radius * radius {
                    pixels[i] = color.0; pixels[i + 1] = color.1; pixels[i + 2] = color.2
                } else if y > size - 20, x % 3 == 0 {
                    pixels[i] = 20; pixels[i + 1] = 20; pixels[i + 2] = 20
                }
            }
        }
        return pixels
    }

    func testCheckMarkColorPicksTheApp() {
        XCTAssertEqual(ScreenshotIcon.app(rgba: iconPatch((7, 193, 96)), width: 120, height: 120, lineHeight: 40), "wechatpay", "微信绿")
        XCTAssertEqual(ScreenshotIcon.app(rgba: iconPatch((6, 174, 86)), width: 120, height: 120, lineHeight: 40), "wechatpay", "深色模式的微信绿")
        XCTAssertEqual(ScreenshotIcon.app(rgba: iconPatch((22, 119, 255)), width: 120, height: 120, lineHeight: 40), "alipay", "支付宝蓝")
        XCTAssertEqual(ScreenshotIcon.app(rgba: iconPatch((16, 142, 233)), width: 120, height: 120, lineHeight: 40), "alipay", "旧版支付宝蓝")
        XCTAssertNil(ScreenshotIcon.app(rgba: iconPatch((60, 60, 60)), width: 120, height: 120, lineHeight: 40), "灰的不算")
        XCTAssertNil(ScreenshotIcon.app(rgba: iconPatch((7, 193, 96), radius: 2), width: 120, height: 120, lineHeight: 40), "太少：不是对勾")
        // 绿蓝各一半：认不出
        var mixed = iconPatch((7, 193, 96))
        for i in stride(from: 0, to: mixed.count / 2, by: 4) where mixed[i + 1] == 193 { mixed[i] = 22; mixed[i + 1] = 119; mixed[i + 2] = 255 }
        XCTAssertNil(ScreenshotIcon.app(rgba: mixed, width: 120, height: 120, lineHeight: 40))
    }

    func testCheckMarkIsLookedForBesideTheSuccessTitle() throws {
        let lines = [
            ScreenTextLine(text: "15:16", x: 0.125, y: 0.015625, width: 0.125, height: 0.015625),
            ScreenTextLine(text: "支付成功后可在账单中查看", x: 0.25, y: 0.0625, width: 0.5, height: 0.015625),
            ScreenTextLine(text: "• 支付成功", x: 0.5, y: 0.125, width: 0.125, height: 0.015625),
            ScreenTextLine(text: "示例商家", x: 0.5, y: 0.1875, width: 0.125, height: 0.015625),
        ]
        let title = try XCTUnwrap(ScreenshotIcon.successTitle(in: lines))
        XCTAssertEqual(title.text, "• 支付成功", "长句子不算标题")
        let rect = try XCTUnwrap(ScreenshotIcon.sampleRect(around: title, imageWidth: 1024, imageHeight: 2048))
        // 字高 32 像素：左边多 96、上面多 160、右边和下面各多 16
        XCTAssertEqual(rect.x, 512 - 96)
        XCTAssertEqual(rect.y, 256 - 160)
        XCTAssertEqual(rect.width, 640 + 16 - 416)
        XCTAssertEqual(rect.height, 288 + 16 - 96)
        // 标题在最上面：不超出图
        let top = ScreenTextLine(text: "支付成功", x: 0, y: 0, width: 0.125, height: 0.015625)
        let clipped = try XCTUnwrap(ScreenshotIcon.sampleRect(around: top, imageWidth: 1024, imageHeight: 2048))
        XCTAssertEqual(clipped.x, 0)
        XCTAssertEqual(clipped.y, 0)
    }

    func testCardPaymentIsRecordedToTheCard() async throws {
        let backend = try makeBackend()
        try await addWechat(backend)
        let card = try await addCard(backend)
        let result = try await backend.ingestScreenshot(text: wechatCardDetail, capturedAt: now)
        XCTAssertEqual(result.recordedCount, 1, result.summary)
        let r = try await backend.records()[0].record
        XCTAssertEqual(r.accountID, card.id)
        XCTAssertEqual(r.counterparty, "示例面馆")
    }

    func testTransfersAndRedPackets() async throws {
        let backend = try makeBackend()
        let wallet = try await addWechat(backend)
        _ = try await backend.ingestScreenshot(text: wechatTransferOut, capturedAt: now)
        _ = try await backend.ingestScreenshot(text: wechatTransferIn, capturedAt: now)
        _ = try await backend.ingestScreenshot(text: wechatRedPacket, capturedAt: at(15, 0))
        let rows = try await backend.records(accountID: wallet.id).map(\.record)
        XCTAssertEqual(rows.count, 3)
        let out = try XCTUnwrap(rows.first { $0.amountMinor == 100_00 })
        XCTAssertEqual(out.kind, .transferOut)
        XCTAssertEqual(out.direction, .outflow)
        XCTAssertEqual(out.counterparty, "张三")
        XCTAssertEqual(out.transactionTime?.sortKey, "2026-10-24T12:05:10", "转出看转账时间")
        let into = try XCTUnwrap(rows.first { $0.amountMinor == 88_00 })
        XCTAssertEqual(into.kind, .transferIn)
        XCTAssertEqual(into.direction, .inflow)
        XCTAssertEqual(into.counterparty, "李四")
        XCTAssertEqual(into.transactionTime?.sortKey, "2026-10-24T09:10:00", "收到的看收款时间")
        let packet = try XCTUnwrap(rows.first { $0.amountMinor == 6_66 })
        XCTAssertEqual(packet.kind, .income)
        XCTAssertEqual(packet.direction, .inflow)
        XCTAssertEqual(packet.counterparty, "王五")
    }

    func testRedPacketWithGreetingIsFromTheSender() async throws {
        let backend = try makeBackend()
        let wallet = try await addWechat(backend)
        _ = try await backend.ingestScreenshot(text: wechatRedPacketWithGreeting, capturedAt: at(15, 0))
        _ = try await backend.ingestScreenshot(text: wechatRedPacketSentBy, capturedAt: at(15, 30))
        let rows = try await backend.records(accountID: wallet.id).map(\.record)
        XCTAssertEqual(rows.count, 2)
        for (minor, name) in [(8_88, "示例阿明"), (5_20, "示例阿芳")] {
            let packet = try XCTUnwrap(rows.first { $0.amountMinor == Int64(minor) }, name)
            XCTAssertEqual(packet.kind, .income, name)
            XCTAssertEqual(packet.direction, .inflow, "已存入零钱：是收到的红包，不看「发出的红包」")
            XCTAssertEqual(packet.counterparty, name, "祝福语不是对方")
        }
    }

    /// 自己发的红包（截图计划 R05）：「1个红包共10.00元」是发出去的钱，领红包的人是对方；几个人领的不写对方
    func testSentRedPacketListIsAnOutflow() async throws {
        let backend = try makeBackend()
        let wallet = try await addWechat(backend)
        let result = try await backend.ingestScreenshot(text: wechatRedPacketSentList, capturedAt: at(10, 10))
        XCTAssertEqual(result.recordedCount, 1, result.summary)
        let group = wechatRedPacketSentList.replacingOccurrences(of: "1个红包共10.00元\n示例阿强  10.00元", with: "2个红包共8.00元\n示例阿强  5.00元\n10:12\n示例阿丽  3.00元")
        let second = try await backend.ingestScreenshot(text: group, capturedAt: at(10, 20))
        XCTAssertEqual(second.recordedCount, 1, second.summary)
        let rows = try await backend.records(accountID: wallet.id).map(\.record)
        let one = try XCTUnwrap(rows.first { $0.amountMinor == 10_00 })
        XCTAssertEqual(one.direction, .outflow)
        XCTAssertEqual(one.entryType, .expense)
        XCTAssertEqual(one.counterparty, "示例阿强", "领红包的人是对方，不是发红包的自己")
        let two = try XCTUnwrap(rows.first { $0.amountMinor == 8_00 }, "几个红包按一共发了多少记")
        XCTAssertEqual(two.direction, .outflow)
        XCTAssertNil(two.counterparty)
    }

    func testTransferPageSaysWhoReceivedTheMoney() async throws {
        let backend = try makeBackend()
        let wallet = try await addWechat(backend)
        _ = try await backend.ingestScreenshot(text: wechatTransferAccepted, capturedAt: at(14, 32))
        _ = try await backend.ingestScreenshot(text: wechatTransferReceived, capturedAt: at(15, 19))
        let rows = try await backend.records(accountID: wallet.id).map(\.record)
        XCTAssertEqual(rows.count, 2)
        let out = try XCTUnwrap(rows.first { $0.amountMinor == 192_00 })
        XCTAssertEqual(out.direction, .outflow, "「示例老板已收款」：对方收了，是自己转出去的")
        XCTAssertEqual(out.kind, .transferOut)
        XCTAssertEqual(out.counterparty, "示例老板")
        XCTAssertEqual(out.transactionTime?.sortKey, "2026-10-24T12:08:40", "转出看转账时间")
        let into = try XCTUnwrap(rows.first { $0.amountMinor == 339_00 })
        XCTAssertEqual(into.direction, .inflow)
        XCTAssertEqual(into.kind, .transferIn)
        XCTAssertNil(into.counterparty, "自己收的页面上没写对方，标题和「零钱余额」都不是")
        XCTAssertEqual(into.transactionTime?.sortKey, "2026-10-24T11:06:51", "收到的看收款时间")
        // 微信转账不会是自己转给自己（用户 12-17）：不问对方是不是自己的账户，转出算支出、转入算收入
        for row in [out, into] {
            XCTAssertEqual(row.transferParty, .other)
            XCTAssertFalse(row.needsTransferConfirmation)
        }
        XCTAssertEqual(out.entryType, .expense)
        XCTAssertEqual(into.entryType, .income)
    }

    /// 商家转进零钱（「商家转账-来自示例商城」，平台提现、返现）：是收入，不是转入（用户 12-17）
    func testMerchantPayoutIsIncome() async throws {
        let backend = try makeBackend()
        let wallet = try await addWechat(backend)
        let page = """
        12:52
        X  账单  全部账单
        商家转账-来自示例商城
        +0.42
        付款商家  示例网络科技有限公司
        收款方式  零钱
        转账时间  2026年10月24日 12:52:20
        付款单号  12000000000000000000000000000001
        付款备注  打开示例商城，领更多现金红包
        """
        let result = try await backend.ingestScreenshot(text: page, capturedAt: at(12, 53))
        XCTAssertEqual(result.recordedCount, 1, result.summary)
        let rows = try await backend.records(accountID: wallet.id)
        let row = try XCTUnwrap(rows.first?.record)
        XCTAssertEqual(row.amountMinor, 42)
        XCTAssertEqual(row.direction, .inflow)
        XCTAssertEqual(row.kind, .income)
        XCTAssertEqual(row.entryType, .income)
        XCTAssertFalse(row.needsTransferConfirmation)
    }

    func testPendingTransferTitles() {
        func direction(_ title: String) -> FlowDirection? {
            let text = "\(title)\n¥50.00\n转账时间  2026年10月24日 12:00:00"
            return ScreenshotParser.parse(text, referenceDate: now, calendar: calendar).message.events.first?.draft.direction
        }
        XCTAssertEqual(direction("待示例老板确认收款"), .outflow)
        XCTAssertEqual(direction("待你收款"), .inflow)
        XCTAssertEqual(direction("对方已收款"), .outflow)
        XCTAssertEqual(direction("你已收款,资金已存入零钱"), .inflow)
    }

    func testAlipayDetailGoesToTheAlipayWallet() async throws {
        let backend = try makeBackend()
        try await addWechat(backend)
        let alipay = try await addAlipay(backend)
        let result = try await backend.ingestScreenshot(text: alipayDetail, capturedAt: now)
        XCTAssertEqual(result.recordedCount, 1, result.summary)
        let r = try await backend.records()[0].record
        XCTAssertEqual(r.accountID, alipay.id)
        XCTAssertEqual(r.amountMinor, 35_50)
        XCTAssertEqual(r.counterparty, "示例外卖")
        XCTAssertEqual(r.bankReference, "2026102422001400000000000005")
    }

    func testHuabeiNeedsItsOwnAccount() async throws {
        let backend = try makeBackend()
        let balance = try await addAlipay(backend)
        let result = try await backend.ingestScreenshot(text: alipayHuabei, capturedAt: now)
        XCTAssertEqual(result.pendingCount, 1, "花呗是借的钱，不记到余额里")
        let item = try await backend.openPendingItems()[0]
        XCTAssertEqual(item.reason, .noWalletAccount)
        let count = try await backend.recordCount(accountID: balance.id)
        XCTAssertEqual(count, 0)
        // 加了名称里有「花呗」的账户：自动记上
        let huabei = try await backend.addAccount(AccountDraft(name: "花呗", bankID: nil, bankName: "花呗", last4: "0000", cardType: .credit, currency: .cny, paletteID: "ocean"))
        let records = try await backend.records(accountID: huabei.id)
        XCTAssertEqual(records.count, 1)
    }

    func testWithoutWalletWaitsUntilItIsAdded() async throws {
        let backend = try makeBackend()
        let result = try await backend.ingestScreenshot(text: wechatDetail, capturedAt: now)
        XCTAssertEqual(result.pendingCount, 1)
        let item = try await backend.openPendingItems()[0]
        XCTAssertEqual(item.reason, .noWalletAccount)
        XCTAssertEqual(result.items.first?.accountTitle, "微信支付")
        let wallet = try await addWechat(backend)
        let count = try await backend.recordCount(accountID: wallet.id)
        XCTAssertEqual(count, 1, "添加钱包后自动记上")
        let open = try await backend.openPendingItems()
        XCTAssertTrue(open.isEmpty)
    }

    func testNonPaymentScreenshotIsNotSaved() async throws {
        let backend = try makeBackend()
        try await addWechat(backend)
        let chat = try await backend.ingestScreenshot(text: "15:02\n张三\n晚上一起吃饭吗\n好的", capturedAt: now)
        XCTAssertEqual(chat.outcome, .filtered)
        let price = try await backend.ingestScreenshot(text: "商品详情\n¥199.00\n加入购物车", capturedAt: now)
        XCTAssertEqual(price.outcome, .filtered, "有价格但不是付款页")
        let log = try await backend.ingestLog()
        XCTAssertTrue(log.isEmpty)
        let pending = try await backend.openPendingItems()
        XCTAssertTrue(pending.isEmpty)
    }

    func testPaymentPageWithoutAmountGoesToPending() async throws {
        let backend = try makeBackend()
        try await addWechat(backend)
        let result = try await backend.ingestScreenshot(text: "支付成功\n示例便利店\n完成", capturedAt: now)
        XCTAssertEqual(result.pendingCount, 1)
        let item = try await backend.openPendingItems()[0]
        XCTAssertEqual(item.reason, .unrecognized)
        XCTAssertNotNil(item.rawText, "原文留着，可以拷出来")
    }

    func testOwnMovesBetweenChangeAndLingqiantongAreSkipped() async throws {
        let backend = try makeBackend()
        try await addWechat(backend)
        let result = try await backend.ingestScreenshot(text: "零钱通转出-到零钱\n56.07\n当前状态  已到账", capturedAt: now)
        XCTAssertEqual(result.outcome, .filtered)
    }

    func testWalletSuccessUsesCheckMarkAndExcludesBothDirectionsFromStats() async throws {
        let backend = try makeBackend()
        let wechat = try await addWechat(backend)
        let alipay = try await addAlipay(backend)
        for (title, color, wallet, inbound) in [
            ("√ 充值成功", (UInt8(7), UInt8(193), UInt8(96)), wechat, true),
            ("• 提现成功", (UInt8(22), UInt8(119), UInt8(255)), alipay, false)
        ] {
            let lines = [
                ScreenTextLine(text: title, x: 0.3, y: 0.15, width: 0.4, height: 0.03),
                ScreenTextLine(text: "¥18.50", x: 0.3, y: 0.25, width: 0.4, height: 0.05),
                ScreenTextLine(text: "完成", x: 0.4, y: 0.8, width: 0.2, height: 0.03)
            ]
            XCTAssertEqual(ScreenshotIcon.successTitle(in: lines)?.text, title)
            let app = ScreenshotIcon.app(rgba: iconPatch(color), width: 120, height: 120, lineHeight: 40)
            let result = try await backend.ingestScreenshot(lines: lines, capturedAt: at(13, 0), iconApp: app)
            XCTAssertEqual(result.pendingCount, 0)
            let records = try await backend.records(accountID: wallet.id)
            let record = try XCTUnwrap(records.first?.record)
            XCTAssertEqual(record.amountMinor, 1850)
            XCTAssertEqual(record.kind, inbound ? .transferIn : .transferOut)
            XCTAssertEqual(record.direction, inbound ? .inflow : .outflow)
            XCTAssertEqual(record.entryType, .transfer)
            XCTAssertEqual(record.transferParty, .own)
            XCTAssertFalse(record.needsTransferConfirmation)
            XCTAssertNil(record.transferGroupID, "没写卡号，不凭相同金额和时间把两张图配在一起")
        }
        let stats = try await backend.monthStats(year: 2026, month: 10)
        XCTAssertEqual(stats.currencies.first?.incomeMinor ?? 0, 0)
        XCTAssertEqual(stats.currencies.first?.expenseMinor ?? 0, 0)
    }

    func testWalletSuccessWithoutColorOnlyAsksWhichWallet() async throws {
        for title in ["充值成功", "提现成功"] {
            let backend = try makeBackend()
            let wechat = try await addWechat(backend)
            let alipay = try await addAlipay(backend)
            _ = try await backend.ingestScreenshot(text: "12:00\n\(title)\n¥12.00\n完成", capturedAt: at(12, 0))
            let pending = try await backend.openPendingItems()
            let item = try XCTUnwrap(pending.first)
            XCTAssertEqual(item.reason, .ambiguousAccount)
            XCTAssertEqual(Set(item.candidateAccountIDs), [wechat.id, alipay.id])
            try await backend.confirmPending(id: item.id, accountID: wechat.id)
            let records = try await backend.records(accountID: wechat.id)
            let record = try XCTUnwrap(records.first?.record)
            XCTAssertEqual(record.kind, title == "充值成功" ? .transferIn : .transferOut)
            XCTAssertEqual(record.entryType, .transfer)
            XCTAssertFalse(record.needsTransferConfirmation)
        }
    }

    func testWalletSuccessPairsOnlyWithTheNamedCard() async throws {
        for inbound in [true, false] {
            let backend = try makeBackend()
            let wallet = try await addWechat(backend)
            let card = try await addCard(backend)
            let page = inbound ? "充值成功\n¥5.00\n付款方式  招商银行(0427)" : "提现成功\n¥5.00\n到账银行卡  招商银行(0427)"
            let sms = inbound ? "您账户0427于10月24日13:00在【财付通】发生快捷支付扣款，人民币5.00" : "【招商银行】您尾号0427的储蓄卡10月24日13:00财付通提现收入人民币5.00元"
            let notice = IngestRequest(text: sms, source: .auto, receivedAt: at(13, 0, 30))
            if inbound { _ = try await backend.ingest(notice) }
            _ = try await backend.ingestScreenshot(text: page, capturedAt: at(13, 0))
            if !inbound { _ = try await backend.ingest(notice) }
            let walletRows = try await backend.records(accountID: wallet.id)
            let cardRows = try await backend.records(accountID: card.id)
            let group = try XCTUnwrap(walletRows.first?.record.transferGroupID)
            XCTAssertEqual(cardRows.first?.record.transferGroupID, group)
            XCTAssertEqual(cardRows.first?.record.entryType, .transfer)
        }
    }

    // MARK: 微信账单详情写着已退款多少（用户 12-26）

    /// 微信账单详情：付了 60.00，退了一部分（照真机截图的版式，商户、金额、时间、单号都是编的）
    private func refundedDetail(_ refunded: String = "11.30", clock: String = "13:09", at time: String = "13:05:09", method: String = "零钱") -> String {
        """
        \(clock)
        全部账单
        示例商城
        -60.00
        退款记录  已退款￥\(refunded)＞
        2026年10月24日 \(time)
        当前状态  已退款（¥\(refunded)）
        支付时间  2026年10月24日 13:00:31
        商户简称  示例商城
        收单机构  财付通支付科技有限公司
        支付方式  \(method)
        交易单号  4200000000202610240000000088
        商户单号  20261024000088
        账单服务
        """
    }

    func testWechatDetailRecordsTheRefundBesideThePayment() async throws {
        let backend = try makeBackend()
        let wallet = try await addWechat(backend)
        _ = try await backend.ingestScreenshot(text: "13:00\n支付成功\n示例商城\n¥60.00\n返回商家", capturedAt: at(13, 0, 40), iconApp: "wechatpay")
        let result = try await backend.ingestScreenshot(text: refundedDetail(), capturedAt: at(13, 9))
        XCTAssertEqual(result.mergedCount, 1, "付款还是那一笔")
        XCTAssertEqual(result.recordedCount, 1, "多记一笔退款")
        XCTAssertEqual(result.items.count, 2)

        let rows = try await backend.records(accountID: wallet.id)
        XCTAssertEqual(rows.count, 2)
        let paid = try XCTUnwrap(rows.first { $0.record.direction == .outflow })
        let refund = try XCTUnwrap(rows.first { $0.record.isRefund })
        XCTAssertEqual(paid.record.amountMinor, 60_00)
        XCTAssertEqual(paid.refundedMinor, 11_30)
        XCTAssertEqual(refund.record.amountMinor, 11_30)
        XCTAssertEqual(refund.record.kind, .refund)
        XCTAssertEqual(refund.record.relatedRecordID, paid.id)
        XCTAssertEqual(refund.record.counterparty, "示例商城")
        XCTAssertEqual(refund.record.effectiveAt, at(13, 5, 9))
        let stats = try await backend.monthStats(year: 2026, month: 10)
        XCTAssertEqual(stats.currencies.first?.netExpenseMinor, 48_70)
        XCTAssertEqual(stats.currencies.first?.incomeMinor, 0)

        // 同一笔退款再截几次只记一次；后来又退了，只补上多退的
        let again = try await backend.ingestScreenshot(text: refundedDetail(clock: "13:20"), capturedAt: at(13, 20))
        XCTAssertEqual(again.recordedCount, 0)
        _ = try await backend.ingestScreenshot(text: refundedDetail("20.00", clock: "14:30", at: "14:20:00"), capturedAt: at(14, 30))
        let after = try await backend.records(accountID: wallet.id)
        XCTAssertEqual(after.filter(\.record.isRefund).map(\.record.amountMinor).sorted(), [8_70, 11_30])
        XCTAssertEqual(after.first { $0.id == paid.id }?.refundedMinor, 20_00)
    }

    func testWechatFullRefundIsTheWholePayment() async throws {
        let backend = try makeBackend()
        let wallet = try await addWechat(backend)
        let page = wechatDetail.replacingOccurrences(of: "当前状态  支付成功", with: "当前状态  已全额退款")
        _ = try await backend.ingestScreenshot(text: page, capturedAt: now)
        let rows = try await backend.records(accountID: wallet.id)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first { $0.record.direction == .outflow }?.refundedMinor, 12_00)
        let stats = try await backend.monthStats(year: 2026, month: 10)
        XCTAssertEqual(stats.currencies.first?.netExpenseMinor, 0)
    }

    /// 用卡付的退回卡上，银行自己会来通知：不从截图再记一笔
    func testRefundOfACardPaymentIsLeftToTheBank() async throws {
        let backend = try makeBackend()
        try await addWechat(backend)
        let card = try await addCard(backend)
        _ = try await backend.ingestScreenshot(text: refundedDetail(method: "招商银行储蓄卡(0427)"), capturedAt: at(13, 9))
        let rows = try await backend.records(accountID: card.id)
        XCTAssertEqual(rows.map(\.record.amountMinor), [60_00])
        XCTAssertFalse(rows[0].record.isRefund)
    }

    /// 自己已经手动记了这笔退款：关联上，不再记一笔
    func testRefundAlreadyEnteredByHandIsNotRecordedTwice() async throws {
        for linked in [true, false] {
            let backend = try makeBackend()
            let wallet = try await addWechat(backend)
            _ = try await backend.ingestScreenshot(text: "13:00\n支付成功\n示例商城\n¥60.00\n返回商家", capturedAt: at(13, 0, 40), iconApp: "wechatpay")
            let paid = try await backend.records(accountID: wallet.id)[0]
            let manual = try await backend.addRecord(ManualEntry(
                type: .expense, accountID: wallet.id, amountMinor: 11_30, currency: .cny, isRefund: true, time: at(13, 6)
            ))[0]
            if linked { try await backend.linkRefunds([manual], to: paid.id) }
            _ = try await backend.ingestScreenshot(text: refundedDetail(), capturedAt: at(13, 9))
            let rows = try await backend.records(accountID: wallet.id)
            XCTAssertEqual(rows.count, 2, "\(linked)")
            XCTAssertEqual(rows.first { $0.id == paid.id }?.refundedMinor, 11_30)
        }
    }

    /// 付款先进了待处理：选了账户、或者确认和手动记的是同一笔以后，退款跟着记上
    func testRefundFollowsAPendingPayment() async throws {
        let backend = try makeBackend()
        let wallet = try await addWechat(backend, name: "微信甲")
        try await addWechat(backend, name: "微信乙")
        _ = try await backend.ingestScreenshot(text: refundedDetail(), capturedAt: at(13, 9))
        let item = try await backend.openPendingItems()
        XCTAssertEqual(item.count, 1)
        try await backend.confirmPending(id: item[0].id, accountID: wallet.id)
        let rows = try await backend.records(accountID: wallet.id)
        XCTAssertEqual(rows.first { $0.record.direction == .outflow }?.refundedMinor, 11_30)

        let other = try makeBackend()
        let mine = try await addWechat(other)
        let manual = try await other.addRecord(ManualEntry(type: .expense, accountID: mine.id, amountMinor: 60_00, currency: .cny, time: at(13, 1)))[0]
        _ = try await other.ingestScreenshot(text: refundedDetail(), capturedAt: at(13, 9))
        let same = try await other.openPendingItems()
        XCTAssertEqual(same.first?.reason, .possibleDuplicate)
        try await other.ignorePending(id: same[0].id)
        let kept = try await other.records(accountID: mine.id)
        XCTAssertEqual(kept.count, 2)
        XCTAssertEqual(kept.first { $0.id == manual }?.refundedMinor, 11_30)
    }

    /// 付款和退款都没分类时，选一次两笔都有
    func testChoosingACategoryCoversThePaymentAndItsRefund() async throws {
        for onRefund in [true, false] {
            let backend = try makeBackend()
            let wallet = try await addWechat(backend)
            _ = try await backend.ingestScreenshot(text: refundedDetail(), capturedAt: at(13, 9))
            let rows = try await backend.records(accountID: wallet.id)
            let picked = try XCTUnwrap(rows.first { $0.record.isRefund == onRefund })
            let options = try await backend.categorySuggestions(recordID: picked.id)
            let category = try XCTUnwrap(options.groups.first?.parent.id)
            try await backend.setCategory(recordID: picked.id, categoryID: category)
            let after = try await backend.records(accountID: wallet.id)
            XCTAssertEqual(after.map(\.record.categoryID), [category, category], "\(onRefund)")
        }
    }

    // MARK: 微信「充值成功」「提现成功」页没写卡号，按金额和时间配（用户 12-26）

    /// 银行推送。`counterparty` 是「在…」里写的对方，nil 是只写了支出、收入的
    private func bankNotice(_ amount: String, out: Bool, counterparty: String? = nil, last4: String = "0427", at time: Date) -> IngestRequest {
        let clock = calendar.dateComponents([.hour, .minute], from: time)
        let when = String(format: "10月24日%02d:%02d", clock.hour!, clock.minute!)
        let text = counterparty.map { "您账户\(last4)于\(when)在【\($0)】发生快捷支付扣款，人民币\(amount)" }
            ?? "动账提醒\n您尾号\(last4)的储蓄账户\(when)\(out ? "支出" : "收入")人民币\(amount)元。点击查看>>"
        return IngestRequest(text: text, source: .auto, receivedAt: time)
    }

    private func movePage(_ title: String, _ amount: String) -> String { "13:00\n\(title)\n¥\(amount)\n完成" }

    func testWechatMovePagePairsWithTheBankNoticeInEitherOrder() async throws {
        for inbound in [true, false] {
            for bankFirst in [true, false] {
                let backend = try makeBackend()
                let wallet = try await addWechat(backend, name: "零花")
                let card = try await addCard(backend)
                let page = movePage(inbound ? "充值成功" : "提现成功", "38.00")
                let notice = bankNotice("38.00", out: inbound, at: at(13, 0, bankFirst ? 0 : 20))
                if bankFirst { _ = try await backend.ingest(notice) }
                _ = try await backend.ingestScreenshot(text: page, capturedAt: at(13, 0, 10), iconApp: "wechatpay")
                if !bankFirst { _ = try await backend.ingest(notice) }
                let walletRows = try await backend.records(accountID: wallet.id)
                let cardRows = try await backend.records(accountID: card.id)
                XCTAssertEqual(walletRows.count, 1)
                XCTAssertEqual(cardRows.count, 1)
                let group = try XCTUnwrap(walletRows.first?.record.transferGroupID, "充值 \(inbound) 银行先到 \(bankFirst)")
                XCTAssertEqual(cardRows.first?.record.transferGroupID, group)
                let stats = try await backend.monthStats(year: 2026, month: 10)
                XCTAssertEqual(stats.currencies.first?.expenseMinor ?? 0, 0)
                XCTAssertEqual(stats.currencies.first?.incomeMinor ?? 0, 0)

                // 合错了能拆开：银行那笔回到支出、收入，微信那笔还是本人转账，可以再手动合
                try await backend.splitTransfer(recordID: walletRows[0].id)
                let split = try await backend.records(accountID: wallet.id)[0].record
                XCTAssertNil(split.transferGroupID)
                XCTAssertEqual(split.transferParty, .own)
                let bank = try await backend.records(accountID: card.id)[0].record
                XCTAssertEqual(bank.entryType, inbound ? .expense : .income)
            }
        }
    }

    func testWechatTopUpPairsWithPaymentChannelNamesOnly() async throws {
        for (name, pairs) in [("财付通", true), ("财付通-微信支付-微信零钱充值账户", true), ("财付通-微信支付-示例小馆", false), ("财付通-微信支付-微信转账", false), ("示例超市", false)] {
            let backend = try makeBackend()
            let wallet = try await addWechat(backend)
            try await addCard(backend)
            _ = try await backend.ingestScreenshot(text: movePage("充值成功", "38.00"), capturedAt: at(13, 0), iconApp: "wechatpay")
            _ = try await backend.ingest(bankNotice("38.00", out: true, counterparty: name, at: at(13, 0, 5)))
            let record = try await backend.records(accountID: wallet.id)[0].record
            XCTAssertEqual(record.transferGroupID != nil, pairs, name)
        }
    }

    func testWechatTopUpIsNotPairedWhenUnsure() async throws {
        // 两张卡上都有一样多的支出：不猜
        var backend = try makeBackend()
        var wallet = try await addWechat(backend)
        try await addCard(backend)
        try await addCard(backend, last4: "0001", bank: "ccb", bankName: "中国建设银行")
        _ = try await backend.ingest(bankNotice("38.00", out: true, at: at(13, 0)))
        _ = try await backend.ingest(bankNotice("38.00", out: true, last4: "0001", at: at(13, 1)))
        _ = try await backend.ingestScreenshot(text: movePage("充值成功", "38.00"), capturedAt: at(13, 2), iconApp: "wechatpay")
        var record = try await backend.records(accountID: wallet.id)[0].record
        XCTAssertNil(record.transferGroupID)

        // 金额不一样、方向一样、差 30 分钟以上
        for (amount, out, minute) in [("39.00", true, 1), ("38.00", false, 1), ("38.00", true, 31)] {
            backend = try makeBackend()
            wallet = try await addWechat(backend)
            try await addCard(backend)
            _ = try await backend.ingestScreenshot(text: movePage("充值成功", "38.00"), capturedAt: at(13, 0), iconApp: "wechatpay")
            _ = try await backend.ingest(bankNotice(amount, out: out, at: at(13, minute)))
            record = try await backend.records(accountID: wallet.id)[0].record
            XCTAssertNil(record.transferGroupID, "\(amount) \(out) \(minute)")
        }
    }

    func testTwoEqualWechatTopUpsPairOneByOne() async throws {
        let backend = try makeBackend()
        let wallet = try await addWechat(backend)
        try await addCard(backend)
        for minute in [0, 10] {
            _ = try await backend.ingestScreenshot(text: movePage("充值成功", "38.00"), capturedAt: at(13, minute), iconApp: "wechatpay")
            _ = try await backend.ingest(bankNotice("38.00", out: true, at: at(13, minute, 20)))
        }
        let groups = try await backend.records(accountID: wallet.id).compactMap(\.record.transferGroupID)
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(Set(groups).count, 2)
    }

    /// 只改微信：支付宝的充值、提现页和微信普通转账照旧，不凭金额和时间配，也不多给手动合并
    func testAlipayMovePagesAndPlainWechatTransfersKeepTheOldRule() async throws {
        let backend = try makeBackend()
        let alipay = try await addAlipay(backend)
        let card = try await addCard(backend)
        _ = try await backend.ingestScreenshot(text: movePage("充值成功", "38.00"), capturedAt: at(13, 0), iconApp: "alipay")
        _ = try await backend.ingest(bankNotice("38.00", out: true, at: at(13, 0, 5)))
        let shot = try await backend.records(accountID: alipay.id)[0]
        XCTAssertNil(shot.record.transferGroupID)
        XCTAssertFalse(shot.canMergeIntoTransfer)
        let bank = try await backend.records(accountID: card.id)[0]
        let candidates = try await backend.transferMergeCandidates(recordID: bank.id)
        XCTAssertTrue(candidates.isEmpty)
        do {
            try await backend.mergeTransfer(recordID: shot.id, with: bank.id)
            XCTFail("支付宝照旧不能合")
        } catch BackendError.invalidTransfer {}

        let other = try makeBackend()
        let wallet = try await addWechat(other)
        try await addCard(other)
        _ = try await other.ingestScreenshot(
            text: "你已收款，资金已存入零钱\n¥50.00\n转账时间  2026年10月24日 13:00:00\n收款时间  2026年10月24日 13:00:05", capturedAt: at(13, 1), iconApp: "wechatpay"
        )
        _ = try await other.ingest(bankNotice("50.00", out: true, at: at(13, 1, 5)))
        let received = try await other.records(accountID: wallet.id)[0].record
        XCTAssertNil(received.transferGroupID)
        XCTAssertEqual(received.entryType, .income)
    }

    func testWechatMovePageMergesByHand() async throws {
        let backend = try makeBackend()
        let wallet = try await addWechat(backend, name: "零花")
        let card = try await addCard(backend)
        _ = try await backend.ingestScreenshot(text: movePage("充值成功", "38.00"), capturedAt: at(13, 0), iconApp: "wechatpay")
        // 隔了 40 分钟才来：自动不配
        _ = try await backend.ingest(bankNotice("38.00", out: true, at: at(13, 40)))
        let shot = try await backend.records(accountID: wallet.id)[0]
        let bank = try await backend.records(accountID: card.id)[0]
        XCTAssertNil(shot.record.transferGroupID)
        XCTAssertTrue(shot.canMergeIntoTransfer)
        let fromShot = try await backend.transferMergeCandidates(recordID: shot.id)
        XCTAssertEqual(fromShot.map(\.id), [bank.id])
        let fromBank = try await backend.transferMergeCandidates(recordID: bank.id)
        XCTAssertEqual(fromBank.map(\.id), [shot.id])
        try await backend.mergeTransfer(recordID: bank.id, with: shot.id)
        let merged = try await backend.recordDetail(id: bank.id)
        XCTAssertTrue(merged.mergedTransfer)
        XCTAssertEqual(merged.transferPeer?.id, shot.id)
        XCTAssertFalse(merged.row.canMergeIntoTransfer)
    }

    func testWalletSuccessFollowsWalletSideAndPageWords() throws {
        for (page, sender, wallet, direction) in [
            ("微信零钱充值成功\n充值金额  -¥12.00", "支付宝", "wechatpay", FlowDirection.inflow),
            ("支付宝提现成功  回首页\n提现金额  +¥12.00", "微信支付", "alipay", FlowDirection.outflow)
        ] {
            let reading = ScreenshotParser.parse(page, referenceDate: now, calendar: calendar, sender: sender)
            let draft = try XCTUnwrap(reading.message.events.first?.draft)
            XCTAssertEqual(draft.direction, direction)
            XCTAssertEqual(draft.walletHint, wallet)
            XCTAssertEqual(draft.transferParty, .own)
        }
    }

    func testPhoneTopUpAndPromotionalTextAreNotWalletTransfers() {
        for text in ["话费充值成功\n¥30.00\n付款方式  零钱", "支付成功\n¥30.00\n充值成功后可领券"] {
            let reading = ScreenshotParser.parse(text, referenceDate: now, calendar: calendar)
            XCTAssertEqual(reading.message.events.first?.draft.kind, .purchase)
        }
    }

    func testWithdrawalPairsWithTheCard() async throws {
        let backend = try makeBackend()
        let wallet = try await addWechat(backend)
        let card = try await addCard(backend)
        _ = try await backend.ingestScreenshot(text: "零钱提现-到招商银行(0427)\n-200.00\n当前状态  已到账\n提现时间  2026年10月24日 13:00:00\n到账银行  招商银行(0427)", capturedAt: now)
        _ = try await backend.ingest(IngestRequest(text: "【招商银行】您尾号0427的储蓄卡10月24日13:00财付通提现收入人民币200.00元", source: .auto, receivedAt: at(13, 0, 30)))
        let out = try await backend.records(accountID: wallet.id)[0].record
        XCTAssertEqual(out.kind, .transferOut)
        let into = try await backend.records(accountID: card.id)[0].record
        XCTAssertNotNil(out.transferGroupID)
        XCTAssertEqual(out.transferGroupID, into.transferGroupID, "零钱提现和到卡的那笔配成转帐")
    }

    /// 支付宝账单详情：用银行卡往余额宝里转钱。标题「余额宝 >」右边是箭头
    let alipayYuebaoFromCard = """
    10:23
    <  账单详情  全部账单
    余额宝  >
    5.00
    交易成功
    创建时间  2026-10-24 13:00:41
    付款方式  招商银行储蓄卡(0427)  >
    商品说明  余额宝-单次转入
    订单号  20261024000000000000000000000001
    账单管理  我的消费图鉴  >
    账单分类  投资理财  >
    计入收支
    对此订单有疑问
    """

    func testCardIntoYuebaoIsATransferNotAnExpense() throws {
        let reading = ScreenshotParser.parse(alipayYuebaoFromCard, referenceDate: now, calendar: calendar)
        let draft = try XCTUnwrap(reading.message.events.first?.draft)
        XCTAssertEqual(draft.direction, .inflow, "余额宝这边是转入")
        XCTAssertEqual(draft.kind, .transferIn, "从自己的卡转进来，不算收入")
        XCTAssertEqual(draft.counterpartyTail, "0427", "记下是哪张卡，和卡上那笔配对")
        XCTAssertNil(draft.cardTail)
        XCTAssertNil(draft.counterparty, "不把「余额宝 >」当对方")
        XCTAssertEqual(reading.methodName, "余额宝")
    }

    /// 卡上那笔还没来：照样是转入，不算收入（用户 12-15）
    func testYuebaoTopUpAloneIsATransferIn() async throws {
        let backend = try makeBackend()
        let yuebao = try await addAlipay(backend, name: "余额宝")
        try await addCard(backend)
        _ = try await backend.ingestScreenshot(text: alipayYuebaoFromCard, capturedAt: now)
        let rows = try await backend.records(accountID: yuebao.id)
        let record = try XCTUnwrap(rows.first?.record)
        XCTAssertEqual(record.kind, .transferIn)
        XCTAssertEqual(record.entryType, .transfer, "写的卡已经添加了：算转帐，不算收入")
        XCTAssertNotNil(record.transferGroupID, "先单边算转帐，卡上那笔来了再配上")
        let stats = try await backend.monthStats(year: 2026, month: 10)
        XCTAssertEqual(stats.currencies.first?.incomeMinor ?? 0, 0)
    }

    /// 写的卡没添加：还是转入，问一下是不是自己的账户
    func testYuebaoTopUpFromAnUnaddedCardAsksWhoseCard() async throws {
        let backend = try makeBackend()
        let yuebao = try await addAlipay(backend, name: "余额宝")
        _ = try await backend.ingestScreenshot(text: alipayYuebaoFromCard, capturedAt: now)
        let rows = try await backend.records(accountID: yuebao.id)
        let record = try XCTUnwrap(rows.first?.record)
        XCTAssertEqual(record.kind, .transferIn)
        XCTAssertTrue(record.needsTransferConfirmation)
    }

    func testYuebaoTopUpMergesWithTheCardDebitEitherOrder() async throws {
        let sms = "您账户0427于10月24日13:00在【支付宝-余额宝】发生快捷支付扣款，人民币5.00"
        for screenshotFirst in [true, false] {
            let backend = try makeBackend()
            let yuebao = try await addAlipay(backend, name: "余额宝")
            let card = try await addCard(backend)
            if screenshotFirst { _ = try await backend.ingestScreenshot(text: alipayYuebaoFromCard, capturedAt: now) }
            _ = try await backend.ingest(IngestRequest(text: sms, source: .auto, receivedAt: at(13, 0, 30)))
            if !screenshotFirst { _ = try await backend.ingestScreenshot(text: alipayYuebaoFromCard, capturedAt: now) }
            let intoRows = try await backend.records(accountID: yuebao.id)
            let outRows = try await backend.records(accountID: card.id)
            let into = try XCTUnwrap(intoRows.first?.record)
            let out = try XCTUnwrap(outRows.first?.record)
            XCTAssertEqual(into.kind, .transferIn, "screenshotFirst=\(screenshotFirst)")
            XCTAssertEqual(out.kind, .transferOut, "卡上那笔不算支出，screenshotFirst=\(screenshotFirst)")
            XCTAssertNotNil(into.transferGroupID)
            XCTAssertEqual(into.transferGroupID, out.transferGroupID, "screenshotFirst=\(screenshotFirst)")
        }
    }

    /// 支付宝里用银行卡转入余额宝刚转完的页面：对勾、「转入成功」、右上角「回首页」认成同一行，对勾常认成别的符号；
    /// 页面上没有「余额宝-单次转入」，只有收益的日子；底下的广告里有「红包」「余额宝」
    let alipayYuebaoTopUpDone = """
    10:23
    ♥ 转入成功 回首页
    ¥0.01
    11-24 星期二 开始计算收益
    11-25 星期三 收益到账
    付款方式  招商银行储蓄卡 (0427)
    支付有礼  1.08元银行卡支付红包  立即领取
    多放30天，追求收益提升
    余额宝也是货币基金
    货币基金指数
    +1.0958%
    去提升
    完成
    """

    func testYuebaoTopUpDonePageIsATransferInFromTheCard() throws {
        let reading = ScreenshotParser.parse(alipayYuebaoTopUpDone, referenceDate: now, calendar: calendar)
        let event = try XCTUnwrap(reading.message.events.first)
        XCTAssertNil(event.issue, "认得出方向，不进待处理")
        XCTAssertEqual(event.draft.direction, .inflow, "余额宝这边是转入")
        XCTAssertEqual(event.draft.kind, .transferIn)
        XCTAssertEqual(event.draft.counterpartyTail, "0427", "记下是哪张卡，和卡上那笔配对")
        XCTAssertNil(event.draft.cardTail, "不记到卡上")
        XCTAssertNil(event.draft.counterparty, "「转入成功 回首页」不是商户")
        XCTAssertEqual(reading.methodName, "余额宝")
    }

    func testYuebaoTopUpDonePageMergesWithTheCardDebit() async throws {
        let sms = "您账户0427于10月24日13:00在【支付宝-余额宝】发生快捷支付扣款，人民币0.01"
        for screenshotFirst in [true, false] {
            let backend = try makeBackend()
            let alipay = try await addAlipay(backend)
            let card = try await addCard(backend)
            if screenshotFirst { _ = try await backend.ingestScreenshot(text: alipayYuebaoTopUpDone, capturedAt: at(13, 1)) }
            _ = try await backend.ingest(IngestRequest(text: sms, source: .auto, receivedAt: at(13, 0, 30)))
            if !screenshotFirst { _ = try await backend.ingestScreenshot(text: alipayYuebaoTopUpDone, capturedAt: at(13, 1)) }
            let intoRows = try await backend.records(accountID: alipay.id)
            let outRows = try await backend.records(accountID: card.id)
            let into = try XCTUnwrap(intoRows.first?.record, "screenshotFirst=\(screenshotFirst)")
            let out = try XCTUnwrap(outRows.first?.record, "screenshotFirst=\(screenshotFirst)")
            XCTAssertEqual(into.kind, .transferIn, "screenshotFirst=\(screenshotFirst)")
            XCTAssertNotNil(into.transferGroupID)
            XCTAssertEqual(into.transferGroupID, out.transferGroupID, "screenshotFirst=\(screenshotFirst)")
        }
    }

    /// 支付宝账单详情：余额宝转出到自己的卡
    let alipayYuebaoToCard = """
    余额宝 >
    -500.00
    交易成功
    商品说明  余额宝-转出到银行卡
    到账银行卡  招商银行储蓄卡(0427)
    创建时间  2026-10-24 13:00:00
    账单分类  投资理财  >
    """

    /// 转出到卡也是自己的钱挪走，记成转出、不算支出（用户 12-15）；写的卡已添加，卡上的通知没来也先算转帐
    func testYuebaoWithdrawalToCardAloneIsATransferOut() async throws {
        let backend = try makeBackend()
        let yuebao = try await addAlipay(backend, name: "余额宝")
        try await addCard(backend)
        _ = try await backend.ingestScreenshot(text: alipayYuebaoToCard, capturedAt: now)
        let rows = try await backend.records(accountID: yuebao.id)
        let record = try XCTUnwrap(rows.first?.record)
        XCTAssertEqual(record.direction, .outflow)
        XCTAssertEqual(record.kind, .transferOut)
        XCTAssertEqual(record.entryType, .transfer, "不算支出")
        XCTAssertNotNil(record.transferGroupID)
        let stats = try await backend.monthStats(year: 2026, month: 10)
        XCTAssertEqual(stats.currencies.first?.expenseMinor ?? 0, 0)
    }

    func testYuebaoWithdrawalMergesWithTheCardCreditEitherOrder() async throws {
        let sms = "【招商银行】您尾号0427的储蓄卡10月24日13:01支付宝收入人民币500.00元"
        for screenshotFirst in [true, false] {
            let backend = try makeBackend()
            let yuebao = try await addAlipay(backend, name: "余额宝")
            let card = try await addCard(backend)
            if screenshotFirst { _ = try await backend.ingestScreenshot(text: alipayYuebaoToCard, capturedAt: at(13, 2)) }
            _ = try await backend.ingest(IngestRequest(text: sms, source: .auto, receivedAt: at(13, 1, 30)))
            if !screenshotFirst { _ = try await backend.ingestScreenshot(text: alipayYuebaoToCard, capturedAt: at(13, 2)) }
            let outRows = try await backend.records(accountID: yuebao.id)
            let intoRows = try await backend.records(accountID: card.id)
            let out = try XCTUnwrap(outRows.first?.record, "screenshotFirst=\(screenshotFirst)")
            let into = try XCTUnwrap(intoRows.first?.record, "screenshotFirst=\(screenshotFirst)")
            XCTAssertEqual(out.kind, .transferOut, "screenshotFirst=\(screenshotFirst)")
            XCTAssertEqual(into.kind, .transferIn, "卡上那笔不算收入，screenshotFirst=\(screenshotFirst)")
            XCTAssertNotNil(out.transferGroupID)
            XCTAssertEqual(out.transferGroupID, into.transferGroupID, "screenshotFirst=\(screenshotFirst)")
        }
    }

    /// 零钱通转出到卡照余额宝一样
    func testLingqiantongWithdrawalToCardIsATransferOut() async throws {
        let backend = try makeBackend()
        let fund = try await addWechat(backend, name: "零钱通")
        try await addCard(backend)
        _ = try await backend.ingestScreenshot(
            text: "零钱通转出-到招商银行(0427)\n-360.00\n当前状态  已到账\n到账银行卡  招商银行(0427)\n转出时间  2026年10月24日 13:00:00", capturedAt: now
        )
        let rows = try await backend.records(accountID: fund.id)
        let record = try XCTUnwrap(rows.first?.record)
        XCTAssertEqual(record.kind, .transferOut)
        XCTAssertEqual(record.entryType, .transfer)
    }

    // MARK: 截图和通知自动合成转帐（截图计划 R07）

    /// 银行 App 的转账记录：从自己的 0427 转到自己的 6621，收款账户写了卡号
    let ownCardTransferPage = """
    10:02
    转账记录查询
    转给赵六
    -￥1,000.00
    收款账户  6222 **** **** 6621
    收款银行  工商银行
    付款账户  6228 **** **** 0427
    转账附言  转账
    •转帐完成
    """

    /// 6621 那边的银行 App 动账详情：只写了对方的名字，没写是哪张卡转来的
    let ownCardIncomePage = """
    10:03
    详情
    收入
    ¥+1,000.00
    您尾号为6621的储蓄账户最新交易提醒：
    交易币种：  人民币
    交易时间：  2026/10/24 10:01:12
    交易类型：  收入
    交易金额：  1,000.00
    交易对象：  赵六
    交易摘要：  跨行转入
    """

    let ownCardIncomeSMS = "【工商银行】您尾号6621的卡10月24日10:01收入人民币1,000.00元，余额3,000.00元。"

    /// 截图写明了转到自己的哪张卡、那张卡上的通知记成了收入：先到后到都合成转帐，拆开回到收入
    func testTransferPageNamingOwnCardMergesWithAnIncomeNoticeEitherOrder() async throws {
        for screenshotFirst in [true, false] {
            let backend = try makeBackend()
            let from = try await addCard(backend)
            let to = try await addCard(backend, last4: "6621", bank: "icbc", bankName: "工商银行")
            if screenshotFirst { _ = try await backend.ingestScreenshot(text: ownCardTransferPage, capturedAt: at(10, 2)) }
            _ = try await backend.ingest(IngestRequest(text: ownCardIncomeSMS, source: .sms, receivedAt: at(10, 1, 30)))
            if !screenshotFirst { _ = try await backend.ingestScreenshot(text: ownCardTransferPage, capturedAt: at(10, 2)) }
            let outRows = try await backend.records(accountID: from.id)
            let intoRows = try await backend.records(accountID: to.id)
            let out = try XCTUnwrap(outRows.first?.record, "screenshotFirst=\(screenshotFirst)")
            let into = try XCTUnwrap(intoRows.first?.record, "screenshotFirst=\(screenshotFirst)")
            XCTAssertEqual(out.kind, .transferOut, "screenshotFirst=\(screenshotFirst)")
            XCTAssertEqual(into.kind, .transferIn, "通知记成的收入改成转入，screenshotFirst=\(screenshotFirst)")
            XCTAssertNotNil(into.transferGroupID)
            XCTAssertEqual(out.transferGroupID, into.transferGroupID, "screenshotFirst=\(screenshotFirst)")
            XCTAssertEqual(into.entryType, .transfer)

            try await backend.splitTransfer(recordID: into.id)
            let splitRows = try await backend.records(accountID: to.id)
            let split = try XCTUnwrap(splitRows.first?.record)
            XCTAssertEqual(split.entryType, .income, "拆开回到原来的收入")
            XCTAssertNotEqual(split.kind, .transferIn)
            XCTAssertNil(split.transferGroupID)
        }
    }

    /// 两边都是截图：转出那张写了收款的卡，收入那张没写是哪张卡转来的（R06 第 3 条）
    func testTwoScreenshotsOfOneOwnTransferMergeEitherOrder() async throws {
        for transferFirst in [true, false] {
            let backend = try makeBackend()
            let from = try await addCard(backend)
            let to = try await addCard(backend, last4: "6621", bank: "icbc", bankName: "工商银行")
            let pages = transferFirst ? [ownCardTransferPage, ownCardIncomePage] : [ownCardIncomePage, ownCardTransferPage]
            for (i, page) in pages.enumerated() { _ = try await backend.ingestScreenshot(text: page, capturedAt: at(10, 2 + i)) }
            let outRows = try await backend.records(accountID: from.id)
            let intoRows = try await backend.records(accountID: to.id)
            let out = try XCTUnwrap(outRows.first?.record, "transferFirst=\(transferFirst)")
            let into = try XCTUnwrap(intoRows.first?.record, "transferFirst=\(transferFirst)")
            XCTAssertNotNil(out.transferGroupID, "transferFirst=\(transferFirst)")
            XCTAssertEqual(out.transferGroupID, into.transferGroupID, "transferFirst=\(transferFirst)")
            XCTAssertEqual(into.kind, .transferIn, "transferFirst=\(transferFirst)")
        }
    }

    /// 截图没写另一边是哪张卡：只是金额、时间对得上，不合（别人正好转来同样多的钱）
    func testTransferScreenshotWithoutOwnCardIsNotMergedByAmountAlone() async throws {
        let backend = try makeBackend()
        let wallet = try await addWechat(backend)
        let card = try await addCard(backend, last4: "6621", bank: "icbc", bankName: "工商银行")
        _ = try await backend.ingestScreenshot(text: "待张小明确认收款\n¥1,000.00\n转账时间  2026年10月24日 10:00:00", capturedAt: at(10, 0, 20))
        _ = try await backend.ingest(IngestRequest(text: "您尾号6621账户10月24日10:01转入1,000.00元，余额3,000.00元【工商银行】", source: .sms, receivedAt: at(10, 1, 30)))
        let outRows = try await backend.records(accountID: wallet.id)
        let intoRows = try await backend.records(accountID: card.id)
        let out = try XCTUnwrap(outRows.first?.record)
        let into = try XCTUnwrap(intoRows.first?.record)
        XCTAssertEqual(out.kind, .transferOut)
        XCTAssertNil(out.transferGroupID)
        XCTAssertNil(into.transferGroupID)
    }

    /// 写了自己的卡、那张卡上同样的金额有两笔：不知道是哪一笔，不合
    func testTwoMatchingNoticesOnTheNamedCardAreLeftAlone() async throws {
        let backend = try makeBackend()
        let from = try await addCard(backend)
        let to = try await addCard(backend, last4: "6621", bank: "icbc", bankName: "工商银行")
        _ = try await backend.ingest(IngestRequest(text: ownCardIncomeSMS, source: .sms, receivedAt: at(10, 1, 30)))
        _ = try await backend.ingest(IngestRequest(text: "【工商银行】您尾号6621的卡10月24日10:05收入人民币1,000.00元，余额4,000.00元。", source: .sms, receivedAt: at(10, 5, 30)))
        _ = try await backend.ingestScreenshot(text: ownCardTransferPage, capturedAt: at(10, 2))
        let outRows = try await backend.records(accountID: from.id)
        let out = try XCTUnwrap(outRows.first?.record)
        XCTAssertNil(out.transferGroupID)
        let intoRows = try await backend.records(accountID: to.id)
        XCTAssertEqual(intoRows.count, 2)
        XCTAssertTrue(intoRows.allSatisfy { $0.record.transferGroupID == nil && $0.record.entryType == .income })
    }

    func testBalanceIntoYuebaoDonePageIsSkipped() async throws {
        let backend = try makeBackend()
        try await addAlipay(backend)
        let page = alipayYuebaoTopUpDone.replacingOccurrences(of: "招商银行储蓄卡 (0427)", with: "账户余额")
        let result = try await backend.ingestScreenshot(text: page, capturedAt: now)
        XCTAssertEqual(result.outcome, .filtered, "余额和余额宝之间挪钱不记")
    }

    func testFundResultTitleIsNotTheMerchant() throws {
        let page = "• 转入成功 回首页\n¥5.00\n付款方式  账户余额\n完成"
        let reading = ScreenshotParser.parse(page, referenceDate: now, calendar: calendar)
        XCTAssertNil(reading.message.events.first?.draft.counterparty)
    }

    func testBalanceIntoYuebaoIsSkipped() async throws {
        let backend = try makeBackend()
        try await addAlipay(backend)
        let page = alipayYuebaoFromCard.replacingOccurrences(of: "招商银行储蓄卡(0427)  >", with: "账户余额")
        let result = try await backend.ingestScreenshot(text: page, capturedAt: now)
        XCTAssertEqual(result.outcome, .filtered, "余额和余额宝之间挪钱不记")
    }

    func testArrowAfterNameIsNotPartOfIt() throws {
        let page = "账单详情\n示例便利店  >\n-12.00\n交易成功\n付款方式  账户余额\n创建时间  2026-10-24 13:00:41"
        let reading = ScreenshotParser.parse(page, referenceDate: now, calendar: calendar)
        XCTAssertEqual(reading.message.events.first?.draft.counterparty, "示例便利店")
    }

    // MARK: 页面上没有「微信」「零钱」的微信页（照真机截图的版式，名字、卡号、单号、时间换过）

    /// 微信收款商业版：经营账户提现到银行卡
    let wechatBusinessWithdrawal = """
    13:02
    <
    经营账户提现-到建设银行(0005)
    -650.00
    当前状态  到账成功
    申请时间  2026年10月24日 13:00:02
    到账时间  2026年10月24日 13:00:04
    提现银行  建设银行(0005)
    提现单号  2091000000000000000000000
    00001
    服务费 ⓘ  ¥0.00  ¥0.65
    提现免费额度减免0.65元
    经营账户余  ¥0.00
    额
    """

    /// 微信收款商业版：顾客转账付给店铺，存进经营账户
    let wechatBusinessReceipt = """
    9:12
    <  全部收款明细
    示例顾客
    +650.00
    该顾客累计消费2次(捧场老客)  >
    收款店铺  示例小店
    收款方式  转账收款
    聊天位置  示例群聊
    当前状态  已存入经营账户
    收款时间  2026年10月24日 09:06:33
    收款单号  1000000000202610240000000007
    联系顾客  退款  帮助中心
    """

    /// 聊天里点开转账：只有「谁已收款」、金额和两个时间
    let wechatPlainTransfer = """
    10:23
    <
    ...
    示例朋友已收款
    ¥12.50
    转账时间  2026年10月24日 13:24:25
    收款时间  2026年10月24日 13:53:01
    账单详情
    """

    func testBusinessWithdrawalGoesToWechatAndPairsWithTheCard() async throws {
        let backend = try makeBackend()
        let wechat = try await addWechat(backend)
        try await addAlipay(backend)
        let card = try await addCard(backend, last4: "0005", bank: "ccb", bankName: "建设银行")
        _ = try await backend.ingest(IngestRequest(text: "您尾号0005的储蓄卡10月24日13时00分财付通提现收入人民币650.00元,活期余额1650.00元。[建设银行]", source: .auto, receivedAt: at(13, 0, 30)))
        let result = try await backend.ingestScreenshot(text: wechatBusinessWithdrawal, capturedAt: at(13, 2))
        XCTAssertEqual(result.recordedCount, 1, result.summary)
        let out = try await backend.records(accountID: wechat.id)[0].record
        XCTAssertEqual(out.kind, .transferOut)
        XCTAssertEqual(out.amountMinor, 650_00)
        XCTAssertEqual(out.bankReference, "209100000000000000000000000001", "换行的单号接上")
        XCTAssertEqual(out.transactionTime?.sortKey, "2026-10-24T13:00:04", "看到账时间")
        let into = try await backend.records(accountID: card.id)[0].record
        XCTAssertNotNil(out.transferGroupID)
        XCTAssertEqual(out.transferGroupID, into.transferGroupID, "经营账户提现和到卡的那笔配成转帐")
    }

    func testBusinessAccountWithItsOwnWalletIsUsed() async throws {
        let backend = try makeBackend()
        try await addWechat(backend)
        let business = try await addWechat(backend, name: "经营账户")
        try await addAlipay(backend)
        let result = try await backend.ingestScreenshot(text: wechatBusinessReceipt, capturedAt: at(9, 12))
        XCTAssertEqual(result.recordedCount, 1, result.summary)
        let count = try await backend.recordCount(accountID: business.id)
        XCTAssertEqual(count, 1, "有名称里有「经营账户」的账户时记到它")
    }

    func testBusinessReceiptIsIncomeToWechat() async throws {
        let backend = try makeBackend()
        let wechat = try await addWechat(backend)
        try await addAlipay(backend)
        let result = try await backend.ingestScreenshot(text: wechatBusinessReceipt, capturedAt: at(9, 12))
        XCTAssertEqual(result.recordedCount, 1, result.summary)
        let r = try await backend.records(accountID: wechat.id)[0].record
        XCTAssertEqual(r.direction, .inflow)
        XCTAssertEqual(r.kind, .income, "顾客付给店铺的钱是收入；底部的「退款」是按钮，不是退款")
        XCTAssertEqual(r.counterparty, "示例顾客")
        XCTAssertEqual(r.transactionTime?.sortKey, "2026-10-24T09:06:33")
        XCTAssertEqual(r.bankReference, "1000000000202610240000000007")

        func kind(_ text: String) -> TransactionKind? {
            ScreenshotParser.parse(text, referenceDate: now, calendar: calendar).message.events.first?.draft.kind
        }
        XCTAssertEqual(kind(wechatBusinessReceipt.replacingOccurrences(of: "联系顾客  退款  帮助中心", with: "联系顾客｜退款｜帮助中心")), .income)
        XCTAssertEqual(kind("示例便利店\n+12.00\n当前状态  已全额退款\n退款时间  2026年10月24日 15:00:00\n退款方式  退回零钱"), .refund)
    }

    // MARK: 经营码收一笔、马上把同样多的钱提现到卡（用户 12-18 问：微信的收入和卡上的入账会不会被合成一笔）

    /// 经营码收款的明细（照真机的版式：标题「经营收款-来自…」、收款方式「经营码收款」），收款时间和下面的提现只差一分钟
    let wechatBusinessCodeReceipt = """
    13:01
    <  全部收款明细
    经营收款-来自示例顾客
    +650.00
    收款店铺  示例小店
    收款方式  经营码收款
    当前状态  已存入经营账户
    收款时间  2026年10月24日 13:00:12
    收款单号  1000000000202610240000000008
    联系顾客  退款  帮助中心
    """

    /// 收款一分钟后提现同样多的钱到建设银行(0005)
    var wechatBusinessWithdrawalRightAfter: String {
        wechatBusinessWithdrawal.replacingOccurrences(of: "13:00:02", with: "13:01:02").replacingOccurrences(of: "13:00:04", with: "13:01:04")
    }

    /// 卡上那笔：建设银行 App 的动账详情（版式照真实的，数字是编的）
    let ccbWithdrawalArrivalPage = """
    13:03
    详情
    收入
    ¥+650.00
    您尾号为0005的储蓄账户最新交易提醒：
    交易币种：  人民币
    交易时间：  2026/10/24 13:01:20
    交易类型：  收入
    交易金额：  650.00
    交易对象：  财付通支付科技有限公司
    交易摘要：  财付通提现
    可用余额：  1650.00
    账户查询  明细查询  零钱理财  更多
    """

    /// 三条（收款截图、提现截图、卡上那笔）按每一种先后顺序交进去，结果都一样：
    /// 收款是微信这边的收入，不和卡上同样多的入账合成一笔；提现和卡上那笔配成转帐；这个月收入只算收款那一笔
    func checkBusinessReceiptThenWithdrawal(
        receipt receiptPage: String? = nil, cardSources: Int = 1, bankSide: @escaping (LedgerBackend) async throws -> Void,
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let page = receiptPage ?? wechatBusinessCodeReceipt
        let receipt: (LedgerBackend) async throws -> Void = { _ = try await $0.ingestScreenshot(text: page, capturedAt: self.at(13, 1)) }
        let withdrawal: (LedgerBackend) async throws -> Void = { _ = try await $0.ingestScreenshot(text: self.wechatBusinessWithdrawalRightAfter, capturedAt: self.at(13, 2)) }
        let inputs = [("收款", receipt), ("提现", withdrawal), ("卡上", bankSide)]
        for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
            let label = order.map { inputs[$0].0 }.joined(separator: "→")
            let backend = try makeBackend()
            let wechat = try await addWechat(backend)
            try await addAlipay(backend)
            let card = try await addCard(backend, last4: "0005", bank: "ccb", bankName: "建设银行")
            for index in order { try await inputs[index].1(backend) }

            let pending = try await backend.openPendingItems()
            XCTAssertEqual(pending.count, 0, "\(label)：不进待处理", file: file, line: line)
            let wechatRows = try await backend.records(accountID: wechat.id).map(\.record)
            let cardRows = try await backend.records(accountID: card.id).map(\.record)
            XCTAssertEqual(wechatRows.count, 2, "\(label)：微信这边收款、提现各一笔", file: file, line: line)
            XCTAssertEqual(cardRows.count, 1, "\(label)：卡上一笔", file: file, line: line)
            if let cardRow = cardRows.first {
                let sources = try await backend.recordDetail(id: cardRow.id).evidence.count
                XCTAssertEqual(sources, cardSources, "\(label)：卡上那几条都合在卡上这一笔", file: file, line: line)
            }
            let income = wechatRows.first { $0.direction == .inflow }
            XCTAssertEqual(income?.kind, .income, "\(label)：收款还是微信的收入，没被合到卡上", file: file, line: line)
            XCTAssertEqual(income?.amountMinor, 650_00, file: file, line: line)
            XCTAssertNil(income?.transferGroupID, "\(label)：收款不算转帐", file: file, line: line)
            let out = wechatRows.first { $0.direction == .outflow }
            XCTAssertEqual(out?.kind, .transferOut, "\(label)：提现是转出", file: file, line: line)
            XCTAssertNotNil(out?.transferGroupID, "\(label)：提现配上了卡上那笔", file: file, line: line)
            XCTAssertEqual(cardRows.first?.transferGroupID, out?.transferGroupID, "\(label)：卡上那笔和提现是一组转帐", file: file, line: line)
            let stats = try await backend.monthStats(year: 2026, month: 10)
            let cny = try XCTUnwrap(stats.currencies.first, file: file, line: line)
            XCTAssertEqual(cny.incomeMinor, 650_00, "\(label)：收入只算收款那一笔", file: file, line: line)
            XCTAssertEqual(cny.expenseMinor, 0, "\(label)：提现不算支出", file: file, line: line)
        }
    }

    func testBusinessCodeReceiptAndSameAmountWithdrawalStayApartWithBankSms() async throws {
        try await checkBusinessReceiptThenWithdrawal { backend in
            _ = try await backend.ingest(IngestRequest(
                text: "您尾号0005的储蓄卡10月24日13时01分财付通提现收入人民币650.00元,活期余额1650.00元。[建设银行]", source: .auto, receivedAt: self.at(13, 1, 30)
            ))
        }
    }

    func testBusinessCodeReceiptAndSameAmountWithdrawalStayApartWithBankPage() async throws {
        try await checkBusinessReceiptThenWithdrawal { backend in
            _ = try await backend.ingestScreenshot(text: self.ccbWithdrawalArrivalPage, capturedAt: self.at(13, 3))
        }
    }

    /// 聊天里点开顾客转来的钱（照真机 12-18 的版式，数字是编的）：写的是「资金将存入经营账户」，不是「已存入」
    let wechatBusinessTransferReceipt = """
    13:01
    你已收款，资金将存入经营账户
    ¥650.00
    经营账户余额
    转账时间  2026年10月24日 13:00:12
    收款时间  2026年10月24日 13:00:30
    经营账户收款统计
    该顾客消费次数  累计金额
    2次（新顾客）  ¥120.00
    账单详情
    """

    /// 建设银行 App 的推送：只写了收入，没写财付通、提现
    func ccbArrivalPush(_ backend: LedgerBackend) async throws {
        _ = try await backend.ingest(IngestRequest(
            text: "动账提醒\n您尾号0005的储蓄账户10月24日13时01分收入人民币650.00元。点击查看>>", source: .auto, receivedAt: at(13, 1, 30)
        ))
    }

    /// 用户 12-18 报的：卡上的入账通知被合进了这页记的微信收入（还改到了卡上），提现就配不上了
    func testWillBeSavedToBusinessAccountStatesTheWallet() async throws {
        let reading = ScreenshotParser.parse(wechatBusinessTransferReceipt, referenceDate: now, calendar: calendar)
        XCTAssertTrue(reading.methodStated, "「资金将存入经营账户」写明了钱进了哪里")
        XCTAssertEqual(reading.methodName, "经营账户")
        XCTAssertEqual(reading.message.events.first?.draft.kind, .income)
        try await checkBusinessReceiptThenWithdrawal(receipt: wechatBusinessTransferReceipt, bankSide: ccbArrivalPush)
    }

    /// 建设银行的动账详情有的写「您尾号为0005储蓄账户」，中间没有「的」（用户 12-18）：还是自己的卡，不当成微信的页面
    func testBankPageWithoutDeStillNamesTheOwnCard() async throws {
        let page = ccbWithdrawalArrivalPage
            .replacingOccurrences(of: "您尾号为0005的储蓄账户", with: "您尾号为0005储蓄账户")
            .replacingOccurrences(of: "账户查询  明细查询  零钱理财  更多\n", with: "")
        let draft = try XCTUnwrap(ScreenshotParser.parse(page, referenceDate: now, calendar: calendar).message.events.first?.draft)
        XCTAssertEqual(draft.cardTail, "0005")
        XCTAssertNil(draft.walletHint, "「财付通」是交易对象，不是微信的页面")
        XCTAssertEqual(draft.kind, .transferIn, "财付通提现到卡是转入")
        // 照用户那天的顺序和样子：收款截图、提现截图、卡上的推送，再截一张卡上的动账详情
        try await checkBusinessReceiptThenWithdrawal(receipt: wechatBusinessTransferReceipt, cardSources: 2) { backend in
            try await self.ccbArrivalPush(backend)
            _ = try await backend.ingestScreenshot(text: page, capturedAt: self.at(13, 3))
        }
    }

    /// 收到钱的截图没写钱进了哪里，也只会是钱包里的钱：不和卡上同样多的入账合成一笔（付款、退款才可能是卡上那笔）
    func testReceivedMoneyScreenshotNeverMergesWithACardInflow() async throws {
        let unstated = wechatBusinessTransferReceipt.replacingOccurrences(of: "你已收款，资金将存入经营账户", with: "你已收款")
        XCTAssertFalse(ScreenshotParser.parse(unstated, referenceDate: now, calendar: calendar).methodStated)
        try await checkBusinessReceiptThenWithdrawal(receipt: unstated, bankSide: ccbArrivalPush)
    }

    func testPlainTransferPageGoesToWechat() async throws {
        let backend = try makeBackend()
        let wechat = try await addWechat(backend)
        try await addAlipay(backend)
        let result = try await backend.ingestScreenshot(text: wechatPlainTransfer, capturedAt: at(14, 23))
        XCTAssertEqual(result.recordedCount, 1, result.summary)
        let r = try await backend.records(accountID: wechat.id)[0].record
        XCTAssertEqual(r.direction, .outflow)
        XCTAssertEqual(r.kind, .transferOut)
        XCTAssertEqual(r.counterparty, "示例朋友")
        XCTAssertEqual(r.amountMinor, 12_50)

        // 标题只认出名字、没有「已收款」：「转账时间」「收款时间」都有的也是微信
        let nameOnly = wechatPlainTransfer.replacingOccurrences(of: "示例朋友已收款", with: "示例朋友")
        XCTAssertEqual(ScreenshotParser.parse(nameOnly, referenceDate: now, calendar: calendar).message.walletHint, "wechatpay")
    }

    /// 支付宝转给别人、别人转给自己的账单详情（照真机截图的版式）：认微信的改动不影响它们
    func testAlipayTransfersStillGoToAlipay() async throws {
        let backend = try makeBackend()
        try await addWechat(backend)
        let alipay = try await addAlipay(backend)
        let tail = """
        转账备注  转账
        对方账户  示例好友 138******00
        更多
        账单管理  我的消费图鉴  >
        账单分类  转账红包  >
        标签  请选择  >
        为您推荐  转账红包  +
        计入收支
        备注  添加  >
        """
        let sent = "10:25\n<  账单详情  全部账单\n示例好友\n-51.00\n交易成功\n创建时间  2026-10-24 12:09:18\n付款方式  余额宝  >\n\(tail)\n再转一笔"
        let received = "10:25\n<  账单详情  全部账单\n示例好友\n+1,700.00\n交易成功\n创建时间  2026-10-24 09:44:15\n收款方式  账户余额  >\n\(tail)\n查看往来记录  往来流水证明\n申请电子回单  对此订单有疑问"
        let first = try await backend.ingestScreenshot(text: sent, capturedAt: at(12, 10))
        XCTAssertEqual(first.recordedCount, 1, first.summary)
        let second = try await backend.ingestScreenshot(text: received, capturedAt: at(12, 11))
        XCTAssertEqual(second.recordedCount, 1, second.summary)
        let rows = try await backend.records(accountID: alipay.id).map(\.record)
        XCTAssertEqual(rows.count, 2)
        let out = try XCTUnwrap(rows.first { $0.amountMinor == 51_00 })
        XCTAssertEqual(out.direction, .outflow)
        XCTAssertEqual(out.transactionTime?.sortKey, "2026-10-24T12:09:18")
        let into = try XCTUnwrap(rows.first { $0.amountMinor == 1_700_00 })
        XCTAssertEqual(into.direction, .inflow)
        XCTAssertEqual(into.transactionTime?.sortKey, "2026-10-24T09:44:15")
    }

    /// 支付宝扫码付款的成功页（照真机截图的版式，商家、金额换过）：金额上面只有「支付成功」和右上角的「回首页」，
    /// 商家写在金额下面、右边跟着同样的金额；「交易方式」是余额宝；底下的广告里有「每天都可赚红包」
    func alipaySuccess(top: String) -> String {
        """
        \(top)
        ¥3.50
        示例科技  ¥ 3.50
        交易方式  余额宝 (转出资金付款)
        支付有礼
        今日抢最高88元  去参与
        每天都可赚红包
        广告
        摇一摇，有优惠
        摇动或点击查看详情
        淘宝  立即查看
        上淘宝，超便宜，免拼单！
        完成
        """
    }

    func testAlipaySuccessPageReadsTheMerchantBesideTheAmount() async throws {
        let tops = [
            "1:14\n• 支付成功  回首页",
            "1:14  80\n支付成功  回首页",
            "1:14\n支付成功\n回首页",
            "1:14\n回首页\n© 支付成功",
        ]
        for top in tops {
            let reading = ScreenshotParser.parse(alipaySuccess(top: top), referenceDate: now, calendar: calendar)
            let draft = try XCTUnwrap(reading.message.events.first?.draft, top)
            XCTAssertEqual(draft.counterparty, "示例科技", top)
            XCTAssertEqual(draft.amount.digits, "3.50", top)
            XCTAssertEqual(draft.direction, .outflow, top)
            XCTAssertEqual(draft.kind, .purchase, "广告里的「红包」不算红包：\(top)")
            XCTAssertEqual(reading.message.walletHint, "alipay", top)
            XCTAssertTrue(reading.methodStated, "交易方式写了余额宝：\(top)")
            XCTAssertEqual(reading.methodName, "余额宝", top)
        }

        let backend = try makeBackend()
        try await addWechat(backend)
        let alipay = try await addAlipay(backend)
        let result = try await backend.ingestScreenshot(text: alipaySuccess(top: tops[0]), capturedAt: at(13, 14))
        XCTAssertEqual(result.recordedCount, 1, result.summary)
        let r = try await backend.records()[0].record
        XCTAssertEqual(r.accountID, alipay.id)
        XCTAssertEqual(r.counterparty, "示例科技")
        XCTAssertEqual(r.amountMinor, 3_50)
    }

    /// 和金额写在同一行的「订单金额」「优惠」不是商家
    func testAmountLabelBesideTheAmountIsNotTheMerchant() throws {
        let page = "支付成功\n¥3.50\n订单金额  ¥3.50\n交易方式  余额宝\n完成"
        let draft = try XCTUnwrap(ScreenshotParser.parse(page, referenceDate: now, calendar: calendar).message.events.first?.draft)
        XCTAssertNil(draft.counterparty)
    }

    // MARK: 同一笔只记一次

    func testSameScreenshotTwiceIsOneRecord() async throws {
        let backend = try makeBackend()
        try await addWechat(backend)
        _ = try await backend.ingestScreenshot(text: wechatDetail, capturedAt: at(15, 0))
        let again = try await backend.ingestScreenshot(text: wechatDetail, capturedAt: at(15, 5))
        XCTAssertEqual(again.mergedCount, 1)
        let count = try await backend.recordCount()
        XCTAssertEqual(count, 1)
    }

    /// 记上以后删掉，同一张截图（拍摄时间也一样）再交一遍照样记上
    func testSameScreenshotAfterDeletingIsRecordedAgain() async throws {
        let backend = try makeBackend()
        try await addWechat(backend)
        _ = try await backend.ingestScreenshot(text: wechatDetail, capturedAt: at(15, 0))
        let first = try await backend.records()[0].record
        try await backend.deleteRecord(id: first.id)
        let again = try await backend.ingestScreenshot(text: wechatDetail, capturedAt: at(15, 0))
        XCTAssertEqual(again.recordedCount, 1, again.summary)
        let count = try await backend.recordCount()
        XCTAssertEqual(count, 1)
    }

    /// 同一笔：自己截了图、银行发了短信、银行 App 又推了通知，不论先后都只记一笔
    func testScreenshotSmsAndAppNotificationAreOneRecord() async throws {
        let shot = wechatDetail.replacingOccurrences(of: "支付方式  零钱", with: "支付方式  招商银行储蓄卡(0427)")
        let sms = "【招商银行】您尾号0427的储蓄卡于10月24日14:30在财付通-示例便利店快捷支付人民币12.00元"
        let push = "招商银行：尾号0427储蓄卡10月24日14:30消费12.00元"
        enum Input { case shot, sms, push }
        let orders: [[Input]] = [[.shot, .sms, .push], [.sms, .shot, .push], [.push, .sms, .shot], [.sms, .push, .shot]]
        for order in orders {
            let backend = try makeBackend()
            try await addWechat(backend)
            let card = try await addCard(backend)
            for (index, input) in order.enumerated() {
                let time = at(14, 31, index * 10)
                switch input {
                case .shot: _ = try await backend.ingestScreenshot(text: shot, capturedAt: time)
                case .sms: _ = try await backend.ingest(IngestRequest(text: sms, source: .sms, receivedAt: time))
                case .push: _ = try await backend.ingest(IngestRequest(text: push, source: .notification, receivedAt: time))
                }
            }
            let total = try await backend.recordCount()
            let onCard = try await backend.recordCount(accountID: card.id)
            let pending = try await backend.openPendingItems()
            XCTAssertEqual(total, 1, "\(order)")
            XCTAssertEqual(onCard, 1, "\(order)")
            XCTAssertEqual(pending.count, 0, "\(order)")
        }
    }

    func testSuccessPageThenDetailPageIsOneRecord() async throws {
        let backend = try makeBackend()
        try await addWechat(backend)
        _ = try await backend.ingestScreenshot(text: wechatSuccess, capturedAt: at(14, 31))
        let detail = try await backend.ingestScreenshot(text: wechatDetail, capturedAt: at(15, 0))
        XCTAssertEqual(detail.mergedCount, 1, detail.summary)
        let rows = try await backend.records()
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].record.transactionTime?.sortKey, "2026-10-24T14:30:45", "补上详情页的时间")
    }

    func testTwoSuccessPagesFarApartAreTwoPayments() async throws {
        let backend = try makeBackend()
        try await addWechat(backend)
        _ = try await backend.ingestScreenshot(text: wechatSuccess, capturedAt: at(14, 31))
        let second = try await backend.ingestScreenshot(text: wechatSuccess, capturedAt: at(14, 38))
        XCTAssertEqual(second.recordedCount, 1, "隔了几分钟、同样金额的两次付款")
        let count = try await backend.recordCount()
        XCTAssertEqual(count, 2)
    }

    func testBankFirstThenScreenshotFillsTheMerchant() async throws {
        let backend = try makeBackend()
        let card = try await addCard(backend)
        try await addWechat(backend)
        _ = try await backend.ingest(IngestRequest(
            text: "【招商银行】您尾号0427的储蓄卡于10月24日14:30在财付通-示例面馆快捷支付人民币26.00元", source: .auto, receivedAt: at(14, 30, 50)
        ))
        let shot = try await backend.ingestScreenshot(text: wechatCardDetail, capturedAt: at(15, 0))
        XCTAssertEqual(shot.mergedCount, 1, shot.summary)
        let rows = try await backend.records()
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].record.accountID, card.id)
        XCTAssertEqual(rows[0].record.counterparty, "示例面馆", "截图上的商户比「财付通-…」准")
        XCTAssertEqual(rows[0].record.source, .auto)
    }

    func testSuccessPageWithoutMethodMergesIntoTheBankRecord() async throws {
        let backend = try makeBackend()
        let card = try await addCard(backend)
        try await addWechat(backend)
        _ = try await backend.ingest(IngestRequest(
            text: "【招商银行】您尾号0427的储蓄卡于10月24日14:30在财付通快捷支付人民币12.00元", source: .auto, receivedAt: at(14, 30, 20)
        ))
        let shot = try await backend.ingestScreenshot(text: wechatSuccess, capturedAt: at(14, 31))
        XCTAssertEqual(shot.mergedCount, 1, "成功页没写用什么付的：同金额的银行那笔就是它")
        let rows = try await backend.records()
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].record.accountID, card.id)
        XCTAssertEqual(rows[0].record.counterparty, "示例便利店")
    }

    func testBankArrivingAfterAGuessedWalletMovesTheRecordToTheCard() async throws {
        let backend = try makeBackend()
        let card = try await addCard(backend)
        let wallet = try await addWechat(backend)
        _ = try await backend.ingestScreenshot(text: wechatSuccess, capturedAt: at(14, 31))
        let first = try await backend.records(accountID: wallet.id)
        XCTAssertEqual(first.count, 1, "先记到猜的零钱")
        let bank = try await backend.ingest(IngestRequest(
            text: "【招商银行】您尾号0427的储蓄卡于10月24日14:30在财付通快捷支付人民币12.00元", source: .auto, receivedAt: at(14, 31, 10)
        ))
        XCTAssertEqual(bank.mergedCount, 1, bank.summary)
        let rows = try await backend.records()
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].record.accountID, card.id, "银行通知来了：改到这张卡上")
        XCTAssertEqual(rows[0].record.counterparty, "示例便利店")
    }

    func testBankNoticeDoesNotMoveAStatedWalletPayment() async throws {
        let backend = try makeBackend()
        let card = try await addCard(backend)
        let wallet = try await addWechat(backend)
        _ = try await backend.ingestScreenshot(text: wechatDetail, capturedAt: at(15, 0))
        _ = try await backend.ingest(IngestRequest(
            text: "【招商银行】您尾号0427的储蓄卡于10月24日14:31在财付通快捷支付人民币12.00元", source: .auto, receivedAt: at(14, 31, 10)
        ))
        let walletCount = try await backend.recordCount(accountID: wallet.id)
        let cardCount = try await backend.recordCount(accountID: card.id)
        XCTAssertEqual(walletCount, 1, "页面写明了零钱：银行那笔是另一笔")
        XCTAssertEqual(cardCount, 1)
    }

    func testManualRecordStillAsks() async throws {
        let backend = try makeBackend()
        let wallet = try await addWechat(backend)
        try await backend.addRecord(ManualEntry(type: .expense, accountID: wallet.id, amountMinor: 12_00, currency: .cny, time: at(14, 20)))
        let shot = try await backend.ingestScreenshot(text: wechatSuccess, capturedAt: at(14, 31))
        XCTAssertEqual(shot.pendingCount, 1)
        let item = try await backend.openPendingItems()[0]
        XCTAssertEqual(item.reason, .possibleDuplicate)
    }

    // MARK: 银行 App 的换汇页

    /// 众安 App「货币兑换成功」页（照真机截图排成行，交易编号太长换了行）
    let zaExchange = """
    23:33  78
    X  全部动态
    USD 兑换 HKD  +HKD 39.02
    今天 23:31  -USD 5.00
    货币兑换成功
    今天 23:31
    USD 兑换为 HKD
    5.00  39.02
    卖出 (USD)  买入 (HKD)
    兑换汇率  1HKD = 0.128137USD
    交易编号  2026263317600031287091
    2
    时间  11 月 7 日 23:31
    外汇  活期存款
    """

    var afterExchange: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 8, hour: 9))! }

    @discardableResult
    func addZA(_ backend: LedgerBackend, extra: [CurrencyCode] = [.usd]) async throws -> Account {
        try await backend.addAccount(AccountDraft(
            name: "", bankID: "zabank", bankName: "众安银行", last4: "0106", cardType: .debit, currency: .hkd, paletteID: "ocean", extraCurrencies: extra
        ))
    }

    func testExchangeLegsAreRead() {
        let rows = ScreenshotParser.cleaned(zaExchange).split(separator: "\n").map(String.init)
        let legs = ScreenshotParser.exchangeLegs(rows: rows, cleaned: ScreenshotParser.cleaned(zaExchange))
        XCTAssertEqual(legs?.sold, ScreenshotParser.ExchangeLeg(currency: .usd, digits: "5.00"))
        XCTAssertEqual(legs?.bought, ScreenshotParser.ExchangeLeg(currency: .hkd, digits: "39.02"))
        // 只截到上半页：看带正负号的金额
        let header = "USD 兑换 HKD  +HKD 39.02\n今天 23:31  -USD 5.00\n货币兑换成功"
        let fromHeader = ScreenshotParser.exchangeLegs(rows: header.split(separator: "\n").map(String.init), cleaned: header)
        XCTAssertEqual(fromHeader?.sold, ScreenshotParser.ExchangeLeg(currency: .usd, digits: "5.00"))
        XCTAssertEqual(fromHeader?.bought, ScreenshotParser.ExchangeLeg(currency: .hkd, digits: "39.02"))
        XCTAssertNil(ScreenshotParser.exchangeLegs(rows: wechatDetail.split(separator: "\n").map(String.init), cleaned: wechatDetail))
    }

    func testBankExchangePageIsRecordedAsAnExchangeOnTheSameAccount() async throws {
        let backend = try makeBackend()
        let za = try await addZA(backend)
        let result = try await backend.ingestScreenshot(text: zaExchange, capturedAt: afterExchange)
        XCTAssertEqual(result.recordedCount, 2, result.summary)
        XCTAssertEqual(result.diagnostics.parts.map(\.transfer), [.paired, .paired])
        XCTAssertEqual(result.diagnostics.parts.map(\.category), [.notNeeded, .notNeeded])
        let rows = try await backend.records(accountID: za.id).map(\.record)
        XCTAssertEqual(rows.count, 2)
        let sold = try XCTUnwrap(rows.first { $0.direction == .outflow })
        let bought = try XCTUnwrap(rows.first { $0.direction == .inflow })
        XCTAssertEqual(sold.currency, .usd)
        XCTAssertEqual(sold.amountMinor, 5_00)
        XCTAssertEqual(sold.kind, .transferOut)
        XCTAssertEqual(bought.currency, .hkd)
        XCTAssertEqual(bought.amountMinor, 39_02)
        XCTAssertEqual(bought.kind, .transferIn)
        XCTAssertNotNil(sold.transferGroupID)
        XCTAssertEqual(sold.transferGroupID, bought.transferGroupID, "卖出、买入配成同卡换汇")
        XCTAssertEqual(sold.bankReference, "20262633176000312870912", "换行的交易编号接上")
        XCTAssertEqual(sold.transactionTime?.month, 11)
        XCTAssertEqual(sold.transactionTime?.day, 7)
        XCTAssertEqual(sold.transactionTime?.hour, 23)
        XCTAssertEqual(sold.transactionTime?.minute, 31)
        XCTAssertEqual(sold.transactionTime?.year, 2026)
    }

    func testSameExchangeScreenshotTwiceIsOneExchange() async throws {
        let backend = try makeBackend()
        try await addZA(backend)
        _ = try await backend.ingestScreenshot(text: zaExchange, capturedAt: afterExchange)
        let again = try await backend.ingestScreenshot(text: zaExchange, capturedAt: afterExchange.addingTimeInterval(600))
        XCTAssertEqual(again.mergedCount, 2, again.summary)
        let count = try await backend.recordCount()
        XCTAssertEqual(count, 2)
    }

    func testExchangeWithoutAnAccountHoldingBothCurrenciesAsks() async throws {
        let backend = try makeBackend()
        let za = try await addZA(backend, extra: [.cny])
        let result = try await backend.ingestScreenshot(text: zaExchange, capturedAt: afterExchange)
        XCTAssertEqual(result.pendingCount, 2, result.summary)
        let items = try await backend.openPendingItems()
        XCTAssertTrue(items.allSatisfy { $0.reason == .ambiguousAccount })
        XCTAssertEqual(items.first?.candidateAccountIDs, [za.id])
    }
}
