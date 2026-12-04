import Foundation
import XCTest
@testable import KeepAwake

final class KeepAwakeStoreTests: XCTestCase {
    @MainActor
    func testRestoresRemainingTimeAndClearsExpiredSession() async {
        let suite = NSTemporaryDirectory() + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let start = Date()
        var current = start
        var timeouts: [TimeInterval?] = []
        var releases = 0
        let acquire: (KeepAwakeStore.Mode, TimeInterval?) -> KeepAwakeStore.Assertions? = { _, timeout in
            timeouts.append(timeout)
            return .init { releases += 1 }
        }

        let firstRun = KeepAwakeStore(defaults: defaults, now: { current }, acquire: acquire)
        firstRun.setDuration(60)
        firstRun.setMode(.display)
        firstRun.setMode(.displayAndSystem)
        XCTAssertEqual(firstRun.deadline, start.addingTimeInterval(60))
        firstRun.releaseForTermination()
        XCTAssertEqual(releases, 2)

        current = start.addingTimeInterval(20)
        let nextRun = KeepAwakeStore(defaults: defaults, now: { current }, acquire: acquire)
        nextRun.restore()
        XCTAssertEqual(nextRun.mode, .displayAndSystem)
        XCTAssertEqual(timeouts, [60, 60, 40])
        current = start.addingTimeInterval(60)
        nextRun.expireIfNeeded()
        XCTAssertEqual(nextRun.mode, .off)
        XCTAssertEqual(releases, 3)
        firstRun.releaseForTermination()
        let afterExpiry = KeepAwakeStore(defaults: defaults, now: { current }, acquire: acquire)
        afterExpiry.restore()
        XCTAssertEqual(afterExpiry.mode, .off)
        XCTAssertEqual(timeouts.count, 3)
    }

    @MainActor
    func testFailedChangeKeepsIndefiniteSessionAndOffClearsIt() async {
        let suite = NSTemporaryDirectory() + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var releases = 0
        let store = KeepAwakeStore(defaults: defaults, now: Date.init) { mode, timeout in
            guard mode == .display, timeout == nil else { return nil }
            return .init { releases += 1 }
        }
        store.setMode(.display)
        store.setDuration(120)
        XCTAssertTrue(store.didFail)
        XCTAssertEqual(store.mode, .display)
        XCTAssertNil(store.deadline)
        XCTAssertNil(store.duration)
        XCTAssertEqual(releases, 0)

        store.setMode(.off)
        XCTAssertEqual(releases, 1)
        XCTAssertFalse(store.didFail)
        let nextRun = KeepAwakeStore(defaults: defaults, now: Date.init) { _, _ in
            XCTFail("A manually stopped session must not be restored")
            return nil
        }
        nextRun.restore()
        XCTAssertEqual(nextRun.mode, .off)
    }
}
