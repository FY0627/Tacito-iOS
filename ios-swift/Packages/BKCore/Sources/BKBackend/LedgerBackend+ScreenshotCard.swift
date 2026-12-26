import BKDatabase
import BKModel

extension LedgerBackend {
    /// 只读试算设置页的虚构支出，不插入流水，也不学习示例选择。
    public func previewSuggestions(_ example: LedgerRecord) async throws -> CategorySuggestions {
        try await database.read { db in
            try CategoryLearner(db: db, calendar: self.calendar)
                .suggestions(for: example, tree: CategoryTree(try CategoryDAO.all(db)))
        }
    }

    /// 和卡包卡面共用币种选择和余额推算。只读本账户，未填写和明确填零分开处理。
    public func receiptBalance(accountID: String) async throws -> AccountBalanceSummary? {
        let calendar = calendar
        return try await database.read { db in
            guard let account = try AccountDAO.find(db, id: accountID), !account.deleted else { return nil }
            let charges = ChargeCalculator(db: db, calendar: calendar)
            let items = try Self.balanceSummaries(db, account: account, charges: charges)
            return AccountBalances(accountID: accountID, items: items).display
        }
    }

    /// 只接受单笔待分类消费。在同一写事务内复核，过期卡片不能覆盖新选择。
    public func confirmCardCategory(for snapshot: RecordDetail, categoryID: String) async throws -> Bool {
        let original = snapshot.row.record
        let sources = Set(snapshot.evidence.map(\.ingestID))
        let now = clock()
        return try await database.write { db in
            guard let current = try RecordDAO.find(db, id: original.id), current == original,
                  current.categoryID == nil, current.orderGroupID == nil, current.transferGroupID == nil,
                  current.status == .posted, current.kind == .purchase, current.direction == .outflow
            else { return false }
            // 合并有时只追加证据，流水字段完全没变。读写在同一个事务内。
            let latest = try RecordDAO.evidence(db, recordID: current.id)
            guard Set(latest.map(\.ingestID)) == sources else { return false }
            let tree = CategoryTree(try CategoryDAO.all(db))
            guard tree.nodes(.expense).contains(where: { node in
                !node.category.locked && (node.id == categoryID || node.children.contains { $0.id == categoryID && !$0.locked })
            }) else { return false }
            try RecordDAO.setCategory(db, ids: [current.id] + RecordDAO.uncategorizedRefundPeers(db, of: current), categoryID: categoryID)
            try CategoryLearner(db: db, calendar: self.calendar).learn(current, categoryID: categoryID, replacing: nil, at: now)
            return true
        }
    }
}
