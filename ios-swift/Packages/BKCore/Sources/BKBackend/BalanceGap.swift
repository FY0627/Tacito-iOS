import Foundation
import BKModel
import BKDatabase

/// 校准余额时的差额（计划 balance-gap）：填的数和账上的不一样，差的那部分记成「没记上」，算进统计。
///
/// 一次校准存一行 `BalanceCheck`；同一个账户、币种、月份的几次加起来是一笔流水：少的和多的相抵，合计少是支出，多是收入，正好抵掉就没有。
/// 流水的时间是这个月最后一次校准的时刻，不晚于校准余额的时间，所以记它、改它、删它都不动余额。
struct BalanceGap {
    /// 合成一笔的范围
    struct Group: Hashable {
        var accountID: String
        var currency: CurrencyCode
        var month: String
    }

    let db: SQLiteConnection
    let calendar: Calendar
    let newID: () -> String

    /// 在「卡片信息 › 编辑」里填了现在的余额：该算差额时存一行，返回要更新的那一组。要在写新的校准余额之前调用。
    /// `account` 是改之前的样子，`edit` 是这次的改动。返回 nil 是不算差额，只更新校准余额
    func check(_ account: Account, _ edit: AccountEdit, currency: CurrencyCode, enteredMinor: Int64, at now: Date) throws -> Group? {
        guard account.cardType != .credit, !account.archived, !account.deleted,
              edit.cardType == account.cardType, edit.currency == account.currency,
              Set(Account.normalizedExtras(edit.extraCurrencies, primary: edit.currency)) == Set(account.extraCurrencies),
              let start = account.filledBalance(currency) else { return nil }
        let charges = ChargeCalculator(db: db, calendar: calendar)
        guard let summary = try LedgerBackend.balanceSummaries(db, account: account, charges: charges).first(where: { $0.currency == currency }),
              let derived = summary.ledgerDerivedMinor, summary.unconvertedCount == 0, enteredMinor != derived else { return nil }
        let gap = enteredMinor - derived
        let c = calendar.dateComponents([.year, .month], from: now)
        let group = Group(accountID: account.id, currency: currency, month: String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0))
        try BalanceCheckDAO.insert(db, BalanceCheck(
            id: newID(), accountID: account.id, currency: currency, month: group.month, startMinor: start.amountMinor, startAt: start.at,
            endMinor: enteredMinor, endAt: now, originalGapMinor: gap, gapMinor: gap
        ))
        return group
    }

    /// 写事务提交前：那段时间里的流水动过的，差额重算，写回「没记上」。没动过的不算
    func refresh() throws {
        let stale = try BalanceCheckDAO.stale(db)
        guard !stale.isEmpty else { return }
        let charges = ChargeCalculator(db: db, calendar: calendar)
        var waiting: Set<String> = []
        var groups: Set<Group> = []
        for check in stale {
            guard let account = try AccountDAO.find(db, id: check.accountID), let gap = try currentGap(check, account: account, charges: charges) else {
                waiting.insert(check.id)
                continue
            }
            guard gap != check.gapMinor else { continue }
            try BalanceCheckDAO.setGap(db, id: check.id, gap)
            groups.insert(Group(accountID: check.accountID, currency: check.currency, month: check.month))
        }
        for group in groups { try sync(group) }
        // 写「没记上」那笔也会标上；它不影响差额，一起清掉
        try BalanceCheckDAO.clearStale(db, waiting: waiting)
    }

    /// 填的数减「上次校准的数加上中间的流水」，只在 0 和当初的差额之间。有外币没汇率时算不出来，是 nil
    private func currentGap(_ check: BalanceCheck, account: Account, charges: ChargeCalculator) throws -> Int64? {
        let currencies = account.currencies
        var total = check.startMinor
        for record in try BalanceCheckDAO.records(db, in: check) where record.chargedCurrency(in: currencies) == check.currency {
            let amount: Int64
            if record.currency == check.currency {
                amount = record.amountMinor
            } else if let value = try charges.charge(record, to: check.currency).amountMinor {
                amount = value
            } else {
                return nil
            }
            total += record.direction == .inflow ? amount : -amount
        }
        let gap = check.endMinor - total
        return check.originalGapMinor < 0 ? min(0, max(check.originalGapMinor, gap)) : max(0, min(check.originalGapMinor, gap))
    }

    /// 这一组的差额加起来，写回那笔「没记上」：没有就新记，合计是 0 就删掉
    func sync(_ group: Group) throws {
        let checks = try BalanceCheckDAO.active(db, accountID: group.accountID, currency: group.currency, month: group.month)
        guard let endAt = checks.map(\.endAt).max() else { return }
        let total = checks.reduce(0) { $0 + $1.gapMinor }
        let existing = try checks.lazy.compactMap(\.recordID).first.flatMap { try RecordDAO.find(db, id: $0) }
        // 先断开再改：连着的时候改它，算用户动过（迁移 20 的触发器）
        try BalanceCheckDAO.setRecord(db, checks.map(\.id), nil)
        guard total != 0 else {
            if let existing {
                try RecordDAO.delete(db, id: existing.id)
                try IngestDAO.delete(db, id: existing.ingestID)
            }
            return
        }
        let direction: FlowDirection = total < 0 ? .outflow : .inflow
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: endAt)
        let time = WallClock(year: c.year, month: c.month, day: c.day, hour: c.hour, minute: c.minute)
        let category = CategoryTree(try CategoryDAO.all(db)).category(autoKey: total < 0 ? CategoryKey.gapExpense : CategoryKey.gapIncome)?.id
        let recordID: String
        if var record = existing {
            record.amountMinor = abs(total)
            record.direction = direction
            record.transactionTime = time
            record.receivedAt = endAt
            record.categoryID = category
            try RecordDAO.update(db, record)
            recordID = record.id
        } else {
            let ingestID = newID()
            recordID = newID()
            try IngestDAO.insertBalanceGap(db, id: ingestID, at: endAt)
            _ = try RecordDAO.insertIfAbsent(db, LedgerRecord(
                id: recordID, accountID: group.accountID, amountMinor: abs(total), currency: group.currency, direction: direction, kind: .other,
                status: .posted, counterparty: nil, transactionTime: time, receivedAt: endAt, processedAt: endAt, source: .balanceGap,
                ingestID: ingestID, partIndex: 0, bankReference: nil, balanceAfterMinor: nil, includedFeeMinor: nil, note: "",
                transferGroupID: nil, relatedRecordID: nil, categoryID: category
            ), dedupeKey: "g|" + recordID, now: endAt)
            try RecordDAO.addEvidence(db, recordID: recordID, ingestID: ingestID, source: .balanceGap, at: endAt)
        }
        try BalanceCheckDAO.setRecord(db, checks.map(\.id), recordID)
    }
}
