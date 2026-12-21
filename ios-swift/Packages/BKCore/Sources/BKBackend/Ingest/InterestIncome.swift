import Foundation
import BKDatabase
import BKModel

extension InterestProduct {
    var choiceKey: String { "interest:" + rawValue }

    func note(from start: Date, to end: Date, calendar: Calendar) -> String {
        let crossYear = !calendar.isDate(start, equalTo: end, toGranularity: .year)
        func label(_ date: Date) -> String {
            let year = crossYear ? "\(calendar.component(.year, from: date))/" : ""
            return "\(year)\(calendar.component(.month, from: date))/\(calendar.component(.day, from: date))"
        }
        let dates = calendar.isDate(start, inSameDayAs: end) ? label(end) : "\(label(start))–\(label(end))"
        return "\(self == .bank ? "活期收益" : rawValue) \(dates)"
    }

    func draft(total: Int64) -> EventDraft {
        let digits = String(format: "%lld.%02lld", total / 100, total % 100)
        var draft = EventDraft(
            amount: AmountText(digits: digits, currencyCandidates: [.cny], preferredCurrency: .cny),
            direction: .inflow, kind: .interestIncome, status: .posted, counterparty: rawValue,
            cardTail: nil, counterpartyTail: nil, transactionTime: nil, bankReference: nil, balanceAfter: nil,
            includedFee: nil, isSplitFee: false, partIndex: 0, bankHint: self == .bank ? "cmb" : nil,
            walletHint: self == .bank ? nil : (self == .wechat ? "wechatpay" : "alipay"),
            evidenceSnippet: "\(rawValue) · 累计收益 ¥\(digits)"
        )
        draft.interestTotalMinor = total
        return draft
    }
}

extension IngestEngine {
    /// 账户待定时，草稿保留累计数。只有选定账户，才能算出本次要入账的金额。
    func receiveInterest(_ product: InterestProduct, total: Int64, meta: IngestMeta, accounts: [Account]) throws -> IngestItem? {
        let candidates = product.candidates(accounts)
        if let account = try interestAccount(product, candidates: candidates) {
            return try advanceInterest(product, total: total, meta: meta, account: account)
        }
        let reason: PendingReason = candidates.isEmpty ? (product == .bank ? .missingCardTail : .noWalletAccount) : .ambiguousAccount
        let draft = product.draft(total: total)
        try PendingDAO.insert(db, id: newID(), ingestID: meta.ingestID, partIndex: 0, reason: reason,
                              draft: draft, candidates: candidates.map(\.id), duplicateOf: nil, now: now)
        var item = Self.pendingItem(draft, reason: reason, screenshot: true)
        // 累计数不能显示成一笔待入账收入。
        item.amountText = nil
        return item
    }

    private func interestAccount(_ product: InterestProduct, candidates: [Account]) throws -> Account? {
        if product == .bank, let previous = try ScreenChoiceDAO.find(db, pageKey: product.choiceKey, field: .account) {
            // 之前选的卡停用时，即使只剩另一张卡也不能自动换卡。
            return candidates.first { $0.id == previous.value }
        }
        return candidates.count == 1 ? candidates[0] : nil
    }

    func resolveInterest(_ item: PendingItem, accounts: [Account], selected: Account? = nil) throws {
        guard item.source == .screenshot, let draft = item.draft, let total = draft.interestTotalMinor,
              let product = InterestProduct(rawValue: draft.counterparty ?? ""), total >= 0,
              let input = try IngestDAO.meta(db, id: item.ingestID) else { throw BackendError.confirmationNotAllowed }
        let candidates = product.candidates(accounts)
        let account: Account
        if let selected {
            guard candidates.contains(where: { $0.id == selected.id }) else { throw BackendError.accountNotACandidate }
            account = selected
            if product == .bank {
                try ScreenChoiceDAO.pick(db, pageKey: product.choiceKey, field: .account, value: selected.id, rich: true, at: now)
            }
        } else {
            guard let matched = try interestAccount(product, candidates: candidates) else { return }
            account = matched
        }
        let meta = IngestMeta(ingestID: item.ingestID, source: .screenshot, receivedAt: input.receivedAt, processedAt: input.processedAt)
        let recorded = try advanceInterest(product, total: total, meta: meta, account: account) != nil
        _ = try PendingDAO.resolve(db, id: item.id, status: .confirmed, at: now)
        try IngestDAO.updateResult(db, id: item.ingestID, classification: recorded ? .transaction : .balanceSnapshot,
                                   outcome: recorded ? .recorded : .filtered, detail: recorded ? "入账 1 笔" : "累计收益未新增流水",
                                   rawPurgeAfter: now.addingTimeInterval(Double(try retentionDays()) * 86400))
    }

    /// 与流水共用 Database.write 事务，失败后同一次截图可以重试。不走付款的同额合并、转帐配对。
    private func advanceInterest(_ product: InterestProduct, total: Int64, meta: IngestMeta, account: Account) throws -> IngestItem? {
        let date = meta.receivedAt ?? meta.processedAt
        let last = try InterestReadingDAO.latest(db, accountID: account.id, product: product.rawValue)
        if let last, date <= last.capturedAt || total <= last.totalMinor { return nil }
        try InterestReadingDAO.save(db, accountID: account.id, product: product.rawValue, totalMinor: total, capturedAt: date)
        guard let last else { return nil }
        let record = LedgerRecord(
            id: newID(), accountID: account.id, amountMinor: total - last.totalMinor, currency: .cny, direction: .inflow,
            kind: .interestIncome, status: .posted, counterparty: product.rawValue, transactionTime: nil,
            receivedAt: date, processedAt: meta.processedAt, source: .screenshot, ingestID: meta.ingestID, partIndex: 0,
            bankReference: nil, balanceAfterMinor: nil, includedFeeMinor: nil,
            note: product.note(from: last.capturedAt, to: date, calendar: calendar), transferGroupID: nil, relatedRecordID: nil
        )
        guard try RecordDAO.insertIfAbsent(db, record, dedupeKey: "interest|" + meta.ingestID, now: now) else {
            throw BackendError.alreadyResolved
        }
        try RecordDAO.addEvidence(db, recordID: record.id, ingestID: meta.ingestID, source: .screenshot, at: now)
        try AccountDAO.noteSuccess(db, id: account.id, at: now, source: .screenshot)
        try Categorizer(db: db, calendar: calendar).categorize(recordID: record.id)
        return IngestItem(cardTail: account.isCard ? account.last4 : nil, kind: record.kind, status: record.status,
                          amountMinor: record.amountMinor, currency: .cny, amountText: nil, result: .recorded, recordID: record.id,
                          accountTitle: account.isCard ? nil : account.displayTitle, counterparty: record.counterparty)
    }
}

extension LedgerRecord {
    var isInterestScreenshot: Bool { source == .screenshot && kind == .interestIncome }
}
