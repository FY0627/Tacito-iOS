// 用 macOS 自带的文字识别（Vision）在截图里找省略号。下面的「第 N 次」是探针里第几次 CI（docs/evidence/2026-12-13-probe-ui-snapshots.md）。
// 金额被省略号截断（「¥10,30…」）算问题 C4b；别的省略号（长商户名、流水下面那行小字）是设计上允许的，记成 C4c 只数一数。
// 苹果的无障碍检查 textClipped 把卡片上的金额在 12 种组合里都报成被切掉，分不出真假，所以另试这个办法。
// 用法：swift ios-swift/ci/ocr-ellipsis.swift <截图目录>；结果写进 <截图目录>/ocr.json
import CoreGraphics
import CoreML
import Foundation
import ImageIO
import Vision

struct Hit: Codable {
    let file: String
    let kind: String
    let text: String
    let box: String
}

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let files = (try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil))
    // 深浅色排版一样，只认浅色的 12 张
    .filter { $0.pathExtension == "png" && $0.lastPathComponent.contains("_light") }
    .sorted { $0.lastPathComponent < $1.lastPathComponent }
// 货币符号后面的数字照千分位写（App 的金额都是「¥114,841.20」这样）：最多 3 位再逗号，最后一组可以被截得只剩 0–2 位。
// 第 14 次：只认英文的识别把流水小字「交通 · 公車捷…」认成「1£74411...」，五位连着、没有逗号，当成金额误报
let digits = "[0-9]{1,3}(,[0-9]{3})*(,[0-9]{0,2})?"
// 金额后面紧跟省略号：「¥10,30…」「$1,2...」「125,31…」
let amount = try NSRegularExpression(pattern: "([¥$€£]\\s?-?\(digits)(\\.[0-9]*)?|[0-9],[0-9]*)\\s?(…|\\.{2,})")
// 第 3 次：文字识别常把「…」丢掉，读成「¥10,30」。App 的金额都带两位小数，带货币符号、小数不满两位的算被截断
// 第 7 次：「¥ 12%」（百分比被认成金额）误报，后面跟 % 的不算
// 第 11 次：只认英文的识别把中文认成「¥1n?Rn」「£4K£ts」误报。截断的金额在一行字的末尾，后面只能是空白或行尾
let cutAmount = try NSRegularExpression(pattern: "[¥$€£]\\s?-?\(digits)(\\.[0-9]?)?(?=\\s|$)")
var amountsSeen = 0

/// 识别一张图里的字。第 3–5 次：CI 虚拟机上「精确」识别报 CRImageReaderError，只能用「快速」识别（只认英文和数字，找金额够用）。
/// 第 6 次快速识别强制用 CPU，12 张要 285 秒：这次先用默认设备，出错再退到 CPU；图先缩到一半（2 倍图，字还有 40 像素高）
func recognize(_ image: CGImage, cpuOnly: Bool) throws -> [VNRecognizedTextObservation] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .fast
    request.usesLanguageCorrection = false
    request.recognitionLanguages = ["en-US"]
    if cpuOnly, let stages = try? request.supportedComputeStageDevices {
        for (stage, devices) in stages {
            if let cpu = devices.first(where: { if case .cpu = $0 { return true } else { return false } }) {
                request.setComputeDevice(cpu, for: stage)
            }
        }
    }
    try VNImageRequestHandler(cgImage: image).perform([request])
    return request.results ?? []
}

func half(_ image: CGImage) -> CGImage {
    let w = image.width / 2, h = image.height / 2
    guard let context = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return image }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return context.makeImage() ?? image
}

let lock = NSLock()
var hits: [Hit] = []
var lines: [String] = []
let started = Date()
// 3 核：几张图同时认
DispatchQueue.concurrentPerform(iterations: files.count) { index in
    let file = files[index]
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
          let original = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
    let imageStart = Date()
    let image = half(original)
    var observations: [VNRecognizedTextObservation] = []
    var device = "default"
    do {
        observations = try recognize(image, cpuOnly: false)
    } catch {
        device = "cpu"
        observations = (try? recognize(image, cpuOnly: true)) ?? []
    }
    // 截图是 3 倍图：换成点，跟 UI 测试里的坐标对得上（boundingBox 是 0–1 的比例，跟缩没缩无关）
    let width = CGFloat(original.width) / 3, height = CGFloat(original.height) / 3
    var found: [Hit] = []
    var withYen = 0
    for observation in observations {
        guard let text = observation.topCandidates(1).first?.string else { continue }
        let range = NSRange(text.startIndex..., in: text)
        if text.contains("¥") { withYen += 1 }
        let cut = cutAmount.firstMatch(in: text, range: range) != nil
        guard cut || text.contains("…") || text.contains("..") else { continue }
        let kind = cut || amount.firstMatch(in: text, range: range) != nil ? "C4b" : "C4c"
        let b = observation.boundingBox
        let box = String(format: "%.0f,%.0f %.0fx%.0f", b.minX * width, (1 - b.maxY) * height, b.width * width, b.height * height)
        found.append(Hit(file: file.deletingPathExtension().lastPathComponent, kind: kind, text: text, box: box))
    }
    lock.lock()
    amountsSeen += withYen
    hits.append(contentsOf: found)
    lines.append("OCR\timage\t\(file.lastPathComponent)\t\(device)\t\(String(format: "%.1f", Date().timeIntervalSince(imageStart)))s")
    lines.append(contentsOf: found.map { "OCR\t\($0.kind)\t\(file.lastPathComponent)\t\($0.text)\t\($0.box)" })
    lock.unlock()
}
hits.sort { ($0.file, $0.box) < ($1.file, $1.box) }
lines.sorted().forEach { print($0) }
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
try encoder.encode(hits).write(to: directory.appendingPathComponent("ocr.json"))
print("ocr: \(files.count) images, \(amountsSeen) lines with ¥, \(hits.count) hits, \(String(format: "%.1f", Date().timeIntervalSince(started)))s")
