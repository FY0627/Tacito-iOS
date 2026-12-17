import Foundation
import BKDatabase

/// 别的记账 App 导出、用户原样交给「导入数据」的文件（计划 R01）：看文件开头是什么，
/// 读成几张表（CSV、xlsx、老 xls），或者拷进临时文件夹、只读打开数据库（.db）。
/// 是哪一家由 R02 认；这里读不了的，界面上都是「认不出这个文件」，不崩。
enum ForeignFile {
    /// 表格、数据库最大多少（计划 R01 先定 50 MB）。不是 xlsx 的 zip（Tacito 自己的备份）不受它限制，照旧导入
    static let maxBytes = 50 << 20

    enum Failure: Error, Equatable {
        case unreadable
        case empty
        case tooLarge
    }

    enum Content {
        case sheets([ForeignSheet])
        /// SQLite 数据库：已经拷进 `work`、只读打开。用完由调用方删掉 `work`
        case database(SQLiteConnection)
        /// 不是 xlsx 的 zip，交给 Tacito 的备份导入去认
        case archive
    }

    /// 读用户选的文件。`work`：数据库要拷到哪（App 自己的临时文件夹里的一个文件名）
    static func read(_ url: URL, work: URL, limit: Int = maxBytes) throws -> Content {
        let data: Data
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            data = try handle.readToEnd() ?? Data()
        } catch {
            throw Failure.unreadable
        }
        return try content(data, work: work, limit: limit)
    }

    static func content(_ data: Data, work: URL, limit: Int = maxBytes) throws -> Content {
        guard !data.isEmpty else { throw Failure.empty }
        let head = [UInt8](data.prefix(16))
        if head.starts(with: [0x50, 0x4B, 0x03, 0x04]) || head.starts(with: [0x50, 0x4B, 0x05, 0x06]) {
            guard let names = try? ZipReader.names(data) else { throw Failure.unreadable }
            guard names.contains("xl/workbook.xml") || names.contains(where: { $0.hasPrefix("xl/worksheets/") }) else { return .archive }
            guard data.count <= limit else { throw Failure.tooLarge }
            return .sheets(try sheets { try SheetReaders.xlsx(data) })
        }
        guard data.count <= limit else { throw Failure.tooLarge }
        if head.starts(with: Array("SQLite format 3".utf8) + [0]) {
            return .database(try database(data, work: work))
        }
        if head.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) {
            return .sheets(try sheets { try SheetReaders.xls(data) })
        }
        guard !data.prefix(8192).contains(0), let text = text(data) else { throw Failure.unreadable }
        let rows = SheetReaders.csv(text)
        guard !rows.isEmpty else { throw Failure.empty }
        return .sheets([ForeignSheet(name: "", rows: rows)])
    }

    /// 文字文件的编码：UTF-8（带不带 BOM），不是就当 GB18030（Windows 上中文 Excel 存的 CSV）
    static func text(_ data: Data) -> String? {
        var data = data
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = data.dropFirst(3) }
        if let text = String(data: data, encoding: .utf8) { return text }
        return String(data: data, encoding: gb18030)
    }

    /// GB18030 的编码号（`kCFStringEncodingGB_18030_2000` 换成的 NSStringEncoding）。Linux 上没有 CF 的换算函数，直接写数
    static let gb18030 = String.Encoding(rawValue: 0x8000_0632)

    private static func sheets(_ read: () throws -> [ForeignSheet]) throws -> [ForeignSheet] {
        do {
            return try read()
        } catch SheetReaders.Failure.empty {
            throw Failure.empty
        } catch {
            throw Failure.unreadable
        }
    }

    /// 拷进 `work` 再只读打开：不动用户选的那份，不跑迁移、不写。表都读不出来的算坏文件
    private static func database(_ data: Data, work: URL) throws -> SQLiteConnection {
        do {
            try data.write(to: work, options: .atomic)
            let connection = try SQLiteConnection(path: work.path, readOnly: true)
            _ = try connection.scalarInt("SELECT COUNT(*) FROM sqlite_master")
            return connection
        } catch {
            throw Failure.unreadable
        }
    }
}
