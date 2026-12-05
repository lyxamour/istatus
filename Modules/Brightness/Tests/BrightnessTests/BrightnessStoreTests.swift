import XCTest
@testable import Brightness

final class BrightnessStoreTests: XCTestCase {
    @MainActor
    func testCombinedUsesLuminanceAndDefersDDCUntilCommit() async throws {
        let native = display(id: 1, route: .displayServices, maxNits: 400)
        let external = display(id: 2, route: .ddc, maxNits: 800)
        let store = BrightnessStore(defaults: .volatileBrightnessTests) {
            [native, external].map { BrightnessStore.Endpoint(display: $0, write: { $0 }) }
        }
        await store.probe()
        let baseline = store.displays
        store.setCombined(combinedPercentage: 80, baseline: baseline, includeDDC: false)
        try await until { store.displays[0].fraction == 0.8 }
        XCTAssertEqual(store.displays[1].fraction, 0.5)
        store.setCombined(combinedPercentage: 80, baseline: baseline, includeDDC: true)
        try await until { store.displays[1].fraction == 0.4 }
    }

    @MainActor
    func testRelativeStepsAccumulateOnlyOnTheRequestedDisplay() async throws {
        let native = display(id: 1, route: .displayServices, maxNits: 0)
        let external = display(id: 2, route: .ddc, maxNits: 0)
        let store = BrightnessStore(defaults: .volatileBrightnessTests) {
            [native, external].map { BrightnessStore.Endpoint(display: $0, write: { $0 }) }
        }
        await store.probe()
        store.adjustBrightness(displayID: 2, by: 1.0 / 16)
        store.adjustBrightness(displayID: 2, by: 1.0 / 16)
        store.adjustBrightness(displayID: 99, by: -1.0 / 16)
        try await until { store.displays[1].fraction == 0.625 }
        XCTAssertEqual(store.displays[0].fraction, 0.5)

        store.adjustBrightness(displayID: 1, by: -1.0 / 16)
        try await until { store.displays[0].fraction == 0.4375 }
        XCTAssertEqual(store.displays[1].fraction, 0.625)
    }

    @MainActor
    func testZeroBrightnessPersistsByDisplayUUID() async throws {
        let external = display(id: 2, route: .ddc, maxNits: 0)
        let defaults = UserDefaults.volatileBrightnessTests
        let store = BrightnessStore(defaults: defaults) {
            [BrightnessStore.Endpoint(display: external, write: { $0 })]
        }
        await store.probe()
        store.setBrightness(external, 0)
        try await until { store.displays.first?.fraction == 0 }
        await store.probe()
        XCTAssertEqual(store.displays.first?.fraction, 0)
    }

    @MainActor
    func testFailedRestoreKeepsTheRecoveryEntry() async throws {
        var panel = display(id: 1, route: .displayServices, maxNits: 400)
        panel.autoBrightnessEnabled = true
        let store = BrightnessStore(defaults: .volatileBrightnessTests) {
            [BrightnessStore.Endpoint(display: panel, write: { $0 }, setAutomatic: { !$0 })]
        }
        await store.probe()
        store.setBrightness(panel, 0.2)
        try await until { store.displays.first?.fraction == 0.2 }
        store.reenableAutoBrightness()
        XCTAssertEqual(store.autoBrightnessDisabledByUs, [panel.uuid])
        XCTAssertEqual(store.displays.first?.autoBrightnessEnabled, false)
    }

    @MainActor
    func testDDCFadeSplitsWritesAndAccumulatesFromTheFadeTarget() async throws {
        let external = display(id: 2, route: .ddc, maxNits: 0)
        let recorder = WriteRecorder()
        let store = BrightnessStore(defaults: .volatileBrightnessTests) {
            [BrightnessStore.Endpoint(display: external, write: { recorder.record($0) })]
        }
        await store.probe()
        store.adjustBrightness(displayID: 2, by: 1.0 / 16)
        try await Task.sleep(nanoseconds: 60_000_000)
        store.adjustBrightness(displayID: 2, by: 1.0 / 16)
        try await until { store.displays.first?.fraction == 0.625 }
        XCTAssertGreaterThanOrEqual(recorder.count, 2, "外接屏一次调整应拆成多次写入形成渐变")
        XCTAssertEqual(recorder.values.last ?? 0, 0.625, accuracy: 0.0001, "渐变最后一步应写入精确目标值")
    }

    @MainActor
    func testSoftwareDimGammaFollowsWritesAndProbe() async throws {
        let external = display(id: 2, route: .ddc, maxNits: 0)
        let defaults = UserDefaults.volatileBrightnessTests
        defaults.set(0, forKey: "brightness.cached.\(external.uuid.uuidString)") // 模拟重启前的 0 值缓存
        var gamma: [Double] = []
        let store = BrightnessStore(defaults: defaults) {
            [BrightnessStore.Endpoint(display: external, write: { $0 }, setGamma: { gamma.append($0); return true })]
        }
        await store.probe()
        try await until { gamma.last == 0 } // probe 按缓存 0 恢复全黑调光

        store.setBrightness(external, 0.05)
        try await until { gamma.last == 0.25 } // (0.05/0.1)²
        store.setBrightness(external, 0.5)
        try await until { gamma.last == 1 } // 越过下界恢复默认表
    }

    func testSoftwareDimFactorCurve() {
        XCTAssertEqual(CombinedBrightnessMath.softwareDimFactor(fraction: 0, floor: 0.1), 0, accuracy: 1e-12)
        XCTAssertEqual(CombinedBrightnessMath.softwareDimFactor(fraction: 0.05, floor: 0.1), 0.25, accuracy: 1e-12)
        XCTAssertEqual(CombinedBrightnessMath.softwareDimFactor(fraction: 0.1, floor: 0.1), 1, accuracy: 1e-12)
        XCTAssertEqual(CombinedBrightnessMath.softwareDimFactor(fraction: 0.5, floor: 0.1), 1, accuracy: 1e-12)
        XCTAssertEqual(CombinedBrightnessMath.softwareDimFactor(fraction: .nan, floor: 0.1), 1, accuracy: 1e-12)
    }

    private func display(id: UInt32, route: BrightnessDisplay.Route, maxNits: Double) -> BrightnessDisplay {
        BrightnessDisplay(uuid: UUID(), displayID: id, name: "测试显示器", route: route,
                          maxNits: maxNits, fraction: 0.5, autoBrightnessEnabled: nil)
    }

    @MainActor
    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("等待亮度写入完成超时")
    }
}

private extension UserDefaults {
    static var volatileBrightnessTests: UserDefaults {
        let name = NSTemporaryDirectory() + "brightness-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        return defaults
    }
}

/// 写入在后台队列执行，计数与取样都要过锁。
private final class WriteRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Double] = []

    func record(_ value: Double) -> Double? {
        lock.withLock { recorded.append(value) }
        return value
    }

    var count: Int { lock.withLock { recorded.count } }
    var values: [Double] { lock.withLock { recorded } }
}
