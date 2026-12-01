import XCTest

// UI 自动化第一组：启动 app 断言菜单栏状态项数。
// 注：NSStatusBarButton 的 accessibility identifier 不透出到 XCUITest statusItems 查询，
// 故按数量断言，单模块定位留给后续手动验证。
// 显示模式经启动参数（NSArgumentDomain）覆盖 tray.barMode，不改用户设置。
final class StatusBarUITests: XCTestCase {
    private func statusItemCount(mode: String) -> Int {
        let app = XCUIApplication()
        app.launchArguments = ["-tray.barMode", mode]
        app.launch()
        XCTAssertTrue(app.statusItems.firstMatch.waitForExistence(timeout: 15), "菜单栏状态项应存在")
        let count = app.statusItems.count
        app.terminate()
        return count
    }

    // #40：单独模式每个启用模块一项（默认 7 模块全开）
    func testStatusBarItemsExist() {
        XCTAssertEqual(statusItemCount(mode: "single"), 7)
    }

    // #40：合并模式只有一项
    func testCombinedModeHasOneStatusItem() {
        XCTAssertEqual(statusItemCount(mode: "combined"), 1)
    }
}
