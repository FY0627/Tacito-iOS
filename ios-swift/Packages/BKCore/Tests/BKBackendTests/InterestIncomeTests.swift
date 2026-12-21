import Foundation
import XCTest
@testable import BKBackend
import BKDatabase
import BKModel

extension ScreenshotTests {
    func box(_ text: String, _ x: Double, _ y: Double, width: Double = 0.20) -> ScreenTextLine {
        ScreenTextLine(text: text, x: x, y: y, width: width, height: 0.019)
    }

    func incomePage(_ amount: String, _ product: InterestProduct = .alipay) -> [ScreenTextLine] {
        let header = [box(product.rawValue, 0.4, 0.1), box("800.00", 0.4, 0.2)]
        switch product {
        case .alipay:
            return header + [box("昨日收益（元）", 0.1, 0.35), box("累计收益（元）", 0.4, 0.35),
                             box("+0.06", 0.1, 0.39), box(amount, 0.4, 0.39)]
        case .wechat:
            return header + [box("7日年化收益率", 0.1, 0.35), box("累计收益＞", 0.65, 0.35),
                             box("1.23%", 0.1, 0.39), box(amount, 0.65, 0.39), box("昨日 ¥0.03", 0.65, 0.43)]
        case .bank:
            return header + [box(amount, 0.1, 0.4), box("1.23%", 0.6, 0.4),
                             box("累计收益 (元)", 0.1, 0.44), box("综合7日年化 ①", 0.6, 0.44), box("从他行转入", 0.1, 0.6)]
        }
    }

    func testInterestReading() {
        for product in InterestProduct.allCases {
            let rows = incomePage("+1,234.56", product)
            XCTAssertEqual(InterestPage.read(rows), .value(product, 123456))
            for bad in ["***", "1.25%", "1,00.00", "12.3", "12.3O", "-2.00", ""] {
                XCTAssertEqual(InterestPage.read(incomePage(bad, product)), .unreadable)
            }
        }
        XCTAssertEqual(InterestPage.read(incomePage("￥0.00", .wechat)), .value(.wechat, 0))
        XCTAssertEqual(InterestPage.read(incomePage("10.00") + [box("11.00", 0.45, 0.39)]), .unreadable)
        XCTAssertEqual(InterestPage.read(incomePage("10.00", .bank) + [box("管理", 0.85, 0.1)]), .value(.bank, 1000))
        var ad = incomePage("10.00", .bank)
        ad[0].text = "开通" + InterestProduct.bank.rawValue
        XCTAssertEqual(InterestPage.read(ad), .unreadable)
        XCTAssertNil(InterestPage.read([box("支付成功", 0.3, 0.1), box("10.00", 0.3, 0.2)]))
    }

    func testInterestCandidates() async throws {
        let backend = try makeBackend()
        let card = try await addCard(backend)
        let credit = try await addCard(backend, last4: "1234", type: .credit)
        let other = try await addCard(backend, last4: "5678", bank: "icbc", bankName: "工商银行")
        let wallet = try await addWechat(backend)
        let accounts = [wallet, card, credit, other]
        XCTAssertEqual(InterestProduct.bank.candidates(accounts), [card])
        XCTAssertEqual(InterestProduct.wechat.candidates(accounts), [wallet])
        XCTAssertTrue(InterestProduct.alipay.candidates(accounts).isEmpty)
        var second = try await addCard(backend, last4: "5679")
        XCTAssertEqual(InterestProduct.bank.candidates(accounts + [second]), [card, second])
        second.archived = true
        XCTAssertEqual(InterestProduct.bank.candidates(accounts + [second]), [card])
    }
}
