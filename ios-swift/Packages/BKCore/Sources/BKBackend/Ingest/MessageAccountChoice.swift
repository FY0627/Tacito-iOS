import Foundation
import BKModel
import BKDatabase

/// 只补原本要用户选的账户。去重用的渠道、用户自己做的识别模板都不受这里的写法影响。
enum MessageAccountChoice {
    // 只有一段文字时，认开头的金融 App 名称。不能把正文中间提到的收款银行当成发送方。
    private static let title = Rx(#"^([\p{L}][\p{L} .&-]{0,38}?(?:个人理财|手机银行|银行|钱包|bank|banking))(?=$|\s|[：:]|[A-Z]{3}\d)"#)
    private static let numbers = Rx(#"[0-9*•]+(?:[.,:/-][0-9*•]+)*"#)
    private static let whitespace = Rx(#"\s+"#)

    static func key(text: String, sender: String?, source: SourceKind, draft: EventDraft) -> String? {
        guard IngestEngine.messageSources.contains(source), let direction = draft.direction else { return nil }
        let ns = text as NSString
        let heading = title.first(ns)?.group(1, in: ns)
        var sender = sender.map(TextNormalizer.normalize) ?? ""
        let issuer = draft.bankHint ?? draft.walletHint ?? ""
        let signature = Lexicon.signature.first(ns)
        let name = signature?.group(1, in: ns) ?? signature?.group(2, in: ns) ?? ""
        guard !sender.isEmpty || heading != nil || !issuer.isEmpty || Lexicon.bankSignature.test(name) else { return nil }

        // 同一个 App 名可能在第一行，也可能单独传入。两处都有却不一致时不能抹掉其中之一。
        var body = text
        if let heading {
            if sender.isEmpty || sender.caseInsensitiveCompare(heading) == .orderedSame {
                sender = heading
                body = String(text.dropFirst(heading.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if title.test(sender) {
                return nil
            }
        }
        // 账户选择忽略交易号码，去重仍比较真实单号。发送方、本人尾号单独比较。
        body = MessageParser.referencePattern.replace(body, with: "#ref")
        body = MessageParser.recipientID.replace(body, with: "识别代号#")
        let style = whitespace.replace(numbers.replace(body, with: "#"), with: " ").lowercased()
        let fields = [source.rawValue, sender.lowercased(), issuer, name.lowercased(), draft.cardTail ?? "",
                      draft.kind.rawValue, direction.rawValue, draft.status.rawValue, style]
        return SHA256.hex(fields.joined(separator: "\u{1F}"))
    }

    /// 没列候选也不等于只有一张卡。用当前账本重新检查之前选的那家银行或钱包。
    static func usable(_ account: Account, draft: EventDraft, bound: String?, candidates: [String],
                       named: [Account], accounts: [Account]) -> Bool {
        guard !account.archived, !account.deleted, account.isCard || account.cardType == .wallet,
              bound == nil || bound == account.id,
              candidates.allSatisfy({ $0 == account.id }), named.allSatisfy({ $0.id == account.id }) else { return false }
        if let tail = draft.cardTail, !account.matches(tail: tail) { return false }
        let wallet = WalletDirectory.provider(of: account)
        let issuer = draft.bankHint ?? draft.walletHint
        if let issuer, issuer != account.bankID, issuer != wallet,
           BankCatalog.entry(id: issuer)?.name != account.bankName { return false }
        return !accounts.contains { other in
            guard other.id != account.id, !other.archived, !other.deleted else { return false }
            if let wallet, WalletDirectory.provider(of: other) == wallet { return true }
            guard other.isCard || other.cardType == .wallet else { return false }
            return (account.bankID != nil && other.bankID == account.bankID) || other.bankName == account.bankName
        }
    }
}

extension IngestEngine {
    /// 仅用户在待处理选账户并成功确认时调用。合进已有流水时，不改那笔流水原来的来源。
    func learnMessageAccount(item: PendingItem, draft: EventDraft, accountID: String, outcome: CommitOutcome) throws {
        guard Self.messageSources.contains(item.source), Self.accountReasons.contains(item.reason) else { return }
        var key = draft.messageChoiceKey
        // 升级前的待处理还没有摘要，有原文才补算。
        if key == nil, let raw = item.rawText {
            let text = MessageParser.cleaned(raw, source: item.source)
            guard MessageTemplates.firstHit(try TemplateDAO.all(db), in: text) == nil else { return }
            key = MessageAccountChoice.key(text: text, sender: item.sender, source: item.source, draft: draft)
        }
        guard let key else { return }
        try MessageChoiceDAO.pick(db, key: key, accountID: accountID)
        if case let .recorded(id) = outcome { try MessageChoiceDAO.link(db, recordID: id, key: key) }
    }
}
