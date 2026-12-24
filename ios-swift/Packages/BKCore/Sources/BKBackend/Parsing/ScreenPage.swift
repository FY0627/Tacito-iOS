import Foundation
import BKModel

/// 截图按版面读（截图计划 R03）：排好的行，每行里从左到右的各段。
///
/// 有每段字的位置时（截图入账时存的，`ScreenLines`）：先去掉不属于页面的字（顶上的状态栏和灵动岛上显示的东西、
/// App 自己在灵动岛上的提醒、贴边的悬浮按钮和帧率），再记下每段字的高（字的大小），金额取字最大的那个。
/// 只有排好的文字时（快捷指令交的字、R03 以前的截图）：按两个空格分回各段（`ScreenLayout.rows` 就是这样连起来的），没有大小
struct ScreenPage {
    struct Segment: Equatable {
        var text: String
        /// 字的高，占整张图的比例；只有文字时是 nil
        var height: Double?
    }

    /// 每段都整理过（全角转半角、繁转简，`ScreenshotParser.cleaned`），空的段、空的行不要
    var rows: [[Segment]]
    /// 交给微信、支付宝那套规则的文字：有位置时去掉了遮在页面上的字，只有文字时原样
    var text: String
    var positioned: Bool

    /// 状态栏（时间、信号、电量）和灵动岛在最上面这一截：中线在这以上的字都不是页面上的。
    /// 有灵动岛的手机状态栏约到 0.06，没有的约到 0.03；页面标题最高也在 0.07 以下
    static let statusBarBottom = 0.055
    /// App 自己在灵动岛上的提醒（`LiveCategoryActivity`）：展开时盖住页面最上面一块
    static let islandWords = ["刚刚记了一笔", "待分类"]

    init(text: String, lines: [ScreenTextLine]?) {
        if let lines, !lines.isEmpty {
            let kept = Self.pageOnly(lines)
            rows = ScreenLayout.grid(kept).map { row in
                row.compactMap { line in
                    let t = ScreenshotParser.cleaned(line.text)
                    return t.isEmpty ? nil : Segment(text: t, height: line.height)
                }
            }.filter { !$0.isEmpty }
            self.text = ScreenLayout.text(kept)
            positioned = true
        } else {
            rows = text.split(separator: "\n").map { row in
                row.components(separatedBy: "  ").compactMap { part in
                    let t = ScreenshotParser.cleaned(part)
                    return t.isEmpty ? nil : Segment(text: t, height: nil)
                }
            }.filter { !$0.isEmpty }
            self.text = text
            positioned = false
        }
    }

    static func pageOnly(_ lines: [ScreenTextLine]) -> [ScreenTextLine] {
        var kept = lines.filter { $0.midY >= statusBarBottom }
        // 灵动岛展开的提醒在上面五分之一：最下面那个提醒字以上的都去掉
        let island = kept.filter { line in line.y < 0.2 && islandWords.contains { line.text.contains($0) } }
        if let bottom = island.map({ $0.y + $0.height }).max() {
            kept = kept.filter { $0.midY > bottom }
        }
        return removingOverlays(from: kept)
    }

    // 只认整段按钮文字或带单位的帧率。靠边的小字也可能是卡号、金额或商户，不能光凭位置删。
    private static let floatingButtons: Set<String> = [
        "客服", "在线客服", "智能客服", "帮助", "反馈", "返回顶部", "回到顶部", "悬浮球", "悬浮窗", "↑",
        "在線客服", "幫助", "反饋", "返回頂部", "回到頂部", "懸浮球", "懸浮窗",
    ]
    private static let frameRate = Rx(#"^(?:(?:fps|[帧幀]率):? ?[0-9]{1,3}(?:\.[0-9]{1,2})?|[0-9]{1,3}(?:\.[0-9]{1,2})? ?fps)$"#)

    private static func removingOverlays(from lines: [ScreenTextLine]) -> [ScreenTextLine] {
        // 同一侧只看屏宽最外面的 1/4，整块离边不超过 5%。坐标按整张截图归一化。
        let edge = lines.filter { $0.height <= 0.04 && ($0.x + $0.width <= 0.25 || $0.x >= 0.75) }
        var removed = Set<ScreenTextLine>()
        for row in ScreenLayout.grid(edge) {
            let words = row.map { TextNormalizer.normalizeWidth($0.text).filter { !$0.isWhitespace } }
            for (i, line) in row.enumerated() {
                if line.x <= 0.05 || line.x + line.width >= 0.95,
                   floatingButtons.contains(words[i]) || frameRate.test(words[i]) {
                    removed.insert(line)
                    continue
                }
                // Vision 有时把「59.94 FPS」拆成相邻两段，不能留下单独的 59.94 参与选金额。
                guard i > 0 else { continue }
                let left = row[i - 1]
                let gap = line.x - (left.x + left.width)
                guard left.x <= 0.05 || line.x + line.width >= 0.95,
                      gap >= -0.01, gap <= 0.02,
                      !removed.contains(left), frameRate.test(words[i - 1] + " " + words[i]) else { continue }
                removed.insert(left)
                removed.insert(line)
            }
        }
        return lines.filter { !removed.contains($0) }
    }

    /// 单独一段的金额：「¥12.00」「-￥66.00」「¥+1,318.40」「+HKD 88.80」「6.66元」。OCR 常把「¥」认成「Y」；
    /// 以前的截图金额后面的 ⓘ 会认成一个 0（「+ ¥4.200」，R06 第 2 条，现在识别时已经拆开），两位小数后面多一个 0 不要
    static let amountSegment = Rx(
        #"^([-+])?\s*([¥Y$]|[A-Z]{3})?\s*([-+])?\s*(\d{1,3}(?:,\d{3})+|\d+)\.(\d{2})[0O]?\s*元?$"#, caseInsensitive: false
    )

    struct Amount {
        var row: Int
        var sign: String?
        var digits: String
        var currencyText: String?
    }

    /// 页面上的大金额：有大小时取字最大的（一样大取上面的）；没有大小时取从上往下第一个单独一行开头的
    /// （「服务收费  CNY 0.00」这种跟在说明后面的不算）。0 元不算，`skip` 里的行（标签行）不看
    func bigAmount(skipping skip: Set<Int> = []) -> Amount? {
        var best: (amount: Amount, height: Double)?
        for (index, row) in rows.enumerated() where !skip.contains(index) {
            for segment in positioned ? row : Array(row.prefix(1)) {
                let ns = NSString(string: segment.text)
                guard let m = Self.amountSegment.first(ns),
                      (m.group(4, in: ns) ?? "").contains(where: { $0 != "0" && $0 != "," }) || m.group(5, in: ns) != "00" else { continue }
                let amount = Amount(
                    row: index, sign: m.group(1, in: ns) ?? m.group(3, in: ns),
                    digits: (m.group(4, in: ns) ?? "").replacingOccurrences(of: ",", with: "") + "." + (m.group(5, in: ns) ?? "00"),
                    currencyText: m.group(2, in: ns)
                )
                let height = segment.height ?? 0
                if best == nil || height > best!.height { best = (amount, height) }
                if !positioned { return amount }
            }
        }
        return best?.amount
    }
}

/// 银行 App 的交易详情、动账提醒、转账记录、入账通知书（截图计划 R03）：标签和值排成表，写着自己的卡号。
/// 微信、支付宝那套按页面认的规则读不了这些页面：多半认成不是付款页，或者因为页面上有「财付通」记到了微信。
///
/// - 标签和值：同一行左边是标签、右边是值（「交易类型：  收入」），一段里用冒号隔开的也算，标签单独一行时值在下一行。
///   各家的写法整理成下面一张表。
/// - 收支：金额的正负号 → 交易类型这类标签的值 → 金额上面的标题（「收入」「转入电子通知书」「转给某某」）。
/// - 记到哪：「您尾号为1234的储蓄账户」「交易卡号」，收入时的收款账户、支出时的付款账户是自己的卡；另一边的卡号是对方。
///   没写自己的卡号时看页面上的银行名称（对方银行那几行不算）。
enum BankPage {
    private enum Key { case own, payer, payee, amount, currency, type, counterparty, time, reference, otherBank }

    private static let names: [Key: [String]] = [
        .own: ["交易卡号", "交易账号", "交易账户", "本方账号", "本方账户", "本人账户", "我的账户", "账户", "卡号"],
        .payer: ["付款账户", "付款账号", "付款卡号", "付款卡", "转出账户", "转出账号", "转出卡号", "扣款账户", "付款银行账号", "付款人账号"],
        .payee: ["收款账户", "收款账号", "收款卡号", "收款卡", "转入账户", "转入账号", "入账账户", "入账卡号", "收款人账号"],
        .amount: ["交易金额", "转账金额", "入账金额", "收入金额", "支出金额", "扣款金额", "到账金额", "金额"],
        .currency: ["交易币种", "币种"],
        .type: ["银行交易类型", "交易类型", "交易摘要", "摘要", "交易用途", "用途", "业务类型", "交易种类"],
        .counterparty: ["交易对象", "对方户名", "对方名称", "对方账户名", "交易对手", "收款人", "收款方", "付款人", "付款方", "商户名称"],
        .time: ["交易时间", "交易日期", "记账时间", "记账日期"],
        .reference: ["交易编号", "交易流水号", "流水号", "交易单号"],
        .otherBank: ["收款银行", "付款银行", "对方银行", "对方开户行", "收款行", "付款行"],
    ]
    private static let lookup: [String: Key] = Dictionary(uniqueKeysWithValues: names.flatMap { key, list in list.map { ($0, key) } })
    /// 表里全部标签的写法（认「同一种页面」用，`ScreenKind`）
    static var labelNames: [String] { names.values.flatMap { $0 } }

    /// 「您尾号为1234的储蓄账户」「尾号1234的信用卡」；建设银行有的不写「的」：「您尾号为1234储蓄账户」（用户 12-18）
    private static let ownTailPhrase = Rx(#"尾号(?:为|是)?\s*(\d{4})\s*的?\s*\p{Han}{0,4}?(?:账户|卡)"#)
    /// 像卡号、账号的一串：至少 8 位，中间可以有 * 遮住的，最后 4 位是数字（「5212 **** **** 1234」「887*****5678」）
    private static let cardNumber = Rx(#"\d[\d*＊•xX]{3,}\d{4}(?!\d)"#)
    private static let bracketTail = Rx(#"[(（](\d{4})[)）]"#)
    /// 微信、支付宝的页面：这些字在就不是银行 App 的
    /// 银行 App 底下的「零钱理财」菜单不算
    private static let walletPage = Rx(#"支付方式|付款方式|交易方式|零钱(?!理财)|余额宝|花呗|账单分类|经营账户|支付宝|微信支付"#)

    private static let inflowWords = Rx(#"收入|存入|转入|入账|汇入|退款|退货|到账|贷记|(?<![A-Za-z])(?:credit|inward)"#)
    private static let outflowWords = Rx(#"支出|消费|转出|扣款|取出|取款|汇出|转给|借记|(?<![A-Za-z])(?:debit|outward)"#)
    private static let refundWords = Rx(#"退款|退货"#)
    private static let withdrawWords = Rx(#"提现"#)
    private static let transferWords = Rx(#"转账|转帐|汇款|汇兑|汇入|汇出|转入|转出|跨行|行内|(?<![A-Za-z])(?:transfer|remittance)"#)
    private static let salaryWords = Rx(#"工资|代发|薪"#)
    private static let interestWords = Rx(#"利息|结息"#)
    private static let interestTail = Rx(#"^(?:利息存入|结息入账)\s*[(（]\s*尾号\s*(\d{4})\s*[)）]$"#)
    private static let dateOnly = Rx(#"^(20\d{2})\s*[年/.-]\s*(\d{1,2})\s*[月/.-]\s*(\d{1,2})\s*日?$"#)

    /// 只读交易时间栏里的完整日期，避免把提醒的发送时间或页面上的其他日期当成交易时间。
    private static func interestDate(_ value: String, calendar: Calendar) -> WallClock? {
        let text = value as NSString
        guard let match = dateOnly.first(text),
              let year = match.group(1, in: text).flatMap(Int.init),
              let month = match.group(2, in: text).flatMap(Int.init),
              let day = match.group(3, in: text).flatMap(Int.init),
              DateComponents(year: year, month: month, day: day).isValidDate(in: calendar) else { return nil }
        return WallClock(year: year, month: month, day: day, hour: nil, minute: nil)
    }
    private static let failedWords = Rx(#"失败|已撤销|已退回|未成功"#)
    private static let titleName = Rx(#"^(?:转给|转账给|来自|付款给)\s*(.{1,24})$"#)
    private static let amountInText = Rx(#"([-+])?\s*([¥Y$]|[A-Z]{3})?\s*([-+])?\s*(\d{1,3}(?:,\d{3})+|\d+)\.(\d{2})"#, caseInsensitive: false)

    private static let currencyWords: [(String, CurrencyCode)] = [
        ("人民币", .cny), ("RMB", .cny), ("CNY", .cny), ("港币", .hkd), ("港元", .hkd), ("HKD", .hkd), ("美元", .usd), ("USD", .usd),
        ("欧元", .eur), ("EUR", .eur), ("英镑", .gbp), ("GBP", .gbp), ("日元", .jpy), ("JPY", .jpy),
    ]

    /// 页面上的银行：先找内地银行的名称和简称（`ScreenshotParser.bank`），再找银行目录里四个字以上的中文名称（「大新银行」）。
    /// 「ZA」这种短的英文简称不找：随便一串字母里都有
    private static let catalogNames: [(name: String, id: String)] = BankCatalog.all.flatMap { entry in
        ([entry.name, entry.localName] + entry.aliases).filter { name in
            name.count >= 4 && name.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        }.map { ($0, entry.id) }
    }.sorted { $0.name.count > $1.name.count }

    static func bank(in text: String) -> String? {
        ScreenshotParser.bank(in: text) ?? catalogNames.first { text.contains($0.name) }?.id
    }

    /// `requireOwnCard`：只在页面写着自己的卡号、又不像微信支付宝的页面时读（先于那套规则）；
    /// false 时那套规则认不出才读，要认得出银行或者卡号
    static func read(_ page: ScreenPage, referenceDate: Date, calendar: Calendar, requireOwnCard: Bool) -> ScreenshotReading? {
        let rows = page.rows
        guard !rows.isEmpty else { return nil }
        let rowText = rows.map { $0.map(\.text).joined(separator: " ") }
        let pageText = rowText.joined(separator: "\n")

        // 1. 标签和值。交易类型、摘要可能有好几行（「交易类型：收入」「交易摘要：支付机构提现」），都留着
        var fields: [Key: (value: String, row: Int)] = [:]
        var typeValues: [String] = []
        var labelRows = Set<Int>()
        for (index, row) in rows.enumerated() {
            var label = row[0].text
            var value = row.dropFirst().map(\.text).joined(separator: " ")
            if row.count == 1, let colon = label.firstIndex(of: ":") {
                value = String(label[label.index(after: colon)...])
                label = String(label[..<colon])
            }
            label = label.trimmingCharacters(in: CharacterSet(charactersIn: " :"))
            guard let key = lookup[label] else { continue }
            value = value.trimmingCharacters(in: .whitespaces)
            if value.isEmpty, index + 1 < rows.count, lookup[rows[index + 1][0].text.trimmingCharacters(in: CharacterSet(charactersIn: " :"))] == nil {
                value = rows[index + 1].map(\.text).joined(separator: " ")
            }
            labelRows.insert(index)
            if key == .type, !value.isEmpty { typeValues.append(value) }
            if fields[key] == nil, !value.isEmpty { fields[key] = (value, index) }
        }
        // 对方、摘要里的「微信支付-某某」「财付通提现」不算微信、支付宝的页面
        // 「您尾号为1234的储蓄账户」是银行自己的动账提醒，微信、支付宝的页面不这么写，不用再看
        let phraseNS = NSString(string: pageText)
        let phraseTail = ownTailPhrase.first(phraseNS)?.group(1, in: phraseNS)
        let typeRows = Set(rows.indices.filter { labelRows.contains($0) && typeValues.contains(where: rowText[$0].contains) })
        let walletText = rowText.enumerated().filter { $0.offset != fields[.counterparty]?.row && !typeRows.contains($0.offset) }.map(\.element)
        if requireOwnCard, phraseTail == nil, walletPage.test(walletText.joined(separator: "\n")) { return nil }

        // 2. 金额：大字的金额；没有就看「交易金额」的值
        var sign: String?
        var digits: String?
        var currencyText: String?
        var amountRow: Int?
        if let big = page.bigAmount(skipping: labelRows) {
            (sign, digits, currencyText, amountRow) = (big.sign, big.digits, big.currencyText, big.row)
        }
        if let labeled = fields[.amount]?.value {
            let ns = NSString(string: labeled)
            if let m = amountInText.first(ns) {
                let found = (m.group(4, in: ns) ?? "").replacingOccurrences(of: ",", with: "") + "." + (m.group(5, in: ns) ?? "00")
                if digits == nil || digits == found {
                    digits = found
                    sign = sign ?? m.group(1, in: ns) ?? m.group(3, in: ns)
                    currencyText = currencyText ?? m.group(2, in: ns)
                }
            }
        }
        guard let digits else { return nil }

        // 3. 收支
        let heading = rows.prefix(amountRow ?? fields[.amount]?.row ?? rows.count).enumerated()
            .filter { !labelRows.contains($0.offset) }.map { $0.element.map(\.text).joined(separator: " ") }
        let typeText = (typeValues + heading).joined(separator: "\n")
        var direction: FlowDirection?
        if sign == "-" { direction = .outflow } else if sign == "+" { direction = .inflow }
        if direction == nil {
            for text in typeValues + heading.reversed() {
                let inflow = inflowWords.test(text), outflow = outflowWords.test(text)
                if inflow != outflow { direction = inflow ? .inflow : .outflow; break }
            }
        }

        // 4. 卡号：自己的、对方的
        func tail(_ value: String?, cardLike: Bool) -> String? {
            guard let value else { return nil }
            let compact = value.replacingOccurrences(of: " ", with: "")
            let ns = NSString(string: compact)
            if let m = cardNumber.matches(ns).last, let run = m.group(0, in: ns) { return String(run.suffix(4)) }
            guard !cardLike else { return nil }
            let bs = NSString(string: value)
            return bracketTail.matches(bs).last?.group(1, in: bs)
        }
        var ownTail = phraseTail ?? tail(fields[.own]?.value, cardLike: true)
        let mySide = direction == .inflow ? fields[.payee] : direction == .outflow ? fields[.payer] : nil
        let otherSide = direction == .inflow ? fields[.payer] : direction == .outflow ? fields[.payee] : nil
        if ownTail == nil { ownTail = tail(mySide?.value, cardLike: true) }
        let noticeTail = fields[.type].flatMap { field -> String? in
            let text = field.value as NSString
            return interestTail.first(text)?.group(1, in: text)
        }
        if ownTail == nil { ownTail = noticeTail }
        let counterpartyTail = tail(otherSide?.value, cardLike: false)

        // 银行：对方那几行不算；写了自己的卡号就按卡号找，不看银行
        let otherRows = Set([Key.payer, .payee, .otherBank, .counterparty].compactMap { fields[$0]?.row })
        let ownText = rows.enumerated().filter { !otherRows.contains($0.offset) }.map { $0.element.map(\.text).joined(separator: " ") }.joined(separator: "\n")
        let bankHint = ownTail == nil || noticeTail != nil ? bank(in: ownText) : nil

        if requireOwnCard {
            guard ownTail != nil else { return nil }
        } else {
            let hasTable = fields[.amount] != nil || fields[.time] != nil || fields[.type] != nil
            guard ownTail != nil || bankHint != nil, hasTable, direction != nil else { return nil }
        }

        // 5. 交易性质
        let kind: TransactionKind
        let inflow = direction == .inflow
        if refundWords.test(typeText) { kind = .refund }
        else if withdrawWords.test(typeText), inflow { kind = .transferIn }
        else if transferWords.test(typeText) { kind = inflow ? .transferIn : .transferOut }
        else if salaryWords.test(typeText), inflow { kind = .salary }
        else if interestWords.test(typeText) { kind = inflow ? .interestIncome : .interestCharge }
        else { kind = inflow ? .income : .purchase }

        // 6. 币种、对方、时间、单号
        // 金额前面写的币种代码 > 币种标签 > 交易金额里写的；都没写是人民币
        var currency: CurrencyCode = .cny
        let currencySource = [fields[.currency]?.value, fields[.amount]?.value].compactMap { $0 }.joined(separator: " ")
        if let code = currencyText.map({ CurrencyCode($0) }), code.rawValue.count == 3, CurrencyCode.supported.contains(code) { currency = code }
        else if let found = currencyWords.first(where: { currencySource.contains($0.0) }) { currency = found.1 }

        var counterparty = fields[.counterparty]?.value
        if counterparty == nil {
            for row in heading.reversed() {
                let ns = NSString(string: row)
                if let name = titleName.first(ns)?.group(1, in: ns) { counterparty = name.trimmingCharacters(in: .whitespaces); break }
            }
        }
        let timeText = fields[.time]?.value ?? pageText
        let time = ScreenshotParser.clock(in: timeText, reference: referenceDate, calendar: calendar)
            ?? (kind == .interestIncome ? fields[.time].flatMap { interestDate($0.value, calendar: calendar) } : nil)
            ?? ScreenshotParser.clock(in: pageText, reference: referenceDate, calendar: calendar)
        let reference = fields[.reference].map { $0.value.replacingOccurrences(of: " ", with: "") }.flatMap { $0.count >= 8 ? $0 : nil }
        let status: SettlementStatus = failedWords.test(typeText) ? .failed : .posted

        let snippet = [counterparty, (sign ?? "") + digits, fields[.type]?.value].compactMap { $0 }.joined(separator: " ")
        let draft = EventDraft(
            amount: AmountText(digits: digits, currencyCandidates: [currency], preferredCurrency: currency), direction: direction, kind: kind,
            status: status, counterparty: counterparty, cardTail: ownTail, counterpartyTail: counterpartyTail, transactionTime: time,
            bankReference: reference, balanceAfter: nil, includedFee: nil, isSplitFee: false, partIndex: 0, bankHint: bankHint, walletHint: nil,
            evidenceSnippet: snippet
        )
        return ScreenshotReading(
            message: ParsedMessage(
                classification: .transaction, events: [ParsedEvent(draft: draft, issue: direction == nil ? .uncertainKind : nil)], balances: [],
                bankHint: bankHint, walletHint: nil, cleanedText: ScreenshotParser.cleaned(page.text), cardTails: [ownTail, counterpartyTail].compactMap { $0 },
                firstTime: time, onlyReference: reference, hasAmount: true, bankSignature: false, nonBankSignature: false
            ),
            methodStated: true, methodName: nil
        )
    }
}
