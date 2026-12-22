import Foundation
import Observation
import BKBackend
import BKModel

/// 界面状态。只在 MainActor 上保存结果；所有查询和写入都由 `LedgerBackend`
/// 在数据库队列上执行，主线程只负责接收结果。
///
/// 刷新时只改真正变了的数据：没变的不重新赋值，读它的页面就不用重新计算。
/// 几次刷新同时进行时只用最后开始的那次的结果，先开始、后完成的旧结果不会盖掉新的。
@MainActor
@Observable
final class LedgerStore {
    enum LoadState: Equatable {
        case loading
        case ready
        case failed(String)
    }

    private(set) var state: LoadState = .loading
    /// 使用中的卡（资产页上方的卡包、净资产、待处理账单的账户选择）
    private(set) var accounts: [Account] = []

    /// 自己的账户里有的币种（按账户顺序，不重复）：记一笔、编辑流水选币种时排在最上面
    var heldCurrencies: [CurrencyCode] {
        var codes: [CurrencyCode] = []
        for account in accounts {
            for code in account.currencies where !codes.contains(code) { codes.append(code) }
        }
        return codes
    }
    /// 已停用的卡：不参与自动记账和净资产，在资产页最下方以灰色卡包显示
    private(set) var archivedAccounts: [Account] = []
    /// 全部卡片（不含删除的），按管理账户里排的顺序，新卡在最后
    private(set) var allAccounts: [Account] = []
    /// 删除的账户：不在任何列表里，只用来显示它留下的流水（编辑流水、统计）
    private var deletedAccounts: [Account] = []
    private(set) var balances: [String: AccountBalances] = [:]
    private(set) var automation: [String: AccountAutomationStatus] = [:]
    private(set) var pendingCount = 0
    /// 待分类：已入账的支出、收入还没有分类（没确认对方的转账也在里面）
    private(set) var uncategorizedCount = 0
    /// 留着的没认出的截图（ADR 0028）
    private(set) var screenshotCount = 0
    /// 全部分类
    private(set) var categories: [LedgerCategory] = []
    private(set) var categoryTree = CategoryTree([])
    private(set) var homeRows: [RecordRow] = []
    private(set) var homeHasMore = false
    private(set) var monthStats: MonthStats?
    /// 每次数据变化 +1，详情页等据此重新加载自己的分页数据
    private(set) var revision = 0

    private var backend: LedgerBackend?
    private var loadingMore = false
    private var refreshTask: Task<Void, Never>?
    /// 每次刷新 +1；结果回来时不是最新一次就丢掉
    private var refreshGeneration = 0
    static let pageSize = 60

    func start() async {
        guard backend == nil else { return }
        // 上次开着演示数据，演示账本却不在了（没写完、被清理）：回到真实账本，不留一个空账本
        if DemoMode.isActive, !DemoMode.ledgerExists {
            DemoMode.deactivate()
            demoActive = false
        }
        do {
            try await open()
            _ = try? await backend?.purgeExpiredRawContent()
            await purgeScreenshots()
        } catch {
            state = .failed((error as? LocalizedError)?.errorDescription ?? String(describing: error))
        }
    }

    /// 打开现在的账本（真实的或演示的），读出界面要的数据
    private func open() async throws {
        // 打开数据库（含迁移）放在后台线程
        let opened = try await Task.detached(priority: .userInitiated) { try AppServices.shared.backend() }.value
        backend = opened
        // 更新前只缓存了最新一份汇率：放进按天保存的汇率表（已有就跳过）
        if let cached = ExchangeRateStore.cached() { _ = try? await opened.saveExchangeRates(cached) }
        await adoptLedgerRates()
        // 更新前手选的分类：回放一遍，学习不从零开始（只做一次）
        try? await opened.seedCategoryLearning()
        // 更新后读法变了：还没处理的待处理按新读法重读一遍（每个版本的读法只做一次）
        try? await opened.rereadPending()
        await refresh()
    }

    // MARK: 演示数据（ADR 0025）

    /// 开着演示数据（开关当场跟着点的变，换好之前不能再点）
    private(set) var demoActive = DemoMode.isActive
    private(set) var switchingLedger = false
    /// 换了一次账本 +1：整个界面按它重建，停在另一个账本里的页面（卡片详情、编辑）都关掉
    private(set) var ledgerGeneration = 0
    /// 打开演示数据失败的原因（这时已经回到真实账本）
    var demoError: String?

    /// 打开：重新建一份只有账户的演示账本，换过去；关掉：换回真实账本，设置恢复成打开前的样子
    func setDemo(_ on: Bool) async {
        guard !switchingLedger, on != DemoMode.isActive else { return }
        switchingLedger = true
        demoActive = on
        refreshTask?.cancel()
        // 灵动岛上那一笔是另一个账本的
        await LiveCategoryActivity.endAll()
        do {
            if on {
                try await Task.detached(priority: .userInitiated) {
                    try DemoMode.activate()
                    let demo = try AppServices.shared.backend()
                    try await demo.seedDemo()
                    // 净资产、外币换算用演示账本的汇率（关掉时连同别的设置一起换回去）
                    if let rates = try await demo.latestExchangeRates() { ExchangeRateStore.save(rates) }
                }.value
                NotificationCenter.default.post(name: .exchangeRatesDidChange, object: nil)
            } else {
                DemoMode.deactivate()
            }
            try await open()
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            // 演示账本没生成好：回到真实账本
            if on {
                demoError = message
                DemoMode.deactivate()
            }
            do {
                try await open()
            } catch {
                state = .failed((error as? LocalizedError)?.errorDescription ?? String(describing: error))
            }
        }
        if !DemoMode.isActive { await Task.detached(priority: .utility) { DemoMode.removeFiles() }.value }
        demoActive = DemoMode.isActive
        ledgerGeneration += 1
        switchingLedger = false
    }

    func retryStart() async {
        state = .loading
        backend = nil
        await start()
    }

    /// 合并短时间内的多次刷新请求（例如自动化连续写入）。
    func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    func refresh() async {
        guard let backend else { return }
        refreshGeneration += 1
        let generation = refreshGeneration
        let signpost = AppServices.signposter.beginInterval("StoreRefresh")
        defer { AppServices.signposter.endInterval("StoreRefresh", signpost) }
        do {
            let now = Date()
            let year = Calendar.current.component(.year, from: now)
            let month = Calendar.current.component(.month, from: now)
            async let accounts = backend.accounts(includeArchived: true, includeDeleted: true)
            async let balances = backend.balanceSummaries()
            async let automation = backend.automationStatus()
            async let pending = backend.pendingCount()
            async let waiting = backend.uncategorizedCount()
            async let rows = backend.records(filter: Self.feedFilter, limit: Self.pageSize)
            async let stats = backend.monthStats(year: year, month: month, convertTo: ExchangeRateStore.primaryCurrency)
            async let categories = backend.categories()
            let (a, b, au, p, r, s, w, c) = try await (accounts, balances, automation, pending, rows, stats, waiting, categories)
            // 期间又开始了一次刷新：这份结果可能已经旧了，交给那一次
            guard generation == refreshGeneration else { return }
            let kept = a.filter { !$0.deleted }
            if allAccounts != kept {
                allAccounts = kept
                self.accounts = kept.filter { !$0.archived }
                archivedAccounts = kept.filter(\.archived)
            }
            let deleted = a.filter(\.deleted)
            if deletedAccounts != deleted { deletedAccounts = deleted }
            if self.balances != b { self.balances = b }
            if self.automation != au { self.automation = au }
            if uncategorizedCount != w { uncategorizedCount = w }
            let shots = await ScreenshotInbox.count()
            if screenshotCount != shots { screenshotCount = shots }
            var open = p
            if open > 0, shots > 0 { open -= await coveredByScreenshots() }
            if pendingCount != open { pendingCount = open }
            if self.categories != c {
                self.categories = c
                categoryTree = CategoryTree(c)
            }
            if homeRows != r {
                homeRows = r
                homeHasMore = r.count == Self.pageSize
            }
            if monthStats != s { monthStats = s }
            revision += 1
            if state != .ready { state = .ready }
        } catch {
            guard generation == refreshGeneration else { return }
            state = .failed(String(describing: error))
        }
    }

    /// 首页的看法：只列已入账的；转帐两边、合成的一单都只占一行；手续费合到那一笔下面
    nonisolated static let feedFilter = RecordFilter(feed: true, mergeFees: true)

    func loadMoreHome() async {
        guard let backend, homeHasMore, !loadingMore, let last = homeRows.last else { return }
        loadingMore = true
        defer { loadingMore = false }
        let generation = refreshGeneration
        let cursor = RecordCursor(effectiveAt: last.record.effectiveAt, id: last.id)
        guard let page = try? await backend.records(filter: Self.feedFilter, before: cursor, limit: Self.pageSize),
              // 读下一页的时候首页刷新过了：接不上，等滚到底再读
              generation == refreshGeneration, homeRows.last?.id == last.id else { return }
        let known = Set(homeRows.map(\.id))
        homeRows += page.filter { !known.contains($0.id) }
        homeHasMore = page.count == Self.pageSize
    }

    /// 按条件查流水（卡片详情、首页搜索），接在 `last` 后面分页
    func records(_ filter: RecordFilter, after last: RecordRow?, limit: Int) async -> [RecordRow] {
        guard let backend else { return [] }
        let cursor = last.map { RecordCursor(effectiveAt: $0.record.effectiveAt, id: $0.id) }
        return (try? await backend.records(filter: filter, before: cursor, limit: limit)) ?? []
    }

    func updateRecord(id: String, _ edit: RecordEdit) async throws {
        guard let backend else { throw BackendError.notFound }
        try await backend.updateRecord(id: id, edit)
        await refresh()
    }

    func deleteRecord(id: String) async throws {
        guard let backend else { throw BackendError.notFound }
        try await backend.deleteRecord(id: id)
        await refresh()
    }

    /// 「不记」：删掉这笔，以后同样写法的通知不记
    func skipRecord(id: String) async throws {
        guard let backend else { throw BackendError.notFound }
        try await backend.skipRecord(id: id)
        await refresh()
    }

    func addAccount(_ draft: AccountDraft) async throws -> Account {
        guard let backend else { throw BackendError.notFound }
        let account = try await backend.addAccount(draft)
        await refresh()
        return account
    }

    func updateCardFace(accountID: String, paletteID: String, face: CardFace) async throws {
        guard let backend else { throw BackendError.notFound }
        try await backend.updateCardFace(accountID: accountID, paletteID: paletteID, face: face)
        await refresh()
    }

    func updateAccount(id: String, _ edit: AccountEdit) async throws {
        guard let backend else { throw BackendError.notFound }
        try await backend.updateAccount(id: id, edit)
        await refresh()
    }

    /// 至少有一张卡收到过自动输入：说明自动化已经在工作，新卡不需要再设置
    var automationVerified: Bool { automation.values.contains { $0.lastSuccessAt != nil } }

    func setArchived(accountID: String, archived: Bool) async {
        try? await backend?.setArchived(accountID: accountID, archived: archived)
        await refresh()
    }

    /// 拖动排序：界面上的顺序当场换（要在拖动的回调里同步改好，松手时行才直接停在新位置），
    /// 再写数据库；写失败时刷新回原来的顺序
    func reorderAccounts(_ ids: [String]) {
        let rank = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
        allAccounts.sort { (rank[$0.id] ?? .max) < (rank[$1.id] ?? .max) }
        accounts = allAccounts.filter { !$0.archived }
        archivedAccounts = allAccounts.filter(\.archived)
        Task {
            try? await backend?.reorderAccounts(ids)
            await refresh()
        }
    }

    /// 删除停用的卡；它的流水留着，账户名称后面写「已删除」
    func deleteAccount(id: String) async throws {
        guard let backend else { throw BackendError.notFound }
        try await backend.deleteAccount(id: id)
        await refresh()
    }

    func detail(recordID: String) async -> RecordDetail? {
        try? await backend?.recordDetail(id: recordID)
    }

    func pendingItems() async -> [PendingItem] {
        (try? await backend?.openPendingItems()) ?? []
    }

    func confirmPending(id: String, accountID: String, direction: FlowDirection? = nil) async throws {
        try await backend?.confirmPending(id: id, accountID: accountID, direction: direction)
        await dropHandledScreenshots()
        await refresh()
    }

    func ignorePending(id: String) async throws {
        try await backend?.ignorePending(id: id)
        await dropHandledScreenshots()
        await refresh()
    }

    func templates() async -> [MessageTemplate] {
        (try? await backend?.templates()) ?? []
    }

    /// 保存识别模板，并用它重新识别待处理项；返回重新识别的通知条数
    func saveTemplate(_ template: MessageTemplate) async throws -> Int {
        guard let backend else { throw BackendError.notFound }
        let count = try await backend.saveTemplate(template)
        await refresh()
        return count
    }

    func deleteTemplate(id: String) async throws {
        try await backend?.deleteTemplate(id: id)
    }

    // MARK: 截图模板（ADR 0028）

    func screenTemplates() async -> [ScreenTemplate] {
        (try? await backend?.screenTemplates()) ?? []
    }

    func deleteScreenTemplate(id: String) async throws {
        try await backend?.deleteScreenTemplate(id: id)
    }

    /// 用留着的截图做成模板：保存（还没处理的截图待处理按它重新识别），这张截图没进待处理的再按模板记一遍
    /// （`record`：从相册选来只做模板的不记），然后删掉这张截图。返回重新识别、记上的张数
    func saveScreenTemplate(_ template: ScreenTemplate, from entry: ScreenshotInbox.Entry, record: Bool) async throws -> Int {
        guard let backend else { throw BackendError.notFound }
        var count = try await backend.saveScreenTemplate(template)
        if record, entry.ingestID == nil {
            let result = try await backend.ingestScreenshot(lines: entry.lines, capturedAt: entry.capturedAt ?? entry.savedAt, iconApp: entry.iconApp)
            count += result.recordedCount + result.mergedCount
        }
        await ScreenshotInbox.delete(entry.id)
        await refresh()
        return count
    }

    /// 改一个做好的截图模板（照版面骨架改的）：按原来的标识保存，还没处理的截图待处理按它重新识别。返回重新识别的张数
    func updateScreenTemplate(_ template: ScreenTemplate) async throws -> Int {
        guard let backend else { throw BackendError.notFound }
        let count = try await backend.saveScreenTemplate(template)
        await refresh()
        return count
    }

    /// 待处理里由留着的截图代表的几条（`ScreenshotInbox.covers`）：首页只算在截图里
    private func coveredByScreenshots() async -> Int {
        guard let items = try? await backend?.openPendingItems() else { return 0 }
        let entries = await ScreenshotInbox.all()
        return items.filter { ScreenshotInbox.covers($0, in: entries) }.count
    }

    /// 留着的截图到期清掉：和通知原文同一个保留期限
    private func purgeScreenshots() async {
        await ScreenshotInbox.purge(olderThan: await retentionDays())
        await dropHandledScreenshots()
    }

    /// 认出了、进了待处理的截图，待处理那几条都处理完（记入、忽略、是重复）就不再留着：
    /// 不然一直列在「没认出的截图」里，看着像模板没认出来
    private func dropHandledScreenshots() async {
        guard let backend, let items = try? await backend.openPendingItems() else { return }
        let open = Set(items.map(\.ingestID))
        for entry in await ScreenshotInbox.all() {
            guard let ingestID = entry.ingestID, !open.contains(ingestID) else { continue }
            await ScreenshotInbox.delete(entry.id)
        }
    }

    /// 确认转账的对方：自己的账户（不算收支）或别人
    func setTransferParty(recordID: String, party: TransferParty?) async throws {
        try await backend?.setTransferParty(recordID: recordID, party: party)
        await refresh()
    }

    func updateNote(recordID: String, note: String) async throws {
        try await backend?.updateNote(recordID: recordID, note: note)
        await refresh()
    }

    // MARK: 分类

    func uncategorized() async -> [RecordRow] {
        (try? await backend?.uncategorized()) ?? []
    }

    func categorySuggestions(recordID: String) async -> CategorySuggestions {
        (try? await backend?.categorySuggestions(recordID: recordID)) ?? CategorySuggestions()
    }

    /// 从通知打开选分类面板：流水已经删了时是 nil
    func categorizeTarget(recordID: String) async -> CategorizeTarget? {
        guard let row = await detail(recordID: recordID)?.row else { return nil }
        return CategorizeTarget(row: row, suggestions: await categorySuggestions(recordID: recordID))
    }

    /// 给一笔选分类，可以顺手写备注
    func setCategory(recordID: String, categoryID: String, note: String? = nil) async throws {
        guard let backend else { throw BackendError.notFound }
        try await backend.setCategory(recordID: recordID, categoryID: categoryID, note: note)
        await refresh()
    }

    @discardableResult
    func addCategory(_ draft: CategoryDraft) async throws -> LedgerCategory {
        guard let backend else { throw BackendError.notFound }
        let category = try await backend.addCategory(draft)
        await refresh()
        return category
    }

    func updateCategory(id: String, name: String, symbol: String) async throws {
        try await backend?.updateCategory(id: id, name: name, symbol: symbol)
        await refresh()
    }

    func reorderCategories(_ ids: [String]) async throws {
        try await backend?.reorderCategories(ids)
        await refresh()
    }

    func moveCategory(id: String, toParent parentID: String?) async throws {
        try await backend?.moveCategory(id: id, toParent: parentID)
        await refresh()
    }

    func mergeCategory(id: String, into targetID: String) async throws {
        try await backend?.mergeCategory(id: id, into: targetID)
        await refresh()
    }

    func deleteCategory(id: String, moveRecordsTo targetID: String?) async throws {
        try await backend?.deleteCategory(id: id, moveRecordsTo: targetID)
        await refresh()
    }

    // MARK: 手动记一笔

    func lastManualAccountID() async -> String? {
        try? await backend?.lastManualAccountID()
    }

    func similarRecords(to entry: ManualEntry) async -> [RecordRow] {
        (try? await backend?.similarRecords(to: entry)) ?? []
    }

    func addRecord(_ entry: ManualEntry) async throws {
        guard let backend else { throw BackendError.notFound }
        try await backend.addRecord(entry)
        await refresh()
    }

    // MARK: 合成一单

    func orderCandidates(recordID: String) async -> [RecordRow] {
        (try? await backend?.orderCandidates(recordID: recordID)) ?? []
    }

    func mergeOrder(recordIDs: [String]) async throws {
        try await backend?.mergeOrder(recordIDs: recordIDs)
        await refresh()
    }

    func splitOrder(recordIDs: [String]) async throws {
        try await backend?.splitOrder(recordIDs: recordIDs)
        await refresh()
    }

    // MARK: 退款关联到原交易

    func refundLinkCandidates(recordID: String) async -> [RecordRow] {
        (try? await backend?.refundLinkCandidates(recordID: recordID)) ?? []
    }

    func linkRefunds(_ refundIDs: [String], to originID: String) async throws {
        try await backend?.linkRefunds(refundIDs, to: originID)
        await refresh()
    }

    func unlinkRefund(_ refundID: String) async throws {
        try await backend?.unlinkRefund(refundID)
        await refresh()
    }

    // MARK: 冻结（预授权）手动了结

    func holdCaptureCandidates(holdID: String) async -> [RecordRow] {
        (try? await backend?.holdCaptureCandidates(holdID: holdID)) ?? []
    }

    func closeHold(id: String, chargeID: String?) async throws {
        try await backend?.closeHold(id: id, chargeID: chargeID)
        await refresh()
    }

    func reopenHold(id: String) async throws {
        try await backend?.reopenHold(id: id)
        await refresh()
    }

    // MARK: 一笔支出和另一个账户的一笔收入合成转帐

    func transferMergeCandidates(recordID: String) async -> [RecordRow] {
        (try? await backend?.transferMergeCandidates(recordID: recordID)) ?? []
    }

    func mergeTransfer(recordID: String, with otherID: String) async throws {
        try await backend?.mergeTransfer(recordID: recordID, with: otherID)
        await refresh()
    }

    func splitTransfer(recordID: String) async throws {
        try await backend?.splitTransfer(recordID: recordID)
        await refresh()
    }

    /// 分类建议体检：已经选好分类的流水重新推荐一遍，只读
    func categoryCheckup() async throws -> CategoryCheckup {
        guard let backend else { throw BackendError.notFound }
        return try await backend.categoryCheckup()
    }

    // MARK: 截图记账（ADR 0021）

    /// 从相册选的几张截图识别完的结果
    struct ScreenshotBatch {
        /// 合在一起的结果，比如「入账 2 笔，待处理 1 条」；一张都没有时是空的
        var summary = ""
        /// 没记上的部分（待处理、没认出、读不出），没有时是空的
        var leftover = ""
        /// 记上、合并到的流水，按截图的顺序，不重复
        var recordIDs: [String] = []
    }

    /// 从相册选的付款截图：一张一张识别、入账，和快捷指令交过来的一样
    func ingestScreenshots(_ images: [Data]) async -> ScreenshotBatch {
        guard let backend else { return ScreenshotBatch(summary: L("账本还没打开"), leftover: L("账本还没打开")) }
        var recorded = 0, merged = 0, pending = 0, skipped = 0, failed = 0
        var recordIDs: [String] = []
        let ledger = AppServices.databaseURL
        let log = AppDiagnostics.log(for: ledger)
        for data in images {
            do {
                let input = log.begin(.screenshot, version: BuildInfo.version)
                let result = try await AppDiagnostics.ingestImage(data, backend: backend, ledger: ledger, input: input)
                await input.finish(Array(repeating: [.noNotification], count: max(1, result.items.count)))
                recorded += result.recordedCount
                merged += result.mergedCount
                pending += result.pendingCount
                for id in result.items.compactMap(\.recordID) where !recordIDs.contains(id) { recordIDs.append(id) }
                if result.items.isEmpty { skipped += 1 }
            } catch {
                failed += 1
            }
        }
        await refresh()
        var parts: [String] = []
        if recorded > 0 { parts.append(L("入账 \(recorded) 笔")) }
        if merged > 0 { parts.append(L("和已记的合并 \(merged) 笔")) }
        var rest: [String] = []
        if pending > 0 { rest.append(L("待处理 \(pending) 条")) }
        if skipped > 0 { rest.append(L("\(skipped) 张没有认出付款")) }
        if failed > 0 { rest.append(L("\(failed) 张读不出来")) }
        return ScreenshotBatch(
            summary: (parts + rest).joined(separator: L("，")), leftover: rest.joined(separator: L("，")), recordIDs: recordIDs
        )
    }

    // MARK: 模拟消费

    /// 模拟一笔消费，和快捷指令收到短信一样发记账结果通知。金额在这个场景的范围里随机
    func simulateSpend(_ spend: SimulatedSpend) async throws -> IngestResult {
        guard let backend else { throw BackendError.notFound }
        let amount = Int64.random(in: Int64(spend.yuan.lowerBound) * 100...Int64(spend.yuan.upperBound) * 100)
        let result = try await backend.simulateSpend(spend, amountMinor: amount)
        await refresh()
        await IngestNotifier.post(result, backend: backend)
        return result
    }

    func simulatedRecordCount() async -> Int {
        (try? await backend?.simulatedRecordCount()) ?? 0
    }

    func clearSimulation() async throws -> Int {
        guard let backend else { throw BackendError.notFound }
        let removed = try await backend.clearSimulation()
        await refresh()
        return removed
    }

    // MARK: 导出、导入（ADR 0019）

    /// 导出页面勾选的几样（ADR 0019 修订）
    struct ExportChoice: Equatable {
        /// 能导回来的账本（数据库副本）
        var ledger = true
        /// 每种数据一个 CSV，给人看
        var tables = true
        var faceImages = true
        var settings = true

        var isEmpty: Bool { !ledger && !tables && !faceImages && !settings }

        var parts: ExportParts {
            var parts: ExportParts = []
            if ledger { parts.insert(.database) }
            if tables { parts.insert(.tables) }
            return parts
        }
    }

    /// 导出页面在勾选旁边写的：账本有多少流水、账户，大概多大；卡面图片几张、多大
    struct ExportPreview: Equatable {
        var records = 0
        var accounts = 0
        var databaseBytes: Int64 = 0
        var faceImages = 0
        var faceImageBytes: Int64 = 0
    }

    func exportPreview() async -> ExportPreview {
        var preview = await Task.detached(priority: .userInitiated) { () -> ExportPreview in
            var preview = ExportPreview()
            let size = { (url: URL) in Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            preview.databaseBytes = size(AppServices.databaseURL)
            let folder = CardFaceImages.fileURL("x").deletingLastPathComponent()
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names where name.hasSuffix(".jpg") {
                preview.faceImages += 1
                preview.faceImageBytes += size(folder.appendingPathComponent(name))
            }
            return preview
        }.value
        if let info = try? await backend?.ledgerInfo() {
            preview.records = info.records
            preview.accounts = info.accounts
        }
        return preview
    }

    /// 按勾选的导出成一个 zip，写在临时目录给分享菜单用。上一次导出的先删掉，临时目录系统也会自己清理
    func exportData(_ choice: ExportChoice) async throws -> (url: URL, summary: DataExportSummary) {
        guard let backend else { throw BackendError.notFound }
        let day = Date().formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("export", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(L("Tacito 数据 \(day).zip"))
        var extras: [String: Data] = [:]
        if choice.faceImages { extras = await Task.detached(priority: .userInitiated) { Self.faceImageFiles() }.value }
        if choice.settings { extras[BackupExtras.settingsName] = try AppSettingsBackup.current().encoded() }
        // 「没认出的截图」读出的字和位置跟表格一起导出（不带图片），算识别率时没认出的也数得到（截图计划 R03）
        if choice.tables, let screenshots = await ScreenshotInbox.exportFile() { extras[BackupExtras.unrecognizedScreenshotsName] = screenshots }
        return (url, try await backend.exportData(to: url, parts: choice.parts, extras: extras))
    }

    /// 导出给钱迹（搬旧账 R08）：照钱迹导入模板的一个 CSV，写在临时目录给分享菜单用
    func exportForQianji() async throws -> (url: URL, summary: OtherAppExportSummary) {
        guard let backend else { throw BackendError.notFound }
        let day = Date().formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("export", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(L("Tacito 给钱迹 \(day).csv"))
        return (url, try await backend.exportForQianji(to: url))
    }

    /// 这台手机上的卡面图片，按 zip 里的路径（`BackupExtras.faceImagePath`）。不要在主线程调用
    nonisolated private static func faceImageFiles() -> [String: Data] {
        let folder = CardFaceImages.fileURL("x").deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var files: [String: Data] = [:]
        for name in names where name.hasSuffix(".jpg") {
            let id = String(name.dropLast(4))
            if let data = try? Data(contentsOf: CardFaceImages.fileURL(id)) { files[BackupExtras.faceImagePath(id)] = data }
        }
        return files
    }

    /// 备份里有、这台手机上还没有的卡面图片（同一个标识已经有了就不动）。不要在主线程调用
    nonisolated private static func newFaceImages(_ images: [String: Data]) -> [String] {
        images.keys.filter { !FileManager.default.fileExists(atPath: CardFaceImages.fileURL($0).path) }.sorted()
    }

    /// 把这几张卡面图片存到这台手机上。不要在主线程调用
    nonisolated private static func saveFaceImages(_ ids: [String], from images: [String: Data]) throws {
        for id in ids {
            guard let data = images[id] else { continue }
            let url = CardFaceImages.fileURL(id)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
            )
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    /// 导入前自动存的现在的账本（撤销导入用）；每次导入换成新的一份，撤销后删掉
    nonisolated static var undoCopyURL: URL {
        AppServices.databaseURL.deletingLastPathComponent().appendingPathComponent("导入前的数据.sqlite")
    }

    /// 撤销导入时账本以外要换回的：这次导入新存的卡面图片（撤销时删掉）、导入前的设置
    private struct ImportUndo: Codable {
        var addedFaceImages: [String] = []
        var settings: AppSettingsBackup?
    }

    nonisolated static var undoExtrasURL: URL {
        AppServices.databaseURL.deletingLastPathComponent().appendingPathComponent("导入前的设置和卡面.json")
    }

    var canUndoImport: Bool {
        [Self.undoCopyURL, Self.undoExtrasURL].contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// 卡面图片在这台手机上：导入的账户图片不在就换成颜色
    nonisolated static let faceImageExists: @Sendable (String) -> Bool = { id in
        FileManager.default.fileExists(atPath: CardFaceImages.fileURL(id).path)
    }

    func backupInfo(archive: Data) async throws -> BackupInfo {
        guard let backend else { throw BackendError.notFound }
        return try await backend.backupInfo(archive: archive)
    }

    /// 导入选中的几样：卡面图片先存好（导入账本时卡面才认得出图片），账本导入前先把现在的数据存一份，设置最后写回。
    /// 撤销上次导入把这几样都换回去：先记下要存哪几张新图片、导入前的设置，再动手，中途出错也能撤销。
    /// `ledger` 是 nil 时不动账本
    func importBackup(archive: Data, ledger mode: ImportMode?, faceImages: Bool, settings: Bool) async throws -> ImportSummary? {
        guard let backend else { throw BackendError.notFound }
        let extras = try BackupExtras.files(in: archive)
        let images = faceImages ? BackupExtras.faceImages(extras) : [:]
        let newImages = await Task.detached(priority: .userInitiated) { Self.newFaceImages(images) }.value
        let backup = settings ? extras[BackupExtras.settingsName].flatMap(AppSettingsBackup.decode) : nil
        // 什么都不会改（图片这里都有、没选账本和设置）：上次导入的撤销数据留着
        guard mode != nil || !newImages.isEmpty || backup != nil else { return nil }

        // 只撤上一次导入：之前留着的撤销数据换成这次的
        try? FileManager.default.removeItem(at: Self.undoCopyURL)
        let undo = ImportUndo(addedFaceImages: newImages, settings: backup == nil ? nil : AppSettingsBackup.current())
        if !undo.addedFaceImages.isEmpty || undo.settings != nil {
            try JSONEncoder().encode(undo).write(to: Self.undoExtrasURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } else {
            try? FileManager.default.removeItem(at: Self.undoExtrasURL)
        }
        if !newImages.isEmpty {
            try await Task.detached(priority: .userInitiated) { try Self.saveFaceImages(newImages, from: images) }.value
        }
        var summary: ImportSummary?
        if let mode {
            try await backend.saveDatabaseCopy(to: Self.undoCopyURL)
            summary = try await backend.importBackup(archive: archive, mode: mode, keepFaceImage: Self.faceImageExists)
            await adoptLedgerRates()
        }
        if let backup {
            await backup.apply()
        }
        await refresh()
        return summary
    }

    /// 账本里的汇率比本机缓存的新（或本机还没有）：换成账本里的。
    /// 最新汇率缓存在本机设置里，不在备份里：新装（换了 Bundle ID）后导入备份，卡包和净资产不至于没有汇率可换算
    private func adoptLedgerRates() async {
        guard let latest = try? await backend?.latestExchangeRates() else { return }
        if let cached = ExchangeRateStore.cached(), cached.fetchedAt >= latest.fetchedAt { return }
        ExchangeRateStore.save(latest)
        NotificationCenter.default.post(name: .exchangeRatesDidChange, object: nil)
    }

    /// 撤销上次导入：账本换回导入前存的那份，删掉这次新存的卡面图片，设置换回导入前的
    func undoImport() async throws {
        guard let backend else { throw BackendError.notFound }
        if FileManager.default.fileExists(atPath: Self.undoCopyURL.path) {
            _ = try await backend.importDatabase(at: Self.undoCopyURL, mode: .replace, keepFaceImage: Self.faceImageExists)
            try? FileManager.default.removeItem(at: Self.undoCopyURL)
        }
        if let data = try? Data(contentsOf: Self.undoExtrasURL), let undo = try? JSONDecoder().decode(ImportUndo.self, from: data) {
            let ids = undo.addedFaceImages
            await Task.detached(priority: .userInitiated) {
                for id in ids { try? FileManager.default.removeItem(at: CardFaceImages.fileURL(id)) }
            }.value
            await undo.settings?.apply(replacing: true)
        }
        try? FileManager.default.removeItem(at: Self.undoExtrasURL)
        await refresh()
    }

    /// 「导入数据」选了文件：Tacito 的备份、别家记账 App 导出的（搬旧账 R07）、认不出。
    /// 别家的没写币种按「我的」里的主要币种
    func inspectImport(data: Data) async throws -> ImportFileKind {
        guard let backend else { throw BackendError.notFound }
        return try await backend.inspectImport(data, currency: ExchangeRateStore.primaryCurrency)
    }

    /// 试导不会替换撤销副本。
    func previewSelection(_ preview: OtherAppPreview, checked: Set<Int>, recovering: Set<String>) async throws -> OtherAppImportSummary {
        guard let backend else { throw BackendError.notFound }
        return try await backend.previewSelection(preview, checked: checked, recovering: recovering, currency: ExchangeRateStore.primaryCurrency)
    }

    /// 导入别家的账：先把现在的账本存一份（撤销上次导入用，和导入备份一样），再导。整份一个事务，出错账本不变
    func importOtherApp(_ preview: OtherAppPreview, checked: Set<Int>, recovering: Set<String>) async throws -> OtherAppImportSummary {
        guard let backend else { throw BackendError.notFound }
        // 只撤上一次导入：上次导入备份留着的设置、卡面图片不再撤
        try? FileManager.default.removeItem(at: Self.undoCopyURL)
        try? FileManager.default.removeItem(at: Self.undoExtrasURL)
        try await backend.saveDatabaseCopy(to: Self.undoCopyURL)
        let summary = try await backend.importSelection(preview, checked: checked, recovering: recovering, currency: ExchangeRateStore.primaryCurrency)
        await refresh()
        return summary
    }

    /// 「整理账户」页存一个导入新建的账户（`LedgerBackend.tidyImportedAccount`）。几个都存完，页面再 `refresh` 一次
    func tidyImportedAccount(id: String, _ tidy: ImportedAccountTidy) async throws {
        guard let backend else { throw BackendError.notFound }
        try await backend.tidyImportedAccount(id: id, tidy)
    }

    /// 统计页：一段时间的统计，nil 表示不限。`converted` 时另外把所有币种换算成主要币种合计（统计页的总览）
    /// `accountID`：只算这个账户
    func stats(from: Date?, to: Date?, converted: Bool = false, accountID: String? = nil) async -> MonthStats? {
        try? await backend?.stats(from: from, to: to, convertTo: converted ? ExchangeRateStore.primaryCurrency : nil, accountID: accountID)
    }

    /// 卡片详情的「分类统计」：和详情里的流水同一些，金额是正在看的币种（`LedgerBackend.accountCategoryStats`）
    func accountCategoryStats(accountID: String, currency: CurrencyCode?, from: Date?, to: Date?) async -> MonthStats.ConvertedTotals? {
        try? await backend?.accountCategoryStats(accountID: accountID, currency: currency, from: from, to: to)
    }

    /// 首页每天的结余，换算成主要币种（`LedgerBackend.dailyBalances`）
    func dailyBalances(from: Date, to: Date) async -> [Date: Int64] {
        (try? await backend?.dailyBalances(from: from, to: to, convertTo: ExchangeRateStore.primaryCurrency)) ?? [:]
    }

    /// 账户没有这个币种时，按它的主币种大概扣（入）多少（手动记一笔时提示）
    func estimateCharge(amountMinor: Int64, currency: CurrencyCode, to primary: CurrencyCode, at time: Date) async -> RecordCharge? {
        try? await backend?.estimateCharge(amountMinor: amountMinor, currency: currency, to: primary, at: time)
    }

    func retentionDays() async -> Int {
        (try? await backend?.rawRetentionDays()) ?? 30
    }

    func setRetentionDays(_ days: Int) async {
        try? await backend?.setRawRetentionDays(days)
        _ = try? await backend?.purgeExpiredRawContent()
        await purgeScreenshots()
    }

    /// 包括已停用的卡
    /// 包括删除的账户（它的流水还在）
    func account(id: String) -> Account? { allAccounts.first { $0.id == id } ?? deletedAccounts.first { $0.id == id } }
}
