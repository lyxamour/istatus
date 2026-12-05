import Foundation

/// 菜单栏状态项同步的 Op 规划（深模块，候选 5）：输入 config、读数与当前状态项清单，
/// 输出对状态项端口（StatusItemPort）的增删改指令序列。纯逻辑可单测；NSStatusItem 执行在
/// App 壳（生产 adapter），IstatusCore 测试用内存 fake 驱动同一套 Op 词汇。
public enum MenuBarSyncPlan {
    /// 状态项端口：Op 的执行端 seam。生产 adapter 在 App（StatusBarPort，操作 NSStatusItem）；
    /// 测试 adapter 为内存 fake。执行顺序契约：remove → resetPositions → create → updateItem。
    public protocol StatusItemPort: AnyObject {
        /// 当前已存在的状态项（自动保存名）清单，规划输入之一。
        var currentNames: [String] { get }
        /// 执行一条指令。
        func perform(_ op: Op)
    }

    /// 状态项端口指令。updateItem 的 length 已含旧接线的 `max(plan.length, 1)` 下限。
    public enum Op: Equatable {
        /// 移除状态项（trackingArea 清理与悬停计时取消语义见执行 adapter）。
        case removeItem(name: String)
        /// 清掉 ⌘ 拖动记住的位置（设置顺序变化全量重建时发）。
        case resetPositions(names: [String])
        /// 新建状态项（已按目标顺序倒序排好：系统把新项插在最左）。
        case createItem(name: String)
        /// 摆块视图 + 设宽度 + 记录状态项所属菜单栏项 id。
        case updateItem(name: String, itemID: UUID, length: CGFloat, blocks: [MenuBarRender.BlockFrame])
    }

    /// 各展示块的绘制模型。clockOnly 语义在此：非时间块沿用上次模型（保持各自刷新节拍），
    /// 上次没有才现算；时间块每秒重算。reading 只在需要现算的块上调用
    /// （旧接线两支都会先求值读数再丢弃，此处省掉重用路径的无用计算，渲染结果不变）。
    public static func blockModels(for config: MenuBarConfig, clockOnly: Bool,
                                   previous: [UUID: MenuBarRender.BlockModel],
                                   reading: (DisplayBlock) -> MetricReading?) -> [UUID: MenuBarRender.BlockModel] {
        Dictionary(uniqueKeysWithValues: config.items.flatMap(\.blocks).map { block in
            if clockOnly, block.metric != .clockTime, let last = previous[block.id] { return (block.id, last) }
            return (block.id, MenuBarRender.model(for: block, reading: reading(block)))
        })
    }

    /// 增删改指令序列（旧 refreshMenuBar 接线的规划段，行为逐行对应）：
    /// remove 先移除；设置里的顺序变了全量重建并清位置记忆；否则只增删差集；
    /// updateItem 与计划顺序一致。names 为目标自动保存名顺序（执行壳据此更新 appliedOrder）。
    public static func itemOps(config: MenuBarConfig, autoWidths: [UUID: CGFloat],
                               currentNames: [String], appliedOrder: [String]?) -> (ops: [Op], names: [String]) {
        let plans = MenuBarRender.plan(config, autoWidths: autoWidths).filter { !$0.blocks.isEmpty }
        let names = plans.map { MenuBarRender.autosaveName(for: $0.itemID) }
        let orderChanged = appliedOrder.map { MenuBarLayout.visibleOrderChanged(from: $0, to: names) } ?? false
        let sync = MenuBarLayout.sync(current: currentNames, target: names, orderChanged: orderChanged)
        var ops: [Op] = sync.remove.map { .removeItem(name: $0) }
        if sync.resetPositions { ops.append(.resetPositions(names: names)) }
        ops += sync.create.map { .createItem(name: $0) }
        for (plan, name) in zip(plans, names) {
            ops.append(.updateItem(name: name, itemID: plan.itemID, length: max(plan.length, 1), blocks: plan.blocks))
        }
        return (ops, names)
    }
}
