import XCTest
@testable import RAM
import IstatusCore

final class RAMUsagePercentTests: XCTestCase {
    private func sample(used: UInt64, total: UInt64) -> RAMSample {
        // used = application + wired + compressed；这里全部折算进 application
        RAMSample(
            usage: MemoryUsage(internalPages: used / 16384, purgeablePages: 0, wiredPages: 0, compressedPages: 0, pageSize: 16384),
            totalBytes: total
        )
    }

    func testUsagePercentNormalValue() {
        XCTAssertEqual(sample(used: 8 << 30, total: 16 << 30).usagePercent, 50, accuracy: 1e-9)
    }

    func testUsagePercentZeroTotalIsZero() {
        XCTAssertEqual(sample(used: 1, total: 0).usagePercent, 0, accuracy: 1e-9)
    }
}
