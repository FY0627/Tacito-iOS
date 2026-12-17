import Foundation
import BKModel

/// 和账本没有共享的连接、迁移或事务。每次操作用短连接，切换演示账本后不持有已删除的文件。
public final class DiagnosticDatabase: Sendable {
    private let directory: URL
    private static let queue = DispatchQueue(label: "rec.diagnostics", qos: .utility)

    public init(directory: URL) { self.directory = directory }

    private func access<T: Sendable>(_ body: @escaping @Sendable (SQLiteConnection) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            Self.queue.async { [directory] in
                continuation.resume(with: Result {
                    var folder = directory
                    #if os(iOS)
                    let attrs: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: attrs)
                    var values = URLResourceValues()
                    values.isExcludedFromBackup = true
                    try folder.setResourceValues(values)
                    #else
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    #endif
                    let db = try SQLiteConnection(path: folder.appendingPathComponent("diagnostics.sqlite").path)
                    try db.execute("PRAGMA busy_timeout = 0")
                    try db.execute("PRAGMA secure_delete = ON")
                    try db.execute("""
                        CREATE TABLE IF NOT EXISTS diagnostics(
                            id TEXT PRIMARY KEY, received INTEGER NOT NULL, entry TEXT NOT NULL, delivery TEXT
                        )
                        """)
                    return try body(db)
                })
            }
        }
    }

    public func insert(_ entry: DiagnosticEntry, order: Int64) async throws {
        try await access { db in
            let json = String(decoding: try JSONEncoder().encode(entry), as: UTF8.self)
            try db.immediateTransaction {
                _ = try db.run("INSERT INTO diagnostics(id, received, entry) VALUES(?,?,?)", [entry.id.uuidString, order, json])
                _ = try db.run("""
                    DELETE FROM diagnostics WHERE id IN
                    (SELECT id FROM diagnostics ORDER BY received DESC, rowid DESC LIMIT -1 OFFSET 500)
                    """)
            }
        }
    }

    public func finish(id: UUID, delivery: [[DiagnosticReason]]) async throws {
        try await access { db in
            let json = String(decoding: try JSONEncoder().encode(delivery), as: UTF8.self)
            _ = try db.run("UPDATE diagnostics SET delivery = ? WHERE id = ?", [json, id.uuidString])
        }
    }

    public func recent() async throws -> [DiagnosticEntry] {
        try await access { db in
            try db.query("SELECT entry, delivery FROM diagnostics ORDER BY received DESC, rowid DESC LIMIT 500") { row in
                let decoder = JSONDecoder()
                var entry = try decoder.decode(DiagnosticEntry.self, from: Data(row.string(0).utf8))
                if let delivery = row.optionalString(1) {
                    entry.delivery = try decoder.decode([[DiagnosticReason]].self, from: Data(delivery.utf8))
                }
                return entry
            }
        }
    }
}
