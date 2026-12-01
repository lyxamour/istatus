import XCTest
@testable import IstatusCore

final class SettingsPagesTests: XCTestCase {
    // #51：侧栏只剩菜单栏、通用、调度三页，菜单栏在首位
    func testSidebarHasMenuBarGeneralSchedule() {
        XCTAssertEqual(SettingsPage.allCases.map(\.title), ["菜单栏", "通用", "调度"])
    }
}
