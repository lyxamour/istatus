import XCTest
@testable import IstatusCore

/// Op 规划纯逻辑（候选 5）：blockModels 的 clockOnly 语义 + itemOps 的增删改指令序列。
/// FakePort = StatusItemPort seam 的内存 adapter，与 App 的 NSStatusItem 执行端同词汇。
final class MenuBarSyncPlanTests: XCTestCase {
    private final class FakePort: MenuBarSyncPlan.StatusItemPort {
        struct Item {
            var itemID: UUID?
            var length: CGFloat?
            var blocks: [MenuBarRender.BlockFrame] = []
        }
        private(set) var items: [String: Item] = [:]
        private(set) var removed: [String] = []
        private(set) var created: [String] = []
        private(set) var resets: [[String]] = []
        var currentNames: [String] { items.keys.sorted() }

        func perform(_ op: MenuBarSyncPlan.Op) {
            switch op {
            case .removeItem(let name): items[name] = nil; removed.append(name)
            case .resetPositions(let names): resets.append(names)
            case .createItem(let name): items[name] = Item(); created.append(name)
            case .updateItem(let name, let itemID, let length, let blocks):
                items[name]?.itemID = itemID
                items[name]?.length = length
                items[name]?.blocks = blocks
            }
        }
    }

    // ---- blockModels ----

    private func apply(_ ops: [MenuBarSyncPlan.Op], to port: FakePort) {
        for op in ops { port.perform(op) }
    }

    // 全量刷新：每个展示块都现算模型
    func testBlockModelsComputesEveryBlock() {
        let config = MenuBarConfig(items: [MenuBarItem(metrics: [.cpuUsage, .clockTime])])
        var calls = 0
        let models = MenuBarSyncPlan.blockModels(for: config, clockOnly: false, previous: [:]) { _ in
            calls += 1
            return MetricReading(parts: [])
        }
        XCTAssertEqual(calls, 2)
        for block in config.items[0].blocks {
            XCTAssertEqual(models[block.id], MenuBarRender.model(for: block, reading: MetricReading(parts: [])))
        }
    }

    // clockOnly：非时间块沿用上次模型（保持各自刷新节拍），读数不再求值；时间块每秒重算
    func testClockOnlyReusesPreviousNonClockModels() {
        let config = MenuBarConfig(items: [MenuBarItem(metrics: [.cpuUsage, .clockTime])])
        let blocks = config.items[0].blocks
        let cpu = blocks.first { $0.metric != .clockTime }!
        let clock = blocks.first { $0.metric == .clockTime }!
        let last = MenuBarRender.model(for: cpu, reading: MetricReading(parts: []))
        var calls = 0
        let models = MenuBarSyncPlan.blockModels(for: config, clockOnly: true, previous: [cpu.id: last]) { _ in
            calls += 1
            return MetricReading(parts: [])
        }
        XCTAssertEqual(calls, 1, "只有时间块现算")
        XCTAssertEqual(models[cpu.id], last, "非时间块沿用上次模型")
        XCTAssertNotNil(models[clock.id])
    }

    // clockOnly 但上次没有该块模型（新块）：照常现算
    func testClockOnlyComputesMissingPreviousModels() {
        let config = MenuBarConfig(items: [MenuBarItem(metrics: [.cpuUsage])])
        var calls = 0
        let models = MenuBarSyncPlan.blockModels(for: config, clockOnly: true, previous: [:]) { _ in
            calls += 1
            return MetricReading(parts: [])
        }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(models.count, 1)
    }

    // ---- itemOps ----

    // 新增菜单栏项：create + updateItem（无删、不清位置）
    func testAddCreatesAndUpdates() {
        let config = MenuBarConfig(items: [MenuBarItem(metrics: [.cpuUsage])])
        let (ops, names) = MenuBarSyncPlan.itemOps(config: config, autoWidths: [:], currentNames: [], appliedOrder: nil)
        XCTAssertEqual(names.count, 1)
        XCTAssertEqual(ops, [.createItem(name: names[0]),
                             .updateItem(name: names[0], itemID: config.items[0].id, length: 1,
                                         blocks: [MenuBarRender.BlockFrame(blockID: config.items[0].blocks[0].id, x: 0, width: 0)])],
                           "零宽无 autoWidth：length 落到下限 1")
    }

    // 撤掉菜单栏项：只删，不动其余
    func testRemoveOnlyRemoves() {
        let names = names2(MenuBarConfig(items: [MenuBarItem(metrics: [.cpuUsage])]))
        let (ops, _) = MenuBarSyncPlan.itemOps(config: MenuBarConfig(items: []),
                                               autoWidths: [:], currentNames: names, appliedOrder: names)
        XCTAssertEqual(ops, [.removeItem(name: names[0])])
    }

    // 内容不变（读数变了模型也变）：只 updateItem，无增删、不清位置
    func testUnchangedOnlyUpdates() {
        let config = MenuBarConfig(items: [MenuBarItem(metrics: [.cpuUsage])])
        let port = FakePort()
        let (first, names) = MenuBarSyncPlan.itemOps(config: config, autoWidths: [:], currentNames: [], appliedOrder: nil)
        apply(first, to: port)
        let (ops, again) = MenuBarSyncPlan.itemOps(config: config, autoWidths: [:],
                                                   currentNames: port.currentNames, appliedOrder: names)
        XCTAssertEqual(again, names)
        XCTAssertEqual(ops.count, 1, "只剩 updateItem")
        if case .updateItem = ops[0] {} else { XCTFail("应为 updateItem，实际 \(ops[0])") }
        let removedBefore = port.removed.count, createdBefore = port.created.count, resetsBefore = port.resets.count
        apply(ops, to: port)
        XCTAssertEqual(port.removed.count, removedBefore)
        XCTAssertEqual(port.created.count, createdBefore)
        XCTAssertEqual(port.resets.count, resetsBefore)
    }

    // 设置里换序：全量重建 + 清 ⌘ 拖动位置；create 已按目标顺序倒序排好
    func testOrderChangeRebuildsAllAndResetsPositions() {
        let cpuItem = MenuBarItem(metrics: [.cpuUsage])
        let ramItem = MenuBarItem(metrics: [.memUsage])
        let first = MenuBarConfig(items: [cpuItem, ramItem])
        let (_, oldNames) = MenuBarSyncPlan.itemOps(config: first, autoWidths: [:], currentNames: [], appliedOrder: nil)
        let port = FakePort()
        apply(oldNames.map { MenuBarSyncPlan.Op.createItem(name: $0) }, to: port)
        let cpuName = MenuBarRender.autosaveName(for: cpuItem.id)
        let ramName = MenuBarRender.autosaveName(for: ramItem.id)
        // 旧顺序 [cpu, ram]，新顺序 [ram, cpu] → 顺序变化
        let swapped = MenuBarConfig(items: [ramItem, cpuItem])
        let (ops, newNames) = MenuBarSyncPlan.itemOps(config: swapped, autoWidths: [:],
                                                      currentNames: port.currentNames, appliedOrder: oldNames)
        XCTAssertEqual(newNames, [ramName, cpuName])
        XCTAssertEqual(ops.filter { if case .removeItem = $0 { return true }; return false }.count, 2)
        XCTAssertEqual(ops.filter { if case .createItem = $0 { return true }; return false }.count, 2)
        XCTAssertTrue(ops.contains(.resetPositions(names: newNames)))
        // create 倒序：目标 [ram, cpu] → 创建序 [cpu, ram]
        let createdOrder = ops.compactMap { if case .createItem(let n) = $0 { return n }; return nil }
        XCTAssertEqual(createdOrder, [cpuName, ramName])
        // fake 端口走完一轮后，itemID 对位正确
        apply(ops, to: port)
        XCTAssertEqual(port.items[cpuName]?.itemID, cpuItem.id)
        XCTAssertEqual(port.items[ramName]?.itemID, ramItem.id)
        XCTAssertEqual(Set(port.items.keys), Set(newNames))
    }

    // 空 config：全部状态项移除，无 update、无位置清理（无可见项变化不算顺序变化）
    func testEmptyConfigRemovesAll() {
        let (ops, names) = MenuBarSyncPlan.itemOps(config: MenuBarConfig(items: []),
                                                   autoWidths: [:], currentNames: ["a", "b"], appliedOrder: nil)
        XCTAssertEqual(names, [])
        XCTAssertEqual(ops, [.removeItem(name: "a"), .removeItem(name: "b")])
    }

    // 宽度与间距：autoWidths 参与计划，length = 各块宽 + 块间距
    func testLengthUsesWidthsAndGap() {
        let item = MenuBarItem(metrics: [.cpuUsage, .memUsage])
        let config = MenuBarConfig(items: [item], blockGap: 3)
        let widths = [item.blocks[0].id: CGFloat(20), item.blocks[1].id: CGFloat(30)]
        let (ops, names) = MenuBarSyncPlan.itemOps(config: config, autoWidths: widths, currentNames: [], appliedOrder: nil)
        guard case .updateItem(_, _, let length, let blocks)? = ops.last else { return XCTFail("缺 updateItem") }
        XCTAssertEqual(length, 53)
        XCTAssertEqual(blocks.map { $0.x as CGFloat }, [0, 23])
        XCTAssertEqual(blocks.map { $0.width as CGFloat }, [20, 30])
        XCTAssertEqual(names, [MenuBarRender.autosaveName(for: item.id)])
    }

    // 无块的菜单栏项不产生状态项（plan 过滤空块）
    func testItemWithoutBlocksIsSkipped() {
        let empty = MenuBarItem(metrics: [])
        let (ops, names) = MenuBarSyncPlan.itemOps(config: MenuBarConfig(items: [empty]),
                                                   autoWidths: [:], currentNames: [], appliedOrder: nil)
        XCTAssertEqual(names, [])
        XCTAssertEqual(ops, [])
    }

    private func names2(_ config: MenuBarConfig) -> [String] {
        config.items.map { MenuBarRender.autosaveName(for: $0.id) }
    }
}
