import CoreGraphics
import Darwin
import Foundation

/// 内建/Apple 屏的名义峰值 SDR 亮度探测（总控绝对尼特映射的参考值来源）。
/// Crisp DisplayLuminanceService.swift 同款：CoreDisplay 显示信息字典的
/// NonReferencePeakSDRLuminance / ReferencePeakSDRLuminance。
/// macOS 27 上 CoreDisplay.framework 已从系统消失（调研档 §1）：dlopen 失败即返回缺失，
/// 总控走相对比例退化，不报错。
enum LuminanceProbe {
    private static let coreDisplayHandle: UnsafeMutableRawPointer? =
        dlopen("/System/Library/PrivateFrameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY)

    private typealias CreateInfoDictFn =
        @convention(c) (UInt32) -> Unmanaged<NSDictionary>?

    private static let createInfoDict: CreateInfoDictFn? = {
        guard let coreDisplayHandle, let ptr = dlsym(coreDisplayHandle, "CoreDisplay_DisplayCreateInfoDictionary") else {
            return nil
        }
        return unsafeBitCast(ptr, to: CreateInfoDictFn.self)
    }()

    /// 名义峰值 SDR 尼特；0 = 探测不到（缺省，退化路径）。
    static func maximumSDRNits(displayID: UInt32) -> Double {
        guard let createInfoDict,
            let dictionary = createInfoDict(displayID)?.takeRetainedValue() as? [String: Any]
        else { return 0 }
        for key in ["NonReferencePeakSDRLuminance", "ReferencePeakSDRLuminance"] {
            if let raw = dictionary[key] as? NSNumber, (40...10_000).contains(raw.doubleValue) {
                return raw.doubleValue
            }
        }
        return 0
    }
}
