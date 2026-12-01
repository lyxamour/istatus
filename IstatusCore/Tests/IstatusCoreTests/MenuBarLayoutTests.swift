import XCTest
@testable import IstatusCore

/// #36：菜单栏「顺序 ∩ 启用」得出要显示的模块，并按显示模式给出状态项计划。
final class MenuBarLayoutTests: XCTestCase {
    private let order: [AppSettings.Module] = [.net, .cpu, .disk, .ram]

    // 关闭的模块不出现，顺序跟设置里的 order 走，而不是跟启用列表的顺序走
    func testModulesFollowOrderAndDropDisabled() {
        let modules = MenuBarLayout.modules(order: order, enabled: [.ram, .cpu, .net])
        XCTAssertEqual(modules, [.net, .cpu, .ram])
    }

    // 单独模式：每个启用模块一个状态项，按 order 排，各自从 0 起、长度 = 该段宽度
    func testSinglePlanHasOneItemPerEnabledModule() {
        let plan = MenuBarLayout.plan(order: order, enabled: [.ram, .cpu, .net],
                                      widths: [.net: 40, .cpu: 30, .ram: 20], mode: .single)
        XCTAssertEqual(plan.count, 3)
        XCTAssertEqual(plan.map { $0.segments.map(\.module) }, [[.net], [.cpu], [.ram]])
        XCTAssertEqual(plan.map(\.length), [40, 30, 20])
        XCTAssertEqual(plan.map { $0.segments[0].x }, [0, 0, 0])
    }

    // 合并模式：一个状态项，段数 = 启用模块数，段依次排开，分隔线落在段与段之间
    func testCombinedPlanHasOneItemWithAllSegments() {
        let plan = MenuBarLayout.plan(order: order, enabled: [.ram, .cpu, .net],
                                      widths: [.net: 40, .cpu: 30, .ram: 20], mode: .combined)
        XCTAssertEqual(plan.count, 1)
        XCTAssertEqual(plan[0].segments.map(\.module), [.net, .cpu, .ram])
        XCTAssertEqual(plan[0].segments.map(\.x), [0, 40, 70])
        XCTAssertEqual(plan[0].length, 90)
        XCTAssertEqual(plan[0].dividers, [40, 70])
    }

    // 还没有托盘快照（无宽度）的模块跳过；全部没有时合并模式也不出空状态项
    func testModulesWithoutWidthAreSkipped() {
        let plan = MenuBarLayout.plan(order: order, enabled: [.ram, .cpu, .net],
                                      widths: [.cpu: 30], mode: .combined)
        XCTAssertEqual(plan.map { $0.segments.map(\.module) }, [[.cpu]])
        XCTAssertEqual(MenuBarLayout.plan(order: order, enabled: [.ram], widths: [:], mode: .combined), [])
    }
}
