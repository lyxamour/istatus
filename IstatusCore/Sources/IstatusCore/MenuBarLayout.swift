import Foundation

/// 菜单栏布局纯逻辑：设置里的顺序 ∩ 启用状态 → 要显示的模块，再按显示模式给出状态项计划。
public enum MenuBarLayout {
    /// single：每个启用模块一个状态项；combined：一个状态项内含全部段。
    public enum Mode: Equatable {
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
}
