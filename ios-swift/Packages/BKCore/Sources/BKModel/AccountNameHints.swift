import Foundation

/// 添加账户时按名称猜类型用的叫法（App 的 `AccountSuggestions` 用）：哪些名录（`BankCatalog`）里的是电子钱包、
/// 名录以外的电子钱包、银行和钱包所在地区的币种、币种的俗称、写了就是现金或银行卡的字。
/// 只用来联想和猜，不参与识别通知（识别通知看 `BankDirectory`、`WalletDirectory`）。
public enum AccountNameHints {
    /// 名录以外的电子钱包。显示的名称按选的语言翻译（翻译表里有）
    public struct Wallet: Hashable, Sendable {
        public let id: String
        /// 中文名称
        public let name: String
        public let localName: String
        public let region: String
        public let paletteID: String?
        public let aliases: [String]
    }

    /// 名录里的这些是电子钱包，其余是银行
    public static let catalogWallets = ["alipay", "wechatpay", "alipayhk", "wechatpayhk", "payme", "octopus", "mpay", "maya"]

    /// 名录里的叫法以外，再认这些
    public static let catalogWalletAliases: [String: [String]] = [
        "alipayhk": ["香港支付宝", "香港支付寶"],
        "wechatpayhk": ["香港微信支付", "微信香港", "香港微信"],
    ]

    public static let extraWallets: [Wallet] = [
        Wallet(id: "linepay", name: "LINE Pay", localName: "LINE Pay", region: "中国台湾", paletteID: "lime", aliases: ["LINEPay", "Line Pay 錢包"]),
        Wallet(id: "jkopay", name: "街口支付", localName: "JKOPAY", region: "中国台湾", paletteID: "crimson", aliases: ["街口", "JKO Pay"]),
        Wallet(id: "paypay", name: "PayPay", localName: "PayPay", region: "日本", paletteID: "crimson", aliases: ["ペイペイ"]),
        Wallet(id: "rakutenpay", name: "乐天支付", localName: "Rakuten Pay", region: "日本", paletteID: "crimson", aliases: ["楽天ペイ", "樂天支付", "楽天Pay"]),
        Wallet(id: "suica", name: "Suica", localName: "Suica", region: "日本", paletteID: "lime", aliases: ["西瓜卡", "モバイルSuica"]),
        Wallet(id: "unionpayapp", name: "云闪付", localName: "UnionPay App", region: "中国内地", paletteID: "crimson", aliases: ["雲閃付", "云闪付App"]),
        Wallet(id: "paypal", name: "PayPal", localName: "PayPal", region: "美国", paletteID: "ocean", aliases: ["贝宝", "貝寶"]),
        Wallet(id: "applecash", name: "Apple Cash", localName: "Apple Cash", region: "美国", paletteID: "midnight", aliases: ["Apple Pay Cash"]),
        Wallet(id: "venmo", name: "Venmo", localName: "Venmo", region: "美国", paletteID: "ocean", aliases: []),
        Wallet(id: "grabpay", name: "GrabPay", localName: "GrabPay", region: "新加坡", paletteID: "jade", aliases: ["Grab"]),
        Wallet(id: "tng", name: "Touch 'n Go eWallet", localName: "Touch 'n Go eWallet", region: "马来西亚", paletteID: "ocean", aliases: ["Touch n Go", "TNG eWallet", "TnG"]),
        Wallet(id: "gcash", name: "GCash", localName: "GCash", region: "菲律宾", paletteID: "ocean", aliases: []),
        Wallet(id: "kakaopay", name: "Kakao Pay", localName: "Kakao Pay", region: "韩国", paletteID: "autumn-gold", aliases: ["카카오페이", "KakaoPay"]),
        Wallet(id: "naverpay", name: "Naver Pay", localName: "Naver Pay", region: "韩国", paletteID: "jade", aliases: ["네이버페이"]),
    ]

    /// 银行、钱包所在的地区（`BankEntry.region`）用的币种
    public static let regionCurrencies: [String: CurrencyCode] = regionCodes.mapValues { CurrencyCode($0) }
    // 写明类型：旧版本的编译器推断长字典的类型很慢
    private static let regionCodes: [String: String] = [
        "中国内地": "CNY", "中国香港": "HKD", "中国澳门": "MOP", "中国台湾": "TWD", "新加坡": "SGD", "马来西亚": "MYR",
        "美国": "USD", "加拿大": "CAD", "英国": "GBP", "德国": "EUR", "法国": "EUR", "荷兰": "EUR", "西班牙": "EUR", "意大利": "EUR",
        "瑞士": "CHF", "日本": "JPY", "韩国": "KRW", "澳大利亚": "AUD", "泰国": "THB", "印度": "INR", "印度尼西亚": "IDR",
        "越南": "VND", "菲律宾": "PHP",
    ]

    /// 币种的俗称（系统的名称、代码之外）
    public static let currencyAliases: [String: CurrencyCode] = aliasCodes.mapValues { CurrencyCode($0) }
    private static let aliasCodes: [String: String] = [
        "rmb": "CNY", "美金": "USD", "美刀": "USD", "日币": "JPY", "日幣": "JPY", "日圆": "JPY", "日圓": "JPY", "円": "JPY", "yen": "JPY",
        "港币": "HKD", "港幣": "HKD", "港纸": "HKD", "港紙": "HKD", "台币": "TWD", "台幣": "TWD", "新台币": "TWD", "新台幣": "TWD",
        "澳门币": "MOP", "澳門幣": "MOP", "葡币": "MOP", "葡幣": "MOP", "澳币": "AUD", "澳幣": "AUD", "韩币": "KRW", "韓幣": "KRW",
        "新币": "SGD", "新幣": "SGD", "马币": "MYR", "馬幣": "MYR", "加币": "CAD", "加幣": "CAD", "纽币": "NZD", "紐幣": "NZD",
        "泰币": "THB", "泰幣": "THB", "欧元": "EUR", "英镑": "GBP", "卢布": "RUB", "盧布": "RUB",
    ]

    /// 写了这些字就是现金
    public static let cashWords = ["现金", "現金", "cash"]

    /// 名录里没有、但写了这些字的是银行卡
    public static let cardWords = ["银行", "銀行", "bank", "信用卡", "储蓄卡", "借记卡", "金融卡", "扣账卡", "credit", "debit", "信用社"]
}
