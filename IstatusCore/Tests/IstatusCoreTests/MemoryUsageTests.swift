import XCTest
@testable import IstatusCore

final class MemoryUsageTests: XCTestCase {
    func testComputesThreeBucketsAndSum() {
        let page: UInt64 = 16_384
        let usage = MemoryUsage(internalPages: 1_000, purgeablePages: 100, wiredPages: 200, compressedPages: 300, pageSize: page)
        XCTAssertEqual(usage.application, 900 * page)
        XCTAssertEqual(usage.wired, 200 * page)
        XCTAssertEqual(usage.compressed, 300 * page)
        XCTAssertEqual(usage.used, (900 + 200 + 300) * page)
        XCTAssertEqual(MemoryUsage.gigabytes(1_500_000_000), 1.5)
    }

    func testPurgeableExceedingInternalClampsApplicationToZero() {
        let usage = MemoryUsage(internalPages: 50, purgeablePages: 100, wiredPages: 10, compressedPages: 5, pageSize: 4096)
        XCTAssertEqual(usage.application, 0)
        XCTAssertEqual(usage.used, 15 * 4096)
    }
}
