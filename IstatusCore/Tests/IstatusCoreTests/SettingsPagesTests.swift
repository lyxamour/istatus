import XCTest
@testable import IstatusCore

final class SettingsPagesTests: XCTestCase {
    override func setUp() {
        L10n.sync(.zhHans)  // 译文表填充后 CI 英文 locale 下仍按中文原文断言
        super.setUp()
    }

    override func tearDown() {
        L10n.sync(.zhHans)
        super.tearDown()
    }

    // 侧栏四页：菜单栏、用量提示与调度（合并页）、主题、通用（语言）；菜单栏在首位
    func testSidebarHasMenuBarUsageScheduleThemeAndGeneral() {
        XCTAssertEqual(SettingsPage.allCases.map(\.title), ["菜单栏", "用量提示与调度", "主题", "通用"])
    }
}
