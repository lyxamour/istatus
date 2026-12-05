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

    func testManualProbeOnlyRunsRequestedTargets() {
        let runner = FakeRunner()
        let store = ProbeStore(run: runner.run)
        let first = target(port: 1)
        let second = target(port: 2)
        store.reload(targets: [first, second])
        waitResults(store, count: 2)
        store.probeImmediately(targets: [first])
        waitResults(store, count: 1)
        XCTAssertEqual(runner.calls(port: 1), 2)
        XCTAssertEqual(runner.calls(port: 2), 1)
    }

    func testManualProbeCoalescesWhileTargetIsRunning() {
        let started = expectation(description: "first probe started")
        let finished = expectation(description: "both probes finished")
        finished.expectedFulfillmentCount = 2
        let gate = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var calls = 0
        var active = 0
        var peak = 0
        let store = ProbeStore(run: { _ in
            lock.lock()
            calls += 1
            let call = calls
            active += 1
            peak = max(peak, active)
            lock.unlock()
            if call == 1 { started.fulfill(); gate.wait() }
            lock.lock(); active -= 1; lock.unlock()
            return .reply(latencyMs: 1)
        })
        let selected = target(port: 1)
        store.onChange = { finished.fulfill() }
        store.reload(targets: [selected])
        wait(for: [started], timeout: 5)
        store.probeImmediately(targets: [selected])
        store.probeImmediately(targets: [selected])
        gate.signal()
        wait(for: [finished], timeout: 5)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(peak, 1)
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

    // R50：每目标按成功延迟记曲线历史（旧 → 新，最多 13 点；超时 / 失败不记）；按地址等同参数取，块目标与下拉条目目标共用；
    // 目标被移出后历史清空
    func testLatencyHistoryKeepsLastSuccessesAndClearsOnRemoval() {
        let lock = NSLock()
        var call = 0
        // 间隔 0：探完立即重排；端口 1 依次回 1, 2, 3 … ms，第 3 次超时、第 4 次失败（不记）；端口 2 一直超时
        let store = ProbeStore(run: { target in
            guard target.port == 1 else { return .timedOut }
            lock.lock(); defer { lock.unlock() }
            call += 1
            if call == 3 { return .timedOut }
            if call == 4 { return .error(reason: "x") }
            return .reply(latencyMs: Double(call))
        })
        let blockTarget = target(port: 1, interval: 0)
        var entryTarget = blockTarget
        entryTarget.id = UUID() // 下拉条目里同址同参的目标
        let silent = target(port: 2, interval: 0)
        store.reload(targets: [blockTarget, entryTarget, silent])
        // 等到端口 1 记满并超出上限：成功 1,2,5…20（共 18 次成功）
        let full = expectation(description: "history")
        store.onChange = {
            if store.latencies(for: blockTarget).last == 20 { full.fulfill(); store.onChange = nil }
        }
        wait(for: [full], timeout: 10)

        let expected = (8...20).map(Double.init)
        XCTAssertEqual(ProbeStore.latencyHistoryLimit, 13)
        XCTAssertEqual(store.latencies(for: blockTarget), expected)
        XCTAssertEqual(store.latencies(for: entryTarget), expected)
        XCTAssertEqual(store.latencies(for: silent), [])

        store.reload(targets: [silent])
        XCTAssertEqual(store.latencies(for: blockTarget), [])
        store.reload(targets: [])
    }

    // 拨测汇总判档：任一失败 > 任一超时 > 全部正常取最大延迟 > 无读数；非拨测指标不归 ProbeStore 读数。
    func testBlockReadingAndProbeSummary() {
        let thresholds = LevelThresholds.standard
        var config = MenuBarConfig(items: [])
        config.addItem(metric: .probeRTT, probe: target(port: 1))
        let probeBlock = config.items[0].blocks[0]
        let cpuBlock = DisplayBlock(metric: .cpuUsage)

        let store = ProbeStore(run: { _ in .reply(latencyMs: 42) })
        XCTAssertEqual(store.blockReading(cpuBlock, thresholds: thresholds), nil)

        let empty = store.blockReading(probeBlock, thresholds: thresholds) // 目标未调度，无结果
        XCTAssertEqual(empty?.parts.map(\.text), ["—"])
        XCTAssertEqual(empty?.probeStatus, 0)

        let summary = ProbeStore.probeSummary([.normal(latencyMs: 42), .normal(latencyMs: 18)])
        XCTAssertEqual(summary.statusCode, 1)
        XCTAssertEqual(summary.latency, 42)
        XCTAssertEqual(ProbeStore.probeSummary([.normal(latencyMs: 18), .timeout]).statusCode, 2)
        XCTAssertEqual(ProbeStore.probeSummary([.normal(latencyMs: 18), .failure(reason: "x")]).statusCode, 3)

        store.reload(targets: [probeBlock.probe!])
        let full = expectation(description: "result")
        store.onChange = { if store.status(for: probeBlock.probe!) != nil { full.fulfill(); store.onChange = nil } }
        wait(for: [full], timeout: 10)
        let reading = store.blockReading(probeBlock, thresholds: thresholds)
        XCTAssertEqual(reading?.probeStatus, 1)
        XCTAssertEqual(reading?.series, [42])
    }
}
