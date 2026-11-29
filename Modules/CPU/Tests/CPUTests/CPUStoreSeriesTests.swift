import XCTest
import IstatusCore
@testable import CPU

final class CPUStoreSeriesTests: XCTestCase {
    private func fill(_ store: CPUStore, count: Int, base: TimeInterval) {
        for i in 0..<count {
            store.record(Double(i), at: Date(timeIntervalSinceReferenceDate: base + Double(i)))
        }
    }

    /// 5m 视图：400 点 × 1s 降采样为 61 桶 × 5s（首桶 t=99 单点，其后桶 k 均值 5k+2）；窗口裁剪到最近 300s。
    func testSeriesDownsamplesFiveMinuteWindow() {
        let store = CPUStore()
        fill(store, count: 400, base: 0)
        let series = store.series(window: 300)
        XCTAssertEqual(series.count, 61)
        XCTAssertEqual(series[0].percent, 99, accuracy: 0.001)
        XCTAssertEqual(series[60].percent, 397, accuracy: 0.001)
        // history 本身保留 300s 原始点
        XCTAssertEqual(store.history.count, 301)
    }

    /// 60s 视图：原始点直出，只裁剪不聚合。
    func testSeriesRawSixtySecondWindow() {
        let store = CPUStore()
        fill(store, count: 300, base: 0)
        let series = store.series(window: 60)
        XCTAssertEqual(series.count, 61)
        XCTAssertEqual(series[0].percent, 239, accuracy: 0.001)
        XCTAssertEqual(series[60].percent, 299, accuracy: 0.001)
    }
}
