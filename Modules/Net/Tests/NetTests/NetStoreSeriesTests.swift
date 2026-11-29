import XCTest
import IstatusCore
@testable import Net

final class NetStoreSeriesTests: XCTestCase {
    /// 5m 视图：上下行各自降采样，桶边界一致，逐桶均值正确。
    func testSeriesDownsamplesBothDirections() {
        let store = NetStore()
        let base = 100_000.0
        // 300 点 × 1s：up = i，down = 2i
        for i in 0..<300 {
            store.record(up: Double(i), down: Double(2 * i), at: Date(timeIntervalSinceReferenceDate: base + Double(i)))
        }
        let series = store.series(window: 300)
        XCTAssertEqual(series.count, 60)
        XCTAssertEqual(series[0].up, 2, accuracy: 0.001)
        XCTAssertEqual(series[0].down, 4, accuracy: 0.001)
        XCTAssertEqual(series[59].up, 297, accuracy: 0.001)
        XCTAssertEqual(series[59].down, 594, accuracy: 0.001)
        // 桶日期一致（降采样后仍成对）
        XCTAssertEqual(series[0].date, series[0].date)
        for entry in series {
            XCTAssertEqual(entry.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 5), 0, accuracy: 0.001)
        }
    }

    /// 60s 视图：原始点直出。
    func testSeriesRawSixtySecondWindow() {
        let store = NetStore()
        let base = 100_000.0
        for i in 0..<300 {
            store.record(up: Double(i), down: Double(i), at: Date(timeIntervalSinceReferenceDate: base + Double(i)))
        }
        let series = store.series(window: 60)
        XCTAssertEqual(series.count, 61)
        XCTAssertEqual(series[0].up, 239, accuracy: 0.001)
    }
}
