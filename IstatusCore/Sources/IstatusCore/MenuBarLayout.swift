import Foundation

/// 菜单栏布局纯逻辑：设置里的顺序 ∩ 启用状态 → 要显示的模块，再按显示模式给出状态项计划。
public enum MenuBarLayout {
    /// single：每个启用模块一个状态项；combined：一个状态项内含全部段。
    public enum Mode: String, Equatable {
        case single, combined
    }

    /// 状态项内的一段：模块及其在状态项内的横坐标与宽度。
    public struct Segment: Equatable {
        public let module: AppSettings.Module
        public let x: CGFloat
        public let width: CGFloat
    }

    /// 一个状态项的计划：按 order 排的段，length 为各段宽度之和。
    public struct StatusItemPlan: Equatable {
        public let segments: [Segment]
        public var length: CGFloat { segments.reduce(0) { $0 + $1.width } }
        /// 段间分隔线横坐标：除首段外各段的起点。
        public var dividers: [CGFloat] { segments.dropFirst().map(\.x) }
    }

    /// 无宽度的模块（还没有托盘快照）跳过，与原 refreshMenuBar 行为一致。
    public static func plan(order: [AppSettings.Module], enabled: [AppSettings.Module],
                            widths: [AppSettings.Module: CGFloat], mode: Mode) -> [StatusItemPlan] {
        let shown = modules(order: order, enabled: enabled).compactMap { module in widths[module].map { (module, $0) } }
        switch mode {
        case .single:
            return shown.map { StatusItemPlan(segments: [Segment(module: $0.0, x: 0, width: $0.1)]) }
        case .combined:
            guard !shown.isEmpty else { return [] }
            var x: CGFloat = 0
            let segments = shown.map { module, width in
                defer { x += width }
                return Segment(module: module, x: x, width: width)
            }
            return [StatusItemPlan(segments: segments)]
        }
    }

    public static func modules(order: [AppSettings.Module], enabled: [AppSettings.Module]) -> [AppSettings.Module] {
        order.filter { enabled.contains($0) }
    }

    /// 可见项相对顺序是否变了：只比两次都可见的模块，启用 / 关闭（增删）和已关闭模块挪位都不算。
    public static func visibleOrderChanged(from old: [AppSettings.Module], to new: [AppSettings.Module]) -> Bool {
        visibleOrderChanged(from: old.map(\.rawValue), to: new.map(\.rawValue))
    }

    /// 同上，按状态项自动保存名比较（#47：每个菜单栏项一个状态项）。
    public static func visibleOrderChanged(from old: [String], to new: [String]) -> Bool {
        old.filter(new.contains) != new.filter(old.contains)
    }

    /// 状态项的固定自动保存名：单独模式按模块 id（⌘ 拖动后系统按此名记住位置），合并模式只有一项。
    public static func autosaveName(for plan: StatusItemPlan, mode: Mode) -> String {
        mode == .single ? "istatus.\(plan.segments[0].module.rawValue)" : "istatus.combined"
    }

    /// 状态项增删：remove 先移除；create 按创建先后排（系统把新项插在最左，故倒序创建才能左→右 = 计划顺序）。
    public struct ItemSync: Equatable {
        public let remove: [String]
        public let create: [String]
        public let resetPositions: Bool
    }

    /// 设置里的顺序变了（设置窗口是顺序的唯一来源）→ 全部重建并清掉 ⌘ 拖动记住的位置；
    /// 否则只增删差集（启用 / 关闭模块、切换模式都走这里）。
    public static func sync(current: [String], target: [String], orderChanged: Bool) -> ItemSync {
        if orderChanged {
            return ItemSync(remove: current, create: target.reversed(), resetPositions: true)
        }
        return ItemSync(remove: current.filter { !target.contains($0) },
                        create: target.filter { !current.contains($0) }.reversed(),
                        resetPositions: false)
    }
}
