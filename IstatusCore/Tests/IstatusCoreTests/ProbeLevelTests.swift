import XCTest
@testable import IstatusCore

final class ProbeLevelTests: XCTestCase {
    func testProbeLevelMapping() {
        let thresholds = LevelThresholds(usageWarning: 60, usageCritical: 90, downWarning: 0, downCritical: 0,
                                         upWarning: 0, upCritical: 0, latencyWarning: 100, latencyCritical: 300)
        XCTAssertEqual(thresholds.probeLevel(nil), nil)
        XCTAssertEqual(thresholds.probeLevel(.failure(reason: "refused")), .high)
        XCTAssertEqual(thresholds.probeLevel(.timeout), .medium)
        XCTAssertEqual(thresholds.probeLevel(.normal(latencyMs: 0)), .low)
        XCTAssertEqual(thresholds.probeLevel(.normal(latencyMs: 50)), .low)
        XCTAssertEqual(thresholds.probeLevel(.normal(latencyMs: 200)), .medium)
        XCTAssertEqual(thresholds.probeLevel(.normal(latencyMs: 400)), .high)
    }
}
