import XCTest
@testable import IstatusCore

final class SchedulerTests: XCTestCase {
    func testBucketsAndMultipleRegistrations() {
        let scheduler = Scheduler()
        var first = 0, second = 0, capacity = 0
        scheduler.register(.throughput) { first += 1 }
        scheduler.register(.throughput) { second += 1 }
        scheduler.register(.capacity) { capacity += 1 }
        scheduler.tick(at: 0)
        scheduler.tick(at: 2)
        XCTAssertEqual(first, 1)
        XCTAssertEqual(second, 1)
        XCTAssertEqual(capacity, 1)
    }

    // 三态档位：常规 ×2（2s/20s）、省电或电池 ×5（5s/50s）、后台空闲 ×15/×30（15s/30s、150s/300s）
    func testPowerIntervals() {
        let scheduler = Scheduler()
        XCTAssertEqual(scheduler.interval(for: .throughput), 2)
        XCTAssertEqual(scheduler.interval(for: .capacity), 2)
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
        XCTAssertEqual(scheduler.tierHint, "常规档 ×2")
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
        XCTAssertEqual(scheduler.interval(for: .throughput), 2)
        XCTAssertEqual(scheduler.tierHint, "常规档 ×2")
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
        scheduler.tick(at: 2)
        XCTAssertEqual(count, 21) // 两个桶均触发
        scheduler.unregister(key: "disk")
        scheduler.tick(at: 4)
        XCTAssertEqual(count, 22) // disk 已注销，仅 cpu 触发
        scheduler.tick(at: 25)
        XCTAssertEqual(count, 23) // disk 已注销，仅 cpu 触发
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
        XCTAssertEqual(scheduler.interval(for: .throughput), 2)
    }

    // 倍率覆盖 × 三态交互（既有契约：固定倍率下自适应档位不生效；空闲/省电不回落）。
    // 与新档位要求的冲突在报告里声明：×1 空闲态仍 1s（高于 CPU 预算），×5 常规态 5s（≠2s）——均为用户显式选择，设置保留。
    func testOverrideInteractionWithTiers() {
        let scheduler = Scheduler()
        scheduler.setRateOverride(10)
        scheduler.idleDetector = { 400 }
        scheduler.tick(at: 0) // 进入空闲档判定
        XCTAssertEqual(scheduler.interval(for: .throughput), 10) // 覆盖生效：空闲不回落到 15s
        XCTAssertEqual(scheduler.tierHint, "慢档 ×10")
        scheduler.setLowPower(true)
        XCTAssertEqual(scheduler.interval(for: .throughput), 10) // 省电档同样被覆盖
        scheduler.setPopoverOpen(true)
        XCTAssertEqual(scheduler.interval(for: .throughput), 1) // 面板快档最优先
        XCTAssertEqual(scheduler.interval(for: .capacity), 10)
        scheduler.setPopoverOpen(false)
        XCTAssertEqual(scheduler.interval(for: .throughput), 10)
    }
}
