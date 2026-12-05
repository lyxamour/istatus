import XCTest
@testable import IstatusCore

final class SettingsPagesTests: XCTestCase {
    // 侧栏三页：菜单栏、用量提示与调度（合并页）、主题；菜单栏在首位
    func testSidebarHasMenuBarUsageScheduleAndTheme() {
        XCTAssertEqual(SettingsPage.allCases.map(\.title), ["菜单栏", "用量提示与调度", "主题"])
    }
}
