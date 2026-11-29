import XCTest
@testable import IstatusCore

final class AppSettingsTests: XCTestCase {
    private var suiteName: String = ""

    private func makeSettings() -> AppSettings {
        suiteName = "test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return AppSettings(defaults: defaults)
    }

    override func tearDown() {
        if !suiteName.isEmpty {
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
        }
    }

    func testDefaults() {
        let settings = makeSettings()
        for module in AppSettings.Module.allCases {
            XCTAssertTrue(settings.isEnabled(module), "\(module) 默认应开启")
        }
        XCTAssertTrue(AppSettings.Module.allCases.contains(.probe)) // 第 7 项「拨测」
        XCTAssertEqual(settings.format(.cpu), .graphic) // CPU 默认图形（进度条）
        XCTAssertEqual(settings.format(.ram), .text) // 其余默认文字
        XCTAssertNil(settings.rateOverride) // 默认自适应
        XCTAssertEqual(settings.curveWindow, 60)
    }

    func testToggleAndFormatPersistAcrossInstances() {
        let settings = makeSettings()
        settings.setEnabled(.net, false)
        settings.setFormat(.cpu, .text)

        let defaults = UserDefaults(suiteName: suiteName)!
        let reloaded = AppSettings(defaults: defaults)
        XCTAssertFalse(reloaded.isEnabled(.net))
        XCTAssertEqual(reloaded.format(.cpu), .text)
        XCTAssertTrue(reloaded.isEnabled(.cpu)) // 其他模块不受影响
    }

    func testRateOverrideRoundTrip() {
        let settings = makeSettings()
        settings.rateOverride = 5
        XCTAssertEqual(settings.rateOverride, 5)
        settings.rateOverride = nil
        XCTAssertNil(settings.rateOverride) // 恢复自适应
    }

    func testCurveWindowPersist() {
        let settings = makeSettings()
        settings.setCurveWindow(300)
        let reloaded = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertEqual(reloaded.curveWindow, 300)
    }
}
