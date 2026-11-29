import Foundation

/// 首页柱状图按什么时间段看。双指捏合换到更粗的（周 → 月 → 季度 → 年），张开换回更细的
enum ChartUnit: String, CaseIterable, Hashable {
    case week, month, quarter, year

    var coarser: ChartUnit? {
        switch self {
        case .week: .month
        case .month: .quarter
        case .quarter: .year
        case .year: nil
        }
    }

    var finer: ChartUnit? {
        switch self {
        case .week: nil
        case .month: .week
        case .quarter: .month
        case .year: .quarter
        }
    }

    /// 左上角菜单里的名字，也是当前这一段的标题
    var currentTitle: String {
        switch self {
        case .week: L("本周")
        case .month: L("本月")
        case .quarter: L("本季度")
        case .year: L("今年")
        }
    }

    var previousTitle: String {
        switch self {
        case .week: L("上周")
        case .month: L("上月")
        case .quarter: L("上季度")
        case .year: L("去年")
        }
    }

    /// 一根柱子是多长：周看每天，月看每周，季度看每月，年看每季度
    var barUnit: BarUnit {
        switch self {
        case .week: .day
        case .month: .week
        case .quarter: .month
        case .year: .quarter
        }
    }

    /// 这一段的开始（含 `date` 的那一周 / 月 / 季度 / 年）
    func start(of date: Date, calendar: Calendar) -> Date {
        switch self {
        case .week: calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        case .month: calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
        case .quarter: BarUnit.quarterStart(of: date, calendar: calendar)
        case .year: calendar.dateInterval(of: .year, for: date)?.start ?? calendar.startOfDay(for: date)
        }
    }

    func adding(_ count: Int, to date: Date, calendar: Calendar) -> Date {
        switch self {
        case .week: calendar.date(byAdding: .weekOfYear, value: count, to: date) ?? date
        case .month: calendar.date(byAdding: .month, value: count, to: date) ?? date
        case .quarter: calendar.date(byAdding: .month, value: 3 * count, to: date) ?? date
        case .year: calendar.date(byAdding: .year, value: count, to: date) ?? date
        }
    }

    /// 从 `from` 所在的这一段到 `to` 所在的这一段隔了几段（`to` 早就是负数）
    func distance(from: Date, to: Date, calendar: Calendar) -> Int {
        let a = start(of: from, calendar: calendar), b = start(of: to, calendar: calendar)
        switch self {
        case .week:
            let days = calendar.dateComponents([.day], from: a, to: b).day ?? 0
            return Int((Double(days) / 7).rounded())
        case .month: return calendar.dateComponents([.month], from: a, to: b).month ?? 0
        case .quarter: return (calendar.dateComponents([.month], from: a, to: b).month ?? 0) / 3
        case .year: return calendar.dateComponents([.year], from: a, to: b).year ?? 0
        }
    }
}

/// 一根柱子的长度
enum BarUnit: Hashable {
    case day, week, month, quarter

    func start(of date: Date, calendar: Calendar) -> Date {
        switch self {
        case .day: calendar.startOfDay(for: date)
        case .week: calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        case .month: calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
        case .quarter: Self.quarterStart(of: date, calendar: calendar)
        }
    }

    func next(after start: Date, calendar: Calendar) -> Date {
        switch self {
        case .day: calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        case .week: calendar.date(byAdding: .weekOfYear, value: 1, to: start) ?? start.addingTimeInterval(7 * 86_400)
        case .month: calendar.date(byAdding: .month, value: 1, to: start) ?? start.addingTimeInterval(31 * 86_400)
        case .quarter: calendar.date(byAdding: .month, value: 3, to: start) ?? start.addingTimeInterval(92 * 86_400)
        }
    }

    /// 自定义时间段按长短挑柱子：两周以内看每天，三个月以内看每周，一年多以内看每月，再长看每季度
    static func fitting(days: Int) -> BarUnit {
        if days <= 14 { return .day }
        if days <= 93 { return .week }
        if days <= 400 { return .month }
        return .quarter
    }

    /// 这种柱子对应的时间段：捏合、张开从自定义换到哪一种
    var chartUnit: ChartUnit {
        switch self {
        case .day: .week
        case .week: .month
        case .month: .quarter
        case .quarter: .year
        }
    }

    /// 系统日历的季度（`.quarter`）不可靠，按月份算
    static func quarterStart(of date: Date, calendar: Calendar) -> Date {
        let c = calendar.dateComponents([.year, .month], from: date)
        let month = ((max(1, c.month ?? 1) - 1) / 3) * 3 + 1
        return calendar.date(from: DateComponents(year: c.year, month: month, day: 1)) ?? calendar.startOfDay(for: date)
    }
}

/// 柱状图里的一根柱子：一段时间（含 `from`，不含 `to`）
struct ChartBar: Hashable, Identifiable {
    let from: Date
    let to: Date
    let unit: BarUnit

    var id: Date { from }

    /// 柱子下面的小字：周几、几日、几月、第几季度
    func label(inWeek: Bool) -> String {
        switch unit {
        case .day: inWeek ? Fmt.date(from, template: "EEEEE") : Fmt.date(from, template: "d")
        case .week: Fmt.date(from, template: "d")
        case .month: Fmt.date(from, template: "MMM")
        case .quarter: Fmt.date(from, template: "QQQ")
        }
    }

    /// 选中时卡片上写的：「11月5日 周三」「11月3日–9日」「2026年10月」「2026年第4季度」
    var title: String {
        let calendar = Calendar.current
        let last = calendar.date(byAdding: .day, value: -1, to: to) ?? from
        switch unit {
        case .day: return Fmt.date(from, template: "MMMdEEE")
        case .week: return HomePeriod.rangeText(from, last)
        case .month: return Fmt.date(from, template: "yMMMM")
        case .quarter: return Fmt.date(from, template: "yQQQQ")
        }
    }
}

/// 首页看哪一段时间：一周 / 月 / 季度 / 年（`offset` 是往前翻了几段，0 是现在这一段），或者自定义的日期（含开始和结束那天）。
/// 只记住看的是周、月、季度、年还是自定义，翻到哪一段不记：再打开 App 回到现在这一段
enum HomePeriod: Hashable {
    case unit(ChartUnit, offset: Int)
    case custom(from: Date, to: Date)

    static let storageKey = "home.period"
    static let `default` = HomePeriod.unit(.month, offset: 0)

    /// 上次看的（存成文字，见 `storageValue`）
    static func restored(_ defaults: UserDefaults = .standard) -> HomePeriod {
        guard let raw = defaults.string(forKey: storageKey) else { return .default }
        if let unit = ChartUnit(rawValue: raw) { return .unit(unit, offset: 0) }
        if let period = RecordPeriod(rawValue: raw), case .custom(let from, let to) = period { return .custom(from: from, to: to) }
        return .default
    }

    var storageValue: String {
        switch self {
        case .unit(let unit, _): unit.rawValue
        case .custom(let from, let to): RecordPeriod.custom(from: from, to: to).rawValue
        }
    }

    var isCustom: Bool {
        if case .custom = self { return true }
        return false
    }

    /// 时间范围：含 `from`，不含 `to`
    func range(now: Date = Date(), calendar: Calendar = .current) -> (from: Date, to: Date) {
        switch self {
        case .unit(let unit, let offset):
            let start = unit.adding(offset, to: unit.start(of: now, calendar: calendar), calendar: calendar)
            return (start, unit.adding(1, to: start, calendar: calendar))
        case .custom(let from, let to):
            let start = calendar.startOfDay(for: min(from, to))
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: max(from, to))) ?? start
            return (start, end)
        }
    }

    var barUnit: BarUnit {
        switch self {
        case .unit(let unit, _):
            return unit.barUnit
        case .custom:
            let r = range()
            return BarUnit.fitting(days: Calendar.current.dateComponents([.day], from: r.from, to: r.to).day ?? 1)
        }
    }

    /// 每根柱子；按月看时第一周和最后一周只算这个月里的那几天（和 Apple Card 一样）
    func bars(now: Date = Date(), calendar: Calendar = .current) -> [ChartBar] {
        let r = range(now: now, calendar: calendar)
        let unit = barUnit
        var bars: [ChartBar] = []
        var cursor = r.from
        while cursor < r.to, bars.count < 60 {
            let next = min(unit.next(after: unit.start(of: cursor, calendar: calendar), calendar: calendar), r.to)
            guard next > cursor else { break }
            bars.append(ChartBar(from: cursor, to: next, unit: unit))
            cursor = next
        }
        return bars
    }

    /// 柱子下面写周几（按周看）还是几日
    var labelsAreWeekdays: Bool {
        if case .unit(.week, _) = self { return true }
        return false
    }

    /// 左上角的标题：本周、上月、去年……更早的写日期
    var title: String {
        switch self {
        case .unit(let unit, let offset):
            if offset == 0 { return unit.currentTitle }
            if offset == -1 { return unit.previousTitle }
            return detail
        case .custom:
            return detail
        }
    }

    /// 这段时间具体是哪几天，写在结余下面（和标题一样时不写）
    var detail: String {
        let r = range()
        let last = Calendar.current.date(byAdding: .day, value: -1, to: r.to) ?? r.from
        switch self {
        case .unit(.week, _), .custom: return Self.rangeText(r.from, last)
        case .unit(.month, _): return Fmt.date(r.from, template: "yMMMM")
        case .unit(.quarter, _): return Fmt.date(r.from, template: "yQQQQ")
        case .unit(.year, _): return Fmt.date(r.from, template: "y")
        }
    }

    /// 「11月3日–9日」：同一个月里省掉后面的月份（系统的日期区间格式）；不是今年时带年份
    static func rangeText(_ from: Date, _ to: Date) -> String {
        let formatter = DateIntervalFormatter()
        formatter.locale = Fmt.displayLocale
        formatter.calendar = Calendar.current
        let sameYear = Calendar.current.isDate(from, equalTo: Date(), toGranularity: .year)
            && Calendar.current.isDate(to, equalTo: Date(), toGranularity: .year)
        formatter.dateTemplate = sameYear ? "MMMd" : "yMMMd"
        return formatter.string(from: from, to: to)
    }

    // MARK: 翻页

    /// 往后翻（更新的一段）：翻到现在这一段为止
    func newer(now: Date = Date()) -> HomePeriod? {
        switch self {
        case .unit(let unit, let offset):
            return offset < 0 ? .unit(unit, offset: offset + 1) : nil
        case .custom:
            let r = range(now: now)
            guard r.to <= now else { return nil }
            return shifted(by: 1)
        }
    }

    /// 往前翻：翻到最早一笔流水所在的那一段为止
    func older(oldest: Date?, now: Date = Date()) -> HomePeriod? {
        guard let oldest, range(now: now).from > oldest else { return nil }
        switch self {
        case .unit(let unit, let offset): return .unit(unit, offset: offset - 1)
        case .custom: return shifted(by: -1)
        }
    }

    private func shifted(by direction: Int) -> HomePeriod {
        guard case .custom(let from, let to) = self else { return self }
        let calendar = Calendar.current
        let a = calendar.startOfDay(for: min(from, to)), b = calendar.startOfDay(for: max(from, to))
        let days = (calendar.dateComponents([.day], from: a, to: b).day ?? 0) + 1
        let move = { (date: Date) in calendar.date(byAdding: .day, value: direction * days, to: date) ?? date }
        return .custom(from: move(a), to: move(b))
    }

    // MARK: 捏合

    /// 捏合（`coarser`）或张开换一种时间段，落在 `anchor` 所在的那一段（没给就是现在，或这段时间的开头）
    func zoomed(coarser: Bool, anchor: Date?, now: Date = Date(), calendar: Calendar = .current) -> HomePeriod? {
        let current: ChartUnit
        switch self {
        case .unit(let unit, _): current = unit
        case .custom: current = barUnit.chartUnit
        }
        let target: ChartUnit?
        if isCustom {
            // 自定义：张开、捏合先换到柱子一样的那一种（按每天看的自定义 → 周）
            target = coarser ? current.coarser ?? current : current
        } else {
            target = coarser ? current.coarser : current.finer
        }
        guard let target else { return nil }
        let r = range(now: now, calendar: calendar)
        let date = anchor ?? ((r.from <= now && now < r.to) ? now : r.from)
        let offset = min(0, target.distance(from: now, to: date, calendar: calendar))
        let result = HomePeriod.unit(target, offset: offset)
        return result == self ? nil : result
    }
}
