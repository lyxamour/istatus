import XCTest
import IstatusCore
@testable import GPU

final class GPUStoreTests: XCTestCase {
    private let base = 100_000.0

    private func makeBlock(_ metric: Metric) -> DisplayBlock { DisplayBlock(metric: metric) }

    /// blockReading：gpuUsage 返回百分比读数，曲线取 60s 窗口末尾 sparkPointCount 个点。
    func testBlockReadingReturnsPercentWithSparkSeries() {
        let store = GPUStore()
        for i in 0..<20 {
            store.record(GPUMetrics(utilizationPercent: Double(i), memoryBytes: nil),
                         at: Date(timeIntervalSinceReferenceDate: base + Double(i)))
        }
        let reading = store.blockReading(makeBlock(.gpuUsage), thresholds: .standard)
        XCTAssertEqual(reading?.parts.map(\.text), ["19", "%"])
        XCTAssertEqual(reading?.series, Array((7..<20).map(Double.init)))
        XCTAssertEqual(reading?.series.count, MenuBarRender.sparkPointCount)
    }

    /// 非 GPU 指标不归 GPUStore；无读数或利用率缺失返回 nil。
    func testBlockReadingRejectsOtherMetricsAndMissingReadings() {
        let store = GPUStore()
        XCTAssertEqual(store.blockReading(makeBlock(.cpuUsage), thresholds: .standard), nil)
        store.record(GPUMetrics(utilizationPercent: nil, memoryBytes: nil), at: Date(timeIntervalSinceReferenceDate: base))
        XCTAssertEqual(store.blockReading(makeBlock(.gpuUsage), thresholds: .standard), nil)
    }

    /// 历史窗口：300s 环形裁剪，超窗点从曲线消失。
    func testHistoryTrimsBeyondWindow() {
        let store = GPUStore()
        store.record(GPUMetrics(utilizationPercent: 1, memoryBytes: nil), at: Date(timeIntervalSinceReferenceDate: base - 301))
        store.record(GPUMetrics(utilizationPercent: 2, memoryBytes: nil), at: Date(timeIntervalSinceReferenceDate: base))
        XCTAssertEqual(store.history.map(\.utilization), [2])
        XCTAssertEqual(store.series(window: 300).map(\.utilization), [2])
    }
}
