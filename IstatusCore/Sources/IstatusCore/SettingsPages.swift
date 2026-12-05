import Foundation

/// 设置窗口页面：菜单栏（#50，默认页）、用量提示与调度（合并页）、主题；模块页与「合并」页已由 #51 移除。
public enum SettingsPage: Hashable, CaseIterable {
    case menuBar
    case usage, theme

    public var title: String {
        switch self {
        case .menuBar: return "菜单栏"
        case .usage: return "用量提示与调度"
        case .theme: return "主题"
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
