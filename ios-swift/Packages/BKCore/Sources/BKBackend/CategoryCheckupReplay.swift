import Foundation
import BKModel
import BKDatabase

/// 分类建议体检（ADR 0017）：把已经有分类的流水按时间从早到晚放进一个临时的内存数据库，
/// 每一笔先用它之前的记录算出建议（和待分类面板、记账结果通知用的是同一个 `CategoryLearner`），再记上它的分类、学一次。
/// 只读用户的账本，不改它，也不碰学到的规律。
///
/// 只给用户自己选的分类打分：自动归的、通知写明的（手续费、扣息、工资、利息）、退款和现在隐藏的分类不算，
/// 但这些流水照样放进临时数据库，「常用分类」和用户的账本里一样。
/// 看不到用户当时一步步怎么点的，只按最后的分类学。
///
/// 另外一段「旧账熟店」（`importedReplay`）回放从别的 App 导入的流水，比三餐的甲、乙两种和候选加不加旧账
enum CategoryCheckupReplay {
    /// 看连续选几次就自动归类会怎样：现在是 3 次，另外算 2 次
    static let streaks = [CategoryLearner.autoStreak, 2]

    static func run(_ db: SQLiteConnection, now: Date, calendar: Calendar) throws -> CategoryCheckup {
        let categories = try CategoryDAO.all(db)
        let tree = CategoryTree(categories)
        let records = try RecordDAO.categorized(db, includingAuto: true)

        let replay = try SQLiteConnection(path: ":memory:")
        try Migrations.migrate(replay)
        return try replay.immediateTransaction {
            try replay.execute("DELETE FROM categories")
            for category in categories { try CategoryDAO.insert(replay, category, now: now) }
            let learner = CategoryLearner(db: replay, calendar: calendar)
            var result = CategoryCheckup(autoFiling: streaks.map { CategoryCheckup.AutoFiling(streak: $0) })
            for record in records {
                if let chosen = chosenCategory(record, tree: tree) {
                    try score(record, chosen: chosen, learner: learner, tree: tree, into: &result)
                    _ = try RecordDAO.insertIfAbsent(replay, record, dedupeKey: record.id, now: now)
                    try learner.learn(record, categoryID: chosen.id, at: record.effectiveAt)
                } else {
                    _ = try RecordDAO.insertIfAbsent(replay, record, dedupeKey: record.id, now: now)
                }
            }
            result.imported = try importedReplay(db, categories: categories, tree: tree, now: now, calendar: calendar)
            return result
        }
    }

    /// 旧账熟店（计划 imported-merchant-category R07）：导入的流水（`ImportedHistory` 收的那些）按时间从早到晚回放，
    /// 每笔当成一张店名是它的店名的新截图，只用它之前的旧账，算会不会自动归、归成什么，跟它的分类不一样算归错。
/// 自动归用的是乙（3 笔都是三餐就在饭点归那一餐，用户 12-21 定），甲（3 笔分类完全一样才归）只在这里另算，留着对比；
    /// 再看候选第 1 个是不是它的分类，不加旧账（小词库、分类顺序）和加旧账各算一次。
    /// 只给这些打分：分类是用户自己选的（`chosenCategory`）、认得出店名、时间不是正好 0 点 0 分 0 秒（只有日期的，当截图时间永远不在饭点）。
    /// 不打分的照样当后面几笔的历史。饭点用账本现在的（`MealTimes.load`）。在另一个空的内存数据库里算：Tacito 学到的不算进来
    static func importedReplay(
        _ db: SQLiteConnection, categories: [LedgerCategory], tree: CategoryTree, now: Date, calendar: Calendar
    ) throws -> CategoryCheckup.Imported {
        let names = Set(categories.map(\.name))
        let times = try MealTimes.load(db, tree: tree, calendar: calendar)
        let records = try RecordDAO.inRange(db, from: .distantPast, to: .distantFuture)
            .filter { $0.source == .imported && $0.status == .posted && $0.entryType != .transfer && !CategoryLearner.ruleKinds.contains($0.kind) }
            .sorted { ($0.effectiveAt, $0.id) < ($1.effectiveAt, $1.id) }

        let empty = try SQLiteConnection(path: ":memory:")
        try Migrations.migrate(empty)
        try empty.execute("DELETE FROM categories")
        for category in categories { try CategoryDAO.insert(empty, category, now: now) }
        var history = ImportedHistory()
        var result = CategoryCheckup.Imported()
        for record in records {
            let merchant = ImportedHistory.merchant(record, categoryNames: names)
            if let merchant, let chosen = chosenCategory(record, tree: tree), !atMidnight(record, calendar: calendar) {
                result.scored += 1
                var blank = uncategorized(record)
                blank.counterparty = ImportedHistory.storeName(counterparty: record.counterparty, note: record.note, categoryNames: names)
                let learner = CategoryLearner(db: empty, calendar: calendar, times: times, imported: history)
                if let filed = try learner.autoCategory(for: blank, tree: tree) {
                    let wrong = filed != chosen ? 1 : 0
                    result.anyMeal.filed += 1
                    result.anyMeal.wrong += wrong
                    // 甲只在 3 笔分类完全一样时归，归的跟乙一样；不同的几餐乙归、甲不归
                    let recent = history.uses(merchant).prefix(CategoryLearner.autoStreak)
                    if Set(recent.map(\.categoryID)).count == 1 {
                        result.sameCategory.filed += 1
                        result.sameCategory.wrong += wrong
                    }
                }
                let without = CategoryLearner(db: empty, calendar: calendar, times: times, imported: ImportedHistory())
                if try without.suggestions(for: blank, tree: tree).categories.first == chosen { result.firstWithout += 1 }
                if try learner.suggestions(for: blank, tree: tree).categories.first == chosen { result.firstWith += 1 }
            } else {
                result.skipped += 1
            }
            if let merchant {
                history.add(ImportedHistory.Use(categoryID: record.categoryID, at: record.effectiveAt, id: record.id), merchant: merchant)
            }
        }
        return result
    }

    /// 时间正好是 0 点 0 分 0 秒：只有日期的旧账导入后是这样
    static func atMidnight(_ record: LedgerRecord, calendar: Calendar) -> Bool {
        let c = calendar.dateComponents([.hour, .minute, .second], from: record.effectiveAt)
        return c.hour == 0 && c.minute == 0 && c.second == 0
    }

    /// 用户自己选的、现在还能选到的分类；其余的不打分
    static func chosenCategory(_ record: LedgerRecord, tree: CategoryTree) -> LedgerCategory? {
        guard !record.categoryAuto, !CategoryLearner.ruleKinds.contains(record.kind), let category = tree.category(record.categoryID),
              category.type != .transfer, category.type == CategoryType(record.entryType), !category.locked, !category.hidden,
              tree.category(category.parentID)?.hidden != true else { return nil }
        return category
    }

    /// 这一笔还没分类时的样子。没配对的转账在选分类之前还没确认对方（选了分类才算转给别人）
    static func uncategorized(_ record: LedgerRecord) -> LedgerRecord {
        var blank = record
        blank.categoryID = nil
        blank.categoryAuto = false
        if blank.transferGroupID == nil, blank.transferParty == .other, blank.kind == .transferIn || blank.kind == .transferOut {
            blank.transferParty = nil
        }
        return blank
    }

    private static func score(
        _ record: LedgerRecord, chosen: LedgerCategory, learner: CategoryLearner, tree: CategoryTree, into result: inout CategoryCheckup
    ) throws {
        let blank = uncategorized(record)
        let suggestions = try learner.suggestions(for: blank, tree: tree)
        // 没确认对方的转账不自动归类（`Categorizer`）
        var auto: [Int: LedgerCategory] = [:]
        if !blank.needsTransferConfirmation {
            for streak in streaks { auto[streak] = try learner.autoCategory(for: blank, tree: tree, streak: streak) }
        }
        let picker = suggestions.picker
        let tapCount = auto[CategoryLearner.autoStreak] == chosen ? 0 : taps(chosen, picker: picker)

        var score = CategoryCheckup.Score(count: 1, taps: tapCount)
        if suggestions.categories.first == chosen { score.first = 1 }
        if suggestions.categories.contains(chosen) { score.panel = 1 }
        if picker.onFirstPage(chosen.id) { score.notification = 1 }

        add(score, to: &result.all)
        if learner.merchant(of: blank) != nil {
            add(score, to: &result.withMerchant)
        } else {
            add(score, to: &result.withoutMerchant)
        }
        if record.source != .manual { result.automatic += 1 }
        for index in result.autoFiling.indices {
            guard let filed = auto[result.autoFiling[index].streak] else { continue }
            result.autoFiling[index].filed += 1
            if filed != chosen { result.autoFiling[index].wrong += 1 }
        }
    }

    private static func add(_ score: CategoryCheckup.Score, to total: inout CategoryCheckup.Score) {
        total.count += score.count
        total.first += score.first
        total.panel += score.panel
        total.notification += score.notification
        total.taps += score.taps
    }

    /// 在记账结果通知上把这笔选成 `chosen` 要点几下：长按通知算一下，再加上翻页、点大类、点小类（`NotificationPicker.taps`，ADR 0020）
    static func taps(_ chosen: LedgerCategory, picker: NotificationPicker) -> Int {
        1 + (picker.taps(to: chosen.id) ?? 0)
    }
}
