import Foundation

/// 首页柱状图按什么时间段看：周、月、季度、年
enum ChartUnit: String, CaseIterable, Hashable {
    case week, month, quarter, year

    /// 左上角的标题、菜单里的名字：周、月、季度、年（具体哪几天写在卡片右上角）
    var name: String {
        switch self {
        case .week: L("周")
        case .month: L("月")
        case .quarter: L("季度")
        case .year: L("年")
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
}

/// 一根柱子的长度
enum BarUnit: Hashable {
    case day, week, month, quarter, year

    func start(of date: Date, calendar: Calendar) -> Date {
        switch self {
        case .day: calendar.startOfDay(for: date)
        case .week: calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        case .month: calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
        case .quarter: Self.quarterStart(of: date, calendar: calendar)
        case .year: calendar.dateInterval(of: .year, for: date)?.start ?? calendar.startOfDay(for: date)
        }
    }

    func next(after start: Date, calendar: Calendar) -> Date {
        switch self {
        case .day: calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        case .week: calendar.date(byAdding: .weekOfYear, value: 1, to: start) ?? start.addingTimeInterval(7 * 86_400)
        case .month: calendar.date(byAdding: .month, value: 1, to: start) ?? start.addingTimeInterval(31 * 86_400)
        case .quarter: calendar.date(byAdding: .month, value: 3, to: start) ?? start.addingTimeInterval(92 * 86_400)
        case .year: calendar.date(byAdding: .year, value: 1, to: start) ?? start.addingTimeInterval(366 * 86_400)
        }
    }

    /// 自定义时间段按天数挑柱子，一张图只用一种：两周以内看每天（最多 14 根），50 天以内看每周（最多 8 根），
    /// 一年以内看每月（最多 13 根），再长看每年。不用季度：跨年的季度分不清是哪一年的。
    /// 只看天数：一样长的前后几段翻过去，柱子还是同一种
    static func fitting(days: Int) -> BarUnit {
        if days <= 14 { return .day }
        if days <= 50 { return .week }
        if days <= 366 { return .month }
        return .year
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

    /// 最后一天
    var last: Date { Calendar.current.date(byAdding: .day, value: -1, to: to) ?? from }

    /// 选中时卡片右上角写的：一天写「11月5日 周三」，别的都写哪几天到哪几天（「11月3日至9日」「10月1日至31日」），和没选时写这一段一样
    var title: String {
        switch unit {
        case .day:
            let thisYear = Calendar.current.isDate(from, equalTo: Date(), toGranularity: .year)
            return Fmt.date(from, template: thisYear ? "MMMdEEE" : "yMMMdEEE")
        case .week, .month, .quarter, .year:
            return HomePeriod.rangeText(from, last)
        }
    }

    /// 柱子下面的小字。一张图里每根都是同一种写法，一看就知道一根柱子是多长：
    /// 按周看写周几；每天写几号（「25日」）；每周写哪几天（「2–8日」；跨了月的图每根都带月份：「10/26–11/1」「11/2–8」）；
    /// 每月写几月；每季度写第几季度；每年写哪一年。哪年哪月看卡片右上角的日期
    static func axisLabels(_ bars: [ChartBar], weekdays: Bool) -> [String] {
        guard let first = bars.first, let lastBar = bars.last else { return [] }
        let calendar = Calendar.current
        let spansMonths = !calendar.isDate(first.from, equalTo: lastBar.last, toGranularity: .month)
        var labels = bars.map { $0.axisLabel(weekdays: weekdays, withMonth: spansMonths, calendar: calendar) }
        // 很长的自定义时间段（十几年）按年看：隔几根写一个，字不挤在一起
        if bars.count > 14 {
            let step = (bars.count + 11) / 12
            labels = labels.enumerated().map { $0.offset % step == 0 ? $0.element : "" }
        }
        return labels
    }

    private func axisLabel(weekdays: Bool, withMonth: Bool, calendar: Calendar) -> String {
        switch unit {
        case .day:
            return Fmt.date(from, template: weekdays ? "EEEEE" : "d")
        case .week:
            let oneDay = calendar.isDate(from, inSameDayAs: last)
            guard withMonth else { return oneDay ? Fmt.date(from, template: "d") : Self.dayRange(from, last) }
            let start = Self.monthDay(from, calendar: calendar)
            if oneDay { return start }
            let sameMonth = calendar.isDate(from, equalTo: last, toGranularity: .month)
            return start + "–" + (sameMonth ? String(calendar.component(.day, from: last)) : Self.monthDay(last, calendar: calendar))
        case .month: return Fmt.date(from, template: "MMM")
        case .quarter: return Fmt.date(from, template: "QQQ")
        case .year: return Fmt.date(from, template: "y")
        }
    }

    /// 「11/1」
    private static func monthDay(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.month, .day], from: date)
        return "\(c.month ?? 1)/\(c.day ?? 1)"
    }

    /// 同一个月里的几天：「2–8日」「2 – 8」（系统的日期区间格式）
    private static func dayRange(_ from: Date, _ to: Date) -> String {
        let formatter = DateIntervalFormatter()
        formatter.locale = Fmt.displayLocale
        formatter.calendar = Calendar.current
        formatter.dateTemplate = "d"
        return formatter.string(from: from, to: to)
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

    /// 左上角的标题：按什么看（周、月、季度、年、自定义），往前翻了也不变；具体哪几天写在卡片右上角（`detail`）
    var title: String {
        switch self {
        case .unit(let unit, _): unit.name
        case .custom: L("自定义")
        }
    }

    /// 这段时间是哪几天，写在卡片右上角：「11月22日至28日」「11月1日至30日」「2025年12月1日至2026年11月29日」
    var detail: String {
        let r = range()
        let last = Calendar.current.date(byAdding: .day, value: -1, to: r.to) ?? r.from
        return Self.rangeText(r.from, last)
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
}
