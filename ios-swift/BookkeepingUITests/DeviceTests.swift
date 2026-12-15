// 真机测试（docs/plans/device-tests.md R03，ADR 0031）：在用户自己的 iPhone 上开测试版 com.fy0627.rec.devtest
// （名字「Tacito 测试」，账本是 CI 编的演示账本），简体中文、正常字号，浅色、深色各开一次，看首页、资产、统计、我的四页，一共 8 步。
// 每一步：点标签（首页那步是开 App）→ 等这一页才有的字出来 → 截图 → 查 C1、C2（LayoutChecks，跟模拟器截图检查同一套）。
// 过 = 这一页出来了，C1、C2 没找到问题；首页那步再看截图的亮度，深浅色对不对。用时 = 点下去（或开 App）到这一页的字出来。
// 另加的页（改了哪页跑哪页）：脚本 -Pages '我的>分类' 写进 runner 容器的 Documents/device-test-pages.txt，一行一页：
// 先点标签，再一个个点名字（label 一样或以它开头，找不到再找含它的）；名字前写「左滑:」「右滑:」「长按:」就换成这个手势
// （左滑一行露出的按钮、长按出来的菜单也能截到，比如 资产>管理账户>左滑:现金>删除）。每页浅色、深色各一步，每步重开 App 再点。
// 过 = 每一下都点到了，C1、C2 没找到问题。用时 = 第一下到最后一下点完。
// 截图和 steps.json 写进 runner 自己容器的 Documents/device-test/，ios-swift/ci/device-test.ps1 用 go-ios 拷回电脑写报告。
// 模拟器上跳过（截图检查 SnapshotTests 不受影响）。Bundle ID 写死成测试版：真机上碰不到 TestFlight 那个 App 和它的账本。
import UIKit
import XCTest

final class DeviceTests: XCTestCase {
    static let bundleID = "com.fy0627.rec.devtest"

    struct Page {
        let name: String
        /// 这一页出来了才有的字（元素的 label 里含着它就算）
        let marker: String
    }

    /// 标签栏的顺序（RootView）：首页、资产、统计、我的
    static let pages = [
        // 演示账本里的长英文商户名：流水出来了，也说明演示账本放进去了
        Page(name: "首页", marker: "Northwind"),
        // 卡包右上角的按钮
        Page(name: "资产", marker: "管理账户"),
        // 统计看「全部」（-stats.period all），演示账本的支出都算进来，这一节一定有
        Page(name: "统计", marker: "支出分类"),
        Page(name: "我的", marker: "主要币种"),
    ]
    static let appearances = [("light", "浅色"), ("dark", "深色")]

    struct Problem: Codable {
        let check: String
        let label: String
        let frame: String
        let detail: String
    }

    struct Step: Codable {
        let index: Int
        let name: String
        let page: String
        let appearance: String
        let passed: Bool
        /// 点下去（或开 App）到这一页的字出来
        let seconds: Double
        /// 截图、取元素树、查 C1 C2 花的
        let checkSeconds: Double
        let luminance: Double
        let screenshot: String?
        let problems: [Problem]
    }

    struct Output: Codable {
        let app: String
        let device: String
        let system: String
        let started: Date
        /// 要跑几步：固定的 8 步加上另加的页 × 2
        let planned: Int
        let extraPages: [String]
        var seconds: Double
        var steps: [Step]
    }

    private var output: URL!
    private var result: Output!
    private var extraPages: [String] = []

    override func setUpWithError() throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("真机测试只在真机上跑（ios-swift/ci/device-test.ps1）")
        #else
        continueAfterFailure = true
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        output = documents.appendingPathComponent("device-test", isDirectory: true)
        try? FileManager.default.removeItem(at: output)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { bytes in
            String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let pagesFile = documents.appendingPathComponent("device-test-pages.txt")
        if let text = try? String(contentsOf: pagesFile, encoding: .utf8) {
            extraPages = text.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        result = Output(app: Self.bundleID, device: model,
                        system: "iOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
                        started: Date(), planned: (Self.pages.count + extraPages.count) * Self.appearances.count,
                        extraPages: extraPages, seconds: 0, steps: [])
        #endif
    }

    @MainActor
    func testPages() throws {
        let begin = Date()
        // 只认测试版：写死 Bundle ID，不用默认的目标 App
        let app = XCUIApplication(bundleIdentifier: Self.bundleID)
        var index = 0
        for (appearance, appearanceName) in Self.appearances {
            app.launchArguments = [
                "-AppleLanguages", "(zh-Hans)",
                "-AppleLocale", "zh_CN",
                // 正常字号：系统默认的一档（跟模拟器截图检查的「正常」一样）
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL",
                // App 自己的外观设置（我的 › 外观），不动手机的系统设置
                "-appearance", appearance,
                "-onboarding.done", "YES",
                "-stats.period", "all",
            ]
            for page in Self.pages {
                index += 1
                step(app, index: index, page: page, appearance: appearance, appearanceName: appearanceName)
                result.seconds = (Date().timeIntervalSince(begin) * 10).rounded() / 10
                write()
            }
            for (number, path) in extraPages.enumerated() {
                index += 1
                extraStep(app, index: index, number: number + 1, path: path, appearance: appearance, appearanceName: appearanceName)
                result.seconds = (Date().timeIntervalSince(begin) * 10).rounded() / 10
                write()
            }
        }
        app.terminate()
        let failed = result.steps.filter { !$0.passed }.map(\.name)
        XCTAssertTrue(failed.isEmpty, "没过：" + failed.joined(separator: "、"))
    }

    @MainActor
    private func step(_ app: XCUIApplication, index: Int, page: Page, appearance: String, appearanceName: String) {
        var problems: [Problem] = []
        func problem(_ check: String, _ detail: String, label: String = "", frame: CGRect = .zero) {
            let box = String(format: "%.0f,%.0f %.0fx%.0f", frame.minX, frame.minY, frame.width, frame.height)
            problems.append(Problem(check: check, label: label, frame: box, detail: detail))
        }

        let start = Date()
        let first = page.name == Self.pages[0].name
        if first {
            // 开 App（已经开着就先关掉再开，换外观）
            app.launch()
        } else {
            let tab = app.tabBars.firstMatch.buttons[page.name]
            if tab.waitForExistence(timeout: 10) {
                tab.tap()
            } else {
                problem("PAGE", "标签栏上没有「\(page.name)」")
            }
        }
        let marker = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", page.marker)).firstMatch
        let timeout: TimeInterval = first ? 30 : 10
        if !marker.waitForExistence(timeout: timeout) {
            problem("PAGE", "等了 \(Int(timeout)) 秒，没看到「\(page.marker)」")
        }
        let seconds = Date().timeIntervalSince(start)

        // 等动画、数字滚完再截
        Thread.sleep(forTimeInterval: 1.0)
        let checkStart = Date()
        let shot = XCUIScreen.main.screenshot()
        let file = String(format: "%02d-%@-%@.png", index, appearance, Self.fileName(page.name))
        let saved = (try? shot.pngRepresentation.write(to: output.appendingPathComponent(file))) != nil
        let luminance = LayoutChecks.averageLuminance(shot.image)
        // 深浅色只在首页判：资产页的卡面颜色深浅不一，平均亮度说明不了什么
        if first, (appearance == "dark") != (luminance < 0.5) {
            problem("EXPECT", "深浅色不对：截图平均亮度 \(String(format: "%.2f", luminance))")
        }
        if let root = try? app.snapshot() {
            for found in LayoutChecks.problems(in: root) {
                problem(found.check, found.detail, label: found.label, frame: found.frame)
            }
        } else {
            problem("SETUP", "取不到元素树，C1、C2 没查")
        }
        let checkSeconds = Date().timeIntervalSince(checkStart)

        let name = "\(appearanceName) · \(page.name)"
        let round = { (value: Double) in (value * 100).rounded() / 100 }
        result.steps.append(Step(
            index: index, name: name, page: page.name, appearance: appearance, passed: problems.isEmpty,
            seconds: round(seconds), checkSeconds: round(checkSeconds), luminance: round(luminance),
            screenshot: saved ? file : nil, problems: problems
        ))
        print("DEVICE-TEST step=\(index) name=\(name) passed=\(problems.isEmpty) seconds=\(String(format: "%.2f", seconds)) problems=\(problems.map(\.check).joined(separator: ","))")
    }

    /// 另加的一页：重开 App，点标签，再一个个点名字，截图，查 C1、C2
    @MainActor
    private func extraStep(_ app: XCUIApplication, index: Int, number: Int, path: String, appearance: String, appearanceName: String) {
        var problems: [Problem] = []
        func problem(_ check: String, _ detail: String, label: String = "", frame: CGRect = .zero) {
            let box = String(format: "%.0f,%.0f %.0fx%.0f", frame.minX, frame.minY, frame.width, frame.height)
            problems.append(Problem(check: check, label: label, frame: box, detail: detail))
        }
        let names = path.split(separator: ">").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }

        app.launch()
        let tabBar = app.tabBars.firstMatch
        if !tabBar.waitForExistence(timeout: 30) { problem("PAGE", "开 App 以后 30 秒没看到标签栏") }
        let start = Date()
        if let tab = names.first, Self.pages.contains(where: { $0.name == tab }) {
            let button = tabBar.buttons[tab]
            if button.waitForExistence(timeout: 5) { button.tap() } else { problem("TAP", "标签栏上没有「\(tab)」", label: tab) }
            for name in names.dropFirst() where problems.isEmpty {
                let (gesture, target) = Self.gesture(name)
                // 滑的是整行：先找含这几个字的那一行
                let row = app.cells.containing(NSPredicate(format: "label CONTAINS %@", target)).firstMatch
                let candidate: XCUIElement?
                if (gesture == .swipeLeft || gesture == .swipeRight) && row.waitForExistence(timeout: 6) {
                    candidate = row
                } else {
                    candidate = find(app, target)
                }
                guard let element = candidate else {
                    problem("TAP", "没点到「\(target)」：屏幕上找不到这几个字", label: target)
                    break
                }
                switch gesture {
                case .tap: element.tap()
                case .swipeLeft: element.swipeLeft()
                case .swipeRight: element.swipeRight()
                case .longPress: element.press(forDuration: 1.0)
                }
            }
        } else {
            problem("TAP", "第一个要写标签名（首页、资产、统计、我的），写的是「\(names.first ?? "")」")
        }
        let seconds = Date().timeIntervalSince(start)

        // 等转场、面板弹出来再截
        Thread.sleep(forTimeInterval: 1.5)
        let checkStart = Date()
        let shot = XCUIScreen.main.screenshot()
        let file = String(format: "%02d-%@-page%d.png", index, appearance, number)
        let saved = (try? shot.pngRepresentation.write(to: output.appendingPathComponent(file))) != nil
        let luminance = LayoutChecks.averageLuminance(shot.image)
        if let root = try? app.snapshot() {
            for found in LayoutChecks.problems(in: root) {
                problem(found.check, found.detail, label: found.label, frame: found.frame)
            }
        } else {
            problem("SETUP", "取不到元素树，C1、C2 没查")
        }
        let checkSeconds = Date().timeIntervalSince(checkStart)

        let name = "\(appearanceName) · \(names.joined(separator: " > "))"
        let round = { (value: Double) in (value * 100).rounded() / 100 }
        result.steps.append(Step(
            index: index, name: name, page: path, appearance: appearance, passed: problems.isEmpty,
            seconds: round(seconds), checkSeconds: round(checkSeconds), luminance: round(luminance),
            screenshot: saved ? file : nil, problems: problems
        ))
        print("DEVICE-TEST step=\(index) name=\(name) passed=\(problems.isEmpty) seconds=\(String(format: "%.2f", seconds)) problems=\(problems.map(\.check).joined(separator: ","))")
    }

    enum Gesture { case tap, swipeLeft, swipeRight, longPress }

    /// 「左滑:现金」→（左滑，现金）；冒号中英文都认
    static func gesture(_ name: String) -> (Gesture, String) {
        let table: [(String, Gesture)] = [("左滑", .swipeLeft), ("右滑", .swipeRight), ("长按", .longPress)]
        for (prefix, gesture) in table {
            for colon in [":", "："] where name.hasPrefix(prefix + colon) {
                return (gesture, String(name.dropFirst(prefix.count + 1)).trimmingCharacters(in: .whitespaces))
            }
        }
        return (.tap, name)
    }

    /// 按名字找要点的东西：先找 label 一样的，再找以它开头的（卡片的 label 是「微信支付，¥…」），最后找含它的；
    /// 同一种里按钮、行、字优先
    @MainActor
    private func find(_ app: XCUIApplication, _ name: String) -> XCUIElement? {
        let predicates = [
            NSPredicate(format: "label == %@", name),
            NSPredicate(format: "label BEGINSWITH %@", name),
            NSPredicate(format: "label CONTAINS %@", name),
        ]
        // 等转场：第一种多等一会儿，后面的只看当下
        _ = app.descendants(matching: .any).matching(predicates[2]).firstMatch.waitForExistence(timeout: 6)
        for predicate in predicates {
            for query in [app.buttons, app.cells, app.staticTexts, app.descendants(matching: .any)] {
                let element = query.matching(predicate).firstMatch
                if element.exists { return element }
            }
        }
        return nil
    }

    /// 截图的文件名用英文：Windows 上的报告、文件夹都是英文名
    private static func fileName(_ page: String) -> String {
        ["首页": "home", "资产": "assets", "统计": "stats", "我的": "profile"][page] ?? "page"
    }

    private func write() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(result) {
            try? data.write(to: output.appendingPathComponent("steps.json"))
        }
    }
}
