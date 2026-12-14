// 生成截图用的演示账本（ios-swift/ci/ui-snapshots.sh 用），不进 App。
// 演示账本（seedDemo：账户、初始余额、汇率）加上近 60 天约 80 笔编的流水。商户名、金额都是编的。
// 故意带几样容易挤的：一个 30 多个字符的英文商户名、一笔 6 位数的金额、几笔外币。
// 用法：swift run DemoFixture <输出的 ledger.sqlite>
import Foundation
import BKBackend
import BKModel

@main
struct DemoFixture {
    static func main() async throws {
        let arguments = CommandLine.arguments
        guard arguments.count == 2 else {
            print("usage: DemoFixture <ledger.sqlite>")
            exit(2)
        }
        let url = URL(fileURLWithPath: arguments[1])
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: url.path + suffix)
        }

        let calendar = Calendar.current
        let now = Date()
        let backend = try LedgerBackend.open(at: url, calendar: calendar)
        try await backend.seedDemo()
        let accounts = try await backend.accounts()
        func account(_ match: (Account) -> Bool) throws -> String {
            guard let found = accounts.first(where: match) else { throw FixtureError.missingAccount }
            return found.id
        }
        let cmb = try account { $0.last4 == "2046" }
        let hangseng = try account { $0.last4 == "0618" }
        let boc = try account { $0.last4 == "7315" }
        let wechat = try account { $0.name == "微信支付" }
        let alipay = try account { $0.name == "支付宝" }
        let cash = try account { $0.name == "现金" }

        var random = SeededRandom(seed: 20261213)
        var entries: [ManualEntry] = []
        let today = calendar.startOfDay(for: now)
        func time(daysAgo: Int, hour: Int, minute: Int) -> Date? {
            guard let day = calendar.date(byAdding: .day, value: -daysAgo, to: today),
                  let value = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day),
                  value <= now else { return nil }
            return value
        }
        func add(
            _ type: EntryType, _ accountID: String, _ yuan: Double, _ category: String, _ counterparty: String,
            daysAgo: Int, hour: Int, minute: Int = 0, currency: CurrencyCode = .cny
        ) {
            guard let when = time(daysAgo: daysAgo, hour: hour, minute: minute) else { return }
            entries.append(ManualEntry(
                type: type, accountID: accountID, amountMinor: Int64((yuan * 100).rounded()), currency: currency,
                categoryID: category, counterparty: counterparty, time: when
            ))
        }

        // 饭：每三天一次早餐，隔天午餐（工作日），每五天一次晚餐
        let breakfasts = ["街角面包店", "楼下早餐铺", "豆浆油条"]
        let lunches = ["公司食堂", "家常菜馆", "米线小馆", "轻食沙拉"]
        let dinners = ["小区烧烤", "火锅店", "日式定食"]
        for back in 0..<60 {
            if back % 3 == 0 {
                add(.expense, wechat, 8 + Double(random.next(12)), "ex.food.breakfast", breakfasts[random.next(breakfasts.count)],
                    daysAgo: back, hour: 8, minute: random.next(50))
            }
            if back % 7 < 5, back % 2 == 0 {
                add(.expense, back % 2 == 0 ? alipay : wechat, 22 + Double(random.next(30)) + 0.5, "ex.food.lunch",
                    lunches[random.next(lunches.count)], daysAgo: back, hour: 12, minute: random.next(40))
            }
            if back % 5 == 1 {
                add(.expense, boc, 68 + Double(random.next(180)), "ex.food.dinner", dinners[random.next(dinners.count)],
                    daysAgo: back, hour: 19, minute: random.next(50))
            }
        }
        // 交通、日用、娱乐
        for back in stride(from: 1, to: 60, by: 10) {
            add(.expense, alipay, 3 + Double(random.next(5)), "ex.traffic.transit", "地铁出行", daysAgo: back, hour: 9)
        }
        for back in [2, 9, 16, 30, 44] {
            add(.expense, boc, 25 + Double(random.next(40)) + 0.8, "ex.traffic.taxi", "打车", daysAgo: back, hour: 22, minute: 15)
        }
        for back in [3, 13, 24, 38, 52] {
            add(.expense, cmb, 120 + Double(random.next(260)) + 0.35, "ex.daily", "社区超市", daysAgo: back, hour: 18, minute: 30)
        }
        add(.expense, boc, 89, "ex.fun.media", "电影院", daysAgo: 6, hour: 20)
        add(.expense, cmb, 399, "ex.fun.sport", "健身房月卡", daysAgo: 11, hour: 7, minute: 40)
        add(.expense, cash, 200, "ex.gift.redpacket", "同事结婚红包", daysAgo: 15, hour: 13)
        add(.expense, boc, 1_280, "ex.clothes.wear", "冬季外套", daysAgo: 4, hour: 15, minute: 20)
        add(.expense, cmb, 168.4, "ex.home.utility", "电费", daysAgo: 8, hour: 10)
        add(.expense, cmb, 59, "ex.home.phone", "话费充值", daysAgo: 21, hour: 10)
        add(.expense, cmb, 6_200, "ex.home.rent", "房租", daysAgo: 5, hour: 9)
        add(.expense, cmb, 6_200, "ex.home.rent", "房租", daysAgo: 35, hour: 9)
        // 长的英文商户名（34 个字符）
        add(.expense, boc, 46, "ex.food.snack", "Northwind Harbour Coffee Roasters", daysAgo: 1, hour: 15, minute: 10)
        add(.expense, boc, 52, "ex.food.snack", "Northwind Harbour Coffee Roasters", daysAgo: 20, hour: 15, minute: 40)
        // 外币
        add(.expense, hangseng, 129.99, "ex.study.course", "Lumen Online Course", daysAgo: 3, hour: 21, currency: .usd)
        add(.expense, hangseng, 486, "ex.fun.travel", "港岛茶餐厅", daysAgo: 18, hour: 12, currency: .hkd)
        add(.expense, hangseng, 1_350, "ex.fun.travel", "海景酒店", daysAgo: 18, hour: 23, currency: .hkd)
        // 收入：工资、6 位数的年终奖、利息
        add(.income, cmb, 18_500, "in.salary", "工资", daysAgo: 3, hour: 10)
        add(.income, cmb, 18_500, "in.salary", "工资", daysAgo: 33, hour: 10)
        add(.income, cmb, 106_800, "in.bonus", "年终奖", daysAgo: 2, hour: 11)
        add(.income, alipay, 12.37, "in.interest", "余额收益", daysAgo: 1, hour: 6)

        for entry in entries {
            _ = try await backend.addRecord(entry)
        }
        print("DemoFixture: \(accounts.count) accounts, \(entries.count) records -> \(url.path)")
    }
}

enum FixtureError: Error {
    case missingAccount
}

/// 每次一样的伪随机数：截出来的图前后能比
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next(_ upperBound: Int) -> Int {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Int((state >> 33) % UInt64(max(upperBound, 1)))
    }
}
