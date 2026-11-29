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
        scheduler.tick(at: 5)
        XCTAssertEqual(first, 1)
        XCTAssertEqual(second, 1)
        XCTAssertEqual(capacity, 0)
        scheduler.tick(at: 50)
        XCTAssertEqual(capacity, 1)
    }

    func testPowerIntervals() {
        let scheduler = Scheduler()
        XCTAssertEqual(scheduler.interval(for: .throughput), 5)
        XCTAssertEqual(scheduler.interval(for: .capacity), 50)
        scheduler.setPower(.battery)
        XCTAssertEqual(scheduler.interval(for: .throughput), 10)
        XCTAssertEqual(scheduler.interval(for: .capacity), 100)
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
        XCTAssertEqual(scheduler.interval(for: .throughput), 10)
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
        XCTAssertEqual(count, 11) // throughput 桶触发：cpu +1、disk.io +10（capacity 50s 才触发）
        scheduler.unregister(key: "disk")
        scheduler.tick(at: 10)
        XCTAssertEqual(count, 12) // disk 已注销，仅 cpu 触发
        scheduler.tick(at: 55)
        XCTAssertEqual(count, 13) // capacity 桶触发但 disk 已注销无贡献，仅 cpu +1
    }

    // 采样倍率覆盖：固定倍率替代自适应，nil 恢复自适应
    func testRateOverride() {
        let scheduler = Scheduler()
        scheduler.setPower(.battery)
        XCTAssertEqual(scheduler.interval(for: .throughput), 10)
        scheduler.setRateOverride(1)
        XCTAssertEqual(scheduler.interval(for: .throughput), 1)
        XCTAssertEqual(scheduler.interval(for: .capacity), 10)
        scheduler.setRateOverride(nil)
        XCTAssertEqual(scheduler.interval(for: .throughput), 10) // 恢复电池自适应
        scheduler.setPower(.ac)
        XCTAssertEqual(scheduler.interval(for: .throughput), 5)
    }
}
