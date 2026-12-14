import Foundation
import BKModel

/// 截图上每段字的位置存进数据库的写法（截图计划 R03）：`ScreenTextLine` 的数组存成 JSON，坐标、大小留 4 位小数。
/// 探针（docs/evidence/2026-12-14-probe-screenshot-positions.md）量过：每张约 2 KB，跟原文同一个保留期限
enum ScreenLines {
    static func encode(_ lines: [ScreenTextLine]?) -> String? {
        guard let lines, !lines.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(rounded(lines)) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func rounded(_ lines: [ScreenTextLine]) -> [ScreenTextLine] {
        func round(_ v: Double) -> Double { (v * 10_000).rounded() / 10_000 }
        return lines.map { ScreenTextLine(text: $0.text, x: round($0.x), y: round($0.y), width: round($0.width), height: round($0.height)) }
    }

    static func decode(_ json: String?) -> [ScreenTextLine]? {
        guard let data = json?.data(using: .utf8), let lines = try? JSONDecoder().decode([ScreenTextLine].self, from: data), !lines.isEmpty else { return nil }
        return lines
    }
}
