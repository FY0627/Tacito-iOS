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

    /// R01 侧载体验只接受单笔待分类消费。在同一写事务内复核，过期卡片不能覆盖新选择。
    public func confirmCardCategory(for original: LedgerRecord, categoryID: String) async throws -> Bool {
        let now = clock()
        return try await database.write { db in
            guard let current = try RecordDAO.find(db, id: original.id), current == original,
                  current.categoryID == nil, current.orderGroupID == nil, current.transferGroupID == nil,
                  current.status == .posted, current.kind == .purchase, current.direction == .outflow
            else { return false }
            let tree = CategoryTree(try CategoryDAO.all(db))
            guard tree.nodes(.expense).contains(where: { node in
                !node.category.locked && (node.id == categoryID || node.children.contains { $0.id == categoryID && !$0.locked })
            }) else { return false }
            try RecordDAO.setCategory(db, ids: [current.id], categoryID: categoryID)
            try CategoryLearner(db: db, calendar: self.calendar).learn(current, categoryID: categoryID, replacing: nil, at: now)
            return true
        }
    }
}
