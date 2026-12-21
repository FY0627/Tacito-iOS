import Foundation
import BKModel
import BKDatabase

/// 在本机学习分类（ADR 0017、ADR 0026）：记下用户给每个商户选过什么，用来排候选；连续选同一个分类才自动归类。
/// 不联网。看不出商户的（`MerchantName.key` 是 nil）不学习、不自动归类，只按常用分类排序。
///
/// 按时段分开记（`MealSlot`）：每次选择同时记在「这个商户」和「这个商户在这个时段」下面。
/// 自动归类先看这个时段连续选的，再看不分时段连续选的，所以不是饭点时选了一次别的，饭点照样自动归类。
/// 都不够时，这家店别的饭点学会了一餐，这个饭点就是这个饭点的那一餐。
/// 学到的是早餐、午餐、晚餐之一时，换到别的饭点就是那一餐，不是饭点不自动归。
/// 没学过的商户，小词库（`CategoryLexicon`）猜的分类排在推荐第一个，只排序不自动归。
/// 所有函数都在 `Database.read/write` 的闭包里执行。
struct CategoryLearner {
    /// 连续选几次同一个分类，下一笔才自动归类
    static let autoStreak = 3
    /// 待分类面板的候选最多几个
    static let suggestionLimit = 4
    /// 灵动岛第 1 页的推荐几个（ADR 0024）
    static let quickLimit = LiveCategoryPicker.quickCount
    /// 这些性质的分类是通知写明的，或者跟着原交易，不是用户的选择
    static let ruleKinds: Set<TransactionKind> = [.fee, .interestCharge, .salary, .interestIncome, .refund, .reversal]
    /// 时段接在商户后面记（「商户」+ 这个字符 + 时段），和不分时段的分开
    static let slotSeparator = "\u{1F}"
    /// 旧账最近 3 笔是不同的几餐时怎么归：R07 比完再定，先用甲
    static let importedMealRule = ImportedMealRule.sameCategory

    let db: SQLiteConnection
    let calendar: Calendar
    /// 一次回放很多笔时先算好的饭点；nil 时每次按账本算
    var times: MealTimes?
    /// 旧账里每家店用过的分类（`ImportedHistory`）；nil 时每次按账本读。体检回放时一笔笔加进去
    var imported: ImportedHistory?

    init(db: SQLiteConnection, calendar: Calendar, times: MealTimes? = nil, imported: ImportedHistory? = nil) {
        self.db = db
        self.calendar = calendar
        self.times = times
        self.imported = imported
    }

    /// 「类型|商户」：同一个对方的支出和收入分开学
    func merchant(of record: LedgerRecord) -> String? {
        MerchantName.key(record.counterparty).map { "\(CategoryType(record.entryType).rawValue)|\($0)" }
    }

    /// 这一笔在哪个时段
    func slot(of record: LedgerRecord, tree: CategoryTree) throws -> MealSlot {
        let times = try self.times ?? MealTimes.load(db, tree: tree, calendar: calendar)
        return times.slot(minute: MealTimes.minuteOfDay(record, calendar: calendar))
    }

    static func slotKey(_ merchant: String, _ slot: MealSlot) -> String {
        merchant + slotSeparator + slot.rawValue
    }

    /// 用户给这笔选了分类；`previous` 是这笔原来的分类
    /// 从别的 App 导入的不学（用户 12-17：导入的只给人看），以后在 Tacito 里改了它的分类也不学
    func learn(_ record: LedgerRecord, categoryID: String, replacing previous: String? = nil, at time: Date) throws {
        guard !Self.ruleKinds.contains(record.kind), record.source != .imported, let merchant = merchant(of: record) else { return }
        try learn(key: merchant, categoryID: categoryID, replacing: previous, at: time)
        try learnSlot(record, merchant: merchant, categoryID: categoryID, replacing: previous, at: time)
    }

    /// 只记到时段上（时段是后来加的：以前学过的按流水回放一遍补上，`LedgerBackend.seedCategoryLearning`）
    func learnSlot(_ record: LedgerRecord, categoryID: String, at time: Date) throws {
        guard !Self.ruleKinds.contains(record.kind), record.source != .imported, let merchant = merchant(of: record) else { return }
        try learnSlot(record, merchant: merchant, categoryID: categoryID, replacing: nil, at: time)
    }

    private func learnSlot(_ record: LedgerRecord, merchant: String, categoryID: String, replacing previous: String?, at time: Date) throws {
        let slot = try slot(of: record, tree: CategoryTree(try CategoryDAO.all(db)))
        try learn(key: Self.slotKey(merchant, slot), categoryID: categoryID, replacing: previous, at: time)
    }

    private func learn(key: String, categoryID: String, replacing previous: String?, at time: Date) throws {
        if let latest = try MerchantCategoryDAO.picks(db, merchant: key).first?.categoryID {
            // 选了大类，最近选的是它下面的小类：不算改主意，这一笔可能接着选小类
            if try CategoryDAO.find(db, id: latest)?.parentID == categoryID { return }
            // 这一笔刚选了大类，接着选它下面的小类：两步算一次选择
            if latest == previous, try CategoryDAO.find(db, id: categoryID)?.parentID == latest {
                try MerchantCategoryDAO.refine(db, merchant: key, from: latest, to: categoryID, at: time)
                return
            }
        }
        try MerchantCategoryDAO.addPick(db, merchant: key, categoryID: categoryID, at: time)
    }

    /// 连续选够次数时可以自动归的分类。`streak` 只有体检时改，看换个次数会怎样。
    /// 先看这个时段连续选的；再看不分时段连续选的，学到的是三餐之一时换成这个时段的那一餐，不是饭点不自动归；
    /// 都不够时看这家店别的饭点（`otherMealTimeCategory`）
    func autoCategory(
        for record: LedgerRecord, tree: CategoryTree, streak: Int = Self.autoStreak, mealRule: ImportedMealRule = Self.importedMealRule
    ) throws -> LedgerCategory? {
        try autoDecision(for: record, tree: tree, streak: streak, mealRule: mealRule).0
    }

    /// 这家店在 Tacito 里选过分类（`MerchantCategoryDAO` 里有不分时段的「类型|店名键」）就只看 Tacito 的，不够连续 3 次也不看旧账；
    /// 一次都没选过才看旧账（`importedDecision`，计划 imported-merchant-category R03）。自动归的不写这张表，用户改了一笔才算选过
    /// `mealRule` 只有体检时改，比甲、乙两种
    func autoDecision(
        for record: LedgerRecord, tree: CategoryTree, streak: Int = Self.autoStreak, mealRule: ImportedMealRule = Self.importedMealRule
    ) throws -> (LedgerCategory?, DiagnosticReason) {
        guard let merchant = merchant(of: record) else { return (nil, .noMerchant) }
        let slot = try slot(of: record, tree: tree)
        let type = CategoryType(record.entryType)
        guard try !MerchantCategoryDAO.picks(db, merchant: merchant).isEmpty else {
            return try importedDecision(merchant: merchant, slot: slot, type: type, tree: tree, mealRule: mealRule)
        }
        let learned = try learnedDecision(merchant: merchant, slot: slot, type: type, tree: tree, streak: streak)
        if learned.0 == nil, let meal = try otherMealTimeCategory(merchant: merchant, slot: slot, type: type, tree: tree, streak: streak) {
            return (meal, .learnedCategory)
        }
        return learned
    }

    /// 旧账里这家店最近 `autoStreak` 笔（按交易时间，不看几点）（计划 imported-merchant-category R02、R04）：
    /// - 不到 3 笔，或者有一笔现在没有分类、分类隐藏了、删了（算不一致）：不归；
    /// - 3 笔分类一样：不是三餐的归它；是三餐之一，这一笔在饭点归这个饭点的那一餐，不在饭点不归；
    /// - 3 笔是不同的几餐：甲不归；乙在饭点归这个饭点的那一餐，不在饭点不归；
    /// - 别的（三餐混着别的分类、几个不同的分类）：不归。
    /// 饭点只看这一笔的时间（`slot`）
    private func importedDecision(
        merchant: String, slot: MealSlot, type: CategoryType, tree: CategoryTree, mealRule: ImportedMealRule
    ) throws -> (LedgerCategory?, DiagnosticReason) {
        let recent = try importedHistory().uses(merchant).prefix(Self.autoStreak)
        guard recent.count == Self.autoStreak else { return (nil, .shortHistory) }
        let categories = recent.compactMap { $0.categoryID.flatMap { usable($0, type: type, tree: tree) } }
        guard categories.count == recent.count else { return (nil, Set(recent.map(\.categoryID)).count == 1 ? .noUsableCategory : .shortHistory) }
        let meals = categories.map(MealSlot.meal(of:))
        let filed: LedgerCategory?
        if Set(categories.map(\.id)).count == 1 {
            filed = meals[0] == nil ? categories[0] : mealCategory(for: slot, type: type, tree: tree)
        } else if mealRule == .anyMeal, meals.allSatisfy({ $0 != nil }) {
            filed = mealCategory(for: slot, type: type, tree: tree)
        } else {
            return (nil, .shortHistory)
        }
        return (filed, filed == nil ? .noUsableCategory : .learnedCategory)
    }

    func importedHistory() throws -> ImportedHistory {
        try imported ?? ImportedHistory.load(db, categoryNames: Set(CategoryDAO.all(db).map(\.name)))
    }

    /// 这个时段连续选的，再看不分时段连续选的
    private func learnedDecision(
        merchant: String, slot: MealSlot, type: CategoryType, tree: CategoryTree, streak: Int
    ) throws -> (LedgerCategory?, DiagnosticReason) {
        func decision(_ category: LedgerCategory?) -> (LedgerCategory?, DiagnosticReason) {
            (category, category == nil ? .noUsableCategory : .learnedCategory)
        }
        if let latest = try MerchantCategoryDAO.picks(db, merchant: Self.slotKey(merchant, slot)).first, latest.streak >= streak {
            return decision(usable(latest.categoryID, type: type, tree: tree))
        }
        guard let latest = try MerchantCategoryDAO.picks(db, merchant: merchant).first, latest.streak >= streak else { return (nil, .shortHistory) }
        guard let category = usable(latest.categoryID, type: type, tree: tree) else { return (nil, .noUsableCategory) }
        guard MealSlot.meal(of: category) != nil else { return decision(category) }
        return decision(mealCategory(for: slot, type: type, tree: tree))
    }

    /// 上面两样都不归、这一笔在饭点时（ADR 0026 修订 2026-12-19）：这家店别的饭点连续选够了三餐之一，就是这个饭点的那一餐。
    /// 中午 3 次午餐、下午买过一次日用品（不分时段的断了），晚上照样归晚餐。
    /// 这家店这个饭点最近选的不是三餐（比如晚上买过日用品）时不归
    private func otherMealTimeCategory(merchant: String, slot: MealSlot, type: CategoryType, tree: CategoryTree, streak: Int) throws -> LedgerCategory? {
        guard slot != .other else { return nil }
        if let own = try MerchantCategoryDAO.picks(db, merchant: Self.slotKey(merchant, slot)).first,
           let ownCategory = tree.category(own.categoryID), MealSlot.meal(of: ownCategory) == nil { return nil }
        for other in [MealSlot.breakfast, .lunch, .dinner] where other != slot {
            guard let latest = try MerchantCategoryDAO.picks(db, merchant: Self.slotKey(merchant, other)).first, latest.streak >= streak,
                  let learned = tree.category(latest.categoryID), MealSlot.meal(of: learned) != nil else { continue }
            return mealCategory(for: slot, type: type, tree: tree)
        }
        return nil
    }

    /// 这个时段的那一餐（默认分类里的早餐、午餐、晚餐）；不是饭点、或者那一餐的分类不能用时是 nil
    func mealCategory(for slot: MealSlot, type: CategoryType, tree: CategoryTree) -> LedgerCategory? {
        slot.mealKey.flatMap { tree.category(autoKey: $0) }.flatMap { usable($0.id, type: type, tree: tree) }
    }

    /// 这笔的候选：这个商户这个时段选过的、不分时段选过的（三餐换成这个时段的那一餐），旧账里这家店用过的（`importedCategories`），
    /// 这两样都没有时小词库猜的，
    /// 再用常用分类补齐（这个时段常用的在前），再不够按分类的顺序。
    /// 不用选的（转帐、已经有分类的）没有候选；自动归的可以改，面板的候选里去掉现在这个分类。
    /// 通知上的大类（`groups`，ADR 0020）用同一个顺序：全部能选的大类都在，选过、常用的在前；每个大类的小类也是选过、常用的在前，其余按分类顺序
    func suggestions(for record: LedgerRecord, tree: CategoryTree) throws -> CategorySuggestions {
        let type = CategoryType(record.entryType)
        guard record.status == .posted, type != .transfer, record.categoryID == nil || record.categoryAuto else { return CategorySuggestions() }
        let times = try self.times ?? MealTimes.load(db, tree: tree, calendar: calendar)
        let slot = times.slot(minute: MealTimes.minuteOfDay(record, calendar: calendar))
        let chosen = try learnedCategories(for: record, slot: slot, tree: tree)
        var seen = Set(chosen)
        // 旧账用过的接在 Tacito 选过的后面，挤不掉它们；跟选过的一样算「这个商户选过的」（预先选好、`learnedIDs`）
        let learned = chosen + (try importedCategories(for: record, slot: slot, tree: tree)).filter { seen.insert($0).inserted }
        let guessed = learned.isEmpty ? CategoryLexicon.guess(record.counterparty, type: type, slot: slot, tree: tree).map { [$0.id] } ?? [] : []
        let frequent = try frequentCategories(type: type, slot: slot, times: times)
        let ordered = learned + guessed + frequent + tree.nodes(type).map(\.id)
        var categories: [LedgerCategory] = []
        var quick: [LedgerCategory] = []
        var parents: [LedgerCategory] = []
        for id in ordered {
            guard let category = usable(id, type: type, tree: tree), !category.locked else { continue }
            if quick.count < Self.quickLimit, id != record.categoryID, !quick.contains(category) {
                quick.append(category)
                if categories.count < Self.suggestionLimit { categories.append(category) }
            }
            if let top = tree.topLevel(id), !top.locked, !parents.contains(top) { parents.append(top) }
        }
        // 小类：在上面的顺序里出现得早的在前，没出现的按分类顺序
        let rank = Dictionary(ordered.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        let nodes = tree.nodes(type)
        let groups = parents.map { parent in
            let children = (nodes.first { $0.id == parent.id }?.children ?? []).enumerated()
                .sorted { (rank[$0.element.id] ?? Int.max, $0.offset) < (rank[$1.element.id] ?? Int.max, $1.offset) }
                .map(\.element)
            return CategoryGroup(parent: parent, children: children)
        }
        let first = categories.first?.id
        let preferred = record.categoryID == nil && !record.needsTransferConfirmation && learned.contains { $0 == first } ? first : nil
        return CategorySuggestions(
            categories: categories, groups: groups, preferredID: preferred, autoCategory: tree.category(record.categoryID),
            quick: quick, learnedIDs: Set(learned + frequent)
        )
    }

    /// 这个商户选过的分类：这个时段选过的在前，再是不分时段的（三餐换成这个时段的那一餐），各自最近选的在前
    private func learnedCategories(for record: LedgerRecord, slot: MealSlot, tree: CategoryTree) throws -> [String] {
        guard let merchant = merchant(of: record) else { return [] }
        let type = CategoryType(record.entryType)
        let inSlot = try MerchantCategoryDAO.picks(db, merchant: Self.slotKey(merchant, slot)).map(\.categoryID)
        let meal = mealCategory(for: slot, type: type, tree: tree)?.id
        let overall = try MerchantCategoryDAO.picks(db, merchant: merchant).map(\.categoryID).map { id -> String in
            guard let meal, let category = tree.category(id), MealSlot.meal(of: category) != nil else { return id }
            return meal
        }
        var seen = Set<String>()
        return (inSlot + overall).filter { seen.insert($0).inserted }
    }

    /// 旧账里这家店用过的分类（计划 imported-merchant-category R08）：认店照 `ImportedHistory`，按分类去重，最近用的在前；
    /// 三餐之一在饭点换成这个饭点的那一餐，不在饭点保持原样。隐藏、删掉、锁住的由 `suggestions` 跳过
    private func importedCategories(for record: LedgerRecord, slot: MealSlot, tree: CategoryTree) throws -> [String] {
        guard let merchant = merchant(of: record) else { return [] }
        let meal = mealCategory(for: slot, type: CategoryType(record.entryType), tree: tree)?.id
        var seen = Set<String>()
        return try importedHistory().uses(merchant).compactMap(\.categoryID).map { id -> String in
            guard let meal, let category = tree.category(id), MealSlot.meal(of: category) != nil else { return id }
            return meal
        }.filter { seen.insert($0).inserted }
    }

    /// 最近用得多的分类：饭点时这个饭点用得多的在前，再按全天用得多的，一样多时最近用的在前。
    /// 不是饭点的时候各种事都有（下午买东西、交话费），不按时段排
    private func frequentCategories(type: CategoryType, slot: MealSlot, times: MealTimes) throws -> [String] {
        var inSlot: [String: Int] = [:]
        var overall: [String: Int] = [:]
        var latest: [String: Int] = [:]
        for (index, record) in try RecordDAO.recentCategorized(db, type: type).enumerated() {
            guard let id = record.categoryID else { continue }
            overall[id, default: 0] += 1
            if latest[id] == nil { latest[id] = index }
            if slot != .other, times.slot(minute: MealTimes.minuteOfDay(record, calendar: calendar)) == slot { inSlot[id, default: 0] += 1 }
        }
        return overall.keys.sorted { a, b in
            let slotA = inSlot[a] ?? 0, slotB = inSlot[b] ?? 0
            if slotA != slotB { return slotA > slotB }
            if overall[a] != overall[b] { return overall[a] ?? 0 > overall[b] ?? 0 }
            if latest[a] != latest[b] { return latest[a] ?? 0 < latest[b] ?? 0 }
            return a < b
        }
    }

    /// 隐藏的分类（包括隐藏的大类下面的小类）不能用
    private func usable(_ id: String, type: CategoryType, tree: CategoryTree) -> LedgerCategory? {
        guard let category = tree.category(id), category.type == type, !category.hidden, tree.category(category.parentID)?.hidden != true else { return nil }
        return category
    }
}

/// 旧账最近 3 笔是不同的几餐（比如早餐、午餐、午餐）时怎么归（计划 imported-merchant-category R04，R07 在体检里比）。
/// 3 笔是同一餐、同一个别的分类、三餐混着别的分类时两种一样
enum ImportedMealRule: String, Sendable, CaseIterable {
    /// 甲（保守）：3 笔分类完全一样才归，早餐和午餐算不一样
    case sameCategory
    /// 乙：3 笔都是三餐之一就行，这家店是吃饭的地方；截图在饭点归这个饭点的那一餐
    case anyMeal
}

/// 从别的记账 App 导进来的旧账（计划 imported-merchant-category）：每家店用过的分类，按交易时间新的在前。
/// 只看还在账本里的（撤销导入、删掉的就没了）、已入账的支出和收入；通知写明的性质（手续费这些）不算。
/// 分类是现在记在流水上的（导入时映射的，导入后在 Tacito 里改过的就是改后的）。不写进 `MerchantCategoryDAO`
struct ImportedHistory {
    struct Use: Equatable {
        /// nil：这笔现在没有分类
        var categoryID: String?
        var at: Date
        var id: String
    }

    /// 「类型|店名键」（跟 `CategoryLearner.merchant(of:)` 一样）→ 这家店的旧账，新的在前
    private var byMerchant: [String: [Use]] = [:]

    init() {}

    /// 这家店的旧账，新的在前
    func uses(_ merchant: String) -> [Use] { byMerchant[merchant] ?? [] }

    /// 加上比已有的都晚的一笔（体检按时间从早到晚回放时用）
    mutating func add(_ use: Use, merchant: String) {
        byMerchant[merchant, default: []].insert(use, at: 0)
    }

    /// 账本里现在的旧账。`categoryNames`：全部分类的名字（备注跟它一样的不当店名）
    static func load(_ db: SQLiteConnection, categoryNames: Set<String>) throws -> ImportedHistory {
        let ruleKinds = CategoryLearner.ruleKinds.map { "'\($0.rawValue)'" }.joined(separator: ", ")
        let rows = try db.query(
            """
            SELECT r.id, r.counterparty, r.note, r.category_id, r.effective_at, \(RecordDAO.entryTypeSQL) FROM records r
            WHERE r.source = '\(SourceKind.imported.rawValue)' AND r.status = 'posted' AND r.kind NOT IN (\(ruleKinds))
            ORDER BY r.effective_at DESC, r.id DESC
            """,
            []
        ) { row in
            (id: row.string(0), counterparty: row.optionalString(1), note: row.optionalString(2), categoryID: row.optionalString(3),
             at: row.date(4), type: EntryType(rawValue: row.string(5)))
        }
        var history = ImportedHistory()
        // 同一家店的写法常常一样，认过的不再认
        var keys: [String: String?] = [:]
        for row in rows {
            guard let type = row.type, type != .transfer,
                  let name = storeName(counterparty: row.counterparty, note: row.note, categoryNames: categoryNames) else { continue }
            let key: String?
            if let known = keys[name] {
                key = known
            } else {
                key = MerchantName.key(name)
                keys[name] = key
            }
            guard let key else { continue }
            history.byMerchant["\(CategoryType(type).rawValue)|\(key)", default: []].append(Use(categoryID: row.categoryID, at: row.at, id: row.id))
        }
        return history
    }

    /// 旧账这一笔的店名（计划 imported-merchant-category R04）：有交易对方用交易对方；没有用整条备注，但这几种不用：
    /// 有「·」（钱迹的标签接在备注后面，分不出哪段是店名）、有句子里的标点（`sentencePunctuation`）、跟哪个分类的名字一样（「午饭」「超市」是泛称）。
    /// 返回的还要 `MerchantName.key` 认得出是商户（打码账号、纯数字、只有支付渠道、收款码都不是）
    static func storeName(counterparty: String?, note: String?, categoryNames: Set<String>) -> String? {
        if let counterparty = counterparty?.trimmingCharacters(in: .whitespacesAndNewlines), !counterparty.isEmpty { return counterparty }
        guard let note = note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty, !note.contains("·"),
              !note.contains(where: sentencePunctuation.contains), !categoryNames.contains(note) else { return nil }
        return note
    }

    /// 店名里不会有的句子标点
    static let sentencePunctuation: Set<Character> = ["，", "。", "、", "；", "！", "？"]

    /// 旧账这一笔的「类型|店名键」；认不出店名的是 nil
    static func merchant(_ record: LedgerRecord, categoryNames: Set<String>) -> String? {
        let type = record.entryType
        guard type != .transfer, let name = storeName(counterparty: record.counterparty, note: record.note, categoryNames: categoryNames),
              let key = MerchantName.key(name) else { return nil }
        return "\(CategoryType(type).rawValue)|\(key)"
    }
}
