import XCTest
import IstatusCore
@testable import Probe

// #49：拨测目标来自拨测展示块；同址同参去重；块读自己目标的结果；移除即停探。
final class ProbeStoreTests: XCTestCase {
    // 假探测：按端口回固定延迟并计数，不走网络
    private final class FakeRunner {
        private let lock = NSLock()
        private var counts: [Int: Int] = [:]

        func run(_ target: ProbeTarget) -> ProbeOutcome {
            lock.lock(); defer { lock.unlock() }
            counts[target.port ?? 0, default: 0] += 1
            return .reply(latencyMs: Double(target.port ?? 0))
        }

        func calls(port: Int) -> Int {
            lock.lock(); defer { lock.unlock() }
            return counts[port] ?? 0
        }
    }

    private func target(port: Int, interval: Int = 30) -> ProbeTarget {
        ProbeTarget(host: "probe.test", proto: .tcp, port: port, intervalSeconds: interval)
    }

    private func block(_ config: MenuBarConfig, _ blockID: UUID?) -> DisplayBlock {
        config.items.flatMap(\.blocks).first { $0.id == blockID }!
    }

    /// 等 count 次结果回调（主线程）。
    private func waitResults(_ store: ProbeStore, count: Int) {
        let done = expectation(description: "probe results")
        done.expectedFulfillmentCount = count
        store.onChange = { done.fulfill() }
        wait(for: [done], timeout: 5)
        store.onChange = nil
    }

    private var suiteName = ""

    override func tearDown() {
        if !suiteName.isEmpty {
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
            // 套件名是临时目录下的绝对路径，plist 写在 <suiteName>.plist 而不进 ~/Library/Preferences：
            // cfprefsd 在 tearDown 删文件之后还会异步写回空 plist，删文件本身挡不住堆积
            try? FileManager.default.removeItem(atPath: suiteName + ".plist")
        }
    }

    func testProbedTargetsDeriveFromConfigBlocks() {
        suiteName = NSTemporaryDirectory() + "probe-store-\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: suiteName)!
        let settings = AppSettings(defaults: suite)
        var config = MenuBarConfig(items: [])
        let first = config.addItem(metric: .cpuUsage)
        let a = config.addBlock(metric: .probeRTT, to: first, probe: target(port: 1))
        let second = config.addItem(metric: .memUsage)
        // 另一项的块指向同一目标（不同 id、同址同参）→ 只探一次
        let b = config.addBlock(metric: .probeRTT, to: second, probe: target(port: 1))
        let c = config.addBlock(metric: .probeRTT, to: second, probe: target(port: 2))
        settings.menuBarConfig = config

        let runner = FakeRunner()
        let store = ProbeStore(run: runner.run)
        store.reload(targets: settings.menuBarConfig.probeTargets)
        XCTAssertEqual(store.targets.map(\.port), [1, 2])
        waitResults(store, count: 2)

        XCTAssertEqual(runner.calls(port: 1), 1)
        XCTAssertEqual(runner.calls(port: 2), 1)
        // 每块按自己的目标取结果
        XCTAssertEqual(store.status(for: block(config, a).probe!), .normal(latencyMs: 1))
        XCTAssertEqual(store.status(for: block(config, b).probe!), .normal(latencyMs: 1))
        XCTAssertEqual(store.status(for: block(config, c).probe!), .normal(latencyMs: 2))
        // 非拨测块不带目标
        XCTAssertEqual(settings.menuBarConfig.probeTargets.count, 3)
    }

    func testRemovingOrEditingBlockStopsItsProbing() {
        var config = MenuBarConfig(items: [])
        let item = config.addItem(metric: .cpuUsage)
        let keep = config.addBlock(metric: .probeRTT, to: item, probe: target(port: 1, interval: 1))
        let drop = config.addBlock(metric: .probeRTT, to: item, probe: target(port: 2, interval: 1))
        let runner = FakeRunner()
        let store = ProbeStore(run: runner.run)
        store.reload(targets: config.probeTargets)
        waitResults(store, count: 2)
        let dropped = block(config, drop).probe!

        // 未变的目标集重载不重探
        store.reload(targets: config.probeTargets)
        // 移除一块、编辑另一块的端口
        config.removeBlock(id: drop!, from: item)
        let i = config.items[0].blocks.firstIndex { $0.id == keep }!
        config.items[0].blocks[i].probe?.port = 3
        store.reload(targets: config.probeTargets)
        XCTAssertEqual(store.targets.map(\.port), [3])
        XCTAssertNil(store.status(for: dropped))

        // 等编辑后目标探两轮（间隔 1 秒），被移除 / 被改掉的目标不再探
        waitResults(store, count: 2)
        XCTAssertEqual(store.status(for: config.items[0].blocks[i].probe!), .normal(latencyMs: 3))
        XCTAssertEqual(runner.calls(port: 1), 1)
        XCTAssertEqual(runner.calls(port: 2), 1)
        XCTAssertEqual(runner.calls(port: 3), 2)
    }
}
