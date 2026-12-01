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

    // #40：单独模式自动保存名按模块固定；合并模式只有一个名字
    func testAutosaveNames() {
        let widths: [AppSettings.Module: CGFloat] = [.net: 40, .cpu: 30]
        let single = MenuBarLayout.plan(order: order, enabled: [.cpu, .net], widths: widths, mode: .single)
        XCTAssertEqual(single.map { MenuBarLayout.autosaveName(for: $0, mode: .single) }, ["istatus.net", "istatus.cpu"])
        let combined = MenuBarLayout.plan(order: order, enabled: [.cpu, .net], widths: widths, mode: .combined)
        XCTAssertEqual(combined.map { MenuBarLayout.autosaveName(for: $0, mode: .combined) }, ["istatus.combined"])
    }

    // 启用 / 关闭模块只增删对应状态项，不动其余项和 ⌘ 拖动位置
    func testSyncOnlyAddsAndRemovesDifference() {
        let sync = MenuBarLayout.sync(current: ["istatus.net", "istatus.cpu"],
                                      target: ["istatus.net", "istatus.disk", "istatus.ram"], orderChanged: false)
        XCTAssertEqual(sync, MenuBarLayout.ItemSync(remove: ["istatus.cpu"], create: ["istatus.ram", "istatus.disk"], resetPositions: false))
    }

    // 切换模式：旧状态项全部移除、按新计划建，一次完成
    func testSyncModeSwitchReplacesAllItems() {
        let toCombined = MenuBarLayout.sync(current: ["istatus.net", "istatus.cpu"], target: ["istatus.combined"], orderChanged: false)
        XCTAssertEqual(toCombined.remove, ["istatus.net", "istatus.cpu"])
        XCTAssertEqual(toCombined.create, ["istatus.combined"])
        let toSingle = MenuBarLayout.sync(current: ["istatus.combined"], target: ["istatus.net", "istatus.cpu"], orderChanged: false)
        XCTAssertEqual(toSingle.remove, ["istatus.combined"])
        XCTAssertEqual(toSingle.create, ["istatus.cpu", "istatus.net"]) // 倒序创建 → 左到右 net、cpu
    }

    // 设置里改顺序：覆盖 ⌘ 拖动过的位置，全部按新顺序重建
    func testSyncOrderChangeRebuildsAndResetsPositions() {
        let sync = MenuBarLayout.sync(current: ["istatus.net", "istatus.cpu"],
                                      target: ["istatus.cpu", "istatus.net"], orderChanged: true)
        XCTAssertEqual(sync, MenuBarLayout.ItemSync(remove: ["istatus.net", "istatus.cpu"],
                                                    create: ["istatus.net", "istatus.cpu"], resetPositions: true))
    }

    // 只比可见项相对顺序：挪已关闭模块、启用 / 关闭都不算顺序变化（不清 ⌘ 拖动位置）
    func testVisibleOrderChangedIgnoresHiddenModulesAndToggles() {
        XCTAssertFalse(MenuBarLayout.visibleOrderChanged(from: [.cpu, .ram, .net], to: [.cpu, .ram, .net]))
        XCTAssertFalse(MenuBarLayout.visibleOrderChanged(from: [.cpu, .ram, .net], to: [.cpu, .gpu, .ram, .net]))
        XCTAssertFalse(MenuBarLayout.visibleOrderChanged(from: [.cpu, .ram, .net], to: [.cpu, .net]))
        XCTAssertTrue(MenuBarLayout.visibleOrderChanged(from: [.cpu, .ram, .net], to: [.ram, .cpu, .net]))
        XCTAssertTrue(MenuBarLayout.visibleOrderChanged(from: [.cpu, .ram, .net], to: [.net, .gpu, .cpu]))
    }
}
