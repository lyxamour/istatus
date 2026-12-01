import XCTest

// UI 自动化第一组：启动 app 断言菜单栏状态项数。
// 注：NSStatusBarButton 的 accessibility identifier 不透出到 XCUITest statusItems 查询，
// 故按数量断言，单模块定位留给后续手动验证。
// 显示模式与 7 个模块启用状态经启动参数（NSArgumentDomain）覆盖，不读也不改用户设置。
final class StatusBarUITests: XCTestCase {
    private func launchApp(mode: String) -> XCUIApplication {
        let app = XCUIApplication()
        let modules = ["cpu", "ram", "net", "load", "disk", "gpu", "probe"]
        app.launchArguments = ["-tray.barMode", mode, "-settings.skipOnLaunch", "YES"]
            + modules.flatMap { ["-module.enabled.\($0)", "YES"] }
        app.launch()
        XCTAssertTrue(app.statusItems.firstMatch.waitForExistence(timeout: 15), "菜单栏状态项应存在")
        return app
    }

    private func statusItemCount(mode: String) -> Int {
        let app = launchApp(mode: mode)
        let count = app.statusItems.count
        app.terminate()
        return count
    }

    // #40：单独模式每个启用模块一项（启动参数让 7 模块全开）
    func testStatusBarItemsExist() {
        XCTAssertEqual(statusItemCount(mode: "single"), 7)
    }

    // #40：合并模式只有一项
    func testCombinedModeHasOneStatusItem() {
        XCTAssertEqual(statusItemCount(mode: "combined"), 1)
    }

    // #37：从面板 ⋮「更多」菜单打开设置窗口，侧栏 9 页（通用、调度、7 个模块页）都在
    func testSettingsWindowHasNinePages() {
        let app = launchApp(mode: "single")
        app.statusItems.firstMatch.click()
        let more = app.descendants(matching: .any)["panel.more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5), "面板应有 ⋮ 更多菜单")
        more.click()
        let open = app.menuItems["设置…（⌘,）"]
        XCTAssertTrue(open.waitForExistence(timeout: 5), "更多菜单应有设置入口")
        open.click()
        for page in ["general", "schedule", "cpu", "ram", "gpu", "load", "disk", "net", "probe"] {
            XCTAssertTrue(app.buttons["settings.page.\(page)"].waitForExistence(timeout: 5), "设置侧栏缺少 \(page) 页")
        }
        app.terminate()
    }
}
