import Foundation
import BKDatabase

/// 认得出的别家记账 App（计划 R02）。只认用户从那家 App 原样导出的文件，不看文件名、不要用户改格式
public enum OtherApp: String, Sendable, CaseIterable {
    case qianwan
    case qianji

    /// 界面上写的名字
    public var displayName: String {
        switch self {
        case .qianwan: "千万记账"
        case .qianji: "钱迹"
        }
    }
}

/// 钱迹的一张表：第一行是表头，按列名取格子（导出的 xlsx 和导入模板的 CSV 列的多少、顺序不一样）
struct QianjiSheet {
    /// 列名 → 第几列；同名的取第一个
    var columns: [String: Int]
    /// 表头下面的每一行
    var rows: [[String]]

    /// 导出的 xlsx 才有 ID（理解文档 F27），导入模板没有（F7）
    var hasID: Bool { columns["ID"] != nil }

    func cell(_ row: [String], _ column: String) -> String {
        guard let index = columns[column], index < row.count else { return "" }
        return row[index]
    }

    static let requiredColumns = ["时间", "分类", "类型", "金额", "账户1"]

    init?(_ sheet: ForeignSheet) {
        guard let header = sheet.rows.first else { return nil }
        var columns: [String: Int] = [:]
        for (index, name) in header.enumerated() where columns[name] == nil { columns[name] = index }
        guard Self.requiredColumns.allSatisfy({ columns[$0] != nil }) else { return nil }
        self.columns = columns
        rows = Array(sheet.rows.dropFirst())
    }
}

/// 认出来是哪一家的文件（计划 R02）。每家怎么认：
/// - 千万记账：SQLite，有 `BillRecord`、`AccountNames`、`initialExpendCategory`、`initialIncomeCategory` 四张表，
///   `BillRecord` 有 `id`、`account`、`type`、`money`、`categoryName`、`transactionTimestamp`、`isDelete` 几列（理解文档 F26）。
///   不看文件名，不看 `user_version`。
/// - 钱迹：哪张表第一行有「时间」「分类」「类型」「金额」「账户1」。导出的 xlsx（F27）、导入模板的 CSV（F7）都认。
/// 都不是的（微信账单、随便一张表、改过表头的）认不出。Tacito 自己的备份不在这里认，照旧走 `BackupImport`
enum OtherAppFile {
    case qianwan(SQLiteConnection)
    case qianji(QianjiSheet)

    var app: OtherApp {
        switch self {
        case .qianwan: .qianwan
        case .qianji: .qianji
        }
    }

    static let qianwanTables: Set<String> = ["BillRecord", "AccountNames", "initialExpendCategory", "initialIncomeCategory"]
    static let qianwanRecordColumns: Set<String> = ["id", "account", "type", "money", "categoryName", "transactionTimestamp", "isDelete"]

    static func recognize(_ content: ForeignFile.Content) -> OtherAppFile? {
        switch content {
        case .database(let db):
            return isQianwan(db) ? .qianwan(db) : nil
        case .sheets(let sheets):
            return sheets.lazy.compactMap(QianjiSheet.init).first.map { .qianji($0) }
        case .archive:
            return nil
        }
    }

    private static func isQianwan(_ db: SQLiteConnection) -> Bool {
        guard let tables = try? db.query("SELECT name FROM sqlite_master WHERE type = 'table'", [], { $0.string(0) }),
              qianwanTables.isSubset(of: Set(tables)),
              let columns = try? db.query("PRAGMA table_info(BillRecord)", [], { $0.string(1) }) else { return false }
        return qianwanRecordColumns.isSubset(of: Set(columns))
    }
}
