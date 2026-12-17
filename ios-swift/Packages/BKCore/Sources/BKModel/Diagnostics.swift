import Foundation

/// 只允许预定义的原因代码。中文仅用于展示和查翻译，不存错误描述或业务对象。
public enum DiagnosticReason: String, Codable, Sendable, CaseIterable {
    case ledgerUnavailable
    case imageUnreadable
    case transactionFailed
    case messageTemplate
    case screenTemplate
    case skipTemplate
    case paired
    case ambiguousPeer
    case missingPeer
    case waitingPeer
    case notNeeded
    case awaitingPeer
    case noMerchant
    case shortHistory
    case noUsableCategory
    case ruleCategory
    case learnedCategory
    case hasCategory
    case notificationOff
    case failuresOnly
    case notificationSent
    case notificationFailed
    case noNotification
    case islandOff
    case noPicker
    case noChoices
    case suggestionsFailed
    case activityDisabled
    case activityFailed
    case activityStarted
    case activityUpdated
    case reminderStarted
    case reminderUpdated
    case unfinished
    case unrecognizedScreen
    case posted
    case combined
    case pending

    public var displayName: String {
        switch self {
        case .ledgerUnavailable: "账本打开失败"
        case .imageUnreadable: "截图读取失败"
        case .transactionFailed: "入账操作失败"
        case .messageTemplate: "命中通知模板"
        case .screenTemplate: "命中截图模板"
        case .skipTemplate: "命中不记模板"
        case .paired: "已配成转帐"
        case .ambiguousPeer: "有多笔可配对"
        case .missingPeer: "没有找到转帐的另一边"
        case .waitingPeer: "先记单边转帐"
        case .notNeeded: "无需分类"
        case .awaitingPeer: "转帐对象未确认"
        case .noMerchant: "没有可学习的商户"
        case .shortHistory: "连续选择次数不足"
        case .noUsableCategory: "学到的分类不适用"
        case .ruleCategory: "已按交易规则分类"
        case .learnedCategory: "已按历史选择分类"
        case .hasCategory: "已有分类"
        case .notificationOff: "记账通知已关闭"
        case .failuresOnly: "仅通知失败"
        case .notificationSent: "通知请求成功"
        case .notificationFailed: "通知请求失败"
        case .noNotification: "无需通知"
        case .islandOff: "灵动岛已关闭"
        case .noPicker: "无需弹出选分类"
        case .noChoices: "没有候选分类"
        case .suggestionsFailed: "分类建议读取失败"
        case .activityDisabled: "系统未允许实时活动"
        case .activityFailed: "实时活动请求失败"
        case .activityStarted: "实时活动请求成功 · 可选分类"
        case .activityUpdated: "实时活动已更新 · 可选分类"
        case .reminderStarted: "实时活动请求成功 · 仅提醒"
        case .reminderUpdated: "实时活动已更新 · 仅提醒"
        case .unfinished: "未记录通知结果"
        case .unrecognizedScreen: "截图没有认出付款"
        case .posted: "已入账"
        case .combined: "已合并"
        case .pending: "待处理"
        }
    }
}

public struct DiagnosticPart: Codable, Hashable, Sendable {
    public var outcome: DiagnosticReason
    public var pending: PendingReason?
    public var transfer: DiagnosticReason?
    public var category: DiagnosticReason?

    public init(_ result: IngestItem.Result, transfer: DiagnosticReason? = nil, category: DiagnosticReason? = nil) {
        switch result {
        case .recorded: outcome = .posted
        case .merged: outcome = .combined
        case .pending(let reason):
            outcome = .pending
            pending = reason
        }
        self.transfer = transfer
        self.category = category
    }
}

/// 只在一次自动输入内收集，数组顺序与 IngestResult.items 一致。
public struct IngestDiagnostics: Codable, Hashable, Sendable {
    public var template: DiagnosticReason?
    public var templateID: UUID?
    public var parts: [DiagnosticPart] = []
    public init() {}
}

public struct DiagnosticEntry: Identifiable, Codable, Sendable {
    public let id: UUID
    public let time: Date
    public let source: SourceKind
    private let version: String
    private let classification: MessageClassification?
    private let failure: DiagnosticReason?
    private let decisions: IngestDiagnostics
    public var parts: [DiagnosticPart] { decisions.parts }
    public var delivery: [[DiagnosticReason]]?

    public init(id: UUID, time: Date, source: SourceKind, version: String, classification: MessageClassification? = nil,
                failure: DiagnosticReason? = nil, decisions: IngestDiagnostics = .init()) {
        self.id = id
        self.time = time
        self.source = source
        self.version = Self.safeVersion(version)
        self.classification = classification
        self.failure = failure
        self.decisions = decisions
    }

    private static func safeVersion(_ value: String) -> String {
        value.count <= 40 && value.wholeMatch(of: /[0-9]+(?:\.[0-9]+){0,2} \([0-9]+(?:\.[0-9]+){0,2}\)/) != nil ? value : "?"
    }

    /// 列表和 TXT 共用这一份快照，分享文本不含内部编号。
    public struct Display: Identifiable, Sendable {
        public let id: UUID
        public let heading: String
        public let summary: String
        public let lines: [String]
        public var text: String { ([heading, summary] + lines).joined(separator: "\n") }
    }

    public func rendered(localize: (String) -> String) -> Display {
        func label(_ reason: DiagnosticReason) -> String { localize(reason.displayName) }
        let heading = time.formatted(date: .numeric, time: .standard)
            + " · " + localize(source.displayName)
        var lines = [localize("版本") + " " + Self.safeVersion(version)]
        if let template = decisions.template {
            lines.append(label(template) + (decisions.templateID.map { " · " + $0.uuidString } ?? ""))
        }
        let summary: String
        if let failure {
            summary = label(failure)
        } else if parts.isEmpty {
            summary = source == .screenshot && (classification == .unrecognized || classification == .noFinancialContent)
                ? label(.unrecognizedScreen) : localize(classification?.displayName ?? "未能识别")
            lines += (delivery?.first ?? [.unfinished]).map(label)
        } else {
            summary = [DiagnosticReason.posted, .combined, .pending].compactMap { status -> String? in
                let count = parts.filter { $0.outcome == status }.count
                return count == 0 ? nil : "\(label(status)) × \(count)"
            }.joined(separator: " · ")
            for (index, part) in parts.enumerated() {
                var steps = [label(part.outcome)]
                if let pending = part.pending {
                    steps.append(source == .screenshot && pending == .unrecognized
                        ? label(.unrecognizedScreen) : localize(pending.displayName))
                }
                steps += [part.transfer, part.category].compactMap { $0 }.map(label)
                if let delivery, delivery.indices.contains(index) {
                    steps += delivery[index].map(label)
                } else {
                    steps.append(label(.unfinished))
                }
                lines.append("\(index + 1). " + steps.joined(separator: " · "))
            }
        }
        return Display(id: id, heading: heading, summary: summary, lines: lines)
    }
}
