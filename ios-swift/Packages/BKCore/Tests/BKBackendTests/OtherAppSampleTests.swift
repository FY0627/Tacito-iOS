import Foundation
import XCTest
@testable import BKBackend

/// 用户从别家 App 导出的真样本（计划 R02、R04、R05 的验收）。样本只在本机：工作区根目录的 `import-samples/<App 名>/`，
/// 哪个仓库都不进；`check-local.sh` 看到有就挂进来，设 `OTHER_APP_SAMPLES_DIR`。没有就跳过。
/// 断言里只写样本里编的账户名和金额（样本清单让用户编的），不写真账。
final class OtherAppSampleTests: XCTestCase {
    private var samples: URL!
    private var folder: URL!

    override func setUpWithError() throws {
        guard let dir = ProcessInfo.processInfo.environment["OTHER_APP_SAMPLES_DIR"], !dir.isEmpty else {
            throw XCTSkip("没有本机样本（OTHER_APP_SAMPLES_DIR）")
        }
        samples = URL(fileURLWithPath: dir)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("other-samples-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    /// 某家样本文件夹里的文件（没有就跳过）
    func files(_ app: String) throws -> [URL] {
        let dir = samples.appendingPathComponent(app)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        let urls = names.filter { !$0.hasPrefix(".") }.sorted().map { dir.appendingPathComponent($0) }
        if urls.isEmpty { throw XCTSkip("没有\(app)的样本") }
        return urls
    }

    func recognize(_ url: URL) throws -> OtherAppFile? {
        OtherAppFile.recognize(try ForeignFile.read(url, work: folder.appendingPathComponent(UUID().uuidString + ".db")))
    }

    func testQianwanSamplesAreRecognized() throws {
        for url in try files("千万记账") where url.pathExtension == "db" {
            XCTAssertEqual(try recognize(url)?.app, .qianwan, url.lastPathComponent)
        }
    }

    func testQianjiSamplesAreRecognized() throws {
        for url in try files("钱迹") where url.pathExtension == "xlsx" {
            guard case .qianji(let sheet) = try recognize(url) else { return XCTFail("没认出 \(url.lastPathComponent)") }
            XCTAssertTrue(sheet.hasID)
            XCTAssertFalse(sheet.rows.isEmpty)
        }
    }
}
