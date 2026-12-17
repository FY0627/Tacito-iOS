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
        /// 做模板那张截图的版面骨架：每段字的位置和大小，数字换成了示例（R03 拼带位置的样本用）
        var layout: ScreenTemplateLayout?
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

    /// `positions`：只跑模板认得出、能拼出位置的那几笔（第一批），截图带上位置交给入账（按版面读）
    static func run(_ corpus: Corpus, withTemplates: Bool, positions: Bool = false) async throws -> [Outcome] {
        let templates = corpus.templates.map { t in
            ScreenTemplate(
                id: t.id, name: t.name, anchors: t.anchors, fields: t.fields, kind: TransactionKind(rawValue: t.kind) ?? .other,
                direction: FlowDirection(rawValue: t.direction) ?? .outflow, accountID: t.accountID,
                createdAt: Date(timeIntervalSince1970: t.createdAt), layout: t.layout, automatic: t.automatic
            )
        }
        var outcomes: [Outcome] = []
        for group in corpus.groups where ["known", "skip"].contains(group.answer.status) {
            guard let target = group.inputs.first(where: \.target) else { continue }
            var targetLines: [ScreenTextLine]?
            if positions {
                guard let skeleton = ScreenTemplates.firstHit(templates, text: target.text)?.template.layout?.lines,
                      let lines = positioned(target.text, skeleton: skeleton) else { continue }
                targetLines = lines
            }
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
                let lines = input.target ? targetLines : nil
                let result = try await backend.ingest(IngestRequest(
                    text: lines.map(ScreenLayout.text) ?? input.text, source: input.source == "screenshot" ? .screenshot : .auto, sender: input.sender,
                    receivedAt: input.receivedAt.map(Date.init(timeIntervalSince1970:)), lines: lines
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

    /// 带位置的样本（R03）：用户做模板那张截图的版面骨架（每段字的位置和大小，数字换成了示例）配上同一种页面的真实文字。
    /// 两边各段去掉数字、逗号、小数点（骨架把「零」也换成了 0）后按先后对齐（最长公共子序列），对上的真实文字放到骨架那段的位置；
    /// 对不上的（对方名称、长短不一样的广告）跟在同一行对上的那段右边，同一行都没对上的放在前后两段中间。对上不到六成的不用
    static func positioned(_ text: String, skeleton: [ScreenTextLine]) -> [ScreenTextLine]? {
        func key(_ s: String) -> String { String(s.filter { !$0.isWhitespace && !$0.isNumber && $0 != "," && $0 != "." && $0 != "零" }) }
        let skel = ScreenLayout.grid(skeleton).flatMap { $0 }
        var real: [(text: String, row: Int)] = []
        for (row, line) in text.split(separator: "\n").enumerated() {
            for part in line.components(separatedBy: "  ") where !part.trimmingCharacters(in: .whitespaces).isEmpty {
                real.append((part.trimmingCharacters(in: .whitespaces), row))
            }
        }
        guard !skel.isEmpty, !real.isEmpty else { return nil }
        let a = skel.map { key($0.text) }, b = real.map { key($0.text) }
        var dp = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                dp[i][j] = a[i] == b[j] ? dp[i + 1][j + 1] + 1 : max(dp[i + 1][j], dp[i][j + 1])
            }
        }
        var matched: [Int: ScreenTextLine] = [:]
        var i = 0, j = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] { matched[j] = skel[i]; i += 1; j += 1 } else if dp[i + 1][j] >= dp[i][j + 1] { i += 1 } else { j += 1 }
        }
        guard Double(matched.count) >= Double(real.count) * 0.6 else { return nil }
        let medianHeight = skel.map(\.height).sorted()[skel.count / 2]
        return real.indices.map { index in
            if var line = matched[index] { line.text = real[index].text; return line }
            if let anchor = real.indices.filter({ real[$0].row == real[index].row && matched[$0] != nil }).last(where: { $0 < index })
                ?? real.indices.first(where: { real[$0].row == real[index].row && matched[$0] != nil }), let line = matched[anchor] {
                let step = Double(index - anchor) * 0.05
                return ScreenTextLine(text: real[index].text, x: line.x + line.width + step, y: line.y, width: 0.2, height: line.height)
            }
            let before = (0..<index).reversed().first { matched[$0] != nil }.flatMap { matched[$0] }
            let after = (index + 1..<real.count).first { matched[$0] != nil }.flatMap { matched[$0] }
            let mid = ((before?.midY ?? 0.06) + (after?.midY ?? 0.98)) / 2
            return ScreenTextLine(text: real[index].text, x: 0.1, y: mid - medianHeight / 2, width: 0.3, height: medianHeight)
        }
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
            SampleAccount(id: "h", name: "", bankID: "dahsing", bankName: "大新银行", last4: "7702", cardType: "debit", currency: "HKD", extraCurrencies: ["CNY"]),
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
            // 卡上的通知没来：照样是转入，不算收入（用户 12-15）
            Group(id: "余额宝转入卡上没有通知", inputs: [shot("""
            16:41イ  ：！！の  64分
            ♥ 转入成功  回首页
            ¥260.00
            • 12-11 星期五 开始计算收益
            •12-12 星期六 收益到账
            付款方式  农业银行储蓄卡（3815）
            余额宝也是货币基金  7日理财
            完成
            """)], answer: expect(26_000, "inflow", "a", "transfer")),
            // 余额宝转出到自己的卡：算转出，不算支出；卡上的入账通知来了合成转帐（用户 12-15）
            Group(id: "余额宝转出到卡", inputs: [
                shot("""
                21:05  ：！！！5G 80
                账单详情  全部账单
                余额宝 >
                -420.00
                交易成功
                商品说明  余额宝-转出到银行卡
                到账银行卡  农业银行储蓄卡(3815)
                创建时间  2026-12-10 21:04:51
                账单分类  投资理财＞
                """, at: 0),
                notice("动账提醒\n您尾号3815的储蓄账户12月10日21时05分收入人民币420.00元。点击查看>>", at: 1),
            ], answer: Answer(status: "known", records: [Expected(amountMinor: 42_000, currency: "CNY", direction: "outflow", account: "a", entry: "transfer", grouped: true)])),
            // 银行 App 转到自己的另一张卡，那张卡的通知记成收入：合成转帐（R07）
            Group(id: "银行转到自己另一张卡", inputs: [
                notice("【工商银行】您尾号0427的卡12月10日20:16收入人民币1,500.00元，余额2,100.00元。", at: 0),
                shot("""
                20:17  ：！！！5G 80
                转账记录查询  -
                转给张小明
                -￥1,500.00
                收款账户  6222 **** **** 0427
                收款银行  工商银行
                付款账户  6228 **** **** 3815
                转账附言  转账
                •转帐完成
                """, at: 1),
            ], answer: Answer(status: "known", records: [Expected(amountMinor: 150_000, currency: "CNY", direction: "outflow", account: "c2", entry: "transfer", grouped: true)])),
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
            // 自定义封面的红包：「可转入零钱通赚收益」是广告，不是转进零钱通
            Group(id: "微信收封面红包", inputs: [shot("""
            8:15  ！！！！  の  80
            ＊ 我也要制作
            封面由个人制作
            “示例同学发出的红包
            天天开心
            16.80
            元
            w  已存入零钱，可转入零钱通赚收益＞
            G 回复表情到聊天
            """)], answer: expect(1_680, "inflow", "w", "income")),
            // 以下是银行 App 的页面（R03 按标签读）：版面照真实的，银行、卡号、人名、金额都是编的
            // 动账提醒详情：「您尾号为…的储蓄账户」是自己的卡；「财付通提现」「零钱理财」不能把它认成微信的
            Group(id: "银行动账详情收入", inputs: [shot("""
            8:22  ：！！！5G 79分
            详情
            收入
            ¥+318.00
            您尾号为0427的储蓄账户最新交易提醒：
            交易币种：  人民币
            交易时间：  2026/11/27 08:21:37
            交易类型：  收入
            交易金额：  318.00
            交易对象：  财付通支付科技有限公司
            交易摘要：  财付通提现
            可用余额：  842.19
            账户查询  明细查询  零钱理财  更多
            """)], answer: expect(31_800, "inflow", "c1", "income")),
            Group(id: "银行动账详情支出", inputs: [shot("""
            15:42
            详情
            支出
            ¥-12.00
            您尾号为0427的储蓄账户最新交易提醒：
            交易币种：  人民币
            交易时间：  2026/11/27 15:42:08
            交易类型：  支出
            交易金额：  12.00
            交易对象：  微信支付-示例科技
            交易摘要：  消费
            可用余额：  73.20
            账户查询  明细查询  更多
            """)], answer: expect(1_200, "outflow", "c1", "expense")),
            // 交易详情：「交易卡号」是自己的卡，收款账号是别人的；金额右边的 ⓘ 认成了「0」，单独一段
            Group(id: "银行交易详情转给别人", inputs: [shot("""
            21:08  80分
            交易详情  -
            l0  李四
            -￥66.00  0
            余额¥0.00
            交易卡号  借记卡6228********3815
            交易时间  2026-11-27 21:07:19
            收款银行  工商银行
            收款账号  6222***********9988
            转账附言  转账
            银行交易类型  转账汇款
            不计入本月收支
            """)], answer: expect(6_600, "outflow", "c2", "expense")),
            // 以前的截图金额后面的 ⓘ 粘在金额上认成了「0」（R06 第 2 条）
            Group(id: "银行交易详情退款", inputs: [shot("""
            11:02  …！！！川  80分
            交易详情  •R4
            示例商户 REFUND
            + ¥4.200
            余额¥4.20
            交易卡号  借记卡6228********3815
            交易时间  2026-11-27 10:26:51
            银行交易类型  境外POS消费退款
            不计入本月收支
            """)], answer: expect(420, "inflow", "c2", "expense")),
            // 转账记录：支出时「付款账户」是自己的卡
            Group(id: "银行转账记录", inputs: [shot("""
            19:33  ：！！！5G 80
            转账记录查询  -
            转给王五
            -￥1,200.00
            收款账户  6222 0000 1111 2222 998
            收款银行  工商银行
            付款账户  6228 **** **** 3815
            转账附言  转账
            转账渠道  手机银行
            •转帐完成
            再转一笔
            """)], answer: expect(120_000, "outflow", "c2", "expense")),
            // 香港银行的入账通知书：没写自己的卡号，按页面上的银行和币种找账户
            Group(id: "银行入账通知书", inputs: [shot("""
            16:24  ：！！！今80
            ←
            大新银行
            转入电子通知书
            通知书生成日期：2026-11-27
            交易日期  2026-11-27
            交易金额  +CNY 380.00
            服务收费  CNY 0.00
            付款方  CHAN TAI MAN
            付款银行账号  123*****4567
            """)], answer: Answer(status: "known", records: [Expected(amountMinor: 38_000, currency: "CNY", direction: "inflow", account: "h", entry: "income")])),
        ]
        return Corpus(accounts: accounts, templates: [], groups: groups)
    }()

    func testMadeUpSamples() async throws {
        let outcomes = try await Self.run(Self.madeUp, withTemplates: false)
        let wrong = outcomes.filter { $0.tier != .right }.map { "\($0.group)：\($0.tier.rawValue) \($0.reason) | \($0.actual)" }
        print("编的截图样本：\(outcomes.count - wrong.count)/\(outcomes.count) 直接记对")
        // CI 的数字表（ci/build-stats.py）用：swift test --parallel 不打印通过的测试的输出，只能写文件
        if let dir = ProcessInfo.processInfo.environment["BK_STATS_DIR"] {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? "\(outcomes.count - wrong.count) \(outcomes.count)\n".write(toFile: dir + "/screenshot-made-up.txt", atomically: true, encoding: .utf8)
        }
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
        let positioned = try await Self.run(corpus, withTemplates: false, positions: true)
        report += ["== 按版面读：第一批里拼得出位置的 \(positioned.count) 笔（模板骨架的位置配真实文字）", Self.summary(positioned)]
        // R04：只给原来漏掉的活动红包做一个新模板。导出没有这张图的位置，按原文点选，另测字号。
        if let group = corpus.groups.first(where: { group in
            group.answer.status == "known" && group.inputs.contains { $0.target && $0.text.contains("恭喜您获得") && $0.text.contains("微信红包") }
        }), let input = group.inputs.first(where: \.target), let account = group.answer.records?.first?.account {
            let page = ScreenTemplates.page(input.text)
            let symbol = try XCTUnwrap(page.firstIndex { $0 == ["¥"] || $0 == ["￥"] })
            let parts = try ScreenTemplates.build(text: input.text, picks: [.amount: .init(row: symbol - 1, column: 0)]).get()
            var withReward = corpus
            withReward.templates = [SampleTemplate(
                id: UUID().uuidString, name: "活动红包", anchors: parts.anchors, fields: parts.fields,
                kind: TransactionKind.income.rawValue, direction: FlowDirection.inflow.rawValue, automatic: false,
                accountID: account, createdAt: input.processedAt
            )]
            let results = try await Self.run(withReward, withTemplates: true)
            XCTAssertEqual(results.filter(\.firstBatch).map(\.group), [group.id], "活动模板不应认成别的页面")
            XCTAssertEqual(results.first { $0.group == group.id }?.tier, .right)
            report += ["== 通用识别 + 新做的活动红包模板（只有原文）", Self.summary(results)]
        }
        let skipped = corpus.groups.filter { !["known", "skip"].contains($0.answer.status) }
        report.append("没算进去的：" + Dictionary(grouping: skipped, by: \.answer.status).map { "\($0.key) \($0.value.count) 笔" }.sorted().joined(separator: "，"))
        report.append("== 每一笔（只用通用识别）")
        report += generic.map { "\($0.group) \($0.firstBatch ? "第一批 " : "")\($0.tier.rawValue) \($0.reason) | \($0.actual)" }
        report.append("== 每一笔（按版面读）")
        report += positioned.map { "\($0.group) \($0.tier.rawValue) \($0.reason) | \($0.actual)" }
        let text = report.joined(separator: "\n")
        print(text)
        try text.write(to: dir.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        // 要用户核对答案的几笔，build.py 加进 labels.csv
        let review = Dictionary(uniqueKeysWithValues: generic.filter(\.review).map { ($0.group, $0.actual) })
        try JSONEncoder().encode(review).write(to: dir.appendingPathComponent("review.json"))

        // 认对名单：名单里的一笔都不能变错
        let passingURL = dir.appendingPathComponent("passing.txt")
        let right = Set(generic.filter { $0.tier == .right }.map(\.group) + positioned.filter { $0.tier == .right }.map { "位置:" + $0.group })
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
