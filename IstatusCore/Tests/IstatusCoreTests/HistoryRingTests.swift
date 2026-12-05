import XCTest
@testable import IstatusCore

final class HistoryRingTests: XCTestCase {
    func testAppendPrunesPointsStrictlyOlderThanWindow() {
        var ring = HistoryRing<Double>()
        let base = Date(timeIntervalSinceReferenceDate: 0)
        // 恰好 300s 前的点保留，300.5s 前的丢弃（与各 Store 原裁剪谓词一致）。
        ring.append(0, at: base.addingTimeInterval(-300.5))
        ring.append(1, at: base.addingTimeInterval(-300))
        ring.append(2, at: base.addingTimeInterval(-100))
        ring.append(3, at: base)

        XCTAssertEqual(ring.points.map(\.value), [1, 2, 3])
    }

    func testInitWithCustomWindow() {
        var ring = HistoryRing<Int>(window: 10)
        let base = Date(timeIntervalSinceReferenceDate: 0)
        ring.append(1, at: base.addingTimeInterval(-10))
        ring.append(2, at: base.addingTimeInterval(-10.5))
        ring.append(3, at: base)

        XCTAssertEqual(ring.points.map(\.value), [1, 3])
    }

    func testShortWindowSeriesReturnsRawPoints() {
        var ring = HistoryRing<Double>()
        let base = Date(timeIntervalSinceReferenceDate: 0)
        ring.append(1, at: base.addingTimeInterval(-2))
        ring.append(2, at: base.addingTimeInterval(-1))
        ring.append(3, at: base)

        let series = ring.series(window: 60) { $0 }
        XCTAssertEqual(series.map(\.1), [1, 2, 3])
        XCTAssertEqual(series.map(\.0), [base.addingTimeInterval(-2), base.addingTimeInterval(-1), base], "60s 窗口原样返回，不重取桶边界")
    }

    func testLongWindowSeriesAveragesPerBucket() {
        var ring = HistoryRing<Double>()
        let base = Date(timeIntervalSinceReferenceDate: 1_000_000)
        // 300s 窗口 → 5s 桶：同桶两点半均，另一桶一点原样。
        ring.append(10, at: base)
        ring.append(20, at: base.addingTimeInterval(1))
        ring.append(30, at: base.addingTimeInterval(6))

        let series = ring.series(window: 300) { $0 }
        XCTAssertEqual(series.count, 2)
        XCTAssertEqual(series[0].1, 15)
        XCTAssertEqual(series[1].1, 30)
    }

    func testSeriesOnEmptyRingIsEmpty() {
        let ring = HistoryRing<Double>()
        XCTAssertTrue(ring.series(window: 60) { $0 }.isEmpty)
        XCTAssertTrue(ring.series(window: 300) { $0 }.isEmpty)
    }

    func testSeriesValueTransform() {
        var ring = HistoryRing<(used: UInt64, total: UInt64)>()
        let base = Date(timeIntervalSinceReferenceDate: 0)
        ring.append((used: 50, total: 100), at: base)

        XCTAssertEqual(ring.series(window: 60) { Double($0.used) / Double($0.total) * 100 }.first?.1 ?? 0, 50, accuracy: 0.001)
    }
}
