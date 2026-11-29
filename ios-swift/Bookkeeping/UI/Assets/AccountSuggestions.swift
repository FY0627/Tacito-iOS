import Foundation
import BKModel

/// 添加账户时按名称认出来的类型（`AddAccountView` 只有一栏名称，不先选类型）
enum AccountKind: Hashable, CaseIterable {
    case card, cash, wallet

    var title: String {
        switch self {
        case .card: L("银行卡")
        case .cash: L("现金")
        case .wallet: L("电子钱包")
        }
    }

    /// 现金、电子钱包存成哪种账户；银行卡的卡类型另外选
    var pocketType: CardType? {
        switch self {
        case .card: nil
        case .cash: .cash
        case .wallet: .wallet
        }
    }
}

/// 一个电子钱包。名录（`BankCatalog`，其中能认通知的在 `WalletDirectory`）里有的，标识存进账户，通知、正文按它认；
/// 名录里没有的（LINE Pay、PayPay……）只按名称
struct WalletOption: Hashable, Sendable {
    let id: String
    /// 中文名称；显示时按选的语言（`.loc`）
    let name: String
    let localName: String
    let region: String
    let paletteID: String?
    let aliases: [String]
    let catalogued: Bool

    /// 存进账户的标识
    var storedID: String? { catalogued ? id : nil }
}

/// 名称一栏下面联想出来的一项
enum AccountSuggestion: Hashable, Identifiable {
    case bank(BankEntry)
    case wallet(WalletOption)
    case cash(CurrencyCode)

    var id: String {
        switch self {
        case .bank(let entry): "bank.\(entry.id)"
        case .wallet(let option): "wallet.\(option.id)"
        case .cash(let code): "cash.\(code.rawValue)"
        }
    }

    var kind: AccountKind {
        switch self {
        case .bank: .card
        case .wallet: .wallet
        case .cash: .cash
        }
    }

    /// 选中后名称一栏填的：银行、钱包的名称，现金是「日元现金」
    var title: String {
        switch self {
        case .bank(let entry): entry.name.loc
        case .wallet(let option): option.name.loc
        case .cash(let code): L("\(code.localizedName)现金")
        }
    }

    /// 下面一行：英文或当地名称和地区；现金写币种代码
    var detail: String {
        switch self {
        case .bank(let entry):
            entry.localName == entry.name || entry.localName == title ? entry.region.loc : "\(entry.localName) · \(entry.region.loc)"
        case .wallet(let option):
            option.localName == option.name || option.localName == title ? option.region.loc : "\(option.localName) · \(option.region.loc)"
        case .cash(let code):
            code.rawValue
        }
    }

    /// 选中时顺便定下的币种：银行、钱包按所在的地区
    var currency: CurrencyCode? {
        switch self {
        case .bank(let entry): AccountSuggestions.currency(region: entry.region)
        case .wallet(let option): AccountSuggestions.currency(region: option.region)
        case .cash(let code): code
        }
    }

    var paletteID: String? {
        switch self {
        case .bank(let entry): entry.paletteID
        case .wallet(let option): option.paletteID
        case .cash: nil
        }
    }
}

/// 认出来的：类型，和对得上的银行、钱包或币种（没有时只知道类型）
struct AccountRecognition: Hashable {
    var kind: AccountKind
    var match: AccountSuggestion?
}

/// 输入名称时联想银行、电子钱包和现金的币种，并猜出是哪一类。
/// 银行用 `BankCatalog`（中文、繁体、英文、当地语言、拼音都能搜）；现金认币种的名称、代码和俗称（美金、日币、港纸）；
/// 写了「现金」的只联想现金。钱包的名单、币种的俗称这些在 `AccountNameHints`
enum AccountSuggestions {
    private typealias Hints = AccountNameHints

    static let wallets: [WalletOption] = Hints.catalogWallets.compactMap { id in
        BankCatalog.entry(id: id).map { entry in
            WalletOption(
                id: id, name: entry.name, localName: entry.localName, region: entry.region, paletteID: entry.paletteID,
                aliases: entry.aliases + (Hints.catalogWalletAliases[id] ?? []), catalogued: true
            )
        }
    } + Hints.extraWallets.map { wallet in
        WalletOption(
            id: wallet.id, name: wallet.name, localName: wallet.localName, region: wallet.region, paletteID: wallet.paletteID,
            aliases: wallet.aliases, catalogued: false
        )
    }

    private static let walletIDs = Set(Hints.catalogWallets)

    /// 银行、钱包所在的地区用的币种
    static func currency(region: String) -> CurrencyCode? {
        Hints.regionCurrencies[region].flatMap { supported.contains($0) ? $0 : nil }
    }

    private static let supported = Set(CurrencyCode.supported)

    private struct Keyed<Value: Sendable>: Sendable {
        let value: Value
        let keys: [String]
    }

    /// 比较用的名称（`BankCatalog.normalize`：不分大小写、繁简、全角半角，去掉空格标点）。第一次用到时生成，添加页出现时在后台先准备
    private static let walletKeys: [Keyed<WalletOption>] = wallets.map { option in
        Keyed(value: option, keys: unique([option.name, option.localName] + option.aliases))
    }

    /// 币种只比较名称、代码和俗称，不比较国家名：打「日本」多半是要找日本的银行
    private static let currencyKeys: [Keyed<CurrencyCode>] = CurrencyCode.supported.map { code in
        let raw = code.rawValue
        let names = [raw, code.chineseName, code.englishName, code.localizedName, Locale(identifier: "zh_Hant").localizedString(forCurrencyCode: raw)]
        let aliases = Hints.currencyAliases.filter { $0.value == code }.map(\.key)
        return Keyed(value: code, keys: unique(names.compactMap { $0 } + aliases))
    }

    private static let bankKeys: [Keyed<BankEntry>] = BankCatalog.all.map { entry in
        Keyed(value: entry, keys: unique([entry.name, entry.localName] + entry.aliases))
    }

    private static func unique(_ names: [String]) -> [String] {
        var keys: [String] = []
        for name in names {
            let key = BankCatalog.normalize(name)
            if !key.isEmpty, !keys.contains(key) { keys.append(key) }
        }
        return keys
    }

    /// 在后台先生成比较用的名称和拼音，打第一个字时不卡
    static func prepare() async {
        await Task.detached(priority: .utility) {
            _ = AccountSuggestions.walletKeys.count + AccountSuggestions.currencyKeys.count + AccountSuggestions.bankKeys.count
            _ = BankCatalog.search("银行")
        }.value
    }

    /// 名称完全一样 0，开头一样 1，包含 2（至少两个字）；对不上 nil
    private static func score(_ keys: [String], _ q: String, minimumPrefix: Int = 1) -> Int? {
        var best: Int?
        for key in keys {
            if key == q { return 0 }
            if q.count >= minimumPrefix, key.hasPrefix(q) { best = min(best ?? 1, 1) } else if q.count >= 2, key.contains(q) { best = best ?? 2 }
        }
        return best
    }

    private static func isLatin(_ q: String) -> Bool { q.unicodeScalars.allSatisfy(\.isASCII) }

    /// 去掉「现金」两个字；返回有没有写，和剩下的
    private static func splitCash(_ text: String) -> (cash: Bool, rest: String) {
        var rest = text
        var found = false
        for word in Hints.cashWords {
            while let range = rest.range(of: word, options: .caseInsensitive) {
                rest.removeSubrange(range)
                found = true
            }
        }
        return (found, rest.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// 和输入对得上的币种，最像的在前。英文字母至少 3 个才比较（免得打一个字母就列出一串代码）
    private static func currencies(_ q: String) -> [(score: Int, code: CurrencyCode)] {
        guard !q.isEmpty else { return [] }
        let latin = isLatin(q)
        return currencyKeys.compactMap { item -> (score: Int, code: CurrencyCode)? in
            guard let s = score(item.keys, q, minimumPrefix: latin ? 3 : 1), s <= 1 else { return nil }
            return (s, item.value)
        }
        .sorted { $0.score < $1.score }
    }

    /// 什么都没写、只写了「现金」时列出的币种：主要币种在前
    private static func commonCash() -> [CurrencyCode] {
        let primary = CurrencyCode(UserDefaults.standard.string(forKey: ExchangeRateStore.primaryKey) ?? CurrencyCode.cny.rawValue)
        var codes = [primary]
        for code in CurrencyCode.common where !codes.contains(code) { codes.append(code) }
        return codes
    }

    /// 名称一栏下面列出的，最多 8 项：完全一样、开头一样的钱包，完全一样的币种，银行，开头一样的币种，名称里包含的钱包
    static func search(_ text: String) -> [AccountSuggestion] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let (cash, rest) = splitCash(trimmed)
        if cash {
            let codes = rest.isEmpty ? commonCash() : currencies(BankCatalog.normalize(rest)).map(\.code)
            return codes.prefix(4).map(AccountSuggestion.cash)
        }
        let q = BankCatalog.normalize(trimmed)
        guard !q.isEmpty else { return [] }
        let walletHits = walletKeys.compactMap { item in score(item.keys, q).map { ($0, item.value) } }.sorted { $0.0 < $1.0 }
        let currencyHits = currencies(q)
        var result: [AccountSuggestion] = []
        func add(_ item: AccountSuggestion) {
            if !result.contains(item) { result.append(item) }
        }
        walletHits.filter { $0.0 <= 1 }.forEach { add(.wallet($0.1)) }
        currencyHits.filter { $0.score == 0 }.forEach { add(.cash($0.code)) }
        BankCatalog.search(trimmed).filter { !walletIDs.contains($0.id) }.prefix(6).forEach { add(.bank($0)) }
        currencyHits.filter { $0.score == 1 }.prefix(2).forEach { add(.cash($0.code)) }
        walletHits.filter { $0.0 == 2 }.forEach { add(.wallet($0.1)) }
        return Array(result.prefix(8))
    }

    /// 没点联想、直接写完名称时猜是哪一类：写了「现金」、名称和钱包或币种完全一样、是名录里的银行、
    /// 名称里包含某家银行或某个钱包（「招商银行信用卡」「支付宝余额」）、写了「银行」这类字；都不是的算电子钱包
    static func recognize(_ text: String) -> AccountRecognition? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let (cash, rest) = splitCash(trimmed)
        if cash {
            return AccountRecognition(kind: .cash, match: currencies(BankCatalog.normalize(rest)).first.map { AccountSuggestion.cash($0.code) })
        }
        let q = BankCatalog.normalize(trimmed)
        guard !q.isEmpty else { return nil }
        if let option = walletKeys.first(where: { $0.keys.contains(q) })?.value {
            return AccountRecognition(kind: .wallet, match: .wallet(option))
        }
        if let code = currencies(q).first(where: { $0.score == 0 })?.code {
            return AccountRecognition(kind: .cash, match: .cash(code))
        }
        if let entry = BankCatalog.exactMatch(trimmed) {
            return walletIDs.contains(entry.id) ? walletRecognition(entry.id) : AccountRecognition(kind: .card, match: .bank(entry))
        }
        // 名称里包含的：最长的那个叫法算（「支付宝香港」先于「支付宝」）。中文至少 2 个字，英文至少 4 个字母
        func contained(_ keys: [String]) -> Int? {
            keys.filter { q.contains($0) && $0.count >= (isLatin($0) ? 4 : 2) }.map(\.count).max()
        }
        let wallet = walletKeys.compactMap { item in contained(item.keys).map { ($0, item.value) } }.max { $0.0 < $1.0 }
        let bank = bankKeys.compactMap { item in contained(item.keys).map { ($0, item.value) } }.max { $0.0 < $1.0 }
        if let bank, bank.0 > (wallet?.0 ?? 0) {
            return walletIDs.contains(bank.1.id) ? walletRecognition(bank.1.id) : AccountRecognition(kind: .card, match: .bank(bank.1))
        }
        if let wallet { return AccountRecognition(kind: .wallet, match: .wallet(wallet.1)) }
        let lowered = trimmed.lowercased()
        if Hints.cardWords.contains(where: { lowered.contains($0) }) { return AccountRecognition(kind: .card, match: nil) }
        return AccountRecognition(kind: .wallet, match: nil)
    }

    private static func walletRecognition(_ id: String) -> AccountRecognition {
        AccountRecognition(kind: .wallet, match: wallets.first { $0.id == id }.map(AccountSuggestion.wallet))
    }
}
