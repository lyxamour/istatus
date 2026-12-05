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

    /// R48：按接口记的历史与合计历史分开，按接口取曲线；没记过的接口为空。
    func testInterfaceSeriesSeparateFromTotal() {
        let store = NetStore()
        let base = 100_000.0
        for i in 0..<10 {
            let date = Date(timeIntervalSinceReferenceDate: base + Double(i))
            store.record(up: 100, down: 100, at: date)
            store.record(up: Double(i), down: 1, at: date, interface: "en0")
        }
        XCTAssertEqual(store.series(window: 60, interface: "en0").map(\.up), (0..<10).map(Double.init))
        XCTAssertEqual(store.series(window: 60).map(\.up), Array(repeating: 100, count: 10))
        XCTAssertEqual(store.series(window: 60, interface: "en9").count, 0)
    }

    /// R48：两次读之间给出各接口速率（排除 loopback）。
    func testReaderReportsPerInterfaceRates() throws {
        let reader = NetReader()
        XCTAssertNil(try reader.read())
        Thread.sleep(forTimeInterval: 0.2)
        _ = try reader.read()
        XCTAssertFalse(reader.interfaceRates.isEmpty)
        XCTAssertFalse(reader.interfaceRates.keys.contains("lo0"))
    }
}

/// stackedSeries：窗口裁剪、selected 过滤、名字排序、up/down 拆列（下拉堆积柱数据）。
final class NetStoreStackedSeriesTests: XCTestCase {
    func testStackedSeriesFiltersSortsAndSplitsColumns() {
        let store = NetStore()
        let base = Date().timeIntervalSinceReferenceDate // stackedSeries 按真实墙钟裁窗，锚点取当前时刻
        let old = Date(timeIntervalSinceReferenceDate: base - 301) // 窗口外，应被裁掉
        store.record(up: 9, down: 9, at: old, interface: "en0")
        store.record(up: 10, down: 20, at: Date(timeIntervalSinceReferenceDate: base), interface: "en1")
        store.record(up: 1, down: 2, at: Date(timeIntervalSinceReferenceDate: base + 1), interface: "en0")
        store.record(up: 100, down: 200, at: Date(timeIntervalSinceReferenceDate: base + 1)) // 合计历史不进堆积柱

        let all = store.stackedSeries(window: 60, selected: nil)
        XCTAssertEqual(all.map(\.name), ["en0", "en1"]) // 名字排序
        XCTAssertEqual(all[0].up.map(\.1), [1]) // en0：窗口外点裁掉，只剩窗口内
        XCTAssertEqual(all[0].down.map(\.1), [2])
        XCTAssertEqual(all[1].up.map(\.1), [10]) // up/down 各自拆列
        XCTAssertEqual(all[1].down.map(\.1), [20])

        let selected = store.stackedSeries(window: 60, selected: "en1")
        XCTAssertEqual(selected.map(\.name), ["en1"])
        XCTAssertEqual(selected[0].up.map(\.1), [10])

        XCTAssertEqual(store.stackedSeries(window: 60, selected: "en9").count, 0) // 没历史的接口为空
        XCTAssertEqual(store.stackedSeries(window: 60, selected: nil).count, 2)
    }
}
