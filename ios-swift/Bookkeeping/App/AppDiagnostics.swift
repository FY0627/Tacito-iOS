import Foundation
import BKBackend
import BKModel

enum AppDiagnostics {
    private static let regular = DiagnosticLog(directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Diagnostics", isDirectory: true))
    private static let demo = DiagnosticLog(directory: DemoMode.directory.appendingPathComponent("Diagnostics", isDirectory: true))

    /// 固定在入口选中的账本。即使通知回来时已切换演示模式，仍只更新原来的一条。
    static func log(for ledger: URL) -> DiagnosticLog {
        ledger == DemoMode.directory.appendingPathComponent("ledger.sqlite") ? demo : regular
    }

    /// `ledger`：入口选中的账本，没认出的截图存到它那里（`ScreenshotInbox.directory(for:)`）
    static func ingestImage(_ data: Data, backend: LedgerBackend, ledger: URL, input: DiagnosticLog.Input, activeCapture: Bool = false) async throws -> IngestResult {
        let reading: ScreenshotReader.Reading
        do {
            reading = try await ScreenshotReader.read(data)
        } catch {
            await input.fail(.imageUnreadable)
            throw error
        }
        let result = try await input.record {
            try await backend.ingestScreenshot(lines: reading.lines, capturedAt: reading.capturedAt ?? Date(), iconApp: reading.iconApp, activeCapture: activeCapture)
        }
        if ScreenshotInbox.shouldKeep(result) { await ScreenshotInbox.save(image: data, reading: reading, ingestID: result.ingestID, ledger: ledger) }
        return result
    }
}
