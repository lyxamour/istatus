import XCTest
@testable import Probe

final class SampleStoreTests: XCTestCase {
    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    // R4：成功率 = 成功数/总数
    func testSuccessRateIsSuccessOverTotal() {
        let store = ProbeSampleStore(directory: tempDir())
        let id = UUID()
        let now = Date()
        store.record(targetID: id, success: true, at: now.addingTimeInterval(-30))
        store.record(targetID: id, success: true, at: now.addingTimeInterval(-20))
        store.record(targetID: id, success: false, at: now.addingTimeInterval(-10))
        XCTAssertEqual(store.successRate(targetID: id, now: now)!, 2.0 / 3.0, accuracy: 1e-9)
    }

    // R4：窗口内无样本返回 nil（面板显示规则：不加后缀）
    func testEmptySamplesReturnNil() {
        let store = ProbeSampleStore(directory: tempDir())
        XCTAssertNil(store.successRate(targetID: UUID()))
    }

    // R1：滑动窗口丢弃 24h 外样本
    func testSlidingWindowDropsOldSamples() {
        let store = ProbeSampleStore(directory: tempDir())
        let id = UUID()
        let now = Date()
        store.record(targetID: id, success: false, at: now.addingTimeInterval(-25 * 3600))
        store.record(targetID: id, success: true, at: now.addingTimeInterval(-10))
        XCTAssertEqual(store.successRate(targetID: id, now: now)!, 1.0, accuracy: 1e-9)
    }

    // R2：写入 → flushNow → 重开存储 → 读回一致
    func testPersistenceRoundTripAcrossReopen() {
        let dir = tempDir()
        let id = UUID()
        let now = Date()
        let store = ProbeSampleStore(directory: dir)
        store.record(targetID: id, success: true, at: now.addingTimeInterval(-5))
        store.record(targetID: id, success: false, at: now.addingTimeInterval(-1))
        store.flushNow()
        let reopened = ProbeSampleStore(directory: dir)
        XCTAssertEqual(reopened.successRate(targetID: id, now: now)!, 0.5, accuracy: 1e-9)
    }

    // R5：节流窗口内的多次记录在 flush 时全部在盘（写入合并、不丢样本）
    func testRapidRecordsAllPersistAfterFlush() {
        let dir = tempDir()
        let id = UUID()
        let now = Date()
        let store = ProbeSampleStore(directory: dir)
        for i in 0..<10 {
            store.record(targetID: id, success: i % 2 == 0, at: now.addingTimeInterval(Double(-100 + i)))
        }
        store.flushNow()
        let reopened = ProbeSampleStore(directory: dir)
        XCTAssertEqual(reopened.successRate(targetID: id, now: now)!, 0.5, accuracy: 1e-9)
    }
}
