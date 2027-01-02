import SwiftUI
import BKModel

/// 流水在列表和详情里怎么显示：标题、图标、金额的正负和颜色。
extension RecordRow {
    var entryType: EntryType { record.entryType }

    /// 支出、收入还没有分类
    var isUncategorized: Bool { entryType != .transfer && category == nil }

    /// 已入账、待分类（和待处理页的「待分类」一样）：行上标出来，点开直接选分类
    var needsCategory: Bool { isUncategorized && record.status == .posted }

    /// 首页合成一行的转帐（两边都在 App 里）
    var isPairedTransfer: Bool { entryType == .transfer && peer != nil }

    /// 标题：备注 → 交易对方 → 分类名 → 类型
    var title: String {
        let note = record.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { return note }
        if let counterparty = record.counterparty, !counterparty.isEmpty { return counterparty }
        if let category { return category.localizedName }
        return record.isRefund ? L("退款") : entryType.displayName.loc
    }

    /// 分类那一段文字：小类写「饮食 · 午餐」，没有分类写「待分类」
    var categoryText: String {
        if let category { return category.localizedFullName }
        return isUncategorized ? L("待分类") : entryType.displayName.loc
    }

    var symbol: String {
        if let category { return category.symbol }
        return isUncategorized ? "questionmark.circle" : record.kind.symbolName
    }

    /// 金额文字。转帐两边合成一行时不带正负号（钱只是挪了地方），到账和转出不一样时两个都写；合成一单时是整单的金额
    func amountText(inAccount: Bool) -> String {
        let r = record
        let minor = inAccount ? r.amountMinor : orderTotalMinor
        if isPairedTransfer, !inAccount { return transferChange ?? Fmt.money(minor, r.currency) }
        return MoneyFormat.signed(minor, currency: r.currency, direction: r.direction)
    }

    /// 到账和转出不一样（手续费、换汇）：「HK$100.00 → ¥91.00」
    private var transferChange: String? {
        guard let peerMoney, peerMoney != record.money else { return nil }
        let own = Fmt.money(record.amountMinor, record.currency)
        let other = Fmt.money(peerMoney.minorUnits, peerMoney.currency)
        return record.direction == .outflow ? "\(own) → \(other)" : "\(other) → \(own)"
    }

    /// 同一币种的转帐，转出比到账多的部分（手续费）。币种不同（换汇）算不出来
    var transferFeeMinor: Int64? {
        guard let peerMoney, peerMoney.currency == record.currency else { return nil }
        let fee = record.direction == .outflow ? record.amountMinor - peerMoney.minorUnits : peerMoney.minorUnits - record.amountMinor
        return fee > 0 ? fee : nil
    }

    /// 两边是同一个账户（换汇）
    private var isExchange: Bool { peer == account }

    /// 进账（收入、退款、转入）用主题色
    func amountColor(inAccount: Bool) -> AnyShapeStyle {
        if isPairedTransfer, !inAccount { return AnyShapeStyle(Color.secondary) }
        return record.direction == .inflow ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary)
    }

    /// 「招商银行 ·0427 → 工商银行 ·6621」；同一个账户换汇写「恒生银行 ·0004 港币 → 人民币」
    var transferRoute: String? {
        guard let peer, entryType == .transfer else { return nil }
        if isExchange, let peerMoney {
            let (from, to) = record.direction == .outflow ? (record.currency, peerMoney.currency) : (peerMoney.currency, record.currency)
            return "\(account.localizedText) \(from.localizedName) → \(to.localizedName)"
        }
        return record.direction == .outflow ? "\(account.localizedText) → \(peer.localizedText)" : "\(peer.localizedText) → \(account.localizedText)"
    }

    /// 流水详情里分两行写的转出、转入账户；同一个账户换汇时后面写上币种
    var transferSides: (from: String, to: String)? {
        guard let peer, entryType == .transfer else { return nil }
        let out = record.direction == .outflow
        var own = account.localizedText
        var other = peer.localizedText
        if isExchange, let peerMoney {
            own += " " + record.currency.localizedName
            other += " " + peerMoney.currency.localizedName
        }
        return out ? (own, other) : (other, own)
    }

    /// 卡片详情里写另一边：「转到 工商银行 ·6621」；同一个账户换汇写「换成人民币」
    var transferSideText: String? {
        guard let peer, entryType == .transfer else { return nil }
        if isExchange, let peerMoney {
            let name = peerMoney.currency.localizedName
            return record.direction == .outflow ? L("换成\(name)") : L("由\(name)换入")
        }
        let name = peer.localizedText
        return record.direction == .outflow ? L("转到 \(name)") : L("来自 \(name)")
    }

    /// 合成一单的几张卡：「招商银行 ¥700.00 + 中国银行 ¥300.00」
    var orderText: String? {
        guard orderParts.count > 1 else { return nil }
        return orderParts.map { "\($0.account.shortName) \(Fmt.money($0.amountMinor, $0.currency))" }
            .joined(separator: " + ")
    }
}

extension Account {
    /// 读屏用：「招商银行 借记卡 尾号0427」「现金」
    var spokenTitle: String {
        let type = cardType.displayName.loc
        guard isCard else { return "\(name.loc) \(type)" }
        return hasTail ? L("\(localizedBankName) \(type) 尾号\(last4)") : "\(localizedBankName) \(type)"
    }
}

extension CardType {
    var symbolName: String {
        switch self {
        case .cash: "banknote"
        case .wallet: "wallet.bifold"
        default: "creditcard"
        }
    }
}

/// 分类图标：圆角方块里的 SF Symbol
struct CategoryIcon: View {
    let symbol: String
    var highlighted = false

    var body: some View {
        Image(systemName: symbol)
            .font(.body)
            .foregroundStyle(highlighted ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary))
            .frame(width: 40, height: 40)
            .background(highlighted ? AnyShapeStyle(TintShapeStyle().opacity(0.15)) : AnyShapeStyle(Color.primary.opacity(0.06)), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityHidden(true)
    }
}
