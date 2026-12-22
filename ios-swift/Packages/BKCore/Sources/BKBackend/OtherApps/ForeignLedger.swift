import Foundation
import BKModel

/// 别的记账 App 的一笔账，两家读成一样的样子（千万记账 R05、钱迹 R04 读，`OtherAppImport` 写进账本）
public struct ForeignEntry: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case expense
        case income
        /// 自己两个账户之间转钱（还信用卡也是）：`account` 转出，`toAccount` 转入
        case transfer
    }

    /// 原编号（千万记账的 `id`、钱迹的 ID）：记进来源的指纹，再导时导过的跳过。没有编号的（钱迹模板 CSV）是 nil，不记
    public var originalID: String?
    public var kind: Kind
    public var time: Date
    /// 最小货币单位，正数
    public var amountMinor: Int64
    /// 没写币种的是 nil：用主要币种
    public var currency: CurrencyCode?
    /// 旧 App 里的账户名。空着的记进「未选账户」
    public var account: String
    /// 转帐转入的账户
    public var toAccount: String?
    /// 手续费：`account` 那边另扣的一笔
    public var feeMinor: Int64?
    /// 旧 App 的大类、小类名字。只有一层的写在 `group`，`name` 空着
    public var group: String
    public var name: String
    public var note: String
    /// 标签、成员、项目这些：接在备注后面，用「·」隔开
    public var tags: [String]
    /// 商家：写进交易对方
    public var merchant: String?

    public init(
        originalID: String?, kind: Kind, time: Date, amountMinor: Int64, currency: CurrencyCode? = nil, account: String, toAccount: String? = nil,
        feeMinor: Int64? = nil, group: String = "", name: String = "", note: String = "", tags: [String] = [], merchant: String? = nil
    ) {
        self.originalID = originalID
        self.kind = kind
        self.time = time
        self.amountMinor = amountMinor
        self.currency = currency
        self.account = account
        self.toAccount = toAccount
        self.feeMinor = feeMinor
        self.group = group
        self.name = name
        self.note = note
        self.tags = tags
        self.merchant = merchant
    }
}

/// 导不了的一笔（余额变更、借入借出、配不上的转账……）：导完列出来，写日期、旧 App 里的类型、账户、金额
public struct ForeignSkip: Hashable, Sendable {
    public var time: Date?
    /// 旧 App 里的叫法：「余额变更」「借入」
    public var type: String
    public var account: String
    public var amountMinor: Int64?
    public var currency: CurrencyCode?

    /// 千万记账余额变更的原行，建账户后只移除实际用于校准的行。
    var adjustmentID: Int64?

    public init(time: Date?, type: String, account: String, amountMinor: Int64?, currency: CurrencyCode? = nil) {
        self.time = time
        self.type = type
        self.account = account
        self.amountMinor = amountMinor
        self.currency = currency
    }
}

/// 旧 App 里的账户：写明的类型（千万记账的 `credit`、`bank`，没写的按名字猜），和算余额用的流水（千万记账，导入时存成余额，计划 import-balance）
public struct ForeignAccount: Hashable, Sendable {
    /// 这个账户的一笔流水：时间，带正负的金额（最小货币单位）
    public struct Flow: Hashable, Sendable {
        public var time: Date
        /// 认不出该加还是减（类型认不出、金额空着）的是 nil
        public var amountMinor: Int64?

        /// 仅原文件中类型、分类、时间都符合的余额变更才有编号。
        var adjustmentID: Int64?

        public init(time: Date, amountMinor: Int64?) {
            self.time = time
            self.amountMinor = amountMinor
        }
    }

    public var name: String
    public var cardType: CardType?
    /// 千万记账：这个账户没删的每一笔流水（连余额变更、配不上的转账、比今天晚的）。
    /// nil 是这家导出的文件算不出余额（钱迹没有期初余额）
    public var flows: [Flow]?

    var isHidden = false

    /// flows 保留筛选前的全部原行。未勾、去重、配不上的转账都不能算成没有流水。
    var isVisibleBalanceOnly: Bool {
        guard !isHidden, !name.isEmpty, let flows, !flows.isEmpty else { return false }
        return flows.allSatisfy { $0.adjustmentID != nil }
    }

    public init(name: String, cardType: CardType?, flows: [Flow]? = nil) {
        self.name = name
        self.cardType = cardType
        self.flows = flows
    }

    /// 到 `date` 为止（含）的余额：那之前的流水加起来。比这一刻晚的导进来以后照样算进卡上的余额，合起来就是旧 App 显示的余额（千万记账连比今天晚的也算）。
    /// 钱迹没有期初余额、到期的某笔金额未知或合计溢出时返回 nil。
    public func balance(at date: Date) -> Int64? {
        guard let flows else { return nil }
        var total: Int64 = 0
        for flow in flows where flow.time <= date {
            guard let amount = flow.amountMinor else { return nil }
            let (sum, overflow) = total.addingReportingOverflow(amount)
            guard !overflow else { return nil }
            total = sum
        }
        return total
    }
}

/// 读出来的一整份：哪家、能导的几笔、导不了的几笔、写明了类型的账户
public struct ForeignLedger: Hashable, Sendable {
    public var app: OtherApp
    public var entries: [ForeignEntry]
    public var skipped: [ForeignSkip]
    public var accounts: [ForeignAccount]

    public init(app: OtherApp, entries: [ForeignEntry], skipped: [ForeignSkip] = [], accounts: [ForeignAccount] = []) {
        self.app = app
        self.entries = entries
        self.skipped = skipped
        self.accounts = accounts
    }
}
