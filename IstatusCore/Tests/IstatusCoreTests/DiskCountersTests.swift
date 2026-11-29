import XCTest
@testable import IstatusCore

final class DiskCountersTests: XCTestCase {
    private let driveA = DriveCounters(id: 1, readBytes: 1_000, writeBytes: 2_000)
    private let counters = DiskCounters(readBytes: 1_000, writeBytes: 2_000)

    func testAggregateSumsDrives() {
        let driveB = DriveCounters(id: 2, readBytes: 300, writeBytes: 400)
        let total = DiskAggregator.aggregate([driveA, driveB])
        XCTAssertEqual(total.readBytes, 1_300)
        XCTAssertEqual(total.writeBytes, 2_400)
    }

    func testAggregateDeduplicatesByDriveID() {
        // 同一物理盘的多个卷携带同一驱动 ID，只取一份
        let list = [driveA, DriveCounters(id: 1, readBytes: 1_000, writeBytes: 2_000)]
        let total = DiskAggregator.aggregate(list)
        XCTAssertEqual(total.readBytes, 1_000)
        XCTAssertEqual(total.writeBytes, 2_000)
    }

    func testRateFromDiff() {
        let rate = DiskCounters(readBytes: 3_000, writeBytes: 5_000)
            .rate(since: counters, elapsed: 2)
        XCTAssertEqual(rate!.readBytesPerSecond, 1_000, accuracy: 0.001)
        XCTAssertEqual(rate!.writeBytesPerSecond, 1_500, accuracy: 0.001)
    }

    func testZeroElapsedReturnsNil() {
        XCTAssertNil(counters.rate(since: counters, elapsed: 0))
    }

    func testCounterResetDropsSample() {
        let higher = DiskCounters(readBytes: 5_000, writeBytes: 5_000)
        let reset = DiskCounters(readBytes: 50, writeBytes: 6_000) // 读回绕/盘更换
        XCTAssertNil(reset.rate(since: higher, elapsed: 1))
    }

    func testCapacityPercent() {
        let capacity = DiskCapacity(totalBytes: 500_000_000_000, availableBytes: 250_000_000_000)
        XCTAssertEqual(capacity.usedBytes, 250_000_000_000)
        XCTAssertEqual(capacity.usagePercent, 50, accuracy: 0.001)
    }

    func testZeroCapacityPercentIsZero() {
        XCTAssertEqual(DiskCapacity(totalBytes: 0, availableBytes: 0).usagePercent, 0, accuracy: 0.001)
    }
}
