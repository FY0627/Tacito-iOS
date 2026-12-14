import Foundation
import XCTest
@testable import BKBackend
import BKDatabase
import BKModel

/// 截图样本：一笔一笔走完整个入账，看最后记成什么，分三档数（截图计划 R02）。
///
/// - 真实样本只在本机：环境变量 `SCREENSHOT_SAMPLES_DIR` 指的文件夹（工作区根目录的 `screenshot-samples/`，
///   `check-local.sh` 有它时挂进 Docker），没有就跳过。那里的 `passing.txt` 是现在认对的笔，有一笔变错测试就失败；
///   `SCREENSHOT_SAMPLES_UPDATE=1` 时按这次的结果重写名单。
/// - 仓库里只放编的样本（`madeUp`）：人名、银行、卡号、金额、单号都是编的，CI 每次都跑，每笔都要直接记对。
final class ScreenshotSampleTests: XCTestCase {
    // MARK: 样本的格式（和 screenshot-samples/build.py 写出的 samples.json 一样）

    struct Corpus: Decodable, Sendable {
        var accounts: [SampleAccount]
        var templates: [SampleTemplate]
        var groups: [Group]
    }

    struct SampleAccount: Decodable, Sendable {
        var id: String
        var name: String
        var bankID: String?
        var bankName: String
        var last4: String
        var cardType: String
        var currency: String
        var extraCurrencies: [String] = []
        var cardNumber: String?
        var accountNumber: String?
    }

    struct SampleTemplate: Decodable, Sendable {
        var id: String
        var name: String
        var anchors: [String]
        var fields: [ScreenTemplateField]
        var kind: String
        var direction: String
        var automatic: Bool
        var accountID: String?
        var createdAt: Double
    }

    /// 一笔：要认的截图（`target`），加上跟它配对的通知，按时间先后交给 App
    struct Group: Decodable, Sendable {
        var id: String
        var shots: Int = 1
        var inputs: [Input]
        var answer: Answer
    }

    struct Input: Decodable, Sendable {
        var source: String
        var text: String
        var sender: String?
        var receivedAt: Double?
        var processedAt: Double
        var target: Bool
    }

    struct Answer: Decodable, Sendable {
        /// known：有答案；skip：不该记；test：测试时截的，不算；unlabelled：还没标
        var status: String
        var records: [Expected]?
    }

    struct Expected: Decodable, Sendable {
        var amountMinor: Int64
        var currency: String
        /// 用户只标了「转帐」时没有方向
        var direction: String?
        var account: String
        var entry: String
        /// 合成了一对转帐（另一边的通知在 `inputs` 里）；没合成、只是确认了「转给自己」的是 false
        var grouped: Bool?
    }

    // MARK: 跑一笔

    enum Tier: String, CaseIterable {
        case right = "直接记对"
        case tap = "要点一下"
        case miss = "没记上或记错"
    }

    struct Outcome {
        var group: String
        var tier: Tier
        /// 为什么不是直接记对：没认出、金额不对、方向不对、账户不对、性质不对、多记、待处理的原因
        var reason: String
        var actual: String
        /// 用户做过的模板认得出这一张：R03 要先认出来的第一批
        var firstBatch: Bool
        /// 现在读的和当时记的对不上，又不是「该合成转帐」：当时记的可能就是错的，要用户核对答案
        var review: Bool
    }

    final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 0)
    }

    static func run(_ corpus: Corpus, withTemplates: Bool) async throws -> [Outcome] {
        let templates = corpus.templates.map { t in
            ScreenTemplate(
                id: t.id, name: t.name, anchors: t.anchors, fields: t.fields, kind: TransactionKind(rawValue: t.kind) ?? .other,
                direction: FlowDirection(rawValue: t.direction) ?? .outflow, accountID: t.accountID,
                createdAt: Date(timeIntervalSince1970: t.createdAt), automatic: t.automatic
            )
        }
        var outcomes: [Outcome] = []
        for group in corpus.groups where ["known", "skip"].contains(group.answer.status) {
            guard let target = group.inputs.first(where: \.target) else { continue }
            let clock = Clock()
            let backend = LedgerBackend(database: try Database.inMemory(), calendar: ParserSampleTests.calendar, clock: { clock.now })
            var ids: [String: String] = [:]
            for a in corpus.accounts {
                let account = try await backend.addAccount(AccountDraft(
                    name: a.name, bankID: a.bankID, bankName: a.bankName.isEmpty ? (a.name.isEmpty ? a.cardType : a.name) : a.bankName,
                    last4: a.last4, cardType: CardType(rawValue: a.cardType) ?? .other, currency: CurrencyCode(a.currency), paletteID: "ocean",
                    extraCurrencies: a.extraCurrencies.map { CurrencyCode($0) }
                ))
                ids[a.id] = account.id
                if let number = a.cardNumber { try await backend.updateCardInfo(accountID: account.id, name: a.name, cardNumber: number) }
                if let number = a.accountNumber { try await backend.updateAccountNumber(accountID: account.id, accountNumber: number) }
            }
            if withTemplates {
                for var template in templates {
                    template.accountID = template.accountID.flatMap { ids[$0] }
                    _ = try await backend.saveScreenTemplate(template)
                }
            }
            var targetIngest: String?
            for input in group.inputs {
                clock.now = Date(timeIntervalSince1970: input.processedAt)
                let result = try await backend.ingest(IngestRequest(
                    text: input.text, source: input.source == "screenshot" ? .screenshot : .auto, sender: input.sender,
                    receivedAt: input.receivedAt.map(Date.init(timeIntervalSince1970:))
                ))
                if input.target { targetIngest = result.ingestID }
            }
            var records: [LedgerRecord] = []
            if let targetIngest {
                for row in try await backend.records(limit: 100) {
                    let detail = try await backend.recordDetail(id: row.id)
                    if detail.evidence.contains(where: { $0.ingestID == targetIngest }) { records.append(row.record) }
                }
            }
            let pending = try await backend.openPendingItems().filter { $0.ingestID == targetIngest }
            let (tier, reason) = judge(group.answer, records: records, pending: pending, ids: ids, hasPartner: group.inputs.count > 1)
            let accountName = Dictionary(uniqueKeysWithValues: corpus.accounts.compactMap { a in ids[a.id].map { ($0, a.name.isEmpty ? a.bankName : a.name) } })
            let actual = records.map { r in
                "\(r.direction == .inflow ? "+" : "-")\(r.amountMinor) \(r.currency) \(r.kind) \(r.entryType) @\(accountName[r.accountID] ?? "?")"
            } + pending.map { "待处理 \($0.reason)" }
            let expectsTransfer = group.answer.records?.contains { $0.entry == "transfer" } ?? false
            outcomes.append(Outcome(
                group: group.id, tier: tier, reason: reason, actual: actual.isEmpty ? "没记" : actual.joined(separator: " / "),
                firstBatch: ScreenTemplates.firstHit(templates, text: target.text) != nil,
                review: group.answer.status == "known" && ["金额不对", "方向不对", "账户不对", "多记", "少记"].contains(reason)
                    || reason == "性质不对" && !expectsTransfer
            ))
        }
        return outcomes
    }

    static func judge(_ answer: Answer, records: [LedgerRecord], pending: [PendingItem], ids: [String: String], hasPartner: Bool) -> (Tier, String) {
        if answer.status == "skip" {
            if !records.isEmpty { return (.miss, "多记") }
            return pending.isEmpty ? (.right, "") : (.tap, pending[0].reason.rawValue)
        }
        let expected = answer.records ?? []
        if records.isEmpty {
            let reasons = pending.map(\.reason)
            if reasons.isEmpty || reasons.contains(.unrecognized) || reasons.contains(.missingAmount) { return (.miss, "没认出") }
            return (.tap, reasons[0].rawValue)
        }
        var left = records
        var mismatch: String?
        var confirmParty = false
        for e in expected {
            let account = ids[e.account]
            func same(_ r: LedgerRecord) -> Bool {
                r.amountMinor == e.amountMinor && r.currency.rawValue == e.currency && (e.direction == nil || r.direction.rawValue == e.direction)
                    && r.accountID == account
            }
            if let i = left.firstIndex(where: { same($0) && $0.entryType.rawValue == e.entry }) {
                left.remove(at: i)
                continue
            }
            // 转进转出、没配上另一边：App 会问「是不是自己的账户」，点一下就是转帐。
            // 另一边的通知也交给了 App 却没合成的不算这种；另一边是手记的（样本里没有）算
            if e.entry == "transfer", e.grouped != true || !hasPartner, let i = left.firstIndex(where: { same($0) && $0.needsTransferConfirmation }) {
                left.remove(at: i)
                confirmParty = true
                continue
            }
            guard let r = left.first else { mismatch = mismatch ?? "少记"; continue }
            mismatch = mismatch ?? {
                if r.amountMinor != e.amountMinor || r.currency.rawValue != e.currency { return "金额不对" }
                if let d = e.direction, r.direction.rawValue != d { return "方向不对" }
                if r.accountID != account { return "账户不对" }
                return "性质不对"
            }()
            left.removeFirst()
        }
        if mismatch == nil, !left.isEmpty { mismatch = "多记" }
        if let mismatch { return (.miss, mismatch) }
        if !pending.isEmpty { return (.tap, pending[0].reason.rawValue) }
        return confirmParty ? (.tap, "确认是不是自己的账户") : (.right, "")
    }

    static func summary(_ outcomes: [Outcome]) -> String {
        func line(_ title: String, _ list: [Outcome]) -> String {
            let counts = Tier.allCases.map { tier in "\(tier.rawValue) \(list.filter { $0.tier == tier }.count)" }
            return "\(title) \(list.count) 笔：" + counts.joined(separator: "，")
        }
        var lines = [line("全部", outcomes), line("第一批（模板认得出的）", outcomes.filter(\.firstBatch))]
        let reasons = Dictionary(grouping: outcomes.filter { $0.tier != .right }, by: { "\($0.tier.rawValue)·\($0.reason)" })
        lines += reasons.keys.sorted().map { "  \($0) \(reasons[$0]!.count)" }
        return lines.joined(separator: "\n")
    }

    // MARK: 仓库里编的样本

    /// 照真实截图的版面编的：每种页面一张，字的先后、标签照原样，人名、商户、银行、卡号、金额、单号、时间都是编的。
    /// 只放现在直接记对的，守住已经认对的写法；R03 认出新的页面再加
    static let madeUp: Corpus = {
        let accounts = [
            SampleAccount(id: "w", name: "微信支付", bankID: "wechatpay", bankName: "微信支付", last4: "0000", cardType: "wallet", currency: "CNY"),
            SampleAccount(id: "a", name: "支付宝", bankID: "alipay", bankName: "支付宝", last4: "0000", cardType: "wallet", currency: "CNY"),
            SampleAccount(id: "c1", name: "", bankID: "icbc", bankName: "工商银行", last4: "0427", cardType: "debit", currency: "CNY"),
            SampleAccount(id: "c2", name: "", bankID: "abc", bankName: "农业银行", last4: "3815", cardType: "debit", currency: "CNY"),
        ]
        let base = 1_796_870_000.0 // 2026-12-10 前后
        func shot(_ text: String, sender: String? = nil, at minutes: Double = 0) -> Input {
            Input(source: "screenshot", text: text, sender: sender, receivedAt: nil, processedAt: base + minutes * 60, target: true)
        }
        func notice(_ text: String, at minutes: Double) -> Input {
            Input(source: "auto", text: text, sender: nil, receivedAt: nil, processedAt: base + minutes * 60, target: false)
        }
        func expect(_ yuan: Int64, _ direction: String, _ account: String, _ entry: String) -> Answer {
            Answer(status: "known", records: [Expected(amountMinor: yuan, currency: "CNY", direction: direction, account: account, entry: entry)])
        }
        let groups: [Group] = [
            Group(id: "微信零钱提现到卡", inputs: [shot("""
            14:32  ：！！ 58
            X  账单  全部账单
            ¥
            零钱提现-到工商银行（0427）
            200.00
            当前状态  发起提现
            2026年12月10日 14:30:12
            银行处理中
            银行告知已到账
            2026年12月10日 14:31:40
            如有疑问，请 联系银行客服
            提现金额  ¥200.00
            服务费  ¥0.20
            申请时间  2026年12月10日 14:30:12
            到账时间  2026年12月10日 14:31:40
            提现银行  工商银行（0427）
            提现单号  100004010120261210143012345678
            本服务由财付通提供
            """)], answer: expect(20_000, "outflow", "w", "transfer")),
            Group(id: "微信经营账户提现到卡", inputs: [shot("""
            9:05  三  ：！！！ 61
            经营账户提现-到农业银行（3815）
            -150.00
            当前状态  到账成功
            申请时间  2026年12月10日 09:01:33
            到账时间  2026年12月10日 09:02:10
            提现银行  农业银行（3815）
            提现单号  100004020120261210090133987
            65432
            服务费①  ¥0.00 ¥0.15
            提现免费额度减免0.15元
            经营账户余  ¥12.30
            额
            """)], answer: expect(15_000, "outflow", "w", "transfer")),
            Group(id: "微信收红包", inputs: [shot("""
            20:18  ：！！！5G
            •••
            张小明发出红包
            恭喜发财，大吉大利
            6.66
            元
            已存入零钱，可直接消费＞
            ）回复表情到聊天
            """)], answer: expect(666, "inflow", "w", "income")),
            Group(id: "微信已收款", inputs: [shot("""
            12:47  ！！！の  73
            你已收款，资金已存入零钱
            ¥88.00
            零钱余额
            转账时间  2026年12月10日 12:40:05
            收款时间  2026年12月10日 12:46:51
            账单详情
            """)], answer: expect(8_800, "inflow", "w", "income")),
            Group(id: "微信转账待收款", inputs: [shot("""
            16:20  ：！！！② 100
            •••
            待李四收款
            ¥50.00
            1天内对方未收款，将退还给你。提醒对方收款
            转账时间  2026年12月10日 16:19:44
            账单详情
            """)], answer: expect(5_000, "outflow", "w", "expense")),
            Group(id: "微信小程序交易详情", inputs: [shot("""
            08:12  ：！！！5G 66，
            （示例便利店  …・•
            服务  • 交易详情
            -12.50
            示例便利店
            当前状态  支付成功
            支付时间  2026年12月10日 08:11:37
            商品  示例便利店城东店
            商户全称  示例便利店（测试）有限公司
            收单机构  财付通支付科技有限公司
            支付方式  零钱
            交易单号  4200002345202612100811371234
            商户单号  可在支持的商户扫码退款
            0a1b2c3d4e5f60718293a4b5c6d7e8f9
            交易服务
            本服务由财付通提供
            """)], answer: expect(1_250, "outflow", "w", "expense")),
            Group(id: "微信零钱明细转账", inputs: [shot("""
            21:03  ！！！！の  40
            零钱明细
            转账-转给王五
            -20.00
            当前状态  对方已收钱
            转账说明  微信转账
            转账时间  2026年12月10日 21:01:09
            收款时间  2026年12月10日 21:02:30
            支付方式  零钱
            转账单号  10000500012026121021010912345
            67
            零钱余额  45.60
            账单服务
            """)], answer: expect(2_000, "outflow", "w", "expense")),
            Group(id: "微信扫码付款给个人", inputs: [shot("""
            11:26  ：！！！の  82
            X  账单
            扫二维码付款-给赵六
            -15.00
            当前状态  支付成功
            收款方备注  二维码收款
            支付方式  零钱
            转账时间  2026年12月10日 11:25:48
            转账单号  1000039901202612101125481234567
            8
            账单服务
            本服务由财付通提供
            """)], answer: expect(1_500, "outflow", "w", "expense")),
            Group(id: "微信支付成功", inputs: [shot("""
            18:40  ：！！！5G 55），
            ， 支付成功
            示例面馆（城东店）
            ¥23.00
            心 摇一摇，有优惠べ
            完成
            """, sender: "微信支付")], answer: expect(2_300, "outflow", "w", "expense")),
            Group(id: "支付宝提现到卡", inputs: [shot("""
            10:15イ  ：！！！  70分
            账单详情  全部账单
            工商银行
            300.00
            交易成功
            创建时间  2026-12-10 10:12:08
            提现到  工商银行（0427）**三
            处理进度  提交银行处理
            12-10 10:12
            银行处理中
            12-10 10:12
            银行入账成功
            12-10 10:13
            提现说明  实时提现
            账单分类  账户存取＞
            """)], answer: expect(30_000, "outflow", "a", "transfer")),
            Group(id: "余额宝转入", inputs: [
                notice("动账提醒\n您尾号3815的储蓄账户12月10日15时02分支出人民币100.00元。点击查看>>", at: 0),
                shot("""
                15:03イ  ：！！の  64分
                ♥ 转入成功  回首页
                ¥100.00
                • 12-11 星期五 开始计算收益
                •12-12 星期六 收益到账
                付款方式  农业银行储蓄卡（3815）
                反馈与投诉
                多放30天，追求收益提升
                余额宝也是货币基金  7日理财
                *产品非保本保收益，可能发生净值波动，历史数据不代表实际收益
                去提升
                完成
                """, at: 1),
            ], answer: expect(10_000, "inflow", "a", "transfer")),
            Group(id: "支付宝收转账", inputs: [shot("""
            19:22  ：！！！今 52分
            账单详情  全部账单
            李四＞
            +88.00
            交易成功
            创建时间  2026-12-10 19:20:31
            收款方式  账户余额＞
            转账备注  转账
            对方账户  李四138******00
            账单分类  转账红包＞
            计入收支
            """)], answer: expect(8_800, "inflow", "a", "income")),
            Group(id: "支付宝转账给人", inputs: [shot("""
            13:09  ：！！！今 77
            账单详情  全部账单
            王五（王五）>
            -66.00
            交易成功
            创建时间  2026-12-10 13:08:15
            付款方式  余额宝＞
            转账备注  生日快乐
            对方账户  王五（王五）139*＊＊***00
            账单分类  转账红包＞
            计入收支
            再转一笔
            """)], answer: expect(6_600, "outflow", "a", "expense")),
            Group(id: "支付宝支付成功", inputs: [shot("""
            07:55  ：！！！ 5G 90
            支  回首页
            支付成功
            ¥9.90
            给商家看订单＞
            示例超市  ¥9.90
            交易方式  余额宝（转出资金付款）
            完成
            """, sender: "支付宝")], answer: expect(990, "outflow", "a", "expense")),
        ]
        return Corpus(accounts: accounts, templates: [], groups: groups)
    }()

    func testMadeUpSamples() async throws {
        let outcomes = try await Self.run(Self.madeUp, withTemplates: false)
        let wrong = outcomes.filter { $0.tier != .right }.map { "\($0.group)：\($0.tier.rawValue) \($0.reason) | \($0.actual)" }
        print("编的截图样本：\(outcomes.count - wrong.count)/\(outcomes.count) 直接记对")
        XCTAssertEqual(wrong, [])
    }

    // MARK: 本机的真实样本

    func testPrivateSamples() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SCREENSHOT_SAMPLES_DIR"].map({ URL(fileURLWithPath: $0) }),
              let data = try? Data(contentsOf: dir.appendingPathComponent("samples.json")) else {
            throw XCTSkip("没有本机样本（SCREENSHOT_SAMPLES_DIR）")
        }
        let corpus = try JSONDecoder().decode(Corpus.self, from: data)
        let generic = try await Self.run(corpus, withTemplates: false)
        var report = ["== 只用通用识别", Self.summary(generic)]
        if !corpus.templates.isEmpty {
            report += ["== 通用识别 + \(corpus.templates.count) 个模板", Self.summary(try await Self.run(corpus, withTemplates: true))]
        }
        let skipped = corpus.groups.filter { !["known", "skip"].contains($0.answer.status) }
        report.append("没算进去的：" + Dictionary(grouping: skipped, by: \.answer.status).map { "\($0.key) \($0.value.count) 笔" }.sorted().joined(separator: "，"))
        report.append("== 每一笔（只用通用识别）")
        report += generic.map { "\($0.group) \($0.firstBatch ? "第一批 " : "")\($0.tier.rawValue) \($0.reason) | \($0.actual)" }
        let text = report.joined(separator: "\n")
        print(text)
        try text.write(to: dir.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        // 要用户核对答案的几笔，build.py 加进 labels.csv
        let review = Dictionary(uniqueKeysWithValues: generic.filter(\.review).map { ($0.group, $0.actual) })
        try JSONEncoder().encode(review).write(to: dir.appendingPathComponent("review.json"))

        // 认对名单：名单里的一笔都不能变错
        let passingURL = dir.appendingPathComponent("passing.txt")
        let right = Set(generic.filter { $0.tier == .right }.map(\.group))
        if let old = try? String(contentsOf: passingURL, encoding: .utf8), env["SCREENSHOT_SAMPLES_UPDATE"] != "1" {
            let before = Set(old.split(separator: "\n").map(String.init))
            let broken = before.subtracting(right).sorted()
            let fresh = right.subtracting(before).sorted()
            if !fresh.isEmpty { print("新认对 \(fresh.count) 笔（SCREENSHOT_SAMPLES_UPDATE=1 加进名单）：\(fresh.joined(separator: " "))") }
            XCTAssertEqual(broken, [], "认对名单里的这几笔变错了")
        } else {
            try right.sorted().joined(separator: "\n").write(to: passingURL, atomically: true, encoding: .utf8)
            print("认对名单写好了：\(right.count) 笔")
        }
    }
}
