import Foundation
import BKModel
import BKDatabase

/// 账户匹配：尾号 + 银行 + 快捷指令绑定的账户；没写尾号的通知记到发通知的钱包，或者这家银行唯一的一张卡。冲突时不强行入账。
enum AccountMatcher {
    enum Result: Equatable {
        case matched(Account)
        case ambiguous([Account])
        /// 正文没有尾号，只有绑定账户可作为候选（需要用户确认）
        case boundOnly(Account)
        case none
    }

    static func match(tail: String?, bankHint: String?, walletHint: String? = nil, boundAccountID: String?, accounts: [Account]) -> Result {
        // 现金、电子钱包没有卡号，不参与尾号匹配
        let active = accounts.filter { !$0.archived && $0.isCard }
        let bound = boundAccountID.flatMap { id in active.first { $0.id == id } }
        // 钱包发的、但用户把它加成了卡（Maya 有卡号）：和银行一样按发通知的机构找
        let issuer = bankHint ?? walletHint
        let bankName = BankCatalog.entry(id: issuer)?.name
        func bankCompatible(_ account: Account) -> Bool {
            guard let bankHint, let bankID = account.bankID else { return true }
            return bankID == bankHint || account.bankName == bankName
        }
        guard let tail else {
            // 支付宝、微信支付发的、没写卡号的：是钱包余额的收支。一般只有一个钱包账户，直接记；有小号时让用户选。
            // 写了卡号尾号的是用银行卡付的，按尾号记到卡上（银行自己的通知也会来，按重复合并）
            if let walletHint {
                let wallets = accounts.filter { !$0.archived && WalletDirectory.provider(of: $0) == walletHint }
                if let bound = wallets.first(where: { $0.id == boundAccountID }) { return .matched(bound) }
                switch wallets.count {
                case 0: break
                case 1: return .matched(wallets[0])
                default: return .ambiguous(wallets)
                }
            }
            // 认出了银行：众安的转账通知不写卡号，这家银行只添加了一张卡时就是这张，有几张时让用户选
            let sameBank = active.filter { issuer != nil && ($0.bankID == issuer || $0.bankName == bankName) }
            if sameBank.count == 1 { return .matched(sameBank[0]) }
            if let bound, bankCompatible(bound) { return .boundOnly(bound) }
            return sameBank.isEmpty ? .none : .ambiguous(sameBank)
        }
        let sameTail = active.filter { $0.matches(tail: tail) }
        if let bound, sameTail.contains(bound) { return .matched(bound) }
        let candidates = sameTail.filter(bankCompatible)
        switch candidates.count {
        case 0: return sameTail.isEmpty ? .none : .ambiguous(sameTail)
        case 1: return .matched(candidates[0])
        default: return .ambiguous(candidates)
        }
    }
}

/// 一次入账在数据库事务里的全部步骤。所有函数都在 `Database.write` 的闭包里执行。
struct IngestEngine {
    let db: SQLiteConnection
    let now: Date
    let calendar: Calendar
    let newID: @Sendable () -> String

    // 只在本次账本事务的串行队列里使用。跨越合并、记住的选择等嵌套调用，不保存业务对象。
    private final class PartDecisions {
        var transfer: DiagnosticReason?
        var category: DiagnosticReason?
    }
    private let current = PartDecisions()

    struct IngestMeta {
        var ingestID: String
        var source: SourceKind
        var receivedAt: Date?
        var processedAt: Date
    }

    enum CommitOutcome: Equatable {
        case recorded(String)
        case merged(String)
        case pending(PendingReason, candidates: [String], duplicateOf: String?)

        /// 记上的、或者并进去的那一笔
        var recordID: String? {
            switch self {
            case let .recorded(id), let .merged(id): id
            case .pending: nil
            }
        }
    }

    static let retentionKey = "raw_retention_days"
    static let defaultRetentionDays = 30

    func retentionDays() throws -> Int {
        try SettingsDAO.get(db, Self.retentionKey).flatMap(Int.init) ?? Self.defaultRetentionDays
    }

    // MARK: 入口

    func run(_ request: IngestRequest) throws -> IngestResult {
        // 同一条通知连着交过来几遍时只留一遍，不会认成同一句里的几个金额
        var request = request
        request.text = TextNormalizer.singleCopy(request.text)
        // 交过来的每条输入都识别，不再按「同一条输入」挡掉（2026-11-21）：短信、邮件不再交过来，一笔只有一条 App 通知或者自己截的图；
        // 删掉的流水，同一张截图、同一条通知再交一遍照样记上。指纹带上这条输入的标识，每条都不一样
        let ingestID = newID()
        let fingerprint = SHA256.hex([request.source.rawValue, TextNormalizer.normalize(request.text), ingestID].joined(separator: "\u{1F}"))
        return try process(request, ingestID: ingestID, fingerprint: fingerprint, processedAt: now)
    }

    /// 识别一条输入并入账。`fingerprint` 是 nil 时是重读一条已经保存的输入（`rereadPending`）：不再插入，只更新它的结果，
    /// `processedAt` 是它原来的处理时间
    private func process(_ request: IngestRequest, ingestID: String, fingerprint: String?, processedAt: Date) throws -> IngestResult {
        // 付款页截图（ADR 0021）走自己的解析：认页面、按标签读，不按银行通知的写法
        let screenshot = request.source == .screenshot
            ? ScreenshotParser.parse(request.text, lines: request.lines, referenceDate: request.receivedAt ?? processedAt, calendar: calendar, sender: request.sender) : nil
        var parsed = screenshot?.message ?? MessageParser.parse(MessageContext(
            text: request.text, source: request.source, sender: request.sender, subject: request.subject,
            referenceDate: request.receivedAt ?? processedAt, calendar: calendar
        ))
        // 用户在本机做的模板优先于通用读法：认得出时只用它认出的这一笔（验证码除外）。
        // 用户点过「不记」的写法最先看：认得出就整条不记
        var decisions = IngestDiagnostics()
        var templateHit = false
        // 截图还看用户点截图做的模板（ADR 0028）：按排好的行和段认。截图模板、通知模板都记到模板选的账户
        var templateAccountID: String?
        let templates = parsed.classification != .verificationCode && parsed.classification != .empty ? try TemplateDAO.all(db) : []
        if let skip = MessageTemplates.firstSkip(templates, in: parsed.cleanedText) {
            decisions.template = .skipTemplate
            decisions.templateID = UUID(uuidString: skip.id)
            parsed.classification = .skipped
            parsed.events = []
            parsed.balances = []
        } else if screenshot != nil, let found = ScreenTemplates.firstHit(try ScreenTemplateDAO.all(db), text: request.text, lines: request.lines) {
            parsed.events = [ParsedEvent(draft: ScreenTemplates.draft(found.hit, template: found.template, parsed: parsed), issue: nil)]
            parsed.classification = .transaction
            decisions.template = .screenTemplate
            decisions.templateID = UUID(uuidString: found.template.id)
            templateHit = true
            templateAccountID = found.template.accountID
        } else if let found = MessageTemplates.firstHit(templates, in: parsed.cleanedText) {
            parsed.events = [ParsedEvent(draft: MessageTemplates.draft(found.hit, template: found.template, parsed: parsed, partIndex: 0), issue: nil)]
            parsed.classification = .transaction
            decisions.template = .messageTemplate
            decisions.templateID = UUID(uuidString: found.template.id)
            templateHit = true
            templateAccountID = found.template.accountID
        }
        let accounts = try AccountDAO.all(db)
        // 固定写法认不出尾号时，在正文里找已添加的卡的尾号；再找卡片信息里填的账号、完整卡号
        // 电子钱包发的不找：里面的四位数字（订单号、金额）不是卡号
        // 截图上的数字多半是单号和时间，也不找；截图模板认出的、没点卡号的找：银行 App 的页面写着「您尾号为1234的储蓄账户」，
        // 不找就记到了微信、支付宝钱包里
        let fallbackTail = parsed.walletHint != nil || (screenshot != nil && !templateHit) ? nil
            : Self.knownTail(in: parsed.cleanedText, accounts: accounts) ?? Self.identifierTail(in: parsed.cleanedText, accounts: accounts)

        // 自动化可以对所有短信 / 邮件 / App 通知触发，先筛掉不是动账的：
        // 对得上自己的卡，或者是已添加的钱包发的（以及绑定了账户、用户模板认出的）：往下走正常识别；
        // 对不上时，有非银行的【署名】直接丢；没有署名的，能完整认出交易才留下（被截断的通知可能丢了银行名称，
        // 「你已成功转账 … HKD275.40」这样的仍进待处理，朋友发来的「转我100元」不进）；
        // 银行或钱包发的有金额的留下（可能有卡没添加），没有金额的只留在接收日志里（`logOnly`）。
        // 钱包的其他通知很多，没有金额的照样不保存。
        // 正文提到了已添加账户的银行或钱包（`namedAccounts`），或者金额写得像银行通知（`formalAmount`），也留下：宁可让用户看一眼，不悄悄丢掉
        let ownCard = accounts.filter { !$0.archived && $0.isCard }
        let ownAccount = templateHit || request.boundAccountID != nil || fallbackTail != nil
            || parsed.cardTails.contains { tail in ownCard.contains { $0.matches(tail: tail) } }
            || accounts.contains { !$0.archived && parsed.walletHint != nil && WalletDirectory.provider(of: $0) == parsed.walletHint }
        let named = parsed.hasAmount ? Self.namedAccounts(in: parsed.cleanedText, accounts: accounts) : []
        var classification = parsed.classification
        if screenshot != nil {
            // 用户自己交的截图：认不出是付款页的不记（解析时已经判断），不按银行通知的规则筛
            if classification == .empty { classification = .noFinancialContent }
        } else if !ownAccount, parsed.nonBankSignature {
            classification = .noFinancialContent
        } else if !ownAccount, [MessageClassification.transaction, .unrecognized, .marketing].contains(classification),
                  parsed.bankHint == nil, !parsed.bankSignature, parsed.walletHint == nil || parsed.events.isEmpty,
                  named.isEmpty, !Lexicon.bankish.test(parsed.cleanedText), !parsed.events.contains(where: { Self.credible($0, nameAndAmountOnly: parsed.nameAndAmountOnly) }) {
            classification = .noFinancialContent
        }
        // 先保留用户的模板选择。收益页不能回退到普通付款解析，否则可能把总资产当成交易额。
        var interest: InterestPage?
        if screenshot != nil, decisions.template == nil {
            if let lines = request.lines {
                interest = InterestPage.read(lines)
            } else if request.text.filter({ !$0.isWhitespace }).contains("累计收益") {
                interest = .unreadable
            }
            if let interest {
                if case .value = interest, request.activeCapture {
                    classification = .balanceSnapshot
                } else {
                    classification = .noFinancialContent
                }
            }
        }
        let logOnly = screenshot == nil && !ownAccount && !parsed.hasAmount
        // 不是动账通知的不保存，也不写接收日志：普通短信、邮件不会留在 App 里
        if classification == .noFinancialContent {
            // 重读时才发现不是动账通知：以前保存的正文清掉
            if fingerprint == nil { try IngestDAO.discard(db, id: ingestID, classification: classification, detail: classification.displayName, parserVersion: MessageParser.version) }
            return IngestResult(ingestID: nil, outcome: .filtered, classification: classification, recordedCount: 0, mergedCount: 0, pendingCount: 0, summary: classification.displayName)
        }

        let retention = try retentionDays()
        // 验证码和空输入不保存正文；其余按保留期限保存，便于核对和处理待处理项
        let storeRaw = classification != .verificationCode && classification != .empty
        let rawText = storeRaw ? String(request.text.prefix(20_000)) : nil
        // 截图上每段字的位置跟原文一起存（截图计划 R03）
        let rawLayout = storeRaw && screenshot != nil ? ScreenLines.encode(request.lines) : nil
        let purgeAfter = storeRaw ? now.addingTimeInterval(Double(retention) * 86_400) : nil
        if let fingerprint {
            try IngestDAO.insert(
                db, id: ingestID, fingerprint: fingerprint, request: request, processedAt: processedAt, rawText: rawText, rawLayout: rawLayout,
                rawPurgeAfter: purgeAfter, classification: classification, outcome: .filtered, detail: "", parserVersion: MessageParser.version
            )
        } else {
            try IngestDAO.setParserVersion(db, id: ingestID, MessageParser.version, clearRaw: !storeRaw)
        }
        let meta = IngestMeta(ingestID: ingestID, source: request.source, receivedAt: request.receivedAt, processedAt: processedAt)

        var recorded = 0, merged = 0, pending = 0
        var items: [IngestItem] = []
        // 这张截图是哪一种页面（截图计划 R01）：进了待处理时看用户选过没有。模板认出的不算，按存下的位置算，和以后重读的一样
        let screenKind = screenshot.flatMap { reading -> ScreenKind? in
            guard !templateHit else { return nil }
            return ScreenKind.of(text: request.text, lines: ScreenLines.decode(rawLayout) ?? request.lines, reading: reading, sender: request.sender)
        }
        // 银行 App 的换汇页：两笔都记到同时有这两个币种的账户，记完配成一对（同卡换汇）。
        // 几个账户都有时，这种页面用户选过、记住了，两笔都记到那个账户（截图计划 R05）
        var exchangeRoute = screenshot?.exchange == true && !templateHit ? Self.exchangeRoute(parsed.events.map(\.draft), accounts: accounts) : nil
        if let route = exchangeRoute, route.pending != nil, let screenKind, let id = try remembered(screenKind, .account), route.candidates.contains(id),
           let account = accounts.first(where: { $0.id == id && !$0.archived && !$0.deleted }) {
            exchangeRoute = ScreenshotRoute(account: account, assumed: false, pending: nil, candidates: [])
        }
        // 模板选了记到哪个账户（账户删了、停用了就照常找）
        let templateRoute = templateAccountID.flatMap { id in accounts.first { $0.id == id && !$0.archived } }
            .map { ScreenshotRoute(account: $0, assumed: false, pending: nil, candidates: []) }
        var exchangeIDs: [String] = []
        if case let .value(product, total) = interest {
            if let item = try receiveInterest(product, total: total, meta: meta, accounts: accounts) {
                classification = .transaction
                items.append(item)
                decisions.parts.append(DiagnosticPart(item.result))
                if item.result == .recorded { recorded = 1 } else { pending = 1 }
            }
        } else if classification == .transaction {
            for event in parsed.events {
                current.transfer = nil
                current.category = nil
                var draft = event.draft
                if draft.cardTail == nil, templateRoute == nil { draft.cardTail = fallbackTail }
                // 同时写了账号和卡号（「Account XX01 Card XX02」），用户加的可能是其中任何一个
                if let tail = draft.cardTail, !ownCard.contains(where: { $0.matches(tail: tail) }),
                   let other = parsed.cardTails.first(where: { tail in ownCard.contains { $0.matches(tail: tail) } }) {
                    draft.cardTail = other
                }
                var outcome: CommitOutcome
                let route = templateRoute ?? exchangeRoute ?? screenshot.map { screenshotRoute(draft, reading: $0, accounts: accounts) }
                if let issue = event.issue {
                    let candidates = route?.candidates ?? candidateIDs(for: draft, request: request, accounts: accounts)
                    outcome = .pending(issue, candidates: candidates, duplicateOf: nil)
                } else if let route, let reason = route.pending {
                    outcome = .pending(reason, candidates: route.candidates, duplicateOf: nil)
                } else {
                    let exchangeKey = exchangeRoute == nil ? nil : route?.account.flatMap { Self.exchangeKey($0.id, draft) }
                    var forced = route?.account
                    var walletPending: CommitOutcome?
                    if route == nil, parsed.nameAndAmountOnly, draft.cardTail == nil, draft.walletHint == nil {
                        (forced, walletPending) = try walletCard(draft, cards: named.filter(\.isCard), boundAccountID: request.boundAccountID, meta: meta)
                    }
                    outcome = try walletPending ?? commit(
                        draft, meta: meta, boundAccountID: request.boundAccountID, accounts: accounts, forcedAccount: forced, duplicateCheck: true,
                        forcedDedupeKey: exchangeKey, assumedAccount: route?.assumed ?? false
                    )
                }
                if let screenKind, exchangeRoute == nil, case .pending = outcome {
                    outcome = try rememberedChoice(outcome, draft: draft, kind: screenKind, route: route, meta: meta, accounts: accounts)
                }
                if !templateHit, screenshot == nil, event.issue == nil,
                   case let .pending(reason, candidates, _) = outcome, Self.accountReasons.contains(reason),
                   let key = MessageAccountChoice.key(text: parsed.cleanedText, sender: request.sender, source: request.source, draft: draft) {
                    draft.messageChoiceKey = key
                    // 重读旧待处理只保留摘要，不用新学的选择批量入账。
                    if fingerprint != nil, let id = try MessageChoiceDAO.account(db, key: key),
                       let account = accounts.first(where: { $0.id == id }),
                       MessageAccountChoice.usable(account, draft: draft, bound: request.boundAccountID,
                                                   candidates: candidates, named: named, accounts: accounts) {
                        outcome = try commit(draft, meta: meta, boundAccountID: nil, accounts: accounts,
                                             forcedAccount: account, duplicateCheck: true)
                        if case let .recorded(id) = outcome {
                            try MessageChoiceDAO.link(db, recordID: id, key: key)
                        }
                    }
                }
                switch outcome {
                case let .recorded(recordID):
                    recorded += 1
                    if exchangeRoute != nil { exchangeIDs.append(recordID) }
                    items.append(try item(recordID: recordID, draft: draft, result: .recorded, accounts: accounts))
                case let .merged(recordID):
                    merged += 1
                    if exchangeRoute != nil { exchangeIDs.append(recordID) }
                    items.append(try item(recordID: recordID, draft: draft, result: .merged, accounts: accounts))
                case let .pending(reason, candidates, duplicateOf):
                    // 没有卡号和署名、只是正文提到账户名称：证据不够直接入账，把它列成候选
                    let candidates = candidates.isEmpty ? named.map(\.id) : candidates
                    try PendingDAO.insert(db, id: newID(), ingestID: ingestID, partIndex: draft.partIndex, reason: reason, draft: draft, candidates: candidates, duplicateOf: duplicateOf, now: now)
                    pending += 1
                    items.append(Self.pendingItem(draft, reason: reason, screenshot: screenshot != nil && exchangeRoute == nil))
                }
                if let item = items.last {
                    decisions.parts.append(DiagnosticPart(item.result, transfer: current.transfer, category: current.category))
                }
                // 微信账单详情写着这笔已经退了多少：付款记好了，再记退款
                if !templateHit, let refunded = screenshot?.refunded, let origin = outcome.recordID {
                    current.transfer = nil
                    current.category = nil
                    if let id = try recordPageRefund(refunded, of: origin, meta: meta) {
                        recorded += 1
                        let refund = try item(recordID: id, draft: draft, result: .recorded, accounts: accounts)
                        items.append(refund)
                        decisions.parts.append(DiagnosticPart(refund.result, transfer: nil, category: current.category))
                    }
                }
            }
            if exchangeIDs.count == 2, exchangeIDs[0] != exchangeIDs[1], try pairExchange(exchangeIDs) {
                for index in items.indices where items[index].recordID.map(exchangeIDs.contains) == true {
                    decisions.parts[index].transfer = .paired
                    decisions.parts[index].category = .notNeeded
                }
            }
        } else if classification == .unrecognized, !logOnly {
            try PendingDAO.insert(db, id: newID(), ingestID: ingestID, partIndex: 0, reason: .unrecognized, draft: nil, candidates: request.boundAccountID.map { [$0] } ?? [], duplicateOf: nil, now: now)
            pending += 1
            decisions.parts.append(DiagnosticPart(.pending(.unrecognized)))
            items.append(IngestItem(cardTail: nil, kind: nil, status: nil, amountMinor: nil, currency: nil, amountText: nil, result: .pending(.unrecognized)))
        }

        // 只有余额、没有交易：不入账，也不保存余额（卡片余额只从初始余额推算）；能对上卡时记为这张卡收到过自动输入
        for balance in parsed.balances {
            guard case let .matched(account) = AccountMatcher.match(
                tail: balance.cardTail, bankHint: parsed.bankHint, walletHint: parsed.walletHint, boundAccountID: request.boundAccountID, accounts: accounts
            ) else { continue }
            try AccountDAO.noteSuccess(db, id: account.id, at: now, source: request.source)
        }

        let outcome: IngestOutcome
        if pending > 0 { outcome = .pending }
        else if recorded > 0 { outcome = .recorded }
        else if merged > 0 { outcome = .mergedDuplicate }
        else { outcome = .filtered }

        var parts: [String] = []
        if recorded > 0 { parts.append("入账 \(recorded) 笔") }
        if merged > 0 { parts.append("与已有流水合并 \(merged) 笔") }
        if pending > 0 { parts.append("待处理 \(pending) 条") }
        let interestWithoutEntry = interest != nil && items.isEmpty
        if parts.isEmpty { parts.append(interestWithoutEntry ? "累计收益未新增流水" : classification.displayName) }
        let summary = parts.joined(separator: "，")
        // 待处理项的正文要保留到处理完；其余按保留期限清理
        try IngestDAO.updateResult(db, id: ingestID, classification: classification, outcome: outcome, detail: summary, rawPurgeAfter: purgeAfter)
        var result = IngestResult(ingestID: ingestID, outcome: outcome, classification: classification, recordedCount: recorded, mergedCount: merged, pendingCount: pending, summary: summary, items: items)
        result.interestWithoutEntry = interestWithoutEntry
        result.diagnostics = decisions
        return result
    }

    /// Apple 钱包的交易通知（卡的名称一行、金额一行，R05）：卡的名称是发卡行，记成这家银行的卡的支出。
    /// 快捷指令绑定了其中一张卡、或者只有一张，就是它；有几张时找已经记了同一笔订单的那张（R01），找不到问用户是哪张卡。
    /// 名称里没有自己的银行（Apple 账户、公交卡）：照原来的处理
    func walletCard(_ draft: EventDraft, cards: [Account], boundAccountID: String?, meta: IngestMeta) throws -> (Account?, CommitOutcome?) {
        if let bound = cards.first(where: { $0.id == boundAccountID }) { return (bound, nil) }
        guard cards.count > 1 else { return (cards.first, nil) }
        let hits = try cards.filter { card in
            guard case let .record(record) = try build(draft, meta: meta, account: card) else { return false }
            return try !orderMatches(record, holdTime: draft.holdTime).isEmpty
        }
        if hits.count == 1 { return (hits[0], nil) }
        return (nil, .pending(.ambiguousAccount, candidates: cards.map(\.id), duplicateOf: nil))
    }

    /// 已入账 / 已合并的一笔：用流水本身的金额、币种和账户尾号
    private func item(recordID: String, draft: EventDraft, result: IngestItem.Result, accounts: [Account]) throws -> IngestItem {
        guard let record = try RecordDAO.find(db, id: recordID) else {
            return Self.pendingItem(draft, result: result)
        }
        let account = accounts.first { $0.id == record.accountID }
        // 支出换成账户的另一个币种扣：通知里写明扣了多少；账户有这个币种还换了，是这个币种的余额不够
        var charge: RecordCharge?
        var insufficient = false
        if let account, record.direction == .outflow, let charged = record.chargedCurrency(in: account.currencies), charged != record.currency {
            charge = try ChargeCalculator(db: db, calendar: calendar).charge(record, to: charged)
            insufficient = account.currencies.contains(record.currency)
        }
        return IngestItem(
            cardTail: account?.last4 ?? draft.cardTail, kind: record.kind, status: record.status, amountMinor: record.amountMinor,
            currency: record.currency, amountText: nil, result: result, recordID: record.id, charge: charge, insufficientBalance: insufficient,
            accountTitle: account.flatMap { $0.isCard ? nil : $0.displayTitle }, counterparty: record.counterparty
        )
    }

    /// 没有入账的一笔：只有通知里写的尾号和金额原文
    static func pendingItem(_ draft: EventDraft, reason: PendingReason, screenshot: Bool = false) -> IngestItem {
        pendingItem(draft, result: .pending(reason), screenshot: screenshot)
    }

    private static func pendingItem(_ draft: EventDraft, result: IngestItem.Result, screenshot: Bool = false) -> IngestItem {
        let candidates = draft.amount.currencyCandidates
        let currency = draft.amount.preferredCurrency ?? (candidates.count == 1 ? candidates[0] : nil)
        // 钱包的收支没写卡号：通知写钱包的名称。截图没写卡、又认不出是哪个 App：不是卡，是微信或支付宝
        var wallet = draft.cardTail == nil ? WalletDirectory.profile(id: draft.walletHint)?.name : nil
        if screenshot, wallet == nil, draft.cardTail == nil, draft.bankHint == nil { wallet = "微信或支付宝" }
        return IngestItem(
            cardTail: draft.cardTail, kind: draft.kind, status: draft.status, amountMinor: nil, currency: currency, amountText: draft.amount.digits, result: result,
            accountTitle: wallet, counterparty: draft.counterparty
        )
    }

    /// 正文里没认出尾号时，找已添加的卡的尾号：作为单独的 4 位数字出现、并且只有一张卡的尾号出现时，就是这张卡。
    /// 各家银行、各种语言写尾号的方式不同（「結尾號碼1234」「a/c XX1234」），这样不依赖固定写法。
    /// 排除明显不是尾号的位置：更长数字的一部分、日期（2026年、16/03/2026）、金额（CNY1234、1234元、1234.00）、
    /// 引号里的转账对象（`转出至"100*0001"` 不是自己的卡）。
    static func knownTail(in text: String, accounts: [Account]) -> String? {
        let withoutRecipient = MessageParser.recipientID.replace(text, with: " ")
        let text = MessageParser.quoted.replace(MessageParser.maskedPhone.replace(withoutRecipient, with: " "), with: " ")
        let tails = Set(accounts.filter { !$0.archived && $0.isCard }.map(\.last4)).filter { $0.count == 4 && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }
        var found = tails.filter { tail in
            text.range(of: "(?<![0-9/.:$¥€£A-WYZa-wyz-])\(tail)(?![0-9年月日元圆号]|[.,][0-9])", options: .regularExpression) != nil
        }
        // 出现多个时，像年份的（「24 Oct 2026」）不算
        if found.count > 1 { found = found.filter { !(1990...2099).contains(Int($0) ?? 0) } }
        return found.count == 1 ? found.first : nil
    }

    /// 正文提到了哪些已添加账户的银行或钱包。认的是用户添加的账户，所以不限于名录里的机构。
    /// 英文按整个单词比较，不到 4 个字母的简称（ZA、ABC）和不到 3 个字的中文（平安）太容易撞上普通文字，不算
    static func namedAccounts(in text: String, accounts: [Account]) -> [Account] {
        accounts.filter { account in
            guard !account.archived, account.isCard || account.cardType == .wallet else { return false }
            let entry = BankCatalog.entry(id: account.bankID)
            let names = [account.bankName, entry?.localName].compactMap { $0 } + (entry?.aliases ?? [])
            return names.contains { name in
                let ascii = name.allSatisfy(\.isASCII)
                guard name.count >= (ascii ? 4 : 3) else { return false }
                let pattern = NSRegularExpression.escapedPattern(for: name)
                return text.range(of: ascii ? "(?<![A-Za-z0-9])\(pattern)(?![A-Za-z0-9])" : pattern, options: [.regularExpression, .caseInsensitive]) != nil
            }
        }
    }

    /// 写了明确的币种和两位小数（`PHP 200.00`）：银行和钱包的写法，朋友发的「转我100元」不是这样
    static func formalAmount(_ amount: AmountText) -> Bool {
        amount.currencyCandidates.count == 1 && amount.digits.range(of: #"[.,]\d{2}$"#, options: .regularExpression) != nil
    }

    /// 没有署名、对不上账户的通知里，这一笔够不够算动账通知。完整认出交易的算，但金额要像金额：
    /// 没写币种、也没有小数的一个整数不算（聊天里的「扣了你3次」「补缴1-9月」）；
    /// 只有名称和金额的（Apple 钱包的通知），币种要写得明确（「JP¥」「CN¥」，只写「¥」「$」的不算）
    static func credible(_ event: ParsedEvent, nameAndAmountOnly: Bool) -> Bool {
        let amount = event.draft.amount
        if formalAmount(amount) { return true }
        guard event.issue == nil else { return false }
        if nameAndAmountOnly { return amount.currencyCandidates.count == 1 }
        return !amount.currencyCandidates.isEmpty || amount.digits.range(of: #"[.,]\d{1,3}$"#, options: .regularExpression) != nil
    }

    /// 通知里写的是账号（户口号码）或完整卡号时，和卡片信息里填写的号码比较。
    /// 通知里的号码常被打码（`100-200XXX-300`）：两边的 X、*、• 都当作任意一位数字。
    /// 只有一张卡对得上时返回它的尾号。
    static func identifierTail(in text: String, accounts: [Account]) -> String? {
        let tokens = numberTokens(in: MessageParser.recipientID.replace(text, with: " "))
        guard !tokens.isEmpty else { return nil }
        let matched = accounts.filter { account in
            guard !account.archived, account.isCard else { return false }
            let ids = [account.accountNumber, account.cardNumber].compactMap { $0 }.map(Account.numberPattern)
            return ids.contains { id in tokens.contains { maskedMatch($0, id) } }
        }
        return matched.count == 1 ? matched[0].last4 : nil
    }

    private static let numberToken = Rx(#"[0-9Xx*•](?:[0-9Xx*•]|-(?=[0-9Xx*•]))+"#)

    /// 正文里像号码的片段（数字、打码位、短横线），整理成只有数字和 X；至少 6 位、其中至少 3 位数字
    static func numberTokens(in text: String) -> [String] {
        let ns = NSString(string: text)
        return numberToken.matches(ns)
            .map { Account.numberPattern(ns.substring(with: $0.range)) }
            .filter { $0.count >= 6 && $0.filter(\.isNumber).count >= 3 }
    }

    /// 等长时逐位比较；通知里的号码更短且以打码位开头时（`XXXX300`）和完整号码的末尾比较
    static func maskedMatch(_ token: String, _ id: String) -> Bool {
        let t = Array(token), full = Array(id)
        let aligned: ArraySlice<Character>
        if t.count == full.count {
            aligned = full[...]
        } else if t.count < full.count, t.first == "X" {
            aligned = full.suffix(t.count)
        } else {
            return false
        }
        // 写明类型、拆开写：旧版本的编译器推断「"X"」是什么类型太慢，报「表达式太复杂」
        let mask: Character = "X"
        for (a, b) in zip(t, aligned) where a != b && a != mask && b != mask {
            return false
        }
        return true
    }

    /// 读法更新后（`MessageParser.version`），还没处理的待处理项按新读法重读一遍：能入账的入账，不是动账通知的不再保存，
    /// 其余换成新读出来的待处理（金额、币种、方向按新读法）。只重读整条通知都还没处理的：已经有流水入账、
    /// 或者用户记入、忽略过其中一条的不动。截图不重读。返回重读的通知条数
    func rereadPending() throws -> Int {
        var count = 0
        for entry in try IngestDAO.staleWithOpenPending(db, below: MessageParser.version) {
            guard let raw = entry.rawText else { continue }
            let created = try PendingDAO.firstCreatedAt(db, ingestID: entry.id)
            try PendingDAO.deleteAll(db, ingestID: entry.id)
            // 截图带上入账时存的位置：和第一次一样按版面读
            _ = try process(
                IngestRequest(
                    text: raw, source: entry.source, sender: entry.sender, subject: entry.subject, receivedAt: entry.receivedAt, boundAccountID: entry.boundAccountID,
                    lines: entry.source == .screenshot ? try screenLines(entry.id) : nil
                ),
                ingestID: entry.id, fingerprint: nil, processedAt: entry.processedAt
            )
            // 仍然待处理的留在列表里原来的位置
            if let created { try PendingDAO.setCreatedAt(db, ingestID: entry.id, created) }
            count += 1
        }
        return count
    }

    /// 刚保存的模板用于还没处理的待处理项：认得出的通知按模板重新入账，或者换成新的待处理原因（例如还要选卡）；
    /// 这条通知原来的待处理项关闭。已经有流水入账的通知不动，避免重复记账。返回重新识别的通知条数。
    func reapply(_ template: MessageTemplate) throws -> Int {
        let accounts = try AccountDAO.all(db)
        let forced = template.accountID.flatMap { id in accounts.first { $0.id == id && !$0.archived } }
        var count = 0
        for (ingestID, items) in Dictionary(grouping: try PendingDAO.open(db), by: \.ingestID) {
            guard let first = items.first, let raw = first.rawText, try !PendingDAO.ingestHasRecords(db, ingestID: ingestID),
                  let meta = try IngestDAO.meta(db, id: ingestID) else { continue }
            let parsed = MessageParser.parse(MessageContext(
                text: raw, source: meta.source, sender: meta.sender, subject: nil,
                referenceDate: meta.receivedAt ?? meta.processedAt, calendar: calendar
            ))
            guard let hit = MessageTemplates.match(template, in: parsed.cleanedText) else { continue }
            var draft = MessageTemplates.draft(hit, template: template, parsed: parsed, partIndex: try PendingDAO.nextPartIndex(db, ingestID: ingestID))
            if draft.cardTail == nil, draft.walletHint == nil, forced == nil {
                draft.cardTail = Self.knownTail(in: parsed.cleanedText, accounts: accounts) ?? Self.identifierTail(in: parsed.cleanedText, accounts: accounts)
            }
            for item in items { _ = try PendingDAO.resolve(db, id: item.id, status: .ignored, at: now) }
            let outcome = try commit(
                draft, meta: IngestMeta(ingestID: ingestID, source: meta.source, receivedAt: meta.receivedAt, processedAt: meta.processedAt),
                boundAccountID: nil, accounts: accounts, forcedAccount: forced, duplicateCheck: true
            )
            if case let .pending(reason, candidates, duplicateOf) = outcome {
                try PendingDAO.insert(db, id: newID(), ingestID: ingestID, partIndex: draft.partIndex, reason: reason, draft: draft, candidates: candidates, duplicateOf: duplicateOf, now: now)
            }
            count += 1
        }
        return count
    }

    /// 刚保存的截图模板用于还没处理的截图待处理项，和 `reapply(_: MessageTemplate)` 一样。返回重新识别的截图张数
    func reapply(_ template: ScreenTemplate) throws -> Int {
        let accounts = try AccountDAO.all(db)
        let forced = template.accountID.flatMap { id in accounts.first { $0.id == id && !$0.archived } }
        var count = 0
        for (ingestID, items) in Dictionary(grouping: try PendingDAO.open(db), by: \.ingestID) {
            guard let first = items.first, first.source == .screenshot, let raw = first.rawText,
                  try !PendingDAO.ingestHasRecords(db, ingestID: ingestID), let meta = try IngestDAO.meta(db, id: ingestID) else { continue }
            let lines = try screenLines(ingestID)
            guard let hit = ScreenTemplates.match(template, text: raw, lines: lines) else { continue }
            let reading = ScreenshotParser.parse(
                raw, lines: lines, referenceDate: meta.receivedAt ?? meta.processedAt, calendar: calendar, sender: meta.sender
            )
            var draft = ScreenTemplates.draft(hit, template: template, parsed: reading.message)
            draft.partIndex = try PendingDAO.nextPartIndex(db, ingestID: ingestID)
            // 没点卡号：页面上写着已添加的卡的尾号就是它（和 `process` 一样）
            if draft.cardTail == nil, draft.walletHint == nil, forced == nil {
                let text = reading.message.cleanedText
                draft.cardTail = Self.knownTail(in: text, accounts: accounts) ?? Self.identifierTail(in: text, accounts: accounts)
            }
            for item in items { _ = try PendingDAO.resolve(db, id: item.id, status: .ignored, at: now) }
            let route = forced.map { ScreenshotRoute(account: $0, assumed: false, pending: nil, candidates: []) }
                ?? screenshotRoute(draft, reading: reading, accounts: accounts)
            let outcome: CommitOutcome
            if let reason = route.pending {
                outcome = .pending(reason, candidates: route.candidates, duplicateOf: nil)
            } else {
                outcome = try commit(
                    draft, meta: IngestMeta(ingestID: ingestID, source: meta.source, receivedAt: meta.receivedAt, processedAt: meta.processedAt),
                    boundAccountID: nil, accounts: accounts, forcedAccount: route.account, duplicateCheck: true, assumedAccount: route.assumed
                )
            }
            if case let .pending(reason, candidates, duplicateOf) = outcome {
                try PendingDAO.insert(db, id: newID(), ingestID: ingestID, partIndex: draft.partIndex, reason: reason, draft: draft, candidates: candidates, duplicateOf: duplicateOf, now: now)
            }
            count += 1
        }
        return count
    }

    func candidateIDs(for draft: EventDraft, request: IngestRequest, accounts: [Account]) -> [String] {
        switch AccountMatcher.match(tail: draft.cardTail, bankHint: draft.bankHint, walletHint: draft.walletHint, boundAccountID: request.boundAccountID, accounts: accounts) {
        case let .matched(a): [a.id]
        case let .ambiguous(list): list.map(\.id)
        case let .boundOnly(a): [a.id]
        case .none: []
        }
    }

    // MARK: 草稿 → 记录

    /// 通知没写币种、或只写了「元」这类含糊写法时记为账户主币种；
    /// 否则优先取账户持有的币种（多币种账户里「¥」「$」等写法据此区分）。
    func resolveCurrency(_ amount: AmountText, account: Account) -> CurrencyCode? {
        let candidates = amount.currencyCandidates
        if candidates.isEmpty || candidates.contains(account.currency) { return account.currency }
        let held = account.currencies
        if let preferred = amount.preferredCurrency, candidates.contains(preferred), held.contains(preferred) { return preferred }
        if let match = held.first(where: candidates.contains) { return match }
        if candidates.count == 1 { return candidates[0] }
        return amount.preferredCurrency
    }

    /// 把一份完整草稿写成记录；需要用户介入时返回 `.pending`，不写记录。
    /// `assumedAccount`：截图没写用什么付的，账户是猜的钱包（ADR 0021）。
    /// `sameOrderCheck`：消息照 R01 找同一笔订单的别的消息（默认跟 `duplicateCheck`；待处理里选了账户的也找）
    func commit(
        _ draft: EventDraft, meta: IngestMeta, boundAccountID: String?, accounts: [Account], forcedAccount: Account?, duplicateCheck: Bool,
        forcedDedupeKey: String? = nil, assumedAccount: Bool = false, sameOrderCheck: Bool? = nil
    ) throws -> CommitOutcome {
        let account: Account
        if let forcedAccount {
            account = forcedAccount
        } else {
            switch AccountMatcher.match(tail: draft.cardTail, bankHint: draft.bankHint, walletHint: draft.walletHint, boundAccountID: boundAccountID, accounts: accounts) {
            case let .matched(a): account = a
            case let .ambiguous(list): return .pending(.ambiguousAccount, candidates: list.map(\.id), duplicateOf: nil)
            case let .boundOnly(a): return .pending(.missingCardTail, candidates: [a.id], duplicateOf: nil)
            case .none: return .pending(draft.cardTail == nil ? .missingCardTail : .noMatchingAccount, candidates: [], duplicateOf: nil)
            }
        }
        let record: LedgerRecord
        switch try build(draft, meta: meta, account: account) {
        case let .pending(outcome): return outcome
        case let .record(built): record = built
        }

        let message = Self.messageSources.contains(record.source)
        let baseKey = forcedDedupeKey ?? dedupeKey(record)
        var key = baseKey
        var slot = 1
        while let existingID = try RecordDAO.idForDedupeKey(db, key), let existing = try RecordDAO.find(db, id: existingID) {
            // 这笔已经收过同一种写法的这条：是同一分钟又付了一样多的一笔（用户 12-17），看下一笔，都收过就新记一笔
            if try sameStyle(of: record, in: existing) {
                slot += 1
                key = baseKey + "|#\(slot)"
                continue
            }
            // 截图和别的来源（或者同一笔截了两次）：单号相同、时间到分钟相同，是同一笔
            if meta.source == .screenshot || existing.source == .screenshot {
                return try mergeScreenshot(record, into: existing, meta: meta, assumedAccount: assumedAccount)
            }
            // 两条消息：单号、到秒的时间或者余额一样，是同一笔；只到分钟一样的，还要商户对得上（R01），对不上是同一分钟的另一笔
            if message, Self.messageSources.contains(existing.source) {
                if try Self.strong(record) || sameOrder(record, existing, holdTime: draft.holdTime) {
                    return try joinOrder(record, into: existing, others: [], dedupeKey: nil, holdTime: draft.holdTime, meta: meta)
                }
                slot += 1
                key = baseKey + "|#\(slot)"
                continue
            }
            if existing.source != meta.source || !duplicateCheck {
                try RecordDAO.addEvidence(db, recordID: existingID, ingestID: meta.ingestID, source: meta.source, at: now)
                try AccountDAO.noteSuccess(db, id: account.id, at: now, source: meta.source)
                return .merged(existingID)
            }
            // 同一来源、内容不同但特征一致：可能是两笔真实交易，交给用户判断
            return .pending(.possibleDuplicate, candidates: [account.id], duplicateOf: existingID)
        }
        if duplicateCheck, account.isCard, record.isInterestScreenshot, record.transactionTime?.hasDate == true,
           let outcome = try matchInterestScreenshots(record, meta: meta) {
            return outcome
        }
        if duplicateCheck, let twin = try screenshotTwin(of: record, accounts: accounts, assumedAccount: assumedAccount) {
            return try mergeScreenshot(record, into: twin, meta: meta, assumedAccount: assumedAccount)
        }
        // 同一笔订单从别的渠道来过（钱包通知、短信、银行推送）：合成一笔，补上缺的，写了冻结的改成冻结（R01、R02）
        if message, sameOrderCheck ?? duplicateCheck {
            let matches = try orderMatches(record, holdTime: draft.holdTime)
            if let twin = matches.first {
                return try joinOrder(record, into: twin, others: Array(matches.dropFirst()), dedupeKey: key, holdTime: draft.holdTime, meta: meta)
            }
        }
        if duplicateCheck, let similar = try possibleDuplicate(of: record) {
            return .pending(.possibleDuplicate, candidates: [account.id], duplicateOf: similar.id)
        }
        guard try RecordDAO.insertIfAbsent(db, record, dedupeKey: key, now: now) else {
            // 事务内不会发生；保守处理为合并
            let existingID = try RecordDAO.idForDedupeKey(db, key) ?? record.id
            try RecordDAO.addEvidence(db, recordID: existingID, ingestID: meta.ingestID, source: meta.source, at: now)
            return .merged(existingID)
        }
        try RecordDAO.addEvidence(db, recordID: record.id, ingestID: meta.ingestID, source: meta.source, at: now)
        try AccountDAO.noteSuccess(db, id: account.id, at: now, source: meta.source)
        try linkTransfer(record, counterpartyTail: draft.counterpartyTail, accounts: accounts)
        try linkRefund(record)
        try closeHold(of: record, holdTime: draft.holdTime)
        try closeHoldByAmount(record, holdTime: draft.holdTime)
        current.category = try Categorizer(db: db, calendar: calendar).categorize(recordID: record.id)
        return .recorded(record.id)
    }

    enum Built {
        case record(LedgerRecord)
        case pending(CommitOutcome)
    }

    /// 草稿记到这个账户时的样子（还没写进数据库）：币种、金额、手续费、余额、方向、从哪个币种扣
    func build(_ draft: EventDraft, meta: IngestMeta, account: Account) throws -> Built {
        guard let currency = resolveCurrency(draft.amount, account: account) else {
            return .pending(.pending(.unknownCurrency, candidates: [account.id], duplicateOf: nil))
        }
        let exponent = currency.minorUnitExponent
        guard case var .success(amountMinor) = AmountParser.minorUnits(draft.amount.digits, exponent: exponent) else {
            return .pending(.pending(.ambiguousAmount, candidates: [account.id], duplicateOf: nil))
        }
        var includedFeeMinor: Int64?
        if let fee = draft.includedFee {
            guard case let .success(feeMinor) = AmountParser.minorUnits(fee.digits, exponent: exponent), feeMinor < amountMinor else {
                return .pending(.pending(.ambiguousAmount, candidates: [account.id], duplicateOf: nil))
            }
            includedFeeMinor = feeMinor
            amountMinor -= feeMinor
        }
        var balanceMinor: Int64?
        if let balance = draft.balanceAfter, resolveCurrency(balance, account: account) == currency,
           case let .success(value) = AmountParser.minorUnits(balance.digits, exponent: exponent) {
            balanceMinor = value
        }
        let direction: FlowDirection
        if let explicit = draft.direction {
            direction = explicit
        } else if draft.kind == .repayment {
            direction = account.cardType == .credit ? .inflow : .outflow
        } else {
            return .pending(.pending(.uncertainKind, candidates: [account.id], duplicateOf: nil))
        }

        // 截图上写了交易时间：按它排在那一天，不按截图的时间
        let receivedAt = meta.source == .screenshot ? (screenshotDate(draft.transactionTime) ?? meta.receivedAt) : meta.receivedAt
        var record = LedgerRecord(
            id: newID(), accountID: account.id, amountMinor: amountMinor, currency: currency, direction: direction,
            kind: draft.kind, status: draft.status, counterparty: draft.counterparty, transactionTime: draft.transactionTime,
            receivedAt: receivedAt, processedAt: meta.processedAt, source: meta.source, ingestID: meta.ingestID,
            partIndex: draft.partIndex, bankReference: draft.bankReference, balanceAfterMinor: balanceMinor,
            includedFeeMinor: includedFeeMinor, note: "", transferGroupID: nil, relatedRecordID: nil, transferParty: draft.transferParty
        )
        // 从账户的哪个币种扣（ADR 0018）：账户没有这笔的币种、通知写明了扣的是账户的哪个币种多少（「JPY1000.00（人民币48.00）」）时用它
        // （账户有这个币种时，括号里多半只是折合多少）；
        // 多币种账户这个币种的余额不够这笔消费时，整笔换成主币种扣，按汇率估算（恒生就是这样）；
        // 其余记在这笔自己的币种，账户没有这个币种时按主币种估算（`chargedCurrency(in:)`）
        if let written = draft.settlement, !account.currencies.contains(currency), let writtenCurrency = resolveCurrency(written, account: account),
           account.currencies.contains(writtenCurrency),
           case let .success(minor) = AmountParser.minorUnits(written.digits, exponent: writtenCurrency.minorUnitExponent), minor > 0 {
            record.chargeCurrency = writtenCurrency
            record.settlementMinor = minor
        } else if draft.holdTime == nil, try lacksBalance(record, account: account) {
            record.chargeCurrency = account.currency
            // 括号里写了折合主币种多少：换成主币种扣时，多半就是扣了这么多
            if let written = draft.settlement, resolveCurrency(written, account: account) == account.currency,
               case let .success(minor) = AmountParser.minorUnits(written.digits, exponent: account.currency.minorUnitExponent), minor > 0 {
                record.settlementMinor = minor
            }
        }
        return .record(record)
    }

    /// 多币种账户的消费：这个币种的可用余额（推算余额减还没结清的冻结）不够这一笔，银行会整笔换成主币种扣（ADR 0018）。
    /// 只看非信用卡账户里不是主币种的持有币种；这个币种余额未知时不判断。
    /// 完成之前预授权的那笔（通知写了预授权时间）不判断：冻结时银行已经扣起，那笔冻结还没关掉，算进去会重复
    func lacksBalance(_ record: LedgerRecord, account: Account) throws -> Bool {
        guard account.isMultiCurrency, account.cardType != .credit, record.direction == .outflow, record.kind == .purchase,
              record.status == .posted || record.status == .hold, account.extraCurrencies.contains(record.currency) else { return false }
        let balances = try LedgerBackend.balanceSummaries(db, account: account, charges: ChargeCalculator(db: db, calendar: calendar))
        guard let available = balances.first(where: { $0.currency == record.currency })?.availableMinor else { return false }
        return available < record.amountMinor
    }

    /// 去重键：可信交易标识 > 精确到分钟的交易时间 + 金额特征 > 本次输入内唯一。
    func dedupeKey(_ r: LedgerRecord) -> String {
        let role = r.partIndex % 2 == 1 ? "fee" : "main"
        if let reference = r.bankReference {
            return ["ref", r.accountID, reference, role].joined(separator: "|")
        }
        if let time = r.transactionTime, time.isMinutePrecise {
            return ["t", r.accountID, r.direction.rawValue, String(r.amountMinor), r.currency.rawValue, r.kind.rawValue, r.status.rawValue, time.sortKey, r.balanceAfterMinor.map(String.init) ?? "-", role].joined(separator: "|")
        }
        return ["i", r.ingestID, String(r.partIndex)].joined(separator: "|")
    }

    /// 银行发来的通知（不是手动记的，也不是截图）
    static let messageSources: Set<SourceKind> = [.sms, .email, .notification, .auto, .other]

    // MARK: 同一笔订单的几条消息（计划 multi-channel-orders）

    /// 单号、到秒的交易时间或者交易后余额：写了这些的两条一样就是同一笔，不看是哪个渠道
    static func strong(_ record: LedgerRecord) -> Bool {
        record.bankReference != nil || record.transactionTime?.second != nil || record.balanceAfterMinor != nil
    }

    /// 一条消息是从哪个渠道来的：来源加写法。写法是把数字（金额、时间、卡号）都换成「#」：同一个渠道（同一家银行的推送、短信、
    /// 钱包通知）每次都是同一句话换数字，写法一样；不同渠道写法不一样（短信多一行发件人号码也算不一样）。
    /// 分得出来源的（短信、邮件分开交）来源不同也是不同渠道
    static func style(_ text: String, source: SourceKind) -> String {
        source.rawValue + "|" + text.replacingOccurrences(of: "[0-9０-９]+", with: "#", options: .regularExpression)
    }

    func style(ofIngest id: String) throws -> String? {
        guard let meta = try IngestDAO.meta(db, id: id) else { return nil }
        return meta.rawText.map { Self.style($0, source: meta.source) }
    }

    /// 这笔已经收到的几条消息的渠道（不算 `excluding` 这条输入）
    func styles(ofRecord id: String, excluding ingestID: String? = nil) throws -> Set<String> {
        Set(try RecordDAO.evidence(db, recordID: id).compactMap { evidence in
            evidence.ingestID == ingestID ? nil : evidence.rawText.map { Self.style($0, source: evidence.source) }
        })
    }

    /// 这笔已经收过和这条同一种写法的消息（不算这条自己）：是同一个渠道又来了一条，说的是又付了一笔（用户 12-17：合成一笔漏了帐）。
    /// 写了单号、到秒的时间或者余额的不算：同一种写法、这些也一样，是同一条交过来两遍
    func sameStyle(of record: LedgerRecord, in other: LedgerRecord) throws -> Bool {
        guard Self.messageSources.contains(record.source), !Self.strong(record), let mine = try style(ofIngest: record.ingestID) else { return false }
        return try styles(ofRecord: other.id, excluding: record.ingestID).contains(mine)
    }

    /// 这笔的金额，和写了的实扣（外币消费括号里的人民币）
    static func amounts(_ record: LedgerRecord) -> Set<String> {
        var result: Set<String> = [record.currency.rawValue + String(record.amountMinor)]
        if let settlement = record.settlementMinor, let charge = record.chargeCurrency { result.insert(charge.rawValue + String(settlement)) }
        return result
    }

    /// 两边写的商户是同一家：去掉空格和标点以后一样、一边包含另一边（「支付宝-示例超市」和「示例超市」），
    /// 或者前 8 个字一样（外币商户的写法长短不一：「EXAMPLE.COM/JP TOKYO」和「EXAMPLE.COM/JP\TEST BUILDING」）
    static func sameMerchant(_ a: String, _ b: String) -> Bool {
        func plain(_ text: String) -> String {
            String(String.UnicodeScalarView(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
        }
        let x = plain(a), y = plain(b)
        guard x.count >= 2, y.count >= 2 else { return true }
        if x.contains(y) || y.contains(x) { return true }
        return x.commonPrefix(with: y).count >= 8
    }

    /// 内地、港澳台的银行写的时间是东八区的
    static let utc8Regions: Set<String> = ["中国内地", "中国香港", "中国澳门", "中国台湾"]

    /// 银行写的时间是哪一刻：按银行所在地算（内地、香港都是东八区），不按手机的时区；别处的银行按手机的时区
    func bankDate(of clock: WallClock?, account: Account?) -> Date? {
        guard let clock, clock.isMinutePrecise else { return nil }
        var calendar = self.calendar
        if let region = BankCatalog.entry(id: account?.bankID)?.region, Self.utc8Regions.contains(region), let zone = TimeZone(secondsFromGMT: 8 * 3600) {
            calendar.timeZone = zone
        }
        return calendar.date(from: DateComponents(
            year: clock.year, month: clock.month, day: clock.day, hour: clock.hour, minute: clock.minute, second: clock.second ?? 0
        ))
    }

    /// 时间对得上：两边都写了交易时间的差 2 分钟以内；有一边没写的，收到的时间差 30 分钟以内，
    /// 或者写了的那边的交易时间（按银行所在地）和没写的那边收到的时间差 30 分钟以内（短信晚了几个小时才转进来）
    func timesAgree(_ a: LedgerRecord, _ b: LedgerRecord, account: Account?) -> Bool {
        let ta = a.transactionTime.flatMap { $0.isMinutePrecise ? $0 : nil }
        let tb = b.transactionTime.flatMap { $0.isMinutePrecise ? $0 : nil }
        if let ta, let tb { return within(ta, tb, minutes: 2) }
        let gap: TimeInterval = 30 * 60
        if abs(a.effectiveAt.timeIntervalSince(b.effectiveAt)) <= gap { return true }
        if let at = bankDate(of: ta, account: account) { return abs(at.timeIntervalSince(b.effectiveAt)) <= gap }
        if let bt = bankDate(of: tb, account: account) { return abs(bt.timeIntervalSince(a.effectiveAt)) <= gap }
        return false
    }

    /// 两个写到分钟的交易时间相差不超过 `minutes` 分钟；有一个缺年份时只认同一分钟
    func within(_ a: WallClock, _ b: WallClock, minutes: Int) -> Bool {
        guard let x = date(of: a), let y = date(of: b) else { return a.sortKey == b.sortKey }
        return abs(x.timeIntervalSince(y)) <= TimeInterval(minutes * 60)
    }

    /// 能改、能并掉的一笔：不在转帐或合成的一单里，没关联到别的，也没有别的关联到它（退款、了结的冻结）
    func standalone(_ record: LedgerRecord) throws -> Bool {
        guard record.orderGroupID == nil, record.relatedRecordID == nil else { return false }
        if let group = record.transferGroupID, try RecordDAO.inGroup(db, group: group).count > 1 { return false }
        return try !RecordDAO.isReferenced(db, id: record.id)
    }

    /// `incoming`（新来的消息记成的那笔，或者要并进来的那笔）和已有的 `other` 是同一笔订单（R01）：
    /// 同一个账户、方向一样、都是银行的消息；金额对得上（同币种同金额；人民币对外币消费括号里的实扣）；时间对得上；
    /// 两边都写了商户时是同一家；单号、余额、到秒的时间写了的不冲突；`other` 还没有同一种写法的消息。
    /// 冻结（R02）：正式扣款（写了预授权时间）不合进冻结；冻结不合进已经了结过冻结的扣款；了结了的冻结只收冻结的消息
    func sameOrder(_ incoming: LedgerRecord, _ other: LedgerRecord, holdTime: WallClock?, incomingStyles: Set<String>? = nil) throws -> Bool {
        guard other.id != incoming.id, other.accountID == incoming.accountID, other.direction == incoming.direction,
              Self.messageSources.contains(other.source), other.partIndex % 2 == incoming.partIndex % 2 else { return false }
        guard (incoming.status == .failed) == (other.status == .failed) else { return false }
        if holdTime != nil, other.status != .posted { return false }
        if other.status == .holdReleased, incoming.status != .hold { return false }
        if incoming.status == .hold, other.status == .posted, try RecordDAO.isReferenced(db, id: other.id) { return false }
        guard incoming.kind == other.kind || incoming.kind == .other || other.kind == .other else { return false }
        guard !Self.amounts(incoming).isDisjoint(with: Self.amounts(other)) else { return false }
        if let a = incoming.bankReference, let b = other.bankReference, a != b { return false }
        if let a = incoming.balanceAfterMinor, let b = other.balanceAfterMinor, a != b { return false }
        if let a = incoming.transactionTime, let b = other.transactionTime, a.second != nil, b.second != nil, a.sortKey != b.sortKey { return false }
        if let a = incoming.counterparty, let b = other.counterparty, !Self.sameMerchant(a, b) { return false }
        guard timesAgree(incoming, other, account: try AccountDAO.find(db, id: incoming.accountID)) else { return false }
        if let incomingStyles {
            return try styles(ofRecord: other.id).isDisjoint(with: incomingStyles)
        }
        return try !sameStyle(of: incoming, in: other)
    }

    /// 已有的记录里和新来的这条是同一笔订单的，最早的在前。前后两天里找：晚了几个小时才转进来的短信靠它写的交易时间对上
    func orderMatches(_ record: LedgerRecord, holdTime: WallClock?) throws -> [LedgerRecord] {
        guard Self.messageSources.contains(record.source) else { return [] }
        let range: TimeInterval = 2 * 86_400
        return try RecordDAO.window(
            db, accountIDs: [record.accountID], direction: record.direction,
            effectiveFrom: record.effectiveAt.addingTimeInterval(-range), effectiveTo: record.effectiveAt.addingTimeInterval(range), excludingIngest: record.ingestID
        ).filter { try sameOrder(record, $0, holdTime: holdTime) }
    }

    /// 把同一笔订单的另一条消息写的补到这笔上：交易时间、商户、交易性质（这笔认不出时）、单号；
    /// 这笔没写实扣、那条写了外币金额和实扣的，金额换成那条写的。写了冻结的把记成消费的这笔改成冻结（R02），
    /// 金额、商户、交易时间都换成冻结那条写的；先到的冻结不因后来没写冻结的消息改掉
    func fill(_ target: LedgerRecord, from source: LedgerRecord) throws -> LedgerRecord {
        var updated = target
        let toHold = try source.status == .hold && target.status == .posted && standalone(target)
        if toHold || (target.settlementMinor == nil && source.settlementMinor != nil && source.chargeCurrency != nil) {
            updated.amountMinor = source.amountMinor
            updated.currency = source.currency
            updated.settlementMinor = source.settlementMinor
            updated.chargeCurrency = source.chargeCurrency
        }
        if toHold {
            updated.status = .hold
            updated.kind = source.kind
            updated.counterparty = source.counterparty ?? target.counterparty
            updated.transactionTime = source.transactionTime ?? target.transactionTime
        }
        if updated.transactionTime?.isMinutePrecise != true, let time = source.transactionTime, time.isMinutePrecise { updated.transactionTime = time }
        if updated.counterparty == nil { updated.counterparty = source.counterparty }
        if updated.kind == .other, source.kind != .other { updated.kind = source.kind }
        if updated.receivedAt == nil { updated.receivedAt = source.receivedAt }
        if updated.bankReference == nil { updated.bankReference = source.bankReference }
        return updated
    }

    /// 把补好的这笔写回去。去重键换成新来那条的（时间、性质、状态变了时）：同一条消息再从别的来源来，按它合并。
    /// 补上商户后没分类的重新归类；已经选了分类的（推送一到就在灵动岛上选了），这次选择记到补上的商户上，下次这家店照样推荐
    func save(_ updated: LedgerRecord, over original: LedgerRecord, dedupeKey key: String?) throws {
        guard updated != original else { return }
        _ = try RecordDAO.update(db, updated)
        if updated.status != original.status { try RecordDAO.setStatus(db, id: original.id, status: updated.status) }
        if let reference = updated.bankReference, original.bankReference == nil { try RecordDAO.fillReference(db, id: original.id, reference: reference) }
        if let key, updated.transactionTime != original.transactionTime || updated.kind != original.kind || updated.status != original.status {
            try RecordDAO.setDedupeKey(db, id: original.id, key: key)
        }
        if updated.counterparty != original.counterparty {
            if let chosen = updated.categoryID, !updated.categoryAuto {
                try CategoryLearner(db: db, calendar: calendar).learn(updated, categoryID: chosen, at: now)
            } else if updated.categoryID == nil {
                current.category = try Categorizer(db: db, calendar: calendar).categorize(recordID: original.id)
            }
        }
    }

    /// 新来的消息合进同一笔订单已有的那笔（R01）；`others` 是也对得上的别的几笔（`joinOrder` 看能不能并进来）。
    /// 写了预授权时间的扣款合进来以后了结那笔冻结（R03）
    func joinOrder(_ record: LedgerRecord, into twin: LedgerRecord, others: [LedgerRecord], dedupeKey key: String?, holdTime: WallClock?, meta: IngestMeta) throws -> CommitOutcome {
        var updated = try fill(twin, from: record)
        try save(updated, over: twin, dedupeKey: key)
        try RecordDAO.addEvidence(db, recordID: twin.id, ingestID: meta.ingestID, source: meta.source, at: now)
        try AccountDAO.noteSuccess(db, id: twin.accountID, at: now, source: meta.source)
        if updated != twin { try absorb(others, into: &updated) }
        try closeHold(of: updated, holdTime: holdTime)
        return .merged(twin.id)
    }

    /// 合进来的这条让这笔多了外币金额和实扣（或者改成了冻结）：之前对不上、分开记了的同一笔订单的别的消息
    /// （钱包通知写的日元、推送写的人民币），现在对得上了，并进这笔：来源挪过来，那笔删掉。
    /// 那笔用户选过分类、这笔没选过的，用那笔的
    func absorb(_ others: [LedgerRecord], into target: inout LedgerRecord) throws {
        for other in others {
            guard let current = try RecordDAO.find(db, id: other.id), try standalone(current) else { continue }
            let theirs = try styles(ofRecord: current.id)
            guard try sameOrder(current, target, holdTime: nil, incomingStyles: theirs) else { continue }
            var merged = try fill(target, from: current)
            if let chosen = current.categoryID, !current.categoryAuto, merged.categoryID == nil || merged.categoryAuto {
                merged.categoryID = chosen
                merged.categoryAuto = false
            }
            try save(merged, over: target, dedupeKey: nil)
            for evidence in try RecordDAO.evidence(db, recordID: current.id) {
                try RecordDAO.addEvidence(db, recordID: target.id, ingestID: evidence.ingestID, source: evidence.source, at: now)
            }
            try RecordDAO.delete(db, id: current.id)
            target = merged
        }
    }

    /// 和已有的流水可能重复，问用户。手动记过的一笔：时间是用户随手选的，前后 3 小时内同卡同金额就问是不是同一笔；
    /// 截图和手动记的：同账户、同金额币种方向，来源不同、系统时间 20 分钟内，且正文时间不冲突。
    /// 两条消息之间不问（R01 已经认过是不是同一笔）。只和还在的流水比：删掉的那笔不再挡着，同一条输入再交一遍照样记上
    func possibleDuplicate(of record: LedgerRecord) throws -> LedgerRecord? {
        let message = Self.messageSources.contains(record.source)
        let window: TimeInterval = 20 * 60
        let candidates = try RecordDAO.candidates(
            db, amountMinor: record.amountMinor, currency: record.currency, direction: record.direction,
            effectiveFrom: record.effectiveAt.addingTimeInterval(-window), effectiveTo: record.effectiveAt.addingTimeInterval(window),
            excludingIngest: record.ingestID
        )
        let similar = try candidates.first { other in
            guard !other.isInterestScreenshot, other.accountID == record.accountID, other.status == record.status,
                  other.source != record.source || record.source == .auto,
                  !(message && Self.messageSources.contains(other.source)) else { return false }
            if other.source == .manual { return true }
            if let a = other.transactionTime, let b = record.transactionTime, a.isMinutePrecise, b.isMinutePrecise, a.sortKey != b.sortKey { return false }
            if let a = other.balanceAfterMinor, let b = record.balanceAfterMinor, a != b { return false }
            return try !sameStyle(of: record, in: other)
        }
        if let similar { return similar }
        guard record.source != .manual else { return nil }
        let manualWindow: TimeInterval = 3 * 3600
        return try RecordDAO.candidates(
            db, amountMinor: record.amountMinor, currency: record.currency, direction: record.direction,
            effectiveFrom: record.effectiveAt.addingTimeInterval(-manualWindow), effectiveTo: record.effectiveAt.addingTimeInterval(manualWindow),
            excludingIngest: record.ingestID
        ).first { $0.source == .manual && $0.accountID == record.accountID && $0.status == record.status }
    }

    /// 自己两个账户之间转钱：两边流水都保留，配成同一个转帐组（截图计划 R07）。
    /// - 写明了另一边是自己哪张卡（这一笔写了那张卡的尾号，或者那边的截图写了这张卡），两边又至少有一边是截图：
    ///   金额币种一样、方向相反、30 分钟内、只有一笔对得上、还没配对的，不管两边各记成了什么都合。
    ///   两边本来都是转账的只配成一组；有一边不是的，和手动「合并 › 转帐」一样改成转帐，拆开回到原来的样子；
    /// - 两边都是转账、没有截图（两条通知）：只有一笔对得上就配，写了尾号的那张卡优先；
    /// - 微信「充值成功」「提现成功」页没写卡号的，和银行卡上的一笔按金额和时间配（`wechatMovePeers`）；
    /// - 别的截图没写另一边是哪张卡的，只看金额和时间不合：别人正好转来同样多的钱会合错；
    /// - 写明了是自己的另一张卡、那边还没来：先单边算转帐，那边来了再配上
    func linkTransfer(_ record: LedgerRecord, counterpartyTail: String?, accounts: [Account]) throws {
        guard try transferPairable(record) else { return }
        let peerAccounts = counterpartyTail.map { tail in accounts.filter { $0.isCard && $0.matches(tail: tail) && $0.id != record.accountID && !$0.archived } } ?? []
        let window: TimeInterval = 30 * 60
        let candidates = try RecordDAO.candidates(
            db, amountMinor: record.amountMinor, currency: record.currency, direction: record.direction.opposite,
            effectiveFrom: record.effectiveAt.addingTimeInterval(-window), effectiveTo: record.effectiveAt.addingTimeInterval(window),
            excludingIngest: record.ingestID
        ).filter { other in
            guard other.accountID != record.accountID else { return false }
            return try transferPairable(other)
        }

        let account = accounts.first { $0.id == record.accountID }
        let stated = try candidates.filter { other in
            guard record.source == .screenshot || other.source == .screenshot else { return false }
            if peerAccounts.contains(where: { $0.id == other.accountID }) { return true }
            guard other.source == .screenshot, let account, account.isCard else { return false }
            return try screenshotPeerTails(of: other).contains { account.matches(tail: $0) }
        }
        if stated.count == 1 { return try pairTransfer(record, stated[0]) }
        guard stated.isEmpty else { current.transfer = .ambiguousPeer; return }
        if counterpartyTail == nil {
            let moves = try wechatMovePeers(of: record, in: candidates, accounts: accounts)
            // 银行那笔自己也是转账、又和别的通知对得上：说不清是哪一边，不配
            let others = record.source != .screenshot && record.kind.isTransferLike && candidates.contains { $0.kind.isTransferLike && $0.source != .screenshot }
            if moves.count == 1, !others { return try pairTransfer(record, moves[0]) }
            guard moves.isEmpty else { current.transfer = .ambiguousPeer; return }
        }
        guard record.kind.isTransferLike else { return }
        current.transfer = .missingPeer

        if record.source != .screenshot {
            var plain = candidates.filter { $0.kind.isTransferLike && $0.source != .screenshot }
            if !peerAccounts.isEmpty {
                let preferred = plain.filter { c in peerAccounts.contains { $0.id == c.accountID } }
                if !preferred.isEmpty { plain = preferred }
            }
            if plain.count == 1 { return try pairTransfer(record, plain[0]) }
            guard plain.isEmpty else { current.transfer = .ambiguousPeer; return }
        }
        // 写明了对方是自己的另一张卡，但那边的通知还没到：先单边标记为内部转账
        if peerAccounts.count == 1, !candidates.contains(where: { $0.accountID == peerAccounts[0].id }) {
            try RecordDAO.setTransferGroup(db, ids: [record.id], group: newID())
            current.transfer = .waitingPeer
        }
    }

    /// 微信「充值成功」「提现成功」页一定是自己的银行卡和微信之间挪钱，没写卡号也能按金额和时间配（用户 12-26，只管微信账户，
    /// 改掉 12-17「没有卡号时不凭金额和时间猜」）。`candidates` 已经是金额币种一样、方向相反、30 分钟内、还没配对的
    private func wechatMovePeers(of record: LedgerRecord, in candidates: [LedgerRecord], accounts: [Account]) throws -> [LedgerRecord] {
        if try isWechatMovePage(record, accounts: accounts) { return candidates.filter { Self.isWalletMoveOnCard($0, accounts: accounts) } }
        guard Self.isWalletMoveOnCard(record, accounts: accounts) else { return [] }
        return try candidates.filter { try isWechatMovePage($0, accounts: accounts) }
    }

    /// 微信账户上、「充值成功」「提现成功」截图记的一笔，页面上没写卡号（写了的照卡号配）
    private func isWechatMovePage(_ record: LedgerRecord, accounts: [Account]) throws -> Bool {
        guard record.source == .screenshot, record.transferParty == .own,
              let account = accounts.first(where: { $0.id == record.accountID }), WalletDirectory.provider(of: account) == "wechatpay",
              let draft = try screenReading(ingestID: record.ingestID)?.reading.message.events.first?.draft else { return false }
        // 解析时只有这两种成功页会直接写成本人转账
        return draft.transferParty == .own && draft.counterpartyTail == nil
    }

    /// 银行卡上可能是微信充值、提现的一笔：信用卡不能充值；没写对方，或者写的只是财付通、微信零钱这类渠道。写了别的商户、人名的不算
    private static func isWalletMoveOnCard(_ record: LedgerRecord, accounts: [Account]) -> Bool {
        guard record.source == .screenshot || messageSources.contains(record.source),
              [.purchase, .other, .income, .transferIn, .transferOut].contains(record.kind),
              let account = accounts.first(where: { $0.id == record.accountID }), account.isCard, account.cardType != .credit else { return false }
        guard let name = record.counterparty else { return true }
        return !wechatChannel.replace(TextNormalizer.normalize(name), with: "").contains { $0.isLetter || $0.isNumber }
    }

    /// 银行写微信充值、提现时用的名称，去掉以后什么都不剩才是渠道：「财付通-微信支付-微信零钱充值账户」是，「财付通-微信支付-示例小馆」不是
    private static let wechatChannel = Rx(#"财付通支付科技有限公司|财付通|微信支付|(?:微信)?零钱(?:充值|提现)?(?:账户)?|微信|快捷支付|充值|提现|tenpay|wechat\s*pay"#)

    /// 能配成转帐的一笔：已入账、不在合成的一单里、还没和别的配上（只有自己一笔的转帐组算没配上）。
    /// 转账没被用户说成是转给别人的；别的交易只算普通的收入、支出（退款这类不算）
    private func transferPairable(_ record: LedgerRecord) throws -> Bool {
        guard !record.isInterestScreenshot, record.status == .posted, record.orderGroupID == nil else { return false }
        if let group = record.transferGroupID, try RecordDAO.inGroup(db, group: group).count > 1 { return false }
        if record.kind.isTransferLike { return record.transferParty != .other }
        return record.transferGroupID == nil && record.canMergeIntoTransfer
    }

    /// 两笔配成转帐：都是转账的共用一个转帐组；有一边不是的改成转帐（转进信用卡的是还款），合成前的样子记着，拆开能回去
    private func pairTransfer(_ record: LedgerRecord, _ peer: LedgerRecord) throws {
        current.transfer = .paired
        if record.kind.isTransferLike, peer.kind.isTransferLike {
            try RecordDAO.setTransferGroup(db, ids: [record.id, peer.id], group: peer.transferGroupID ?? record.transferGroupID ?? newID())
            return
        }
        let (out, into) = record.direction == .outflow ? (record, peer) : (peer, record)
        let repayment = try AccountDAO.find(db, id: into.accountID)?.cardType == .credit
        try RecordDAO.mergeIntoTransfer(
            db, outflowID: out.id, outKind: repayment ? .repayment : .transferOut,
            inflowID: into.id, inKind: repayment ? .repayment : .transferIn, group: newID()
        )
    }

    /// 截图这笔写的另一边的卡号尾号（重新读一遍截图的原文）
    /// 截图模板认出的：选了记到哪个账户时，截图上的卡号是另一边
    private func screenshotPeerTails(of record: LedgerRecord) throws -> [String] {
        let screenTemplates = try ScreenTemplateDAO.all(db)
        return try RecordDAO.evidence(db, recordID: record.id).compactMap { evidence -> String? in
            guard evidence.source == .screenshot, let raw = evidence.rawText else { return nil }
            let lines = try screenLines(evidence.ingestID)
            if let found = ScreenTemplates.firstHit(screenTemplates, text: raw, lines: lines) {
                return found.template.accountID == nil ? nil : found.hit.cardTail
            }
            let reading = ScreenshotParser.parse(
                raw, lines: lines, referenceDate: evidence.receivedAt ?? evidence.processedAt, calendar: calendar, sender: evidence.sender
            )
            return reading.message.events.first { $0.draft.partIndex == record.partIndex }?.draft.counterpartyTail
        }
    }

    /// 微信账单详情写着「已退款¥11.30」（用户 12-26）：另记一笔退款，关联到付款的那笔，付款的金额不变。返回新记的那笔。
    /// 页面上的是合计：已经关联到这笔的退款（以前截的、手动记的）先减掉，只补差的；差的正好有一笔还没关联的退款（手动记的），关联它，不再记。
    /// 退款比付的还多（认错了字）、付款不在电子钱包里的不记
    func recordPageRefund(_ refunded: ScreenshotReading.PageRefund, of originID: String, meta: IngestMeta) throws -> String? {
        guard let origin = try RecordDAO.find(db, id: originID), origin.status == .posted, origin.direction == .outflow, origin.entryType == .expense,
              let account = try AccountDAO.find(db, id: origin.accountID), account.cardType == .wallet, origin.currency == .cny,
              case let .success(total) = AmountParser.minorUnits(refunded.digits, exponent: origin.currency.minorUnitExponent),
              total > 0, total <= origin.amountMinor else { return nil }
        let known = try RecordDAO.refunds(db, of: originID).filter(\.record.isRefund).reduce(0) { $0 + $1.record.amountMinor }
        let missing = total - known
        guard missing > 0 else { return nil }
        let time = date(of: refunded.time) ?? meta.receivedAt ?? meta.processedAt
        let day: TimeInterval = 86_400
        let loose = try RecordDAO.refundLinkRows(
            db, refunds: true, currency: origin.currency, amount: missing, from: time.addingTimeInterval(-day), to: time.addingTimeInterval(day), excluding: originID
        ).map(\.record).filter {
            $0.amountMinor == missing && $0.accountID == origin.accountID && !Self.differentParties($0.counterparty, origin.counterparty)
        }
        if let found = loose.min(by: { abs($0.effectiveAt.timeIntervalSince(time)) < abs($1.effectiveAt.timeIntervalSince(time)) }) {
            try RecordDAO.setRelated(db, id: found.id, relatedID: originID)
            if found.categoryID == nil, let category = origin.categoryID { try RecordDAO.setCategory(db, ids: [found.id], categoryID: category) }
            return nil
        }
        // partIndex 是双数：单数留给拆出来的手续费
        let refund = LedgerRecord(
            id: newID(), accountID: origin.accountID, amountMinor: missing, currency: origin.currency, direction: .inflow, kind: .refund, status: .posted,
            counterparty: origin.counterparty, transactionTime: refunded.time, receivedAt: time, processedAt: meta.processedAt, source: meta.source,
            ingestID: meta.ingestID, partIndex: 2, bankReference: nil, balanceAfterMinor: nil, includedFeeMinor: nil, note: "",
            transferGroupID: nil, relatedRecordID: originID
        )
        guard try RecordDAO.insertIfAbsent(db, refund, dedupeKey: ["refund", originID, String(total)].joined(separator: "|"), now: now) else { return nil }
        try RecordDAO.addEvidence(db, recordID: refund.id, ingestID: meta.ingestID, source: meta.source, at: now)
        current.category = try Categorizer(db: db, calendar: calendar).categorize(recordID: refund.id)
        return refund.id
    }

    /// 付款先进了待处理，后来用户选了账户、或者说和已有的是同一笔：重新读一遍截图，把页面上写的退款补上
    func recordPageRefund(ingestID: String, of originID: String) throws {
        guard let refunded = try screenReading(ingestID: ingestID)?.reading.refunded, let meta = try IngestDAO.meta(db, id: ingestID) else { return }
        _ = try recordPageRefund(refunded, of: originID, meta: .init(ingestID: ingestID, source: meta.source, receivedAt: meta.receivedAt, processedAt: meta.processedAt))
    }

    /// 退款 / 冲正：能唯一找到原交易时建立关联，原交易保持不变。
    func linkRefund(_ record: LedgerRecord) throws {
        guard record.direction == .inflow, record.kind == .refund || record.kind == .reversal, let counterparty = record.counterparty else { return }
        let origins = try RecordDAO.refundOriginCandidates(
            db, accountID: record.accountID, counterparty: counterparty, minAmount: record.amountMinor, currency: record.currency,
            before: record.effectiveAt, after: record.effectiveAt.addingTimeInterval(-180 * 86_400)
        ).filter { $0.id != record.id }
        if origins.count == 1 { try RecordDAO.setRelated(db, id: record.id, relatedID: origins[0].id) }
    }

    /// 完成扣款：通知写明了之前那笔预授权的时间（R03）。同一张卡上只有一笔冻结是这个时间（差 3 分钟以内）时，它已经了结，
    /// 不再显示「冻结」，并关联到这笔扣款。不比较金额：最终扣款可以和冻结金额不同，币种也常常不同。
    /// 那个时间没有冻结、只有一笔记成了消费的（当时没来冻结的消息，只来了没写冻结的推送、钱包通知）：它就是那笔冻结，先改成冻结再了结。
    /// 金额只在币种一样时比；那笔没写交易时间的，拿收到的时间和预授权时间（按银行所在地）比
    func closeHold(of record: LedgerRecord, holdTime: WallClock?) throws {
        guard record.status == .posted, let holdTime, holdTime.isMinutePrecise else { return }
        let holds = try RecordDAO.holds(db, accountID: record.accountID).filter { hold in
            guard let time = hold.transactionTime, time.isMinutePrecise else { return false }
            return within(time, holdTime, minutes: 3)
        }
        if holds.count == 1 { return try close(holds[0], by: record) }
        let account = try AccountDAO.find(db, id: record.accountID)
        guard holds.isEmpty, let at = bankDate(of: holdTime, account: account) else { return }
        let gap: TimeInterval = 3 * 60
        let charges = try RecordDAO.window(
            db, accountIDs: [record.accountID], direction: .outflow, effectiveFrom: at.addingTimeInterval(-86_400), effectiveTo: at.addingTimeInterval(86_400),
            excludingIngest: record.ingestID
        ).filter { other in
            guard other.id != record.id, other.status == .posted, Self.messageSources.contains(other.source), [.purchase, .other].contains(other.kind),
                  try standalone(other) else { return false }
            let when = bankDate(of: other.transactionTime, account: account) ?? other.effectiveAt
            guard abs(when.timeIntervalSince(at)) <= gap else { return false }
            if other.currency == record.currency { return other.amountMinor == record.amountMinor }
            if other.chargeCurrency == record.currency, let settlement = other.settlementMinor { return settlement == record.amountMinor }
            return true
        }
        guard charges.count == 1 else { return }
        try RecordDAO.setStatus(db, id: charges[0].id, status: .hold)
        try close(charges[0], by: record)
    }

    /// 只写了扣款金额的推送（「扣款人民币90.00」，没写预授权时间、交易时间、商户），第二天才来（R04）：
    /// 这张卡上正好只有一笔还挂着的冻结、它写的实扣（或者同币种的金额）就是这个数，这条推送是它的正式扣款，了结它。
    /// 几笔都对得上、一笔都没有：照常是一笔消费。钱包通知不算：它是付款那一刻来的，不是扣款
    func closeHoldByAmount(_ record: LedgerRecord, holdTime: WallClock?) throws {
        guard Self.messageSources.contains(record.source), holdTime == nil, record.status == .posted, record.direction == .outflow,
              record.transactionTime == nil, record.counterparty == nil, [.purchase, .other].contains(record.kind) else { return }
        let holds = try RecordDAO.holds(db, accountID: record.accountID).filter { hold in
            Self.messageSources.contains(hold.source) && hold.effectiveAt < record.effectiveAt
                && ((hold.currency == record.currency && hold.amountMinor == record.amountMinor)
                    || (hold.chargeCurrency == record.currency && hold.settlementMinor == record.amountMinor))
        }
        guard holds.count == 1, try !walletNotice(ingestID: record.ingestID) else { return }
        try close(holds[0], by: record)
    }

    /// 这条输入是 Apple 钱包的交易通知（只有卡的名称和金额）
    func walletNotice(ingestID: String) throws -> Bool {
        guard let meta = try IngestDAO.meta(db, id: ingestID), let text = meta.rawText else { return false }
        return MessageParser.parse(MessageContext(
            text: text, source: meta.source, sender: meta.sender, subject: nil, referenceDate: meta.receivedAt ?? meta.processedAt, calendar: calendar
        )).nameAndAmountOnly
    }

    /// 冻结了结：改成解冻，关联到这笔扣款（流水列表里收进扣款）
    func close(_ hold: LedgerRecord, by charge: LedgerRecord) throws {
        try RecordDAO.setStatus(db, id: hold.id, status: .holdReleased)
        try RecordDAO.setRelated(db, id: hold.id, relatedID: charge.id)
    }

    func orderKey(time: WallClock?, fallback: Date) -> String {
        if let time, time.year != nil, time.hasDate { return time.sortKey }
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fallback)
        return WallClock(year: c.year, month: c.month, day: c.day, hour: c.hour, minute: c.minute, second: c.second).sortKey
    }

    /// 页面或通知上写的交易时间（年月日时分都有）换成这台手机的时间
    func date(of clock: WallClock?) -> Date? {
        guard let clock, let year = clock.year, let month = clock.month, let day = clock.day, let hour = clock.hour, let minute = clock.minute else { return nil }
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: clock.second ?? 0))
    }

    // MARK: 截图（ADR 0021）

    /// 日期精确到天时仅用当天起点排流水、比较校准时间。交易时间本身不补时分。
    private func screenshotDate(_ clock: WallClock?) -> Date? {
        if let clock, !clock.hasTime, let year = clock.year, let month = clock.month, let day = clock.day {
            return calendar.date(from: DateComponents(year: year, month: month, day: day))
        }
        return date(of: clock)
    }

    struct ScreenshotRoute {
        /// 定下来的账户；nil 时按卡号尾号、钱包照常匹配
        var account: Account?
        /// 账户是猜的：页面没写用什么付的
        var assumed: Bool
        var pending: PendingReason?
        var candidates: [String]
    }

    /// 截图记到哪：写了卡的照常按尾号和银行找卡；零钱通、余额宝、花呗、经营账户先找名称里有它的账户；
    /// 其余记到这个 App 的钱包。认不出是哪个 App 时，用户只有一个微信或支付宝钱包就是它
    func screenshotRoute(_ draft: EventDraft, reading: ScreenshotReading, accounts: [Account]) -> ScreenshotRoute {
        if draft.cardTail != nil || draft.bankHint != nil { return ScreenshotRoute(account: nil, assumed: false, pending: nil, candidates: []) }
        let assumed = !reading.methodStated
        let active = accounts.filter { !$0.archived }
        if let name = reading.methodName {
            let named = active.filter { $0.name.contains(name) }
            if named.count == 1 { return ScreenshotRoute(account: named[0], assumed: false, pending: nil, candidates: []) }
            if named.count > 1 { return ScreenshotRoute(account: nil, assumed: false, pending: .ambiguousAccount, candidates: named.map(\.id)) }
            // 花呗是借的钱、亲属卡是别人的钱：不能记到余额里
            if name == "花呗" || name == "亲属卡" { return ScreenshotRoute(account: nil, assumed: false, pending: .noWalletAccount, candidates: []) }
        }
        let providers = draft.walletHint.map { [$0] } ?? ["wechatpay", "alipay"]
        var wallets = active.filter { account in WalletDirectory.provider(of: account).map(providers.contains) ?? false }
        // 付的是零钱、余额（或者经营账户没有单独的账户）：同一个 App 还有零钱通、余额宝账户时不算它们
        if wallets.count > 1, reading.methodName == nil || reading.methodName == "经营账户" {
            let plain = wallets.filter { wallet in !["零钱通", "余额宝", "花呗"].contains { wallet.name.contains($0) } }
            if !plain.isEmpty { wallets = plain }
        }
        switch wallets.count {
        case 0: return ScreenshotRoute(account: nil, assumed: assumed, pending: .noWalletAccount, candidates: [])
        case 1: return ScreenshotRoute(account: wallets[0], assumed: assumed, pending: nil, candidates: [])
        default: return ScreenshotRoute(account: nil, assumed: assumed, pending: .ambiguousAccount, candidates: wallets.map(\.id))
        }
    }

    /// 银行 App 的换汇页记到哪：页面上没有银行名称和卡号，记到同时有这两个币种的账户（信用卡不算）。
    /// 只有一个就是它；几个都有、或者一个都没有（账户还没加这个币种）时让用户选，候选是有其中一个币种的账户
    static func exchangeRoute(_ drafts: [EventDraft], accounts: [Account]) -> ScreenshotRoute {
        let codes = Set(drafts.compactMap(\.amount.preferredCurrency))
        let usable = accounts.filter { !$0.archived && $0.cardType != .credit }
        let both = usable.filter { codes.isSubset(of: Set($0.currencies)) }
        if both.count == 1 { return ScreenshotRoute(account: both[0], assumed: false, pending: nil, candidates: []) }
        let either = usable.filter { !codes.isDisjoint(with: $0.currencies) }
        let candidates = both.isEmpty ? (either.isEmpty ? usable : either) : both
        return ScreenshotRoute(account: nil, assumed: false, pending: .ambiguousAccount, candidates: candidates.map(\.id))
    }

    /// 换汇的两笔写着同一个交易编号：按单号去重时分开卖出、买入两边
    static func exchangeKey(_ accountID: String, _ draft: EventDraft) -> String? {
        draft.bankReference.map { ["ref", accountID, $0, "fx", draft.direction?.rawValue ?? "-"].joined(separator: "|") }
    }

    /// 换汇页进了待处理，用户给一笔选了账户（截图计划 R05）：同一张截图的另一笔跟着记到这个账户，两笔配成换汇。
    /// 另一笔的候选里没有这个账户、或者记不上（账户没有那个币种）时留在待处理
    func confirmExchange(ingestID: String, recordID: String, pendingID: String, account: Account, accounts: [Account]) throws {
        var ids = [recordID]
        for other in try PendingDAO.open(db) where other.ingestID == ingestID && other.id != pendingID && Self.accountReasons.contains(other.reason) {
            guard let draft = other.draft, other.candidateAccountIDs.isEmpty || other.candidateAccountIDs.contains(account.id),
                  let meta = try IngestDAO.meta(db, id: ingestID) else { continue }
            let outcome = try commit(
                draft, meta: .init(ingestID: ingestID, source: meta.source, receivedAt: meta.receivedAt, processedAt: meta.processedAt),
                boundAccountID: nil, accounts: accounts, forcedAccount: account, duplicateCheck: false, forcedDedupeKey: Self.exchangeKey(account.id, draft)
            )
            switch outcome {
            case let .recorded(id), let .merged(id):
                _ = try PendingDAO.resolve(db, id: other.id, status: .confirmed, at: now)
                ids.append(id)
            case .pending:
                continue
            }
        }
        if ids.count == 2, ids[0] != ids[1] { try pairExchange(ids) }
    }

    /// 换汇的卖出、买入两笔配成一对（和手动记的同卡换汇一样）。已经是一对的不动；有一笔失败的不配
    @discardableResult
    func pairExchange(_ ids: [String]) throws -> Bool {
        let records = try ids.compactMap { try RecordDAO.find(db, id: $0) }
        guard records.count == 2, records.allSatisfy({ $0.status == .posted }) else { return false }
        if let group = records[0].transferGroupID, records[1].transferGroupID == group { return true }
        try RecordDAO.setTransferGroup(db, ids: ids, group: newID())
        return true
    }

    /// 银行逐笔结息：只有一边缺时分时，找同一天唯一的另一张截图。累计收益没有交易日期，不参与。
    private func matchInterestScreenshots(_ record: LedgerRecord, meta: IngestMeta) throws -> CommitOutcome? {
        guard let time = record.transactionTime, let day = calendar.dateInterval(of: .day, for: record.effectiveAt) else { return nil }
        let matches = try RecordDAO.candidates(
            db, amountMinor: record.amountMinor, currency: record.currency, direction: record.direction,
            effectiveFrom: day.start, effectiveTo: day.end, excludingIngest: record.ingestID
        ).filter { other in
            guard other.isInterestScreenshot, other.accountID == record.accountID, other.status == record.status,
                  let otherTime = other.transactionTime, otherTime.hasDate,
                  time.year == otherTime.year, time.month == otherTime.month, time.day == otherTime.day,
                  !time.hasTime || !otherTime.hasTime,
                  !Self.differentParties(record.counterparty, other.counterparty) else { return false }
            if let a = record.bankReference, let b = other.bankReference, a != b { return false }
            return true
        }
        guard let twin = matches.first else { return nil }
        guard matches.count == 1, time.hasTime || twin.transactionTime?.hasTime == true else {
            return .pending(.possibleDuplicate, candidates: [record.accountID], duplicateOf: matches.count == 1 ? twin.id : nil)
        }
        return try mergeScreenshot(record, into: twin, meta: meta, assumedAccount: false)
    }

    /// 截图和银行通知（或者同一笔的另一张截图）是不是同一笔：金额、币种、方向、状态一样，时间对得上，在同一个账户；
    /// 或者一边是没写用什么付的截图（记到了猜的钱包），另一边是卡，只算付款、退款：收到钱的截图钱只在钱包里。只有一笔对得上才算；几笔都像时照常处理。
    /// 手动记的不在这里合并，照常问是不是同一笔
    func screenshotTwin(of record: LedgerRecord, accounts: [Account], assumedAccount: Bool) throws -> LedgerRecord? {
        // 日期的排序起点不能当作零点附近付款的时间证据。
        if record.isInterestScreenshot, record.transactionTime?.hasTime == false { return nil }
        let window: TimeInterval = 10 * 60
        let candidates = try RecordDAO.candidates(
            db, amountMinor: record.amountMinor, currency: record.currency, direction: record.direction,
            effectiveFrom: record.effectiveAt.addingTimeInterval(-window), effectiveTo: record.effectiveAt.addingTimeInterval(window),
            excludingIngest: record.ingestID
        ).filter { !$0.isInterestScreenshot && $0.status == record.status && $0.source != .manual && ($0.source == .screenshot || record.source == .screenshot) }
        guard !candidates.isEmpty else { return nil }
        func kindOf(_ id: String) -> CardType? { accounts.first { $0.id == id }?.cardType }
        let matches = try candidates.filter { other in
            if other.accountID != record.accountID {
                // 收到钱的截图（收款、转账收款、红包、商家转账）没写钱进了哪里，钱也只会在钱包里，不是卡上同样多的那笔入账；
                // 付款、退款才可能是用卡付的、退回卡上的（用户 12-18：经营账户收款被合进了卡上提现到账的通知）
                let shot = record.source == .screenshot ? record : other
                guard shot.direction == .outflow || shot.kind == .refund || shot.kind == .reversal else { return false }
                if record.source == .screenshot {
                    guard assumedAccount, kindOf(record.accountID) == .wallet, kindOf(other.accountID)?.isCard == true else { return false }
                } else {
                    guard kindOf(record.accountID)?.isCard == true, kindOf(other.accountID) == .wallet, try screenshotAssumed(other) else { return false }
                }
            }
            // 两张截图都写了单号又不一样：是两笔
            if record.source == other.source, let a = record.bankReference, let b = other.bankReference, a != b { return false }
            // 两张截图的对方不是同一个人（两个人各转来一样多的钱）：是两笔
            if record.source == other.source, Self.differentParties(record.counterparty, other.counterparty) { return false }
            if let a = date(of: record.transactionTime), let b = date(of: other.transactionTime) { return abs(a.timeIntervalSince(b)) <= 3 * 60 }
            // 两张截图都没写时间（付款成功页）：截图的时间要很近
            if record.source == other.source { return abs(record.effectiveAt.timeIntervalSince(other.effectiveAt)) <= 3 * 60 }
            return true
        }
        return matches.count == 1 ? matches[0] : nil
    }

    /// 两边都写了对方、明显不是同一个：去掉符号和空白后谁也不包含谁，打码的「*」当作任意几个字
    /// （「张*三」和「张晓三」、「示例小馆」和「示例小馆(总店)」算同一个）
    static func differentParties(_ a: String?, _ b: String?) -> Bool {
        func plain(_ name: String?) -> String? {
            guard let name else { return nil }
            let kept = TextNormalizer.normalize(name).lowercased().filter { $0.isLetter || $0.isNumber || $0 == "*" }
            return kept.contains(where: { $0 != "*" }) ? kept : nil
        }
        guard let x = plain(a), let y = plain(b) else { return false }
        /// `masked` 去掉打码后的样子出现在 `other` 里（打码的地方是任意几个字）
        func covers(_ masked: String, _ other: String) -> Bool {
            let pattern = masked.split(separator: "*").map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: ".*")
            return other.filter { $0 != "*" }.range(of: pattern, options: .regularExpression) != nil
        }
        return !covers(x, y) && !covers(y, x)
    }

    // MARK: 改一次就记住（截图计划 R01）

    /// 截图进待处理要选账户的原因
    static let accountReasons: Set<PendingReason> = [.ambiguousAccount, .noWalletAccount, .missingCardTail, .noMatchingAccount]

    /// 这种页面记住的选择：标签多的页面选过一次就用，字很少的页面要连续选 3 次同一个
    func remembered(_ kind: ScreenKind, _ field: ScreenChoiceDAO.Field) throws -> String? {
        guard let choice = try ScreenChoiceDAO.find(db, pageKey: kind.key, field: field) else { return nil }
        return kind.rich || choice.streak >= ScreenKind.fewWordsStreak ? choice.value : nil
    }

    /// 截图进了待处理（选账户、选收支）：同一种页面用户选过、记住了，按记住的再记一次；记完还要选另一样的，再看一遍。
    /// 记住的账户删了、停用了，或者不在这次的候选里，照常进待处理
    func rememberedChoice(_ outcome: CommitOutcome, draft: EventDraft, kind: ScreenKind, route: ScreenshotRoute?, meta: IngestMeta, accounts: [Account]) throws -> CommitOutcome {
        var outcome = outcome
        var draft = draft
        var forced = route?.account
        var assumed = route?.assumed ?? false
        for _ in 0..<2 {
            guard case let .pending(reason, candidates, _) = outcome else { break }
            if Self.accountReasons.contains(reason) {
                guard let id = try remembered(kind, .account), candidates.isEmpty || candidates.contains(id),
                      let account = accounts.first(where: { $0.id == id && !$0.archived && !$0.deleted }) else { break }
                forced = account
                assumed = false
            } else if reason == .uncertainKind, draft.direction == nil {
                guard let value = try remembered(kind, .direction), let direction = FlowDirection(rawValue: value) else { break }
                draft.direction = direction
            } else {
                break
            }
            outcome = try commit(draft, meta: meta, boundAccountID: nil, accounts: accounts, forcedAccount: forced, duplicateCheck: true, assumedAccount: assumed)
        }
        return outcome
    }

    /// 按存下的原文和位置重新读一遍这条截图。原文清掉了、截图模板认出的不算
    func screenReading(ingestID: String) throws -> (raw: String, lines: [ScreenTextLine]?, reading: ScreenshotReading, sender: String?)? {
        guard let meta = try IngestDAO.meta(db, id: ingestID), meta.source == .screenshot, let raw = meta.rawText else { return nil }
        let lines = try screenLines(ingestID)
        guard ScreenTemplates.firstHit(try ScreenTemplateDAO.all(db), text: raw, lines: lines) == nil else { return nil }
        let reading = ScreenshotParser.parse(raw, lines: lines, referenceDate: meta.receivedAt ?? meta.processedAt, calendar: calendar, sender: meta.sender)
        return (raw, lines, reading, meta.sender)
    }

    /// 这条截图是哪一种页面
    func screenKind(ingestID: String) throws -> ScreenKind? {
        guard let shot = try screenReading(ingestID: ingestID) else { return nil }
        return ScreenKind.of(text: shot.raw, lines: shot.lines, reading: shot.reading, sender: shot.sender)
    }

    /// 这条截图是不是银行 App 的换汇页
    func exchangePage(ingestID: String) throws -> Bool {
        try screenReading(ingestID: ingestID)?.reading.exchange == true
    }

    /// 用户在截图的待处理里选了账户或收支：记到这种页面上
    func learnScreenChoice(ingestID: String, reason: PendingReason, accountID: String, direction: FlowDirection?) throws {
        guard Self.accountReasons.contains(reason) || reason == .uncertainKind, let kind = try screenKind(ingestID: ingestID) else { return }
        if Self.accountReasons.contains(reason) {
            try ScreenChoiceDAO.pick(db, pageKey: kind.key, field: .account, value: accountID, rich: kind.rich, at: now)
        }
        if reason == .uncertainKind, let direction {
            try ScreenChoiceDAO.pick(db, pageKey: kind.key, field: .direction, value: direction.rawValue, rich: kind.rich, at: now)
        }
    }

    /// 用户在详情里改了截图记的这一笔的账户（或收支）：这种页面记住过的跟着改成新的，没记过的不加
    func followScreenChoice(recordID: String, accountID: String?, direction: FlowDirection?) throws {
        for shot in try RecordDAO.evidence(db, recordID: recordID) where shot.source == .screenshot {
            guard let kind = try screenKind(ingestID: shot.ingestID) else { continue }
            if let accountID { try ScreenChoiceDAO.follow(db, pageKey: kind.key, field: .account, value: accountID, at: now) }
            if let direction { try ScreenChoiceDAO.follow(db, pageKey: kind.key, field: .direction, value: direction.rawValue, at: now) }
        }
    }

    /// 截图入账时存下的每段字的位置；没存（快捷指令交的字、R03 以前的截图）或已经清掉时是 nil
    func screenLines(_ ingestID: String) throws -> [ScreenTextLine]? {
        ScreenLines.decode(try IngestDAO.rawLayout(db, id: ingestID))
    }

    /// 以前那笔截图的钱包是不是猜的：看它的截图原文写没写用什么付的。有一张写明了就不是；原文已经清掉的不算猜的
    func screenshotAssumed(_ record: LedgerRecord) throws -> Bool {
        guard record.source == .screenshot else { return false }
        var unstated = false
        for shot in try RecordDAO.evidence(db, recordID: record.id) where shot.source == .screenshot {
            guard let raw = shot.rawText else { continue }
            if ScreenshotParser.statesMethod(raw, lines: try screenLines(shot.ingestID), calendar: calendar) { return false }
            unstated = true
        }
        return unstated
    }

    private static let paymentChannel = Rx(#"财付通|微信|支付宝|tenpay|alipay|银联|快捷支付|网上支付|扫码|二维码"#)

    /// 合并成一笔，加一份来源证据。
    /// 截图来了：银行没写商户、或者写的是「财付通-…」这类渠道时，用截图上的商户；原来那张截图的钱包是猜的、这张写明了，改到写明的账户；
    /// 原来没有页面上的时间就补上。银行通知来了、截图那笔的钱包是猜的：改到这张卡上
    func mergeScreenshot(_ record: LedgerRecord, into twin: LedgerRecord, meta: IngestMeta, assumedAccount: Bool) throws -> CommitOutcome {
        var updated = twin
        if record.source == .screenshot {
            if let name = record.counterparty, twin.counterparty == nil || (twin.source != .screenshot && Self.paymentChannel.test(twin.counterparty ?? "")) {
                updated.counterparty = name
            }
            if twin.source == .screenshot, twin.accountID != record.accountID, !assumedAccount, try screenshotAssumed(twin) {
                updated.accountID = record.accountID
            }
            if twin.transactionTime?.isMinutePrecise != true, record.transactionTime?.isMinutePrecise == true {
                updated.transactionTime = record.transactionTime
                updated.receivedAt = record.receivedAt
            }
        } else if twin.accountID != record.accountID {
            updated.accountID = record.accountID
        }
        if twin.isInterestScreenshot, record.isInterestScreenshot {
            updated.bankReference = twin.bankReference ?? record.bankReference
            try save(updated, over: twin, dedupeKey: dedupeKey(updated))
        } else if updated != twin {
            try RecordDAO.update(db, updated)
            if updated.counterparty != twin.counterparty, updated.categoryID == nil {
                current.category = try Categorizer(db: db, calendar: calendar).categorize(recordID: twin.id)
            }
        }
        try RecordDAO.addEvidence(db, recordID: twin.id, ingestID: meta.ingestID, source: meta.source, at: now)
        try AccountDAO.noteSuccess(db, id: updated.accountID, at: now, source: meta.source)
        return .merged(twin.id)
    }
}
