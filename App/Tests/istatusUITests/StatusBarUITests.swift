import XCTest

// UI 自动化第一组：启动 app 断言菜单栏状态项存在。
// 注：NSStatusBarButton 的 accessibility identifier 不透出到 XCUITest statusItems 查询，
// 故按数量断言（默认六模块全开），单模块定位留给后续手动验证。
final class StatusBarUITests: XCTestCase {
    func testStatusBarItemsExist() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.statusItems.firstMatch.waitForExistence(timeout: 15), "菜单栏状态项应存在")
        let count = app.statusItems.count
        XCTAssertGreaterThanOrEqual(count, 2, "默认应有多枚状态项（六模块全开），实际 \(count)")
        app.terminate()
    }
}
