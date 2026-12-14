// 首页、统计截图：三种语言 × 正常和大号字 × 浅色和深色，再让程序查几样明显的问题：
//   C1 字或按钮超出屏幕左右；C2 两段字重叠；C3TAP 真点「记一笔」打不开（按钮被透明层盖住）；
//   C5 深色下对比度不够（苹果的无障碍检查 contrast）。金额被省略号截断（C4b）由 ci/ocr-ellipsis.swift 在图上查。
// 测试只记下来、不失败；标不标红由 ci/ui-snapshots-summary.py 判。工作流 ios-swift-ui-snapshots.yml 改了界面文件时跑。
// 图和结果写到 SNAPSHOT_DIR（工作流用 TEST_RUNNER_SNAPSHOT_DIR 传进来）。下面的「第 N 次」是探针里第几次 CI，
// 查法怎么试出来的见 docs/evidence/2026-12-13-probe-ui-snapshots.md。
// 深浅色排版一样：C1、C2 和真点「记一笔」只在浅色下查，深色下只查 C5（第 2 次每种组合都查要 55–110 秒，太慢）。
import UIKit
import XCTest

final class SnapshotTests: XCTestCase {
    struct Combo {
        let language: String
        let locale: String
        let size: String
        let sizeCategory: String
        let appearance: String

        var name: String { "\(language)_\(size)_\(appearance)" }
    }

    struct Finding: Codable {
        let combo: String
        let page: String
        let check: String
        let label: String
        let frame: String
        let detail: String
    }

    /// 每种组合花的时间，和用来核对「截对了没有」的三样：统计标签的字（语言）、长商户名那行字的高（字号）、首页截图的平均亮度（深浅色）
    struct Timing: Codable {
        let combo: String
        let launch: Double
        let home: Double
        let stats: Double
        let statsTabLabel: String
        let textHeight: Double
        let homeLuminance: Double
        /// 两页加起来：C1、C2（一次取元素树）、C3（逐个按钮问点不点得到）、C4 和 C5（苹果的无障碍检查）各花几秒
        let treeSeconds: Double
        let hittableSeconds: Double
        let auditSeconds: Double
    }

    static let statsTitles = ["zh-Hans": "统计", "zh-Hant": "統計", "en": "Stats"]
    static let addTitles = ["zh-Hans": "记一笔", "zh-Hant": "記一筆", "en": "New Transaction"]
    static let cancelTitles = ["zh-Hans": "取消", "zh-Hant": "取消", "en": "Cancel"]

    static let languages = [("zh-Hans", "zh_CN"), ("zh-Hant", "zh_TW"), ("en", "en_US")]
    /// 正常是系统默认的一档；大号字是不开「更大字体」时最大的一档
    static let sizes = [("normal", "UICTContentSizeCategoryL"), ("large", "UICTContentSizeCategoryXXXL")]

    private var findings: [Finding] = []
    private var timings: [Timing] = []
    private var outputDirectory: URL?
    private var treeSeconds = 0.0
    private var hittableSeconds = 0.0
    private var auditSeconds = 0.0

    override func setUp() {
        continueAfterFailure = true
        if let path = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"], !path.isEmpty {
            outputDirectory = URL(fileURLWithPath: path, isDirectory: true)
            try? FileManager.default.createDirectory(at: outputDirectory!, withIntermediateDirectories: true)
        }
    }

    @MainActor
    func testSnapshots() throws {
        for (language, locale) in Self.languages {
            for (size, category) in Self.sizes {
                capture(language: language, locale: locale, size: size, category: category)
                // 每种组合跑完就写一次：超时被停掉也留得下前面的结果
                writeFile(findings, to: "findings.json")
                writeFile(timings, to: "timings.json")
            }
        }
        write(findings, to: "findings.json")
        write(timings, to: "timings.json")
        for finding in findings {
            print("FINDING\t\(finding.check)\t\(finding.combo)\t\(finding.page)\t\(finding.label)\t\(finding.frame)\t\(finding.detail)")
        }
    }

    /// 一种语言、一档字号只开一次 App：先浅色截首页、统计，再把模拟器切成深色（App 的外观跟随系统），截统计、首页。
    /// 第 3–5 次每张图都重开 App，24 次启动各 10–37 秒；深浅色排版一样，切外观不用重开
    @MainActor
    private func capture(language: String, locale: String, size: String, category: String) {
        let light = Combo(language: language, locale: locale, size: size, sizeCategory: category, appearance: "light")
        let dark = Combo(language: language, locale: locale, size: size, sizeCategory: category, appearance: "dark")
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(\(language))",
            "-AppleLocale", locale,
            "-UIPreferredContentSizeCategoryName", category,
            "-appearance", "system",
            // 统计默认看本周，周初只有一两笔；截图看本月
            "-stats.period", "thisMonth",
        ]
        if !setAppearance("light") {
            record(light, "home", "SETUP", "", .zero, "could not switch the simulator to light")
        }
        resetCheckSeconds()
        var start = Date()
        app.launch()
        let tabBar = app.tabBars.firstMatch
        if !tabBar.waitForExistence(timeout: 20) {
            record(light, "home", "SETUP", "", .zero, "tab bar did not appear")
        }
        // 演示账本里的长英文商户名：等流水出来再截
        let feedReady = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Northwind")).firstMatch
        if !feedReady.waitForExistence(timeout: 10) {
            record(light, "home", "SETUP", "", .zero, "fixture records not visible")
        }
        let launch = Date().timeIntervalSince(start)
        let textHeight = feedReady.exists ? Double(feedReady.frame.height) : 0
        // 上一种组合停在深色：切回浅色也要等屏幕真的变亮再截（第 14 次繁体大号字的浅色首页、统计截成了深色，
        // simctl 回了话，开 App 用了 14 秒，屏幕还是深的）
        if !waitForScreen(dark: false) {
            record(light, "home", "SETUP", "", .zero, "screen did not turn light")
        }

        // 浅色：首页、统计
        start = Date()
        let lightLuminance = page(app, light, "home")
        let lightHome = Date().timeIntervalSince(start)
        expectAppearance(light, "home", lightLuminance)

        start = Date()
        let statsTab = tabBar.buttons.element(boundBy: 2)
        let statsTabLabel = statsTab.exists ? statsTab.label : ""
        if statsTabLabel != Self.statsTitles[language] {
            record(light, "stats", "EXPECT", statsTabLabel, .zero, "language looks wrong: stats tab is '\(statsTabLabel)'")
        }
        if statsTab.exists {
            statsTab.tap()
            _ = app.staticTexts.element(boundBy: 0).waitForExistence(timeout: 5)
            Thread.sleep(forTimeInterval: 1.0)
            expectAppearance(light, "stats", page(app, light, "stats"))
        } else {
            record(light, "stats", "SETUP", "", .zero, "stats tab not found")
        }
        let lightStats = Date().timeIntervalSince(start)
        timings.append(Timing(
            combo: light.name, launch: launch, home: lightHome, stats: lightStats,
            statsTabLabel: statsTabLabel, textHeight: textHeight, homeLuminance: lightLuminance,
            treeSeconds: treeSeconds, hittableSeconds: hittableSeconds, auditSeconds: auditSeconds
        ))
        printTiming(light, launch, lightHome, lightStats)

        // 深色：还在统计页，先截统计，再回首页
        resetCheckSeconds()
        start = Date()
        if !setAppearance("dark") {
            record(dark, "stats", "SETUP", "", .zero, "could not switch the simulator to dark")
        }
        if !waitForScreen(dark: true) {
            record(dark, "stats", "SETUP", "", .zero, "screen did not turn dark")
        }
        let switchSeconds = Date().timeIntervalSince(start)
        start = Date()
        expectAppearance(dark, "stats", page(app, dark, "stats"))
        let darkStats = Date().timeIntervalSince(start)
        start = Date()
        let homeTab = tabBar.buttons.element(boundBy: 0)
        homeTab.tap()
        Thread.sleep(forTimeInterval: 1.0)
        let darkLuminance = page(app, dark, "home")
        let darkHome = Date().timeIntervalSince(start)
        expectAppearance(dark, "home", darkLuminance)
        timings.append(Timing(
            combo: dark.name, launch: switchSeconds, home: darkHome, stats: darkStats,
            statsTabLabel: statsTabLabel, textHeight: textHeight, homeLuminance: darkLuminance,
            treeSeconds: treeSeconds, hittableSeconds: hittableSeconds, auditSeconds: auditSeconds
        ))
        printTiming(dark, switchSeconds, darkHome, darkStats)

        // C3 核对：在首页「记一笔」按钮中间真点一下，看记一笔的面板（有「取消」）出没出来。记在浅色那一组名下（跟第 3–5 次一样）
        if let title = Self.addTitles[language], let cancel = Self.cancelTitles[language] {
            let add = app.buttons[title].firstMatch
            if add.exists {
                add.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                if app.buttons[cancel].firstMatch.waitForExistence(timeout: 4) {
                    print("TAP\t\(light.name)\tadd sheet opened")
                } else {
                    record(light, "home", "C3TAP", add.label, add.frame, "tapping the button did not open the add sheet")
                }
            } else {
                record(light, "home", "SETUP", title, .zero, "add button not found")
            }
        }
        app.terminate()
    }

    /// 请外面的脚本用 `simctl ui appearance` 切模拟器的深浅色：写 appearance-request，等它回 appearance-done。
    /// 第 6 次用 XCUIDevice.appearance，6 张深色图全是浅色的，没生效
    private func setAppearance(_ value: String) -> Bool {
        guard let outputDirectory else { return false }
        let done = outputDirectory.appendingPathComponent("appearance-done")
        try? FileManager.default.removeItem(at: done)
        try? value.write(to: outputDirectory.appendingPathComponent("appearance-request"), atomically: true, encoding: .utf8)
        // 第 10 次刚开机时第一次请求等了 20 秒没回，放宽到 60 秒
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            if let answer = try? String(contentsOf: done, encoding: .utf8),
               answer.trimmingCharacters(in: .whitespacesAndNewlines) == value {
                return true
            }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return false
    }

    /// 切完深浅色，等屏幕真的变过来再截：simctl 回了话，模拟器有时还要好几秒才变
    /// （第 11 次两组深色截成了浅色：繁体大号字的首页、统计，英文正常字的统计；第 14 次反过来，浅色截成了深色）。
    /// 30 秒还没变，再请一次切换。切浅色时要在 App 开着的时候等：主屏幕的墙纸可能本来就暗
    @MainActor
    private func waitForScreen(dark: Bool) -> Bool {
        for attempt in 0..<2 {
            if attempt == 1 { _ = setAppearance(dark ? "dark" : "light") }
            let deadline = Date().addingTimeInterval(30)
            repeat {
                if (Self.averageLuminance(XCUIScreen.main.screenshot().image) < 0.5) == dark { return true }
                Thread.sleep(forTimeInterval: 0.5)
            } while Date() < deadline
        }
        return false
    }

    private func resetCheckSeconds() {
        treeSeconds = 0
        hittableSeconds = 0
        auditSeconds = 0
    }

    private func expectAppearance(_ combo: Combo, _ page: String, _ luminance: Double) {
        if (combo.appearance == "dark") != (luminance < 0.5) {
            record(combo, page, "EXPECT", "", .zero, "appearance looks wrong: luminance \(String(format: "%.2f", luminance))")
        }
    }

    private func printTiming(_ combo: Combo, _ launch: Double, _ home: Double, _ stats: Double) {
        print("TIMING\t\(combo.name)\tlaunch=\(String(format: "%.1f", launch))\thome=\(String(format: "%.1f", home))\tstats=\(String(format: "%.1f", stats))\ttree=\(String(format: "%.1f", treeSeconds))\thittable=\(String(format: "%.1f", hittableSeconds))\taudit=\(String(format: "%.1f", auditSeconds))")
    }

    /// 截一张，再跑 C1–C5。返回截图的平均亮度（0 黑，1 白）
    @MainActor
    @discardableResult
    private func page(_ app: XCUIApplication, _ combo: Combo, _ page: String) -> Double {
        // 等动画、数字滚完
        Thread.sleep(forTimeInterval: 1.0)
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = "\(page)_\(combo.name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        if let outputDirectory {
            try? shot.pngRepresentation.write(to: outputDirectory.appendingPathComponent("\(page)_\(combo.name).png"))
        }
        let luminance = Self.averageLuminance(shot.image)

        // 深色只查对比度
        if combo.appearance == "dark" {
            audit(app, combo, page, [.contrast])
            return luminance
        }

        var checkStart = Date()
        guard let root = try? app.snapshot() else {
            record(combo, page, "SETUP", "", .zero, "snapshot failed")
            return luminance
        }
        let screen = root.frame
        var nodes: [(snapshot: XCUIElementSnapshot, depth: Int, ancestors: [CGRect])] = []
        func walk(_ node: XCUIElementSnapshot, _ depth: Int, _ ancestors: [CGRect]) {
            nodes.append((node, depth, ancestors))
            for child in node.children { walk(child, depth + 1, ancestors + [node.frame]) }
        }
        walk(root, 0, [])

        let tabBarFrame = nodes.first { $0.snapshot.elementType == .tabBar }?.snapshot.frame
        let visible = { (frame: CGRect) -> Bool in
            frame.width > 0.5 && frame.height > 0.5 && frame.intersects(screen)
        }

        // C1 超出屏幕左右：露出了一部分、又伸到屏幕外（整个在屏幕外的是没翻到的页，不算）
        let kinds: Set<XCUIElement.ElementType> = [.staticText, .button, .image, .textField, .searchField]
        for (node, _, _) in nodes where kinds.contains(node.elementType) && visible(node.frame) {
            let frame = node.frame
            if frame.minX < screen.minX - 0.5 || frame.maxX > screen.maxX + 0.5 {
                record(combo, page, "C1", node.label, frame, "\(node.elementType.rawValue) extends past screen edge")
            }
        }

        // C2 两段字重叠：框相交（一个套着另一个的不算），相交的部分宽、高都超过 3pt。
        // 合在一起朗读的元素（标签里含着另一段字）和它里面的字不算
        func sameText(_ a: XCUIElementSnapshot, _ b: XCUIElementSnapshot) -> Bool {
            !a.label.isEmpty && !b.label.isEmpty && (a.label.contains(b.label) || b.label.contains(a.label))
        }
        let texts = nodes.filter { $0.snapshot.elementType == .staticText && visible($0.snapshot.frame) }
        for i in 0..<texts.count {
            for j in (i + 1)..<texts.count {
                let a = texts[i].snapshot, b = texts[j].snapshot
                if a.frame == b.frame && a.label == b.label { continue }
                if a.frame.contains(b.frame) || b.frame.contains(a.frame) || sameText(a, b) { continue }
                let overlap = a.frame.intersection(b.frame)
                if overlap.width > 3, overlap.height > 3 {
                    record(combo, page, "C2", "\(a.label) | \(b.label)", overlap, "texts overlap")
                }
            }
        }

        treeSeconds += Date().timeIntervalSince(checkStart)
        checkStart = Date()

        // 第 9 次去掉两项（第 8 次种的错它们都没抓到）：C3 逐个按钮问 isHittable（按钮被透明层盖住它照样说点得到，
        // 真点一下的 C3TAP 抓到了）；C4 苹果的 textClipped（每次把 52 处缩小了字号的金额报成切掉，真被省略号截断的反而没报，
        // 文字识别 C4b 抓到了）。两项加起来每种浅色组合 17–20 秒
        return luminance
    }

    /// C5 苹果的无障碍检查。返回 true：记下来，不让测试失败。每处只取一次元素
    @MainActor
    private func audit(_ app: XCUIApplication, _ combo: Combo, _ page: String, _ types: XCUIAccessibilityAuditType) {
        let checkStart = Date()
        // 第 11 次真深色的 C5 全在屏幕最底下：列表滚到玻璃标签栏后面、被盖住一半的那几行，本来就看不清。
        // 碰到标签栏的单独记成 C5BAR，只数，不标红
        let tabBar = app.tabBars.firstMatch
        let barTop = tabBar.exists ? tabBar.frame.minY : .greatestFiniteMagnitude
        do {
            try app.performAccessibilityAudit(for: types) { issue in
                var check = issue.auditType == .textClipped ? "C4" : (issue.auditType == .contrast ? "C5" : "AUDIT")
                let element = try? issue.element?.snapshot()
                if check == "C5", let frame = element?.frame, frame.maxY > barTop { check = "C5BAR" }
                self.record(combo, page, check, element?.label ?? "", element?.frame ?? .zero, issue.compactDescription)
                return true
            }
        } catch {
            record(combo, page, "SETUP", "", .zero, "audit failed: \(error)")
        }
        auditSeconds += Date().timeIntervalSince(checkStart)
    }

    /// 缩成 8×8 再取平均亮度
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

    private func record(_ combo: Combo, _ page: String, _ check: String, _ label: String, _ frame: CGRect, _ detail: String) {
        let box = String(format: "%.0f,%.0f %.0fx%.0f", frame.minX, frame.minY, frame.width, frame.height)
        findings.append(Finding(combo: combo.name, page: page, check: check, label: label, frame: box, detail: detail))
    }

    private func writeFile<T: Encodable>(_ value: T, to name: String) {
        guard let outputDirectory else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(value).write(to: outputDirectory.appendingPathComponent(name))
    }

    private func write<T: Encodable>(_ value: T, to name: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let outputDirectory {
            try? data.write(to: outputDirectory.appendingPathComponent(name))
        }
    }
}
