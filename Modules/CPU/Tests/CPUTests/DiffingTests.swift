import XCTest
import IstatusCore

final class DiffingTests: XCTestCase {
    func testRisingFallingAndSaturation() {
        let start = CPUTicks(user: 0, system: 0, idle: 0, nice: 0)
        let low = CPUTicks(user: 10, system: 0, idle: 90, nice: 0)
        let high = CPUTicks(user: 90, system: 0, idle: 110, nice: 0)
        let falling = CPUTicks(user: 110, system: 0, idle: 190, nice: 0)
        let saturated = CPUTicks(user: 210, system: 0, idle: 190, nice: 0)
        XCTAssertEqual(low.usage(since: start)!, 10, accuracy: 0.001)
        XCTAssertEqual(high.usage(since: low)!, 80, accuracy: 0.001)
        XCTAssertEqual(falling.usage(since: high)!, 20, accuracy: 0.001)
        XCTAssertEqual(saturated.usage(since: falling)!, 100, accuracy: 0.001)
        XCTAssertNil(saturated.usage(since: saturated))
    }
    func testAggregateAndWrapping() {
        let before = CPUTicks(user: 100, system: 100, idle: 800, nice: 0)
        let after = CPUTicks(user: 200, system: 150, idle: 1050, nice: 0)
        XCTAssertEqual(after.usage(since: before)!, 37.5, accuracy: 0.001)
        let wrap = CPUTicks(user: UInt32.max, system: 0, idle: 0, nice: 0)
        XCTAssertEqual(CPUTicks(user: 0, system: 0, idle: 1, nice: 0).usage(since: wrap)!, 50, accuracy: 0.001)
    }
    func testTotalIsSumOfCores() {
        let cores = [CPUTicks(user: 10, system: 5, idle: 80, nice: 1), CPUTicks(user: 20, system: 2, idle: 70, nice: 0)]
        XCTAssertEqual(CPUTicks.sum(cores), CPUTicks(user: 30, system: 7, idle: 150, nice: 1))
        XCTAssertEqual(CPUTicks.sum([]), CPUTicks(user: 0, system: 0, idle: 0, nice: 0))
        let before = [CPUTicks(user: UInt32.max, system: 0, idle: 0, nice: 0), CPUTicks(user: 0, system: 0, idle: 0, nice: 0)]
        let after = [CPUTicks(user: 0, system: 0, idle: 1, nice: 0), CPUTicks(user: 0, system: 0, idle: 0, nice: 0)]
        XCTAssertEqual(CPUTicks.sum(after).usage(since: CPUTicks.sum(before))!, 50, accuracy: 0.001)
    }
}
