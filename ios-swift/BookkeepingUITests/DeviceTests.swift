// 真机测试（docs/plans/device-tests.md R03，ADR 0031）：在用户自己的 iPhone 上开测试版 com.fy0627.rec.devtest
// （名字「Tacito 测试」，账本是 CI 编的演示账本），简体中文、正常字号，浅色、深色各开一次，看首页、资产、统计、我的四页，一共 8 步。
// 每一步：点标签（首页那步是开 App）→ 等这一页才有的字出来 → 截图 → 查 C1、C2（LayoutChecks，跟模拟器截图检查同一套）。
// 过 = 这一页出来了，C1、C2 没找到问题；首页那步再看截图的亮度，深浅色对不对。用时 = 点下去（或开 App）到这一页的字出来。
// 另加的页（改了哪页跑哪页）：脚本 -Pages '我的>分类' 写进 runner 容器的 Documents/device-test-pages.txt，一行一页：
// 先点标签，再一个个点名字（label 一样或以它开头，找不到再找含它的）；名字前写「左滑:」「右滑:」「长按:」就换成这个手势
// （左滑一行露出的按钮、长按出来的菜单也能截到，比如 资产>管理账户>左滑:现金>删除）。每页浅色、深色各一步，每步重开 App 再点。
// 过 = 每一下都点到了，C1、C2 没找到问题。用时 = 第一下到最后一下点完。
// 一行前面可以写「[英文 大号 键=值]」：换语言（繁体、英文）、大号字、临时改一项 App 设置，不写就是简体、正常字号。标签名照写简体，
// 后面的名字写屏幕上看到的字。另外几个动作：「截图」中途也截一张、查一遍（另算一步）；「等:字」等它出来；「上滑」「下滑」；
// 「填:校准余额=600」往这个输入框里打字；「文件:名字」在系统的选文件页里选测试版自己文件夹里的文件（device-test.ps1 放进去的）。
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
        /// 要跑几步：固定的 8 步，加上另加的页每页要截几张 × 2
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
                        started: Date(), planned: (Self.pages.count + extraPages.map { Self.ExtraPage($0).shots }.reduce(0, +)) * Self.appearances.count,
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
            app.launchArguments = Self.launchArguments(appearance: appearance)
            for page in Self.pages {
                index += 1
                step(app, index: index, page: page, appearance: appearance, appearanceName: appearanceName)
                result.seconds = (Date().timeIntervalSince(begin) * 10).rounded() / 10
                write()
            }
            for (number, path) in extraPages.enumerated() {
                let page = ExtraPage(path)
                extraStep(app, firstIndex: index + 1, number: number + 1, page: page, appearance: appearance, appearanceName: appearanceName)
                index += page.shots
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
        let shot = Self.cleanScreenshot()
        let file = String(format: "%02d-%@-%@.png", index, appearance, Self.fileName(page.name))
        let saved = shot.map { (try? $0.pngRepresentation.write(to: output.appendingPathComponent(file))) != nil } ?? false
        let luminance = shot.map { LayoutChecks.averageLuminance($0.image) } ?? -1
        if shot == nil { problem("SETUP", "一直有通知横幅，没截图") }
        // 深浅色只在首页判：资产页的卡面颜色深浅不一，平均亮度说明不了什么
        if first, shot != nil, (appearance == "dark") != (luminance < 0.5) {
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

    static func launchArguments(
        language: String = "zh-Hans", locale: String = "zh_CN", category: String = "UICTContentSizeCategoryL", appearance: String
    ) -> [String] {
        [
            "-AppleLanguages", "(\(language))",
            "-AppleLocale", locale,
            // 正常字号：系统默认的一档（跟模拟器截图检查的「正常」一样）
            "-UIPreferredContentSizeCategoryName", category,
            // App 自己的外观设置（我的 › 外观），不动手机的系统设置
            "-appearance", appearance,
            "-onboarding.done", "YES",
            "-stats.period", "all",
        ]
    }

    /// 另加的一页：「[英文 大号 键=值]我的>Notifications>截图」拆成语言、字号、设置和一个个动作
    struct ExtraPage {
        let path: String
        var names: [String]
        var language = "zh-Hans"
        var locale = "zh_CN"
        var category = "UICTContentSizeCategoryL"
        var settings: [String] = []
        /// 方括号里认不出的字
        var unknown: [String] = []

        /// 截几张：每个「截图」一张，最后一定有一张
        var shots: Int { names.filter { $0 == "截图" }.count + 1 }

        init(_ line: String) {
            path = line
            var rest = Substring(line)
            if rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                for option in rest[rest.index(after: rest.startIndex)..<close].split(separator: " ").map(String.init) {
                    switch option {
                    case "简体", "正常": break
                    case "繁体": (language, locale) = ("zh-Hant", "zh_TW")
                    case "英文": (language, locale) = ("en", "en_US")
                    // 不开「更大字体」时最大的一档（跟 SnapshotTests 一样）
                    case "大号": category = "UICTContentSizeCategoryXXXL"
                    default:
                        let pair = option.split(separator: "=", maxSplits: 1).map(String.init)
                        if pair.count == 2 { settings += ["-" + pair[0], pair[1]] } else { unknown.append(option) }
                    }
                }
                rest = rest[rest.index(after: close)...]
            }
            names = rest.split(separator: ">").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
    }

    /// 另加的一页：重开 App，点标签，再一个个点名字，截图，查 C1、C2。中途的「截图」各算一步，编号从 firstIndex 往后排
    @MainActor
    private func extraStep(_ app: XCUIApplication, firstIndex: Int, number: Int, page: ExtraPage, appearance: String, appearanceName: String) {
        var problems: [Problem] = []
        var shot = 0
        var start = Date()
        func problem(_ check: String, _ detail: String, label: String = "", frame: CGRect = .zero) {
            let box = String(format: "%.0f,%.0f %.0fx%.0f", frame.minX, frame.minY, frame.width, frame.height)
            problems.append(Problem(check: check, label: label, frame: box, detail: detail))
        }
        /// 翻动过：内容会从标题栏底下过去
        var scrolled = false
        /// 截一张、查 C1 C2，记成一步。`picture` 是 false 时不截（停在系统的选文件页上，那里有用户自己的文件名）
        func capture(picture: Bool = true) {
            let seconds = Date().timeIntervalSince(start)
            // 等转场、面板弹出来再截
            Thread.sleep(forTimeInterval: 1.5)
            let checkStart = Date()
            var file: String?
            var luminance = -1.0
            if picture {
                let name = String(format: "%02d-%@-page%d%@.png", firstIndex + shot, appearance, number, page.shots > 1 ? "-\(shot + 1)" : "")
                if let image = Self.cleanScreenshot() {
                    if (try? image.pngRepresentation.write(to: output.appendingPathComponent(name))) != nil { file = name }
                    luminance = LayoutChecks.averageLuminance(image.image)
                } else {
                    problem("SETUP", "一直有通知横幅，没截图")
                }
                if let root = try? app.snapshot() {
                    for found in LayoutChecks.problems(in: root, scrolled: scrolled) {
                        problem(found.check, found.detail, label: found.label, frame: found.frame)
                    }
                } else {
                    problem("SETUP", "取不到元素树，C1、C2 没查")
                }
            }
            let checkSeconds = Date().timeIntervalSince(checkStart)
            let name = "\(appearanceName) · \(page.path)" + (page.shots > 1 ? " · 第 \(shot + 1) 张" : "")
            let round = { (value: Double) in (value * 100).rounded() / 100 }
            result.steps.append(Step(
                index: firstIndex + shot, name: name, page: page.path, appearance: appearance, passed: problems.isEmpty,
                seconds: round(seconds), checkSeconds: round(checkSeconds), luminance: round(luminance),
                screenshot: file, problems: problems
            ))
            print("DEVICE-TEST step=\(firstIndex + shot) name=\(name) passed=\(problems.isEmpty) seconds=\(String(format: "%.2f", seconds)) problems=\(problems.map(\.check).joined(separator: ","))")
            shot += 1
            problems = []
            start = Date()
        }

        app.launchArguments = Self.launchArguments(
            language: page.language, locale: page.locale, category: page.category, appearance: appearance
        ) + page.settings
        // 固定的几步接着用简体、正常字号
        defer { app.launchArguments = Self.launchArguments(appearance: appearance) }
        app.launch()
        let tabBar = app.tabBars.firstMatch
        if !tabBar.waitForExistence(timeout: 30) { problem("PAGE", "开 App 以后 30 秒没看到标签栏") }
        if !page.unknown.isEmpty { problem("TAP", "方括号里认不出「\(page.unknown.joined(separator: " "))」") }
        start = Date()
        // 标签按顺序找：换了语言，标签上的字不一样
        guard let tab = page.names.first, let position = Self.pages.firstIndex(where: { $0.name == tab }) else {
            problem("TAP", "第一个要写标签名（首页、资产、统计、我的），写的是「\(page.names.first ?? "")」")
            capture()
            return
        }
        let button = tabBar.buttons.element(boundBy: position)
        if button.waitForExistence(timeout: 5) { button.tap() } else { problem("TAP", "标签栏上没有「\(tab)」", label: tab) }
        for name in page.names.dropFirst() {
            // 前面没点到，后面的不点了
            if problems.contains(where: { $0.check == "TAP" || $0.check == "PAGE" }) { break }
            if name == "截图" { capture(); continue }
            if name == "上滑" { app.swipeUp(); scrolled = true; continue }
            if name == "下滑" { app.swipeDown(); scrolled = true; continue }
            if let file = Self.argument(name, "文件") {
                var trouble = chooseFile(app, file)
                // 选文件页没关上就不往下走：后面要截图，会截到用户自己的文件名
                let browse = app.buttons.matching(NSPredicate(format: "label IN %@", ["浏览", "瀏覽", "Browse"])).firstMatch
                if trouble == nil, !browse.waitForNonExistence(timeout: 10) { trouble = "点了文件，选文件页没关上" }
                if let trouble {
                    problem("TAP", trouble, label: file)
                    capture(picture: false)
                    return
                }
                continue
            }
            if let text = Self.argument(name, "等") {
                if find(app, text, timeout: 15) == nil { problem("TAP", "等了 15 秒没看到「\(text)」", label: text) }
                continue
            }
            if let pair = Self.argument(name, "填")?.split(separator: "=", maxSplits: 1).map(String.init), pair.count == 2 {
                let field = app.textFields.matching(NSPredicate(format: "label CONTAINS %@", pair[0])).firstMatch
                if field.waitForExistence(timeout: 6) {
                    field.tap()
                    field.typeText(pair[1])
                } else {
                    problem("TAP", "没有输入框「\(pair[0])」", label: pair[0])
                }
                continue
            }
            let (gesture, target) = Self.gesture(name)
            // 滑的是整行：先找名字一样的那一行，没有再找含这几个字的
            let same = app.cells.containing(NSPredicate(format: "label == %@", target)).firstMatch
            let row = same.exists ? same : app.cells.containing(NSPredicate(format: "label CONTAINS %@", target)).firstMatch
            var candidate: XCUIElement?
            if (gesture == .swipeLeft || gesture == .swipeRight) && row.waitForExistence(timeout: 6) {
                candidate = row
            } else {
                candidate = find(app, target)
                // 列表只有露出来的行才找得到：往下翻几屏
                var pagesDown = 0
                while candidate == nil, pagesDown < 5 {
                    app.swipeUp()
                    scrolled = true
                    pagesDown += 1
                    candidate = find(app, target, timeout: 1)
                }
            }
            guard let element = candidate else {
                problem("TAP", "没点到「\(target)」：屏幕上找不到这几个字", label: target)
                break
            }
            // 灰着的按钮（正在算、正在存）等它能点
            if gesture == .tap, !element.isEnabled {
                _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: element)], timeout: 10)
            }
            switch gesture {
            case .tap: element.tap()
            case .tapLeading: element.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap()
            case .swipeLeft: element.swipeLeft()
            case .swipeRight: element.swipeRight()
            case .longPress: element.press(forDuration: 1.0)
            }
        }
        capture()
    }

    /// 「等:完成」→「完成」；冒号中英文都认，不是这个动作是 nil
    static func argument(_ name: String, _ action: String) -> String? {
        for colon in [":", "："] where name.hasPrefix(action + colon) {
            return String(name.dropFirst(action.count + 1)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    /// 系统的选文件页：打开就看得到这个文件就点它，不然走「浏览 › 我的 iPhone › Tacito 测试」。选到了是 nil，没选到说停在哪。
    /// 这一页列着用户自己的文件：不截图，不把看到的名字写进结果；只点名字对得上的（下面三种），别的一概不点。
    /// 「最近使用」里每个文件的名字后面都带着「我的iPhone」，写成「含有就点」会点到用户的文件（2026-12-27 出过一次，点到了一份备份）
    @MainActor
    private func chooseFile(_ app: XCUIApplication, _ file: String) -> String? {
        func item(_ format: String, _ words: [String], in queries: [XCUIElementQuery], timeout: TimeInterval) -> XCUIElement? {
            let match = NSCompoundPredicate(orPredicateWithSubpredicates: words.map { NSPredicate(format: format, $0) })
            let deadline = Date().addingTimeInterval(timeout)
            repeat {
                for query in queries {
                    let element = query.matching(match).firstMatch
                    if element.exists, element.isHittable { return element }
                }
                Thread.sleep(forTimeInterval: 0.3)
            } while Date() < deadline
            return nil
        }
        let same = "label == %@", starts = "label BEGINSWITH %@"
        // 扩展名系统可能不显示，只认前面那段。这个名字只有编的旧账用
        let stem = String(file.split(separator: ".").first ?? Substring(file))
        guard stem.hasPrefix("TacitoImport") else { return "只能选编的旧账（TacitoImport 开头的）" }
        func pick(timeout: TimeInterval = 4) -> Bool {
            guard let found = item(starts, [stem], in: [app.cells], timeout: timeout) else { return false }
            found.tap()
            if let open = item(same, ["打开", "打開", "開啟", "Open"], in: [app.navigationBars.buttons], timeout: 1), open.isEnabled { open.tap() }
            return true
        }
        func folder(timeout: TimeInterval) -> XCUIElement? { item(starts, ["Tacito 测试"], in: [app.cells], timeout: timeout) }

        if pick() { return nil }
        // 停在某个文件夹里时，点一下「浏览」回到上一层，再点一下到最上面
        for _ in 0..<4 {
            if folder(timeout: 1) != nil { break }
            if let phone = item(same, ["我的 iPhone", "我的iPhone", "On My iPhone"], in: [app.cells], timeout: 2) {
                phone.tap()
                break
            }
            guard let tab = item(same, ["浏览", "瀏覽", "Browse"], in: [app.tabBars.buttons, app.buttons], timeout: 3) else { return "选文件页上没有「浏览」" }
            tab.tap()
        }
        // 文件夹多的时候要往下翻
        var place = folder(timeout: 4)
        for _ in 0..<5 where place == nil {
            app.swipeUp()
            place = folder(timeout: 1)
        }
        guard let testFolder = place else { return "选文件页上没有「Tacito 测试」文件夹" }
        testFolder.tap()
        return pick() ? nil : "「Tacito 测试」文件夹里没有这个文件"
    }

    /// 等通知横幅收起来再截：横幅会挡住标题栏，里面是用户自己的消息。连着来消息的最多等大约 2 分钟，还在就不截，是 nil
    @MainActor
    private static func cleanScreenshot() -> XCUIScreenshot? {
        let banner = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            .descendants(matching: .any).matching(identifier: "NotificationShortLookView").firstMatch
        for _ in 0..<8 {
            _ = banner.waitForNonExistence(timeout: 15)
            let shot = XCUIScreen.main.screenshot()
            if !banner.exists { return shot }
        }
        return nil
    }

    enum Gesture { case tap, tapLeading, swipeLeft, swipeRight, longPress }

    /// 「左滑:现金」→（左滑，现金）；冒号中英文都认
    static func gesture(_ name: String) -> (Gesture, String) {
        let table: [(String, Gesture)] = [("点左", .tapLeading), ("左滑", .swipeLeft), ("右滑", .swipeRight), ("长按", .longPress)]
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
    private func find(_ app: XCUIApplication, _ name: String, timeout: TimeInterval = 6) -> XCUIElement? {
        let predicates = [
            NSPredicate(format: "label == %@", name),
            NSPredicate(format: "label BEGINSWITH %@", name),
            NSPredicate(format: "label CONTAINS %@", name),
        ]
        // 等转场：第一种多等一会儿，后面的只看当下
        _ = app.descendants(matching: .any).matching(predicates[2]).firstMatch.waitForExistence(timeout: timeout)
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
