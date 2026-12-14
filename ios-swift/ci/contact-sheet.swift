// 截图拼图：每页的 12 张截图拼成一张，一眼看完。
// 列：简体正常、简体大号、繁体正常、繁体大号、英文正常、英文大号；行：浅色、深色。
// 用法：swift ios-swift/ci/contact-sheet.swift <截图目录> <输出目录>
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    print("usage: contact-sheet.swift <snapshots> <out>")
    exit(2)
}
let input = URL(fileURLWithPath: arguments[1], isDirectory: true)
let output = URL(fileURLWithPath: arguments[2], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

let columns = [("zh-Hans", "normal"), ("zh-Hans", "large"), ("zh-Hant", "normal"), ("zh-Hant", "large"), ("en", "normal"), ("en", "large")]
let rows = ["light", "dark"]
let scale: CGFloat = 0.25
let label: CGFloat = 40
let gap: CGFloat = 12

func load(_ url: URL) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
}

func draw(_ text: String, in context: CGContext, at point: CGPoint) {
    let font = CTFontCreateWithName("Helvetica" as CFString, 22, nil)
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes) as CFAttributedString)
    context.textPosition = point
    CTLineDraw(line, context)
}

for page in ["home", "stats"] {
    var images: [[CGImage?]] = []
    var cell = CGSize(width: 0, height: 0)
    for appearance in rows {
        var row: [CGImage?] = []
        for (language, size) in columns {
            let image = load(input.appendingPathComponent("\(page)_\(language)_\(size)_\(appearance).png"))
            if let image {
                cell = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            }
            row.append(image)
        }
        images.append(row)
    }
    guard cell.width > 0 else {
        print("\(page): no screenshots")
        continue
    }
    let width = Int(CGFloat(columns.count) * (cell.width + gap) + gap)
    let height = Int(CGFloat(rows.count) * (cell.height + label + gap) + gap)
    guard let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { continue }
    context.setFillColor(CGColor(gray: 0.82, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.interpolationQuality = .high
    for (r, appearance) in rows.enumerated() {
        for (c, column) in columns.enumerated() {
            // CoreGraphics 的原点在左下
            let x = gap + CGFloat(c) * (cell.width + gap)
            let top = CGFloat(height) - gap - CGFloat(r) * (cell.height + label + gap)
            draw("\(column.0) \(column.1) \(appearance)", in: context, at: CGPoint(x: x, y: top - 28))
            let frame = CGRect(x: x, y: top - label - cell.height, width: cell.width, height: cell.height)
            if let image = images[r][c] {
                context.draw(image, in: frame)
            } else {
                context.setFillColor(CGColor(red: 1, green: 0.3, blue: 0.3, alpha: 1))
                context.fill(frame)
            }
        }
    }
    guard let sheet = context.makeImage() else { continue }
    let url = output.appendingPathComponent("\(page)-sheet.png")
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { continue }
    CGImageDestinationAddImage(destination, sheet, nil)
    CGImageDestinationFinalize(destination)
    print("\(page): \(url.path)")
}
