import Foundation
import BKModel

/// 仅清理本功能生成的临时文件。启动清理和用户生成新文件共用一个队列。
public enum DiagnosticFiles {
    public struct Share: Sendable {
        private let id = UUID()
        public var url: URL { DiagnosticFiles.directory.appendingPathComponent(id.uuidString).appendingPathComponent("Tacito-Diagnostics.txt") }
    }

    private static let queue = DispatchQueue(label: "rec.diagnostic-files", qos: .userInitiated)
    private static let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DiagnosticExports", isDirectory: true)

    public static func cleanPreviousSessions() {
        queue.async { try? FileManager.default.removeItem(at: directory) }
    }

    public static func remove(_ share: Share) {
        queue.async { try? FileManager.default.removeItem(at: share.url.deletingLastPathComponent()) }
    }

    public static func prepare(_ rows: [DiagnosticEntry.Display]) async throws -> Share {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                let share = Share()
                do {
                    try FileManager.default.createDirectory(at: share.url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let text = rows.map(\.text).joined(separator: "\n\n")
                    try text.write(to: share.url, atomically: true, encoding: .utf8)
                    continuation.resume(returning: share)
                } catch {
                    remove(share)
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
