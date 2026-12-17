import Foundation
import BKModel

/// 截图是哪一种页面（截图计划 R01「改一次就记住」）：按页面上固定的字认——标签（两张标签表里的写法）、金额上面标题里说页面是干什么的字，
/// 再加上是哪个 App。不看金额、名字、时间、单号，同一种页面截几张都是同一个 `key`。
/// 下面的广告每天不一样，标题里的字只看金额以上（含金额那一行）。
///
/// 标签有两个以上的页面，同一种页面差不多就是同一个版式，选一次就记住；
/// 「支付成功」「完成」这种字很少的页面（`rich` 是 false），好几种页面长得一样，要连续选 3 次同一个才记住。
/// 银行 App 的换汇页（读出了卖出、买入两边）另算一种，选一次就记住
struct ScreenKind: Equatable, Sendable {
    var key: String
    var rich: Bool

    /// 字很少的页面要连续选几次同一个才记住（和学分类一样，`CategoryLearner.autoStreak`）
    static let fewWordsStreak = 3

    /// 标签，长的在前（「商户全称」不能当成「商户」）
    private static let labels: [String] = Array(Set(ScreenshotParser.labelNames + BankPage.labelNames)).sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
    /// 有的交易才有的标签（有手续费才有「服务费」，写了备注才有「备注」）：同一种页面有时有、有时没有，不算
    private static let optional: Set<String> = ["服务费", "备注", "标签和备注", "转账说明", "支付奖励", "商品说明"]
    /// 标题里说页面是干什么的字
    private static let marks = Rx(#"支付成功|付款成功|交易成功|转账成功|转账|红包|收款|退款|提现|充值|已存入|账单详情|交易详情|收入|支出"#)

    static func of(text: String, lines: [ScreenTextLine]?, reading: ScreenshotReading, sender: String?) -> ScreenKind {
        let page = ScreenPage(text: text, lines: lines)
        var found = Set<String>()
        for row in page.rows {
            if let label = label(of: row.map(\.text).joined(separator: " ")), !optional.contains(label) { found.insert(label) }
        }
        let amountRow = page.bigAmount()?.row ?? page.rows.count - 1
        let heading = page.rows.prefix(amountRow + 1)
            .filter { row in label(of: row.map(\.text).joined(separator: " ")) == nil }
            .map { $0.map(\.text).joined(separator: " ") }.joined(separator: "\n")
        let ns = NSString(string: heading)
        var words = Set(marks.matches(ns).compactMap { $0.group(0, in: ns) })
        // 换汇页读出了卖出、买入两边，不会和别的页面混，标签少也选一次就记住
        if reading.exchange { words.insert("换汇") }
        let app = reading.message.walletHint ?? reading.message.bankHint ?? sender ?? "-"
        return ScreenKind(
            key: [app, found.sorted().joined(separator: ","), words.sorted().joined(separator: ",")].joined(separator: "|"),
            rich: found.count >= 2 || reading.exchange
        )
    }

    /// 行首的标签：后面要么没字，要么是空格、冒号（「状态」不能吃掉「状态栏」）
    private static func label(of row: String) -> String? {
        labels.first { name in
            guard row.hasPrefix(name) else { return false }
            guard let next = row.dropFirst(name.count).first else { return true }
            return next == " " || next == ":" || next == "："
        }
    }
}
