import CoreGraphics
import XCTest
@testable import Brightness

/// 本机只读集成测试：仅探测符号与读值，不写任何显示状态。
final class BridgesIntegrationTests: XCTestCase {
    /// 私有 DisplayServices 框架在本机应可加载（macOS 27 现役路径，调研档 §1）。
    func testDisplayServicesFrameworkAvailable() {
        XCTAssertTrue(DisplayServicesBridge.isFrameworkAvailable, "DisplayServices.framework 加载失败")
    }

    /// 读内建屏当前亮度：0–1 且失败不下落（宁缺勿假）。
    func testReadsBuiltinBrightnessWithinBounds() throws {
        let builtin = try requireBuiltinDisplay()
        let fraction = try XCTUnwrap(
            DisplayServicesBridge.readBrightness(displayID: builtin),
            "DisplayServicesGetBrightness 读取失败（返回 nil）"
        )
        XCTAssertTrue((0...1).contains(fraction), "亮度读值越界: \(fraction)")
    }

    /// 内建屏应支持系统自动亮度（getter 成功即支持，Crisp 同款判定）。
    func testBuiltinSupportsAutoBrightnessProbe() throws {
        let builtin = try requireBuiltinDisplay()
        XCTAssertNotNil(
            DisplayServicesBridge.readAutoBrightness(displayID: builtin),
            "内建屏 getter 报错，自动亮度支持判定失败"
        )
    }

    /// IOAVService 符号在本机 IOKit 中应可解析（IOKit.tbd 实测含 Read/WriteI2C）。
    func testDDCSymbolsResolve() throws {
        #if !arch(arm64)
        throw XCTSkip("IOAVService 路径只支持 Apple Silicon")
        #else
        XCTAssertTrue(DDCBridge.isAvailable, "IOAVServiceCreateWithService/ReadI2C/WriteI2C dlsym 失败")
        #endif
    }

    /// DDC 通道枚举不崩溃；台数因接了几台外接屏而异，只记录不断言。
    func testDDCEnumerationRuns() {
        let proxies = DDCBridge.enumerateProxies()
        print("[brightness-integration] DDC 外接通道: \(proxies.count) 台 " +
            proxies.map { "\($0.productName.isEmpty ? "?" : $0.productName)(nits=\(Int($0.maxNits)))" }.joined(separator: ", "))
    }

    /// 名义峰值亮度探测：本机内建屏应给出合理值或明确缺失（CoreDisplay 在 macOS 27 已移除时为 0）。
    func testBuiltinLuminanceProbe() throws {
        let builtin = try requireBuiltinDisplay()
        let nits = LuminanceProbe.maximumSDRNits(displayID: builtin)
        print("[brightness-integration] 内建屏峰值亮度: \(nits > 0 ? "\(Int(nits)) nits" : "未发布（CoreDisplay 移除，走退化路径）")")
        if nits > 0 {
            XCTAssertTrue((40...10_000).contains(nits), "峰值亮度越界: \(nits)")
        }
    }

    private func requireBuiltinDisplay() throws -> CGDirectDisplayID {
        guard let id = builtinDisplayID() else { throw XCTSkip("本机未发现内建显示器") }
        return id
    }

    private func builtinDisplayID() -> CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }
}
