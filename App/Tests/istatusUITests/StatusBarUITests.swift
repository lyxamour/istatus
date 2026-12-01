import XCTest

// UI 自动化第一组：启动 app 断言菜单栏状态项数。
// 注：NSStatusBarButton 的 accessibility identifier 不透出到 XCUITest statusItems 查询，
// 故按数量断言，单模块定位留给后续手动验证。
// 显示模式、7 个模块启用状态与合并菜单栏 / 下拉列表经启动参数（NSArgumentDomain）覆盖，不读也不改用户设置
// （合并列表也给值，App 启动时就不会做首次迁移写入）。
final class StatusBarUITests: XCTestCase {
    private static let modules = ["cpu", "ram", "net", "load", "disk", "gpu", "probe"]

    private func launchApp(mode: String, combinedMenu: [String] = modules) -> XCUIApplication {
        let app = XCUIApplication()
        let modules = Self.modules
        app.launchArguments = ["-tray.barMode", mode, "-settings.skipOnLaunch", "YES",
                               "-combined.bar.modules", "(\(modules.joined(separator: ",")))",
                               "-combined.menu.modules", "(\(combinedMenu.joined(separator: ",")))"]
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

    // #37 / R39b：从面板 ⋮「更多」菜单打开设置窗口，侧栏 10 页（通用、调度、7 个模块页、合并）都在
    func testSettingsWindowHasTenPagesIncludingCombined() {
        let app = launchApp(mode: "single")
        app.statusItems.firstMatch.click()
        let more = app.descendants(matching: .any)["panel.more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5), "面板应有 ⋮ 更多菜单")
        more.click()
        let open = app.menuItems["设置…（⌘,）"]
        XCTAssertTrue(open.waitForExistence(timeout: 5), "更多菜单应有设置入口")
        open.click()
        for page in ["general", "schedule", "cpu", "ram", "gpu", "load", "disk", "net", "probe", "combined"] {
            XCTAssertTrue(app.buttons["settings.page.\(page)"].waitForExistence(timeout: 5), "设置侧栏缺少 \(page) 页")
        }
        app.buttons["settings.page.combined"].click()
        for id in ["settings.combined.enabled", "settings.combined.bar", "settings.combined.menu"] {
            XCTAssertTrue(app.descendants(matching: .any)[id].waitForExistence(timeout: 5), "合并页缺少 \(id)")
        }
        app.terminate()
    }

    // R39c：合并下拉按合并页「下拉」顺序单列显示分区，隐藏的分区不出现；点分区标题在旁边展开该模块完整卡片
    func testCombinedMenuShowsSectionsInConfiguredOrder() {
        let order = ["net", "cpu", "probe"]
        let app = launchApp(mode: "combined", combinedMenu: order)
        app.statusItems.firstMatch.click()
        let sections = order.map { app.descendants(matching: .any)["combined.section.\($0)"].firstMatch }
        XCTAssertTrue(sections[0].waitForExistence(timeout: 5), "合并下拉应有网络分区")
        let tops = sections.map(\.frame.minY)
        print("R39 combined sections:", zip(order, tops).map { "\($0)@\(Int($1))" }.joined(separator: " "))
        XCTAssertEqual(tops, tops.sorted(), "分区应自上而下按 \(order) 排列")
        XCTAssertEqual(Set(tops).count, order.count)
        for hidden in Set(Self.modules).subtracting(order) {
            XCTAssertFalse(app.descendants(matching: .any)["combined.section.\(hidden)"].exists, "隐藏的 \(hidden) 分区不应出现")
        }
        let more = app.descendants(matching: .any).matching(identifier: "panel.more")
        XCTAssertEqual(more.count, 1, "只有合并下拉底行的 ⋮")
        sections[1].click()
        let flyout = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 2"), object: more)
        XCTAssertEqual(XCTWaiter().wait(for: [flyout], timeout: 5), .completed, "点 CPU 分区标题应展开 CPU 完整卡片（带 ⋮）")
        app.terminate()
    }

    // R39d：istatus 不在前台、弹窗开着时再点状态项，弹窗应关闭（不能先关后开）
    func testStatusItemClickClosesPopoverWhenNotFrontmost() {
        for mode in ["single", "combined"] {
            let app = launchApp(mode: mode)
            let frame = app.statusItems.firstMatch.frame
            // XCUIElement.click 会先激活目标 App；改用前台 Finder 的屏幕坐标点状态项，模拟用户在别的 App 里直接点
            let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
            finder.activate()
            let item = finder.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX - finder.frame.minX, dy: frame.midY - finder.frame.minY))
            let more = app.descendants(matching: .any)["panel.more"].firstMatch
            item.click()
            XCTAssertTrue(more.waitForExistence(timeout: 5), "\(mode)：首次点击应弹出面板")
            item.click()
            let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: more)
            XCTAssertEqual(XCTWaiter().wait(for: [closed], timeout: 3), .completed, "\(mode)：再次点击应关闭面板")
            Thread.sleep(forTimeInterval: 1) // 先关后开的重开发生在鼠标抬起之后，留出时间
            XCTAssertFalse(more.exists, "\(mode)：面板关闭后不应被重新打开")
            app.terminate()
        }
    }
}
