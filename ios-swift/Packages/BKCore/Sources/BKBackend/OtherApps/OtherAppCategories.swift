import Foundation
import BKModel
import BKDatabase

/// 别的 App 的分类落到 Tacito 的哪个分类（理解文档问题 12，用户 12-18 定）。
/// 每家默认的大类落到 Tacito 的大类上，旧小类名字不改，挂到那个大类下面：同名的用 Tacito 的，和大类同名的记在大类上。
/// 表里没有的大类（用户自己加的）照名字找 Tacito 的大类，找不到新建
enum OtherAppCategories {
    /// 千万记账「其他收入」这几个小类不跟着大类走
    struct Override {
        /// Tacito 默认分类的标识
        var top: String
        /// 记在大类上；不然照旧名字挂在下面
        var onTop: Bool
    }

    /// 旧大类 → Tacito 默认大类的标识
    static func groups(_ app: OtherApp, _ type: CategoryType) -> [String: String] {
        switch (app, type) {
        case (.qianwan, .expense): qianwanExpense
        case (.qianwan, .income): qianwanIncome
        case (.qianji, .expense): qianjiExpense
        case (.qianji, .income): qianjiIncome
        default: [:]
        }
    }

    /// 「大类›小类」→ 落到哪里
    static func overrides(_ app: OtherApp, _ type: CategoryType) -> [String: Override] {
        app == .qianwan && type == .income ? qianwanIncomeOverrides : [:]
    }

    private static let qianwanExpense: [String: String] = [
        "食品酒水": "ex.food", "日常消费": "ex.daily", "衣服饰品": "ex.clothes", "休闲娱乐": "ex.fun", "居家物业": "ex.home",
        "人情往来": "ex.gift", "行车交通": "ex.traffic", "学习培训": "ex.study", "其他杂项": "ex.other",
    ]
    /// 「其他收入」里的副业、退款在 Tacito 的「其他」下面新建
    private static let qianwanIncome: [String: String] = ["职业收入": "in.salary", "其他收入": "in.other"]
    private static let qianwanIncomeOverrides: [String: Override] = [
        "职业收入›奖金": Override(top: "in.bonus", onTop: true),
        "其他收入›利息": Override(top: "in.interest", onTop: true),
        "其他收入›理财": Override(top: "in.interest", onTop: true),
        // 12-18 改：股票和钱迹的股票基金一样放进利息理财
        "其他收入›股票": Override(top: "in.interest", onTop: false),
        "其他收入›红包": Override(top: "in.gift", onTop: true),
    ]

    private static let qianjiExpense: [String: String] = [
        "三餐": "ex.food", "零食": "ex.food", "烟酒": "ex.food",
        "衣服": "ex.clothes", "美妆": "ex.clothes",
        "交通": "ex.traffic", "汽车/加油": "ex.traffic",
        "住房": "ex.home", "话费网费": "ex.home", "水电煤": "ex.home", "电器数码": "ex.home",
        "娱乐": "ex.fun", "旅行": "ex.fun", "运动": "ex.fun",
        "日用品": "ex.daily", "学习": "ex.study", "医疗": "ex.medical",
        "发红包": "ex.gift", "请客送礼": "ex.gift",
        "其他": "ex.other",
    ]
    private static let qianjiIncome: [String: String] = [
        "工资": "in.salary", "收红包": "in.gift", "生活费": "in.gift", "股票基金": "in.interest", "外快": "in.other", "其他": "in.other",
    ]

    /// 名字整理：去掉首尾空格，「其它」当「其他」，最多 20 个字（和「我的 › 分类」里加的一样）
    static func clean(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return String((trimmed == "其它" ? "其他" : trimmed).prefix(20))
    }
}

/// 导入时找分类、缺的建上。只建用到的。同名的分类先用没隐藏的；只有隐藏了的就记到它上面，不改它隐不隐藏
/// （「隐藏：记账时不出现，已有记录不变」）
struct ImportCategoryResolver {
    let db: SQLiteConnection
    let app: OtherApp
    let now: Date
    let newID: () -> String
    private(set) var all: [LedgerCategory]
    private(set) var created = 0

    init(db: SQLiteConnection, app: OtherApp, now: Date, newID: @escaping () -> String) throws {
        self.db = db
        self.app = app
        self.now = now
        self.newID = newID
        all = try CategoryDAO.all(db)
    }

    /// 这笔记到哪个分类；没写分类的是 nil（进待分类）
    mutating func resolve(type: CategoryType, group rawGroup: String, name rawName: String) throws -> String? {
        var group = OtherAppCategories.clean(rawGroup)
        var name = OtherAppCategories.clean(rawName)
        if group.isEmpty {
            group = name
            name = ""
        }
        guard !group.isEmpty else { return nil }
        // 记在旧大类本身上的：旧大类的名字当小类
        let leaf = name.isEmpty ? group : name
        var top: LedgerCategory
        var onTop = false
        if let rule = OtherAppCategories.overrides(app, type)[group + "›" + name], let found = defaultTop(rule.top, type: type) {
            top = found
            onTop = rule.onTop
        } else if let id = OtherAppCategories.groups(app, type)[group], let found = defaultTop(id, type: type) {
            top = found
        } else {
            top = try category(type: type, parent: nil, name: group)
        }
        if onTop || leaf == top.name || top.locked { return top.id }
        return try category(type: type, parent: top, name: leaf).id
    }

    /// Tacito 默认的大类；用户删掉了的当没有
    private func defaultTop(_ id: String, type: CategoryType) -> LedgerCategory? {
        all.first { $0.id == id && $0.type == type && $0.isTopLevel }
    }

    /// 这一层里这个名字的分类，没有就建
    private mutating func category(type: CategoryType, parent: LedgerCategory?, name: String) throws -> LedgerCategory {
        let matches = all.filter { $0.type == type && $0.parentID == parent?.id && $0.name == name }
        if let found = matches.first(where: { !$0.hidden }) ?? matches.first { return found }
        let category = LedgerCategory(
            id: newID(), type: type, parentID: parent?.id, name: name, symbol: "tag",
            sortOrder: try CategoryDAO.nextSortOrder(db, type: type, parentID: parent?.id)
        )
        try CategoryDAO.insert(db, category, now: now)
        all.append(category)
        created += 1
        return category
    }
}
