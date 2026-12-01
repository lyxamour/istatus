import XCTest
@testable import IstatusCore

final class CurveSeriesTests: XCTestCase {
    // 基准时间取整秒，桶边界（绝对时间 floor）与构造序列对齐，便于手算期望值。
    private let base = 0.0

    private func points(count: Int, spacing: TimeInterval, value: (Int) -> Double) -> [(Date, Double)] {
        (0..<count).map { (Date(timeIntervalSinceReferenceDate: base + Double($0) * spacing), value($0)) }
    }

    /// 300 点 × 1s、window=300 → 60 桶 × 5s；桶 k 含值 5k..5k+4，均值 5k+2；桶日期对齐 5k 秒。
    func testBucketMeansCorrect() {
        let input = points(count: 300, spacing: 1) { Double($0) }
        let output = CurveSeries.reduce(input, window: 300)
        XCTAssertEqual(output.count, 60)
        for (k, entry) in output.enumerated() {
            XCTAssertEqual(entry.1, Double(5 * k + 2), accuracy: 0.001)
            XCTAssertEqual(entry.0.timeIntervalSinceReferenceDate, base + Double(5 * k), accuracy: 0.001)
        }
    }

    /// 60 点 × 5s、window=300 → 每点独占一个 5s 桶，输入原样输出（值与日期不变）。
    func testFiveSecondSpacingPassthroughAtFullWindow() {
        let input = points(count: 60, spacing: 5) { Double($0) * 2 }
        let output = CurveSeries.reduce(input, window: 300)
        XCTAssertEqual(output.count, 60)
        for (i, entry) in output.enumerated() {
            XCTAssertEqual(entry.1, Double(i) * 2, accuracy: 0.001)
        }
    }

    /// 窗口裁剪：window=60 只保留最后 61 个点（含端点），原始点直出不聚合。
    func testWindowClippingRawOutput() {
        let input = points(count: 300, spacing: 1) { Double($0) }
        let output = CurveSeries.reduce(input, window: 60)
        XCTAssertEqual(output.count, 61)
        XCTAssertEqual(output.first?.1, 239)
        XCTAssertEqual(output.last?.1, 299)
    }

    /// 窗口裁剪 + 聚合叠加：400 点 × 1s、window=300 → 保留 301 点（99..399s），
    /// 首桶只含 t=99，其后 60 桶各含 5 点（均值 5k+2）。
    func testClippedDownsample() {
        let input = points(count: 400, spacing: 1) { Double($0) }
        let output = CurveSeries.reduce(input, window: 300)
        XCTAssertEqual(output.count, 61)
        XCTAssertEqual(output[0].1, 99, accuracy: 0.001)
        for (idx, entry) in output.enumerated() where idx > 0 {
            XCTAssertEqual(entry.1, Double(5 * (idx + 19) + 2), accuracy: 0.001)
        }
    }

    func testEmptyInput() {
        XCTAssertTrue(CurveSeries.reduce([], window: 300).isEmpty)
    }

    /// 合并卡片迷你柱：40 点只取最近 24 点，柱距 3、底对齐 y = 20 − h，柱高 v/max×19 夹到 [1, 19]。
    func testMiniBarsTakeLatest24() {
        let bars = CurveSeries.miniBars((0..<40).map { Double($0) * 2.5 }, max: 100)
        XCTAssertEqual(bars.count, 24)
        XCTAssertEqual(bars[0].height, 16 * 2.5 / 100 * 19, accuracy: 0.001)
        XCTAssertEqual(bars[23].height, 39 * 2.5 / 100 * 19, accuracy: 0.001)
        XCTAssertEqual(bars[23].x, 69)
        XCTAssertEqual(bars[23].x + CurveSeries.miniBarWidth, CurveSeries.miniBarsSize.width - 1)
        for bar in bars { XCTAssertEqual(bar.y + bar.height, 20, accuracy: 0.001) }
        XCTAssertEqual(CurveSeries.miniBars([0, 500], max: 100).map(\.height), [1, 19])
    }

    /// 网络 / 磁盘镜像：上组底边贴 y=10、下组顶边从 y=10.5 起，两组共用峰值的平方根刻度，各取最近 24 点。
    func testMirroredMiniBars() {
        let up = (0..<30).map { Double($0) }
        let down = [Double](repeating: 0, count: 30) + [116]
        let bars = CurveSeries.mirroredMiniBars(up, down)
        XCTAssertEqual(bars.top.count, 24)
        XCTAssertEqual(bars.bottom.count, 24)
        for bar in bars.top { XCTAssertEqual(bar.y + bar.height, 10, accuracy: 0.001) }
        for bar in bars.bottom { XCTAssertEqual(bar.y, 10.5) }
        XCTAssertEqual(bars.bottom[23].height, 9, accuracy: 0.001)
        XCTAssertEqual(bars.bottom[0].height, 0.5)
        XCTAssertEqual(bars.top[23].height, (29.0 / 116).squareRoot() * 9, accuracy: 0.001)
    }
}
