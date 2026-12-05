import XCTest
@testable import IstatusCore

final class SchedulerTests: XCTestCase {
    override func setUp() {
        L10n.sync(.zhHans)  // tierHint 断言按中文原文
        super.setUp()
    }

    override func tearDown() {
        L10n.sync(.zhHans)
        super.tearDown()
    }

    func testNetworkIntervalIsIndependent() {
        let scheduler = Scheduler()
        var network = 0, throughput = 0
        scheduler.register(.network, key: "net") { network += 1 }
        scheduler.register(.throughput) { throughput += 1 }
        scheduler.tick(at: 0)
        XCTAssertEqual(scheduler.nextDelay(after: 0), 3)
        scheduler.tick(at: 3)
        XCTAssertEqual(network, 1)
        XCTAssertEqual(throughput, 0)
        scheduler.networkInterval = 7
        scheduler.setRateOverride(1)
        scheduler.setPopoverOpen(true)
        scheduler.tick(at: 5)
        XCTAssertEqual(network, 1)
        XCTAssertEqual(throughput, 1)
        scheduler.tick(at: 10)
        XCTAssertEqual(network, 2)
        scheduler.idleDetector = { 400 }
        scheduler.setPopoverOpen(false)
        scheduler.tick(at: 11)
        XCTAssertEqual(scheduler.interval(for: .network), 7)
        XCTAssertEqual(scheduler.interval(for: .throughput), 15)
    }

    func testBucketsAndMultipleRegistrations() {
        let scheduler = Scheduler()
        var first = 0, second = 0, capacity = 0
        scheduler.register(.throughput) { first += 1 }
        scheduler.register(.throughput) { second += 1 }
        scheduler.register(.capacity) { capacity += 1 }
        scheduler.tick(at: 0)
        scheduler.tick(at: 5)
        XCTAssertEqual(first, 1)
        XCTAssertEqual(second, 1)
        XCTAssertEqual(capacity, 1)
    }

    // 三态档位：常规 ×5（5s/50s）、省电或电池 ×5、后台空闲 ×15/×30（15s/30s、150s/300s）
    func testPowerIntervals() {
        let scheduler = Scheduler()
        XCTAssertEqual(scheduler.interval(for: .throughput), 5)
        XCTAssertEqual(scheduler.interval(for: .capacity), 5)
        scheduler.setPower(.battery)
        XCTAssertEqual(scheduler.interval(for: .throughput), 5)
        XCTAssertEqual(scheduler.interval(for: .capacity), 5)
        scheduler.setPower(.ac)
        scheduler.setLowPower(true)
        XCTAssertEqual(scheduler.interval(for: .throughput), 5) // 省电模式等同电池档
    }

    // 档位切换全梯子：常规 → 省电 → 空闲 → 快档（popover）→ 恢复；空闲档覆盖省电档。
    func testTierLadderAndIdleSwitch() {
        let scheduler = Scheduler()
        XCTAssertEqual(scheduler.tierHint, "常规档 ×5")
        scheduler.setLowPower(true)
        XCTAssertEqual(scheduler.interval(for: .throughput), 5)
        XCTAssertEqual(scheduler.tierHint, "省电档 ×5")
        scheduler.idleDetector = { 400 } // 注入空闲秒数，超 300s 阈值
        scheduler.tick(at: 0) // tick 内求值 → 空闲档
        XCTAssertEqual(scheduler.interval(for: .throughput), 15)
        XCTAssertEqual(scheduler.tierHint, "空闲档 ×15")
        scheduler.setPower(.battery)
        XCTAssertEqual(scheduler.interval(for: .throughput), 30)
        XCTAssertEqual(scheduler.interval(for: .capacity), 30)
        scheduler.setPopoverOpen(true)
        XCTAssertEqual(scheduler.interval(for: .throughput), 1) // 面板打开回快档
        scheduler.setPopoverOpen(false)
        XCTAssertEqual(scheduler.interval(for: .throughput), 30) // 恢复空闲档（电池）
        scheduler.idleDetector = { 10 } // 用户回来了
        scheduler.tick(at: 30)
        XCTAssertEqual(scheduler.interval(for: .throughput), 5) // 电池态回省电档
        scheduler.setLowPower(false)
        scheduler.setPower(.ac)
        XCTAssertEqual(scheduler.interval(for: .throughput), 5)
        XCTAssertEqual(scheduler.tierHint, "常规档 ×5")
    }

    func testPopoverFastModeAndRestore() {
        let scheduler = Scheduler()
        scheduler.setPower(.battery)
        scheduler.setPopoverOpen(true)
        XCTAssertEqual(scheduler.interval(for: .throughput), 1)
        XCTAssertEqual(scheduler.interval(for: .capacity), 10)
        var count = 0
        scheduler.register(.throughput) { count += 1 }
        scheduler.tick(at: 0)
        scheduler.tick(at: 1)
        XCTAssertEqual(count, 1)
        scheduler.setPopoverOpen(false)
        XCTAssertEqual(scheduler.interval(for: .throughput), 5)
        scheduler.tick(at: 2)
        XCTAssertEqual(count, 1)
    }

    // 模块开关：具名注册跨 bucket 注销（disk 同 key 占 throughput+capacity 两桶）
    func testKeyedRegisterAndUnregister() {
        let scheduler = Scheduler()
        var count = 0
        scheduler.register(.throughput, key: "cpu") { count += 1 }
        scheduler.register(.throughput, key: "disk") { count += 10 }
        scheduler.register(.capacity, key: "disk") { count += 10 }
        scheduler.tick(at: 0)
        scheduler.tick(at: 5)
        XCTAssertEqual(count, 21) // 两个桶均触发
        scheduler.unregister(key: "disk")
        scheduler.tick(at: 10)
        XCTAssertEqual(count, 22) // disk 已注销，仅 cpu 触发
        scheduler.tick(at: 25)
        XCTAssertEqual(count, 23) // disk 已注销，仅 cpu 触发
    }

    // 启动首采：sampleAll 立即触发全部桶并给无基线的桶建立 lastFire，常规 tick 按原节奏接力
    func testSampleAllFiresImmediatelyAndSetsBaseline() {
        let scheduler = Scheduler()
        var count = 0
        scheduler.register(.throughput) { count += 1 }
        scheduler.register(.capacity) { count += 10 }
        scheduler.register(.network, key: "net") { count += 100 }
        scheduler.sampleAll(at: 0)
        XCTAssertEqual(count, 111)
        XCTAssertEqual(scheduler.nextDelay(after: 0), 3) // network 桶 3s 最早到期
        scheduler.tick(at: 3)
        XCTAssertEqual(count, 211)
        scheduler.tick(at: 4)
        XCTAssertEqual(count, 211) // 未到期不触发
    }

    // 采样倍率覆盖（spec §7.3 契约）：固定倍率替代自适应档位，nil 恢复自适应；
    // popover 快档仍最优先（覆盖 ×1 也回 1s/10s）。
    func testRateOverride() {
        let scheduler = Scheduler()
        scheduler.setPower(.battery)
        XCTAssertEqual(scheduler.interval(for: .throughput), 5)
        scheduler.setRateOverride(1)
        XCTAssertEqual(scheduler.interval(for: .throughput), 1)
        XCTAssertEqual(scheduler.interval(for: .capacity), 1)
        scheduler.setRateOverride(nil)
        XCTAssertEqual(scheduler.interval(for: .throughput), 5) // 恢复电池自适应
        scheduler.setPower(.ac)
        XCTAssertEqual(scheduler.interval(for: .throughput), 5)
    }

    // 倍率覆盖 × 三态交互（新契约：后台空闲地板强制 ≥15s，优先于固定倍率，含 ×1）；
    // 非空闲场景固定倍率仍覆盖省电档；popover 快档最优先。
    func testOverrideInteractionWithTiers() {
        let scheduler = Scheduler()
        scheduler.setRateOverride(1)
        XCTAssertEqual(scheduler.interval(for: .throughput), 1) // 非空闲：×1 生效
        scheduler.idleDetector = { 400 }
        scheduler.tick(at: 0) // 进入空闲判定
        XCTAssertEqual(scheduler.interval(for: .throughput), 15) // 空闲地板压过 ×1
        XCTAssertEqual(scheduler.tierHint, "空闲档 ×15")
        scheduler.setPower(.battery)
        XCTAssertEqual(scheduler.interval(for: .throughput), 30) // 电池空闲地板
        scheduler.setPower(.ac)
        scheduler.setLowPower(true)
        scheduler.idleDetector = { 10 }
        scheduler.tick(at: 100) // 用户回来
        XCTAssertEqual(scheduler.interval(for: .throughput), 1) // 非空闲恢复 ×1，省电不回落
        scheduler.setRateOverride(10)
        XCTAssertEqual(scheduler.interval(for: .throughput), 10)
        scheduler.setPopoverOpen(true)
        XCTAssertEqual(scheduler.interval(for: .throughput), 1) // 面板快档最优先
        XCTAssertEqual(scheduler.interval(for: .capacity), 10)
        scheduler.setPopoverOpen(false)
        XCTAssertEqual(scheduler.interval(for: .throughput), 10)
    }
}
