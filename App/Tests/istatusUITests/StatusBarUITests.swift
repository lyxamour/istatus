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

    // #37：从面板齿轮打开设置窗口，侧栏 9 页（通用、调度、7 个模块页）都在
    func testSettingsWindowHasNinePages() {
        let app = XCUIApplication()
        app.launchArguments = ["-tray.barMode", "single"]
        app.launch()
        XCTAssertTrue(app.statusItems.firstMatch.waitForExistence(timeout: 15), "菜单栏状态项应存在")
        app.statusItems.firstMatch.click()
        let open = app.buttons["设置…（⌘,）"]
        XCTAssertTrue(open.waitForExistence(timeout: 5), "面板应有设置入口")
        open.click()
        for page in ["general", "schedule", "cpu", "ram", "gpu", "load", "disk", "net", "probe"] {
            XCTAssertTrue(app.buttons["settings.page.\(page)"].waitForExistence(timeout: 5), "设置侧栏缺少 \(page) 页")
        }
        app.terminate()
    }
}
