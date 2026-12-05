import Foundation

/// 设置窗口页面：菜单栏（#50，默认页）、用量提示与调度（合并页）、主题、通用（语言）；模块页与「合并」页已由 #51 移除。
public enum SettingsPage: Hashable, CaseIterable {
    case menuBar
    case usage, theme, general

    public var title: String {
        switch self {
        case .menuBar: return L10n.str("菜单栏")
        case .usage: return L10n.str("用量提示与调度")
        case .theme: return L10n.str("主题")
        case .general: return L10n.str("通用")
        }
    }
}

extension AppSettings.Module {
    public var displayName: String {
        switch self {
        case .cpu: return "CPU"
        case .ram: return L10n.str("内存")
        case .net: return L10n.str("网络")
        case .load: return L10n.str("负载")
        case .disk: return L10n.str("磁盘")
        case .gpu: return "GPU"
        case .probe: return L10n.str("拨测")
        case .clock: return L10n.str("时间")
        }
    }
}
