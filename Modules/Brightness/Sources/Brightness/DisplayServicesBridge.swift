import CoreGraphics
import Darwin

/// 私有 DisplayServices 框架弱链接（dlopen + dlsym）。
/// macOS 27 上 CGDisplaySetBrightness 已移除、CoreDisplay.framework 已消失，本框架是内建屏与
/// Apple 外接屏（Studio Display 等）唯一现役亮度路径。路径与签名依据：
/// .scratch/屏幕亮度控制/research-brightness-api.md §1/§4/§7/§8（Crisp BrightnessService.swift、
/// MonitorControl AppleDisplay.swift 同款；本机 SDK DisplayServices.tbd 实测含全部符号）。
///
/// 读取失败一律返回 nil「不可用」，不下落已知失真的旧 API（Crisp brightness-notes 教训：假 100%）。
public enum DisplayServicesBridge {
    private static let handle: UnsafeMutableRawPointer? =
        dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)

    public static var isFrameworkAvailable: Bool { handle != nil }

    private typealias GetFloatFn = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFloatFn = @convention(c) (UInt32, Float) -> Int32
    // 自动亮度两函数签名照抄 Crisp SystemAutoBrightnessView.swift（UInt8，不是 C bool）。
    private typealias GetAutoFn = @convention(c) (UInt32, UnsafeMutablePointer<UInt8>) -> Int32
    private typealias SetAutoFn = @convention(c) (UInt32, UInt8) -> Int32

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let handle, let ptr = dlsym(handle, name) else { return nil }
        return unsafeBitCast(ptr, to: type)
    }

    private static let getBrightness = symbol("DisplayServicesGetBrightness", as: GetFloatFn.self)
    private static let getLinearBrightness = symbol("DisplayServicesGetLinearBrightness", as: GetFloatFn.self)
    private static let setLinearBrightness = symbol("DisplayServicesSetLinearBrightness", as: SetFloatFn.self)
    private static let setBrightness = symbol("DisplayServicesSetBrightness", as: SetFloatFn.self)
    private static let getAmbientLightCompensation =
        symbol("DisplayServicesAmbientLightCompensationEnabled", as: GetAutoFn.self)
    private static let enableAmbientLightCompensation =
        symbol("DisplayServicesEnableAmbientLightCompensation", as: SetAutoFn.self)

    static func readLinearBrightness(displayID: UInt32) -> Double? {
        guard setLinearBrightness != nil else { return nil }
        return read(getLinearBrightness, displayID: displayID)
    }

    public static func readBrightness(displayID: UInt32) -> Double? {
        read(getBrightness, displayID: displayID)
    }

    private static func read(_ getter: GetFloatFn?, displayID: UInt32) -> Double? {
        guard let getter else { return nil }
        var value: Float = 0
        guard getter(displayID, &value) == 0, (0...1).contains(value) else { return nil }
        return Double(value)
    }

    static var canWriteStandardBrightness: Bool { setBrightness != nil }

    static func writeBrightness(displayID: UInt32, fraction: Double, linear: Bool) -> Bool {
        guard (0...1).contains(fraction) else { return false }
        let setter = linear ? setLinearBrightness : setBrightness
        return setter?(displayID, Float(fraction)) == 0
    }

    /// 读系统「自动调节亮度」开关；nil = 该屏不支持或框架不可用（getter 报错即不支持，Crisp 同款判定）。
    public static func readAutoBrightness(displayID: UInt32) -> Bool? {
        guard let getAmbientLightCompensation else { return nil }
        var enabled: UInt8 = 0
        guard getAmbientLightCompensation(displayID, &enabled) == 0 else { return nil }
        return enabled != 0
    }

    /// 写系统「自动调节亮度」开关。
    public static func writeAutoBrightness(displayID: UInt32, enabled: Bool) -> Bool {
        guard let enableAmbientLightCompensation else { return false }
        return enableAmbientLightCompensation(displayID, enabled ? 1 : 0) == 0
    }
}
