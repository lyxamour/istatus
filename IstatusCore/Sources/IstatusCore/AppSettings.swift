import Foundation

/// v1 设置全集（spec 第 7 节）：每模块开关/显示格式、采样倍率覆盖、popover 默认曲线窗口。
/// UserDefaults 持久；读端（菜单栏 title 闭包、调度器）直接读 UserDefaults，写端（SwiftUI @AppStorage）写同 key。
public final class AppSettings {
    public enum Module: String, CaseIterable {
        case cpu, ram, net, load, disk, gpu, probe
    }
    public enum DisplayFormat: String {
        case text, graphic
    }

    public let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // 默认值：模块全开；CPU 图形（进度条）、其余文字（保留现状）；倍率自适应；曲线窗口 60s
        var defaultsDict: [String: Any] = [
            "sampling.rateOverride": "",
            "popover.curveWindow": 60,
        ]
        for module in Module.allCases {
            defaultsDict["module.enabled.\(module.rawValue)"] = true
            defaultsDict["module.format.\(module.rawValue)"] = (module == .cpu ? DisplayFormat.graphic : .text).rawValue
        }
        defaults.register(defaults: defaultsDict)
    }

    public static let shared = AppSettings()

    // MARK: 每模块开关

    public func isEnabled(_ module: Module) -> Bool {
        defaults.bool(forKey: "module.enabled.\(module.rawValue)")
    }
    public func setEnabled(_ module: Module, _ enabled: Bool) {
        defaults.set(enabled, forKey: "module.enabled.\(module.rawValue)")
    }

    // MARK: 每模块显示格式（文字 / 图形二选一）

    public func format(_ module: Module) -> DisplayFormat {
        DisplayFormat(rawValue: defaults.string(forKey: "module.format.\(module.rawValue)") ?? "") ?? .text
    }
    public func setFormat(_ module: Module, _ format: DisplayFormat) {
        defaults.set(format.rawValue, forKey: "module.format.\(module.rawValue)")
    }

    // MARK: 采样倍率覆盖

    /// nil = 自适应三态（常规 ×5 / 省电·电池 ×5 / 空闲 ×15/×30，空闲地板优先于固定倍率），否则固定倍率（1/5/10）。空字符串哨兵存「自适应」。
    public var rateOverride: Int? {
        get {
            guard let raw = defaults.string(forKey: "sampling.rateOverride"), let value = Int(raw) else { return nil }
            return value
        }
        set { defaults.set(newValue.map(String.init) ?? "", forKey: "sampling.rateOverride") }
    }

    // MARK: popover 默认曲线窗口

    public var curveWindow: TimeInterval {
        TimeInterval(defaults.integer(forKey: "popover.curveWindow"))
    }
    public func setCurveWindow(_ seconds: TimeInterval) {
        defaults.set(Int(seconds), forKey: "popover.curveWindow")
    }
}
