// 模拟器截图检查（SnapshotTests）和真机测试（DeviceTests）共用的判法：C1、C2 和截图的平均亮度。
// 判法怎么试出来的见 docs/evidence/2026-12-13-probe-ui-snapshots.md。
import UIKit
import XCTest

enum LayoutChecks {
    struct Problem {
        let check: String
        let label: String
        let frame: CGRect
        let detail: String
    }

    /// 从一页的元素树找 C1（字或按钮超出屏幕左右）和 C2（两段字重叠）。
    /// `scrolled`：这一页翻动过，内容从标题栏底下过去是正常的，标题栏里的字和下面的字不算重叠
    static func problems(in root: XCUIElementSnapshot, scrolled: Bool = false) -> [Problem] {
        let screen = root.frame
        var nodes: [XCUIElementSnapshot] = []
        var barTexts: Set<ObjectIdentifier> = []
        func walk(_ node: XCUIElementSnapshot, inBar: Bool) {
            let inBar = inBar || node.elementType == .navigationBar
            nodes.append(node)
            if inBar { barTexts.insert(ObjectIdentifier(node)) }
            for child in node.children { walk(child, inBar: inBar) }
        }
        walk(root, inBar: false)

        let visible = { (frame: CGRect) -> Bool in
            frame.width > 0.5 && frame.height > 0.5 && frame.intersects(screen)
        }
        var problems: [Problem] = []

        // C1 超出屏幕左右：露出了一部分、又伸到屏幕外（整个在屏幕外的是没翻到的页，不算）
        let kinds: Set<XCUIElement.ElementType> = [.staticText, .button, .image, .textField, .searchField]
        for node in nodes where kinds.contains(node.elementType) && visible(node.frame) {
            let frame = node.frame
            if frame.minX < screen.minX - 0.5 || frame.maxX > screen.maxX + 0.5 {
                problems.append(Problem(check: "C1", label: node.label, frame: frame, detail: "\(node.elementType.rawValue) extends past screen edge"))
            }
        }

        // C2 两段字重叠：框相交（一个套着另一个的不算），相交的部分宽、高都超过 3pt。
        // 合在一起朗读的元素（标签里含着另一段字）和它里面的字不算
        func sameText(_ a: XCUIElementSnapshot, _ b: XCUIElementSnapshot) -> Bool {
            !a.label.isEmpty && !b.label.isEmpty && (a.label.contains(b.label) || b.label.contains(a.label))
        }
        let texts = nodes.filter { $0.elementType == .staticText && visible($0.frame) }
        for i in 0..<texts.count {
            for j in (i + 1)..<texts.count {
                let a = texts[i], b = texts[j]
                if a.frame == b.frame && a.label == b.label { continue }
                if scrolled, barTexts.contains(ObjectIdentifier(a)) != barTexts.contains(ObjectIdentifier(b)) { continue }
                if a.frame.contains(b.frame) || b.frame.contains(a.frame) || sameText(a, b) { continue }
                let overlap = a.frame.intersection(b.frame)
                if overlap.width > 3, overlap.height > 3 {
                    problems.append(Problem(check: "C2", label: "\(a.label) | \(b.label)", frame: overlap, detail: "texts overlap"))
                }
            }
        }
        return problems
    }

    /// 缩成 8×8 再取平均亮度（0 黑，1 白），看深浅色对不对
    static func averageLuminance(_ image: UIImage) -> Double {
        guard let cgImage = image.cgImage else { return -1 }
        var pixels = [UInt8](repeating: 0, count: 8 * 8 * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 8, height: 8))
            return true
        }
        guard drawn else { return -1 }
        var total = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            total += 0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i + 1]) + 0.0722 * Double(pixels[i + 2])
        }
        return total / 64 / 255
    }
}
