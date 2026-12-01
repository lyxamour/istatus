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
        // 默认值：模块全开、显示迷你图；倍率自适应；曲线窗口 60s
        var defaultsDict: [String: Any] = [
            "sampling.rateOverride": "",
            "popover.curveWindow": 60,
            "tray.barMode": MenuBarLayout.Mode.single.rawValue,
        ]
        for module in Module.allCases {
            defaultsDict["module.enabled.\(module.rawValue)"] = true
            defaultsDict["module.format.\(module.rawValue)"] = DisplayFormat.graphic.rawValue
        }
        defaults.register(defaults: defaultsDict)
        // 合并菜单栏 / 合并下拉首次使用：从单独模式当前「顺序 ∩ 启用」初始化并落盘，此后与单独模式互不影响
        let single = MenuBarLayout.modules(order: moduleOrder, enabled: Module.allCases.filter(isEnabled))
        for key in [Self.combinedBarKey, Self.combinedMenuKey] where defaults.object(forKey: key) == nil {
            defaults.set(single.map(\.rawValue), forKey: key)
        }
        // 菜单栏配置首次使用即落盘默认值，保证项 / 块 id 跨读取稳定
        if defaults.object(forKey: Self.menuBarConfigKey) == nil { menuBarConfig = .makeDefault() }
    }

    static let combinedBarKey = "combined.bar.modules"
    static let combinedMenuKey = "combined.menu.modules"

    private func modules(forKey key: String) -> [Module] {
        var result: [Module] = []
        for name in defaults.stringArray(forKey: key) ?? [] {
            if let module = Module(rawValue: name), !result.contains(module) { result.append(module) }
        }
        return result
    }

    /// 合并模式菜单栏项里显示的模块（按显示顺序；不在列表里 = 不显示），独立于 tray.order / module.enabled.*
    public var combinedBarModules: [Module] {
        get { modules(forKey: Self.combinedBarKey) }
        set { defaults.set(newValue.map(\.rawValue), forKey: Self.combinedBarKey) }
    }

    /// 合并模式下拉里显示的分区（按显示顺序；不在列表里 = 隐藏），独立于菜单栏条与单独模式
    public var combinedMenuModules: [Module] {
        get { modules(forKey: Self.combinedMenuKey) }
        set { defaults.set(newValue.map(\.rawValue), forKey: Self.combinedMenuKey) }
    }

    /// 需要采样的模块：任一处显示即采样（单独模式 = 启用的模块；合并模式 = 合并菜单栏 ∪ 合并下拉），按 allCases 顺序
    public var sampledModules: [Module] {
        let shown = barMode == .single ? Module.allCases.filter(isEnabled) : combinedBarModules + combinedMenuModules
        return Module.allCases.filter(shown.contains)
    }

    public static let shared = AppSettings()

    public enum ThemeChoice: String, CaseIterable {
        case system, dark, light, nord
    }

    public static let defaultModuleOrder: [Module] = [.cpu, .ram, .gpu, .load, .disk, .net, .probe]

    public var moduleOrder: [Module] {
        get {
            let saved = defaults.stringArray(forKey: "tray.order") ?? []
            var result: [Module] = []
            for name in saved {
                if let module = Module(rawValue: name), !result.contains(module) { result.append(module) }
            }
            return result + Self.defaultModuleOrder.filter { !result.contains($0) }
        }
        set { defaults.set(newValue.map(\.rawValue), forKey: "tray.order") }
    }

    /// 菜单栏显示模式：单独显示（默认）/ 合并为一项
    public var barMode: MenuBarLayout.Mode {
        get { MenuBarLayout.Mode(rawValue: defaults.string(forKey: "tray.barMode") ?? "") ?? .single }
        set { defaults.set(newValue.rawValue, forKey: "tray.barMode") }
    }

    public var theme: ThemeChoice {
        get { ThemeChoice(rawValue: defaults.string(forKey: "appearance.theme") ?? "") ?? .system }
        set { defaults.set(newValue.rawValue, forKey: "appearance.theme") }
    }

    private func positive(_ key: String, fallback: Int) -> Int {
        let value = defaults.integer(forKey: key)
        return value > 0 ? value : fallback
    }
    public var warningThreshold: Int { min(99, positive("appearance.warning", fallback: 50)) }
    public var criticalThreshold: Int { max(warningThreshold + 1, min(100, positive("appearance.critical", fallback: 80))) }
    public var normalInterval: Int { positive("sampling.normal", fallback: 5) }
    public var idleACInterval: Int { positive("sampling.idleAC", fallback: 15) }
    public var idleBatteryInterval: Int { positive("sampling.idleBattery", fallback: 30) }
    public var idleThreshold: Int { positive("sampling.idleThreshold", fallback: 300) }
    public var trayInterval: Int { positive("tray.interval", fallback: 15) }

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

    // MARK: 每模块主色（nil = 跟随主题；新键，缺字段即默认）

    public func colorHex(for module: Module) -> UInt32? {
        guard let raw = defaults.string(forKey: "module.color.\(module.rawValue)") else { return nil }
        return UInt32(raw, radix: 16)
    }
    public func setColorHex(_ hex: UInt32?, for module: Module) {
        if let hex {
            defaults.set(String(format: "%06x", hex), forKey: "module.color.\(module.rawValue)")
        } else {
            defaults.removeObject(forKey: "module.color.\(module.rawValue)")
        }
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

/// 双色模块（NET 上/下、DISK 写/读）的次序列色：主色向白（深色底）或向黑（浅色底）混合 70%，
/// 让暗主色（如 #1a7a34）在深色面板上仍与主色、底色可区分。
public enum ModuleColor {
    public static func secondaryVariant(of hex: UInt32, onDark: Bool) -> UInt32 {
        let (target, t) = (onDark ? 255.0 : 0.0, 0.7)
        func mix(_ shift: UInt32) -> UInt32 {
            let c = Double((hex >> shift) & 0xff)
            return UInt32(c + (target - c) * t + 0.5) << shift
        }
        return mix(16) | mix(8) | mix(0)
    }

    /// WCAG 相对亮度（0 黑 … 1 白）
    public static func luminance(_ hex: UInt32) -> Double {
        func channel(_ shift: UInt32) -> Double {
            let c = Double((hex >> shift) & 0xff) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }

    /// WCAG 对比度（1…21）
    public static func contrastRatio(_ a: UInt32, _ b: UInt32) -> Double {
        let (la, lb) = (luminance(a), luminance(b))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// 托盘参照底色（对比度计算用）：取 v3.1 设计稿 progress-v3.md「状态栏字色设计值」表；
    /// 合并模式的底 = 菜单栏叠 12% 灰（CombinedChipView）。
    public static let menuBarLight = UInt32(0xf4f4f6)
    public static let menuBarDark = UInt32(0x1e1e20)
    public static let combinedLight = UInt32(0xe6e6e8)
    public static let combinedDark = UInt32(0x2a2a2b)
    /// 托盘文字（含中性色）可读门槛（稿：≥ 4.6:1）；曲线 / 色块等图形另用 3
    public static let trayTextMinimum = 4.6

    public static func trayBackground(dark: Bool, combined: Bool) -> UInt32 {
        combined ? (dark ? combinedDark : combinedLight) : (dark ? menuBarDark : menuBarLight)
    }

    /// 半透明前景合成到底色上的实际显示色（sRGB 逐通道 alpha 混合）
    public static func composite(_ hex: UInt32, alpha: Double, over background: UInt32) -> UInt32 {
        func mix(_ shift: UInt32) -> UInt32 {
            let (f, b) = (Double((hex >> shift) & 0xff), Double((background >> shift) & 0xff))
            return UInt32(b + (f - b) * alpha + 0.5) << shift
        }
        return mix(16) | mix(8) | mix(0)
    }

    /// 托盘显示色：对比度已达标原样返回；否则在 OKLCH 中保持色相与彩度、把亮度 L 每步 0.01 推离底色
    /// （超出 sRGB 色域时只降彩度），直到 ≥ minimum。向黑/白混合会同时压低彩度，黄绿会收敛成同一种橄榄色。
    public static func readable(_ hex: UInt32, on background: UInt32, minimum: Double) -> UInt32 {
        let step = luminance(background) > 0.18 ? -0.01 : 0.01
        var (l, c, h) = oklch(hex)
        var out = hex
        while contrastRatio(out, background) < minimum && l + step > 0 && l + step < 1 {
            l += step
            out = fromOKLCH(l, c, h)
        }
        return out
    }

    /// 双色（上/下行）托盘显示色：各自取 readable；OKLab ΔE 仍 < minimumDelta 时，把离底色更远的一色
    /// 继续沿亮度推离底色（对比度只增不减），直到两色可区分。
    public static func readablePair(_ first: UInt32, _ second: UInt32, on background: UInt32,
                                    minimum: Double, minimumDelta: Double = 0.10) -> (UInt32, UInt32) {
        var (a, b) = (readable(first, on: background, minimum: minimum), readable(second, on: background, minimum: minimum))
        let light = luminance(background) > 0.18
        let moveSecond = light ? oklch(b).l <= oklch(a).l : oklch(b).l >= oklch(a).l
        var (l, c, h) = oklch(moveSecond ? b : a)
        let step = light ? -0.01 : 0.01
        while deltaE(a, b) < minimumDelta && l + step > 0 && l + step < 1 {
            l += step
            if moveSecond { b = fromOKLCH(l, c, h) } else { a = fromOKLCH(l, c, h) }
        }
        return (a, b)
    }

    // MARK: OKLab（Björn Ottosson, https://bottosson.github.io/posts/oklab/）

    private static func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    private static func gamma(_ c: Double) -> Double { c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055 }

    public static func oklab(_ hex: UInt32) -> (l: Double, a: Double, b: Double) {
        let r = linear(Double((hex >> 16) & 0xff) / 255)
        let g = linear(Double((hex >> 8) & 0xff) / 255)
        let bl = linear(Double(hex & 0xff) / 255)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * bl)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * bl)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * bl)
        return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    /// OKLab 欧氏距离 ΔEOK（CSS Color 4 取 0.02 为 JND）
    public static func deltaE(_ x: UInt32, _ y: UInt32) -> Double {
        let (p, q) = (oklab(x), oklab(y))
        return ((p.l - q.l) * (p.l - q.l) + (p.a - q.a) * (p.a - q.a) + (p.b - q.b) * (p.b - q.b)).squareRoot()
    }

    static func oklch(_ hex: UInt32) -> (l: Double, c: Double, h: Double) {
        let p = oklab(hex)
        return (p.l, (p.a * p.a + p.b * p.b).squareRoot(), atan2(p.b, p.a))
    }

    /// OKLCH → sRGB hex；超出色域时保持 L、h，每步降彩度 0.002 直到落入色域
    static func fromOKLCH(_ lightness: Double, _ chroma: Double, _ hue: Double) -> UInt32 {
        var c = chroma
        while true {
            let (a, b) = (c * cos(hue), c * sin(hue))
            let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
            let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
            let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
            let rgb = [4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                       -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                       -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s]
            if c > 0 && rgb.contains(where: { $0 < -1e-6 || $0 > 1 + 1e-6 }) {
                c = max(0, c - 0.002)
                continue
            }
            return rgb.reduce(UInt32(0)) { ($0 << 8) | UInt32((gamma(min(1, max(0, $1))) * 255).rounded()) }
        }
    }
}
