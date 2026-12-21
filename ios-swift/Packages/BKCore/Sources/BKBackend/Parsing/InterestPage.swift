import Foundation
import BKModel

enum InterestProduct: String, CaseIterable, Sendable {
    case alipay = "余额宝"
    case wechat = "零钱通"
    case bank = "朝朝宝"

    func candidates(_ accounts: [Account]) -> [Account] {
        accounts.filter { account in
            guard !account.archived, account.deletedAt == nil else { return false }
            switch self {
            case .bank:
                guard account.cardType == .debit else { return false }
                if let id = account.bankID { return id == "cmb" }
                return account.bankName == BankCatalog.entry(id: "cmb")?.name
            case .alipay, .wechat:
                return WalletDirectory.provider(of: account) == (self == .wechat ? "wechatpay" : "alipay")
            }
        }
    }
}

/// nil 留给原有付款解析。已认出收益页但取不到唯一金额时，绝不回退去读页面上的余额。
enum InterestPage: Equatable {
    case unreadable
    case value(InterestProduct, Int64)

    static func read(_ lines: [ScreenTextLine]) -> Self? {
        let rows = ScreenLayout.grid(lines)
        func compact(_ text: String) -> String {
            text.precomposedStringWithCompatibilityMapping.filter { !$0.isWhitespace }
        }
        let labels = rows.enumerated().flatMap { index, row in
            row.compactMap { line -> (Int, ScreenTextLine)? in
                let label = compact(line.text).trimmingCharacters(in: CharacterSet(charactersIn: ">〉›"))
                return ["累计收益", "累计收益(元)"].contains(label) ? (index, line) : nil
            }
        }
        guard labels.count == 1, let (index, label) = labels.first else {
            return lines.contains { compact($0.text).hasPrefix("累计收益") } ? .unreadable : nil
        }
        // 标题独占一个文字框，右上角可以有「管理」等导航按钮。
        let titles = rows.prefix(index).joined().compactMap { line -> InterestProduct? in
            guard line.midY < 0.25, line.x <= 0.5, line.x + line.width >= 0.5 else { return nil }
            return InterestProduct(rawValue: compact(line.text))
        }
        guard titles.count == 1, let product = titles.first else { return .unreadable }
        if product == .bank {
            guard rows[index].contains(where: { $0.x > label.x && compact($0.text).hasPrefix("综合7日年化") }),
                  lines.contains(where: { compact($0.text) == "从他行转入" }) else { return .unreadable }
        }
        let neighbor = index + (product == .bank ? -1 : 1)
        guard rows.indices.contains(neighbor) else { return .unreadable }
        let column = rows[neighbor].filter { $0.x < label.x + label.width && label.x < $0.x + $0.width }
        guard column.count == 1, let box = column.first,
              let minor = amount(box.text) else { return .unreadable }
        return .value(product, minor)
    }

    private static func amount(_ text: String) -> Int64? {
        let value = text.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.range(of: #"^\+?¥?\s*(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)\.[0-9]{2}$"#, options: .regularExpression) != nil else { return nil }
        return Int64(value.filter(\.isNumber))
    }
}
