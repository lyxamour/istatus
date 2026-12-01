import Foundation

/// 设置窗口页面（v3.1 稿 renderSide）：通用、调度，加 7 个模块页；模块页在侧栏里按菜单栏顺序排列。
public enum SettingsPage: Hashable {
    case general, schedule
    case module(AppSettings.Module)

    /// 侧栏页面列表：设置里的菜单栏顺序是唯一来源，拖动排序后侧栏同步重排。
    public static func sidebar(order: [AppSettings.Module]) -> [SettingsPage] {
        [.general, .schedule] + order.map { .module($0) }
    }

    public var title: String {
        switch self {
        case .general: return "通用"
        case .schedule: return "调度"
        case .module(let module): return module.displayName
        }
    }
}

extension AppSettings.Module {
    public var displayName: String {
        switch self {
        case .cpu: return "CPU"
        case .ram: return "内存"
        case .net: return "网络"
        case .load: return "负载"
        case .disk: return "磁盘"
        case .gpu: return "GPU"
        case .probe: return "拨测"
        }
    }

    /// 托盘可选「文字 / 图形」；磁盘、拨测只有文字格式（稿 MODS.fmt）。
    public var hasFormatChoice: Bool { self != .disk && self != .probe }
}

extension AppSettings {
    /// 把模块移到第 index 项（0 起，越界夹到两端）；检查器「位置」菜单用（稿 moveTo）。
    public func move(_ module: Module, to index: Int) {
        var order = moduleOrder.filter { $0 != module }
        order.insert(module, at: min(max(index, 0), order.count))
        moduleOrder = order
    }

    /// ⌥-点侧栏模块图标：切换该模块启用（稿 renderSide altKey）。
    public func toggleEnabled(_ module: Module) {
        setEnabled(module, !isEnabled(module))
    }
}
