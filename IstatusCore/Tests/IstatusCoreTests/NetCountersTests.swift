import XCTest
@testable import IstatusCore

final class NetCountersTests: XCTestCase {
    private let en0 = InterfaceCounters(name: "en0", ibytes: 1_000, obytes: 2_000)
    private let en0Counters = NetCounters(ibytes: 1_000, obytes: 2_000)
    private let lo0 = InterfaceCounters(name: "lo0", ibytes: 100, obytes: 100)
    private let utun = InterfaceCounters(name: "utun3", ibytes: 10, obytes: 20)

    func testExcludesLoopbackAndCountsUtun() {
        let total = NetAggregator.aggregate([lo0, en0, utun])
        XCTAssertEqual(total.ibytes, 1_010)
        XCTAssertEqual(total.obytes, 2_020)
    }

    func testDualStackDeduplicatesByInterfaceName() {
        // IPv4 与 IPv6 条目各自携带同一份 if_data 计数，按接口名只取一份
        let list = [en0, InterfaceCounters(name: "en0", ibytes: 1_000, obytes: 2_000)]
        let total = NetAggregator.aggregate(list)
        XCTAssertEqual(total.ibytes, 1_000)
        XCTAssertEqual(total.obytes, 2_000)
    }

    func testRateFromDiff() {
        let current = NetCounters(ibytes: 3_000, obytes: 4_000)
        let rate = current.rate(since: NetCounters(ibytes: en0.ibytes, obytes: en0.obytes), elapsed: 2)
        XCTAssertEqual(rate!.downBytesPerSecond, 1_000, accuracy: 0.001)
        XCTAssertEqual(rate!.upBytesPerSecond, 1_000, accuracy: 0.001)
    }

    func testZeroElapsedReturnsNil() {
        XCTAssertNil(en0Counters.rate(since: en0Counters, elapsed: 0))
    }

    func testCounterResetDropsSample() {
        let higher = NetCounters(ibytes: 5_000, obytes: 5_000)
        let reset = NetCounters(ibytes: 50, obytes: 6_000) // 下行回绕/重置
        XCTAssertNil(reset.rate(since: higher, elapsed: 1))
    }

    func testIdenticalCountersYieldZeroRate() {
        let rate = en0Counters.rate(since: en0Counters, elapsed: 1)
        XCTAssertEqual(rate!.downBytesPerSecond, 0, accuracy: 0.001)
        XCTAssertEqual(rate!.upBytesPerSecond, 0, accuracy: 0.001)
    }
}
