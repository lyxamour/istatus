import XCTest
@testable import IstatusCore

/// C2 下沉：下拉窗口生命周期决策（hover 3 秒计时、激活竞态窗口、popoverShouldClose）；
/// NSPopover / Timer 在 App 侧转发，这里只测决策。
final class DropdownLifecycleTests: XCTestCase {
    func testHoverIntervalIsThreeSeconds() {
        XCTAssertEqual(DropdownLifecycle.hoverInterval, 3)
    }

    // hover 超时判定：该项已弹不重复弹；开在别的项、或刚被关掉时都可弹
    func testHoverPresentsOnlyWhenItemNotAlreadyShown() {
        XCTAssertTrue(DropdownLifecycle.shouldPresent(item: "a", openItem: nil, isShown: false))
        XCTAssertTrue(DropdownLifecycle.shouldPresent(item: "a", openItem: "b", isShown: true))
        XCTAssertFalse(DropdownLifecycle.shouldPresent(item: "a", openItem: "a", isShown: true))
        XCTAssertTrue(DropdownLifecycle.shouldPresent(item: "a", openItem: "a", isShown: false))
    }

    // 同项重复悬停：mouseExited 只作废计时项一致的退出
    func testHoverCancelOnlyForMatchingItem() {
        XCTAssertTrue(DropdownLifecycle.shouldCancelHover(exitItem: "a", hoverItem: "a"))
        XCTAssertFalse(DropdownLifecycle.shouldCancelHover(exitItem: "b", hoverItem: "a"))
        XCTAssertFalse(DropdownLifecycle.shouldCancelHover(exitItem: "b", hoverItem: nil))
    }

    // 激活竞态窗口（now 注入）：同项 + 未弹 + 距失焦自动关闭 < 0.3s 的点击视为「收起」；恰满 0.3s 不再吞
    func testActivationRaceWindowBoundary() {
        let closed = Date(timeIntervalSinceReferenceDate: 0)
        func action(_ offset: TimeInterval, shown: Bool = false, item: String = "a", open: String? = "a") -> DropdownLifecycle.ToggleAction {
            DropdownLifecycle.toggleAction(item: item, openItem: open, isShown: shown,
                                           activationClosedAt: closed, now: closed.addingTimeInterval(offset))
        }
        XCTAssertEqual(action(0), .ignore)
        XCTAssertEqual(action(0.065), .ignore) // 实测竞态 ~65ms
        XCTAssertEqual(action(0.299), .ignore)
        XCTAssertEqual(action(0.3), .open)
        // 不同项不受竞态窗口影响
        XCTAssertEqual(action(0, item: "b", open: "a"), .open)
        // 已弹时：同项再点 = 收起；点别的项 = 关旧开新
        XCTAssertEqual(action(0, shown: true, open: "a"), .close)
        XCTAssertEqual(action(0, shown: true, item: "b", open: "a"), .closeAndOpen)
    }

    // popoverShouldClose 各分支：子卡片可见且点击落在子卡片里不收，其余都收
    func testShouldCloseBranches() {
        XCTAssertFalse(DropdownLifecycle.shouldClose(flyoutVisible: true, clickInFlyout: true))
        XCTAssertTrue(DropdownLifecycle.shouldClose(flyoutVisible: true, clickInFlyout: false))
        XCTAssertTrue(DropdownLifecycle.shouldClose(flyoutVisible: false, clickInFlyout: true))
        XCTAssertTrue(DropdownLifecycle.shouldClose(flyoutVisible: false, clickInFlyout: false))
    }
}
