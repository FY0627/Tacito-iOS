import AppIntents
import Foundation
import UniformTypeIdentifiers
import BKBackend
import BKModel

/// 「记录付款截图」（ADR 0021）：快捷指令把微信、支付宝付款页的截图交给 App，在手机上识别文字、入账。
///
/// 用法：快捷指令「截屏 → 记录付款截图」，设到轻点背面，付完款敲两下背面。以前的截图在 App 的「记一笔」里从相册选。
/// 也接受「从图像中提取文本」得到的文字，一行一行，和截图一样解析。
/// 和「记录银行动账通知」一样在后台执行，不打开 App。选用摘要卡片后可在原页面确认分类，其余结果发记账结果通知（「我的 › 通知」）。
/// 认出来记上账的截图识别完就丢掉，只保存识别出的文字（和短信一样按保留期限清理）；
/// 没认出付款、进了待处理的截图留在 App 里（`ScreenshotInbox`），做成截图模板或删掉后清除，最多留到保留期限。
/// 遵循 `LiveActivityIntent`：和「记录银行动账通知」一样，要从后台开启灵动岛选分类（ADR 0024）
struct RecordPaymentScreenshotIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "记录付款截图"
    static let description = IntentDescription(
        "识别微信、支付宝付款页的截图并记账。在本机识别，不联网。认不出的截图先留在 App 里，做成识别模板或删除后清除。",
        categoryName: "自动记账",
        searchKeywords: ["记账", "截图", "截屏", "微信", "支付宝", "付款"]
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static let isDiscoverable = true

    @Parameter(
        title: "截图",
        description: "选上一步「截屏」的结果。",
        supportedContentTypes: [.image],
        inputConnectionBehavior: .connectToPreviousIntentResult
    )
    var image: IntentFile?

    @Parameter(title: "文字", description: "可选。已经识别出的文字，例如「从图像中提取文本」的结果；有截图时不用填。")
    var text: String?

    static var parameterSummary: some ParameterSummary {
        Summary("记录\(\.$image)") {
            \.$text
        }
    }

    init() {}

    /// 仅在真实截图动作完成入账后调用。每次确认使用独立选择，不在刷新时重复识别或写账。
    @MainActor private func presentCard(_ snapshot: RecordDetail, picker: LiveCategoryPicker, balance: String?,
                                        backend: LedgerBackend) async throws -> Bool {
        let token = UUID().uuidString
        let draft = ReceiptDraft(row: snapshot.row, picker: picker, balance: balance)
        ReceiptDraft.sessions[token] = draft
        defer { ReceiptDraft.sessions.removeValue(forKey: token) }
        var retry = false
        while true {
            let start = ContinuousClock.now
            do {
                try await requestConfirmation(
                    actionName: retry
                        ? .custom(acceptLabel: "重试", acceptAlternatives: [], denyLabel: "取消", denyAlternatives: [])
                        : .custom(acceptLabel: "完成", acceptAlternatives: [], denyLabel: "取消", denyAlternatives: []),
                    showDialogAsPrompt: false,
                    snippetIntent: ReceiptSnippet(token)
                )
            } catch {
                return retry || DiagnosticDelivery.cardWasShown(elapsed: start.duration(to: .now))
            }
            guard let option = draft.choice else { return true }
            do {
                if try await backend.confirmCardCategory(for: snapshot, categoryID: option) {
                    NotificationCenter.default.post(name: .ledgerDidChange, object: nil)
                }
                return true
            } catch {
                // 仅在写事务失败时再次请求确认，不重新识别、不重新入账。过期卡片直接收起。
                if Task.isCancelled { return true }
                retry = true
            }
        }
    }

    private func tryCard(_ result: IngestResult, backend: LedgerBackend) async throws -> Bool {
        guard result.outcome != .duplicateInput,
              result.items.count == 1, let item = result.items.first, item.result == .recorded || item.result == .merged,
              let id = item.recordID, let detail = try? await backend.recordDetail(id: id),
              DiagnosticDelivery.firstScreenshot(detail.evidence, ingestID: result.ingestID)
        else { return false }
        let row = detail.row
        guard row.record.categoryID == nil, row.record.orderGroupID == nil, row.record.transferGroupID == nil,
              row.record.status == .posted, row.record.kind == .purchase, row.record.direction == .outflow,
              let suggestions = try? await backend.categorySuggestions(recordID: id), !suggestions.groups.isEmpty
        else { return false }
        let summary = try? await backend.receiptBalance(accountID: row.record.accountID)
        let balance = summary.flatMap { $0.ledgerDerivedMinor == nil ? nil : $0.cardText }
        return try await presentCard(detail, picker: LiveCategoryActivity.makePicker(suggestions),
                                     balance: balance, backend: backend)
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let signposter = AppServices.signposter
        let state = signposter.beginInterval("Screenshot")
        defer { signposter.endInterval("Screenshot", state) }

        let url = AppServices.databaseURL
        let input = AppDiagnostics.log(for: url).begin(.screenshot, version: BuildInfo.version)
        let backend: LedgerBackend
        do {
            backend = try AppServices.shared.backend(at: url)
        } catch {
            await input.fail(.ledgerUnavailable)
            throw IntentFailure.storageUnavailable((error as? LocalizedError)?.errorDescription ?? L("无法打开本地账本"))
        }
        let result: IngestResult
        if let image {
            result = try await AppDiagnostics.ingestImage(image.data, backend: backend, ledger: url, input: input, activeCapture: true)
        } else {
            let content = text ?? ""
            result = try await input.record { try await backend.ingestScreenshot(text: content, capturedAt: Date()) }
        }
        // 日志只记录结果类别，不记录截图上的文字
        AppServices.logger.info("screenshot outcome=\(result.outcome.rawValue, privacy: .public) recorded=\(result.recordedCount) merged=\(result.mergedCount) pending=\(result.pendingCount)")
        await MainActor.run { NotificationCenter.default.post(name: .ledgerDidChange, object: nil) }
        if result.interestWithoutEntry {
            await input.finish([[.noNotification]])
            return .result(value: result.summary)
        }
        // 同一次输入使用同一个偏好快照，卡片失败后只允许普通通知。
        let prompt = IngestNotifier.prompt
        if prompt.delivery == .summary, try await tryCard(result, backend: backend) {
            await LiveCategoryActivity.reconcile()
            await input.finish([[.noNotification]])
            return .result(value: result.summary)
        }
        let delivery = await IngestNotifier.post(result, backend: backend, screenshotPrompt: prompt)
        await input.finish(delivery)
        return .result(value: result.summary)
    }
}
