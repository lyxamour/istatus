import XCTest
@testable import IstatusCore

/// 状态项增删：按自动保存名比较当前与目标。
final class MenuBarLayoutTests: XCTestCase {
    // 增删菜单栏项只增删对应状态项，不动其余项和 ⌘ 拖动位置
    func testSyncOnlyAddsAndRemovesDifference() {
        let sync = MenuBarLayout.sync(current: ["istatus.net", "istatus.cpu"],
                                      target: ["istatus.net", "istatus.disk", "istatus.ram"], orderChanged: false)
        XCTAssertEqual(sync, MenuBarLayout.ItemSync(remove: ["istatus.cpu"], create: ["istatus.ram", "istatus.disk"], resetPositions: false))
    }

    // 设置里改顺序：覆盖 ⌘ 拖动过的位置，全部按新顺序重建
    func testSyncOrderChangeRebuildsAndResetsPositions() {
        let sync = MenuBarLayout.sync(current: ["istatus.net", "istatus.cpu"],
                                      target: ["istatus.cpu", "istatus.net"], orderChanged: true)
        XCTAssertEqual(sync, MenuBarLayout.ItemSync(remove: ["istatus.net", "istatus.cpu"],
                                                    create: ["istatus.net", "istatus.cpu"], resetPositions: true))
    }

    // 只比两次都存在的项的相对顺序：增删项不算顺序变化（不清 ⌘ 拖动位置）
    func testVisibleOrderChangedIgnoresAddedAndRemovedItems() {
        XCTAssertFalse(MenuBarLayout.visibleOrderChanged(from: ["a", "b", "c"], to: ["a", "b", "c"]))
        XCTAssertFalse(MenuBarLayout.visibleOrderChanged(from: ["a", "b", "c"], to: ["a", "x", "b", "c"]))
        XCTAssertFalse(MenuBarLayout.visibleOrderChanged(from: ["a", "b", "c"], to: ["a", "c"]))
        XCTAssertTrue(MenuBarLayout.visibleOrderChanged(from: ["a", "b", "c"], to: ["b", "a", "c"]))
        XCTAssertTrue(MenuBarLayout.visibleOrderChanged(from: ["a", "b", "c"], to: ["c", "x", "a"]))
    }
}
