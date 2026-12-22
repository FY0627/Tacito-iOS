import Foundation
import BKDatabase
import BKModel

/// App 入口先拿到本次输入的编号和接收次序。业务事务结束后才碰诊断库。
public final class DiagnosticLog: Sendable {
    private let database: DiagnosticDatabase
    private let order = ReceiptOrder()

    public init(directory: URL) {
        database = DiagnosticDatabase(directory: directory)
    }

    // 同一进程内同一微秒开始的两次输入，或用户把时钟调回去时，仍按调用顺序排列。
    private final class ReceiptOrder: @unchecked Sendable {
        private let lock = NSLock()
        private var last: Int64 = 0
        func next(_ time: Date) -> Int64 {
            lock.withLock {
                last = max(last + 1, Int64(time.timeIntervalSince1970 * 1_000_000))
                return last
            }
        }
    }

    public func begin(_ source: SourceKind, version: String) -> Input {
        let time = Date()
        return Input(database: database, order: order.next(time), time: time, source: source, version: version)
    }

    public func recent() async throws -> [DiagnosticEntry] { try await database.recent() }

    public struct Input: Sendable {
        fileprivate let database: DiagnosticDatabase
        fileprivate let order: Int64
        fileprivate let time: Date
        fileprivate let source: SourceKind
        fileprivate let version: String
        private let id = UUID()

        /// 原操作抛出的错误照常交回调用方，诊断库只收到固定的失败原因。
        public func record(_ operation: @Sendable () async throws -> IngestResult) async throws -> IngestResult {
            do {
                let result = try await operation()
                await save(result)
                return result
            } catch {
                await fail(.transactionFailed)
                throw error
            }
        }

        func save(_ result: IngestResult) async {
            guard source != .manual, result.classification != .noFinancialContent || source == .screenshot else { return }
            let entry = DiagnosticEntry(id: id, time: time, source: source, version: version,
                                        classification: result.classification, decisions: result.diagnostics)
            try? await database.insert(entry, order: order)
        }

        public func fail(_ reason: DiagnosticReason) async {
            guard source != .manual else { return }
            let entry = DiagnosticEntry(id: id, time: time, source: source, version: version, failure: reason)
            try? await database.insert(entry, order: order)
        }

        public func finish(_ delivery: [[DiagnosticReason]]) async {
            try? await database.finish(id: id, delivery: delivery)
        }
    }
}

/// 记账结果通知和灵动岛共用的分支判断。返回 nil 才尝试开启，失败后仍按原规则发本机通知。
public enum DiagnosticDelivery {
    public static let skippedKinds: Set<TransactionKind> = [.transferIn, .transferOut, .refund, .reversal]

    public static func skipActivity(failuresOnly: Bool, islandOff: Bool, item: IngestItem,
                                    suggestions: CategorySuggestions?, screenshot: Bool) -> DiagnosticReason? {
        if failuresOnly { return .failuresOnly }
        if islandOff { return .islandOff }
        guard item.recordID != nil, item.result == .recorded || (screenshot && item.result == .merged),
              !(item.kind.map { skippedKinds.contains($0) } ?? false) else { return .noPicker }
        guard let suggestions else { return .suggestionsFailed }
        guard suggestions.autoCategory == nil else { return .hasCategory }
        return suggestions.groups.isEmpty ? .noChoices : nil
    }

    /// 首次截图补全银行流水时可提示，已经有别的截图来源时不再重复提示。
    public static func firstScreenshot(_ evidence: [RecordEvidence], ingestID: String?) -> Bool {
        guard let ingestID else { return false }
        let screenshots = evidence.filter { $0.source == .screenshot }
        return screenshots.count == 1 && screenshots.first?.ingestID == ingestID
    }

    /// 确认请求报错时系统不区分拒绝展示和用户关闭，按已确认的一秒界限回退。
    public static func cardWasShown(elapsed: Duration) -> Bool {
        elapsed >= .seconds(1)
    }

    public static func accepted(_ result: DiagnosticReason) -> Bool {
        switch result {
        case .activityStarted, .activityUpdated, .reminderStarted, .reminderUpdated: true
        default: false
        }
    }
}

extension PendingPrompt {
    /// 主动截图不受普通通知开关影响。后台渠道从不进入摘要卡片。
    public func route(screenshot: Bool, ordinaryAll: Bool) -> Delivery {
        if screenshot { return delivery }
        return ordinaryAll && delivery == .island ? .island : .off
    }
}
