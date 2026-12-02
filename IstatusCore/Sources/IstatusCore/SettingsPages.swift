import Foundation

/// 设置窗口页面：菜单栏（#50，默认页）、通用、调度；模块页与「合并」页已由 #51 移除。
public enum SettingsPage: Hashable, CaseIterable {
    case menuBar
    case general, schedule

    public var title: String {
        switch self {
        case .menuBar: return "菜单栏"
        case .general: return "通用"
        case .schedule: return "调度"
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
        case .clock: return "时间"
        }
    }
}
