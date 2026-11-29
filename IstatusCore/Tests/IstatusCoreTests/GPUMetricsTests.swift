import XCTest
@testable import IstatusCore

final class GPUMetricsTests: XCTestCase {
    func testParseReadsUtilizationAndMemory() {
        let metrics = GPUMetrics.parse(statistics: ["Device Utilization %": 64, "In use system memory": 1_757_724_672])
        XCTAssertEqual(metrics.utilizationPercent, 64)
        XCTAssertEqual(metrics.memoryBytes, 1_757_724_672)
    }

    func testParseFallsBackToGPUActivityKey() {
        let metrics = GPUMetrics.parse(statistics: ["GPU Activity(%)": 42])
        XCTAssertEqual(metrics.utilizationPercent, 42)
        XCTAssertNil(metrics.memoryBytes)
    }

    func testParseClampsOutOfRangeUtilization() {
        XCTAssertEqual(GPUMetrics.parse(statistics: ["Device Utilization %": 150]).utilizationPercent, 100)
        XCTAssertEqual(GPUMetrics.parse(statistics: ["Device Utilization %": -5]).utilizationPercent, 0)
    }

    func testParseToleratesMissingFields() {
        let metrics = GPUMetrics.parse(statistics: ["Temperature(C)": 55.0])
        XCTAssertNil(metrics.utilizationPercent)
        XCTAssertNil(metrics.memoryBytes)
    }

    func testPrimaryPicksFirstDeviceWithUtilization() {
        let devices = [
            GPUMetrics(utilizationPercent: nil, memoryBytes: 100),
            GPUMetrics(utilizationPercent: 30, memoryBytes: 200),
            GPUMetrics(utilizationPercent: 80, memoryBytes: 300),
        ]
        XCTAssertEqual(GPUMetrics.primary(devices), GPUMetrics(utilizationPercent: 30, memoryBytes: 200))
    }

    func testPrimaryFallsBackToFirstDeviceWithoutUtilization() {
        let devices = [
            GPUMetrics(utilizationPercent: nil, memoryBytes: 100),
            GPUMetrics(utilizationPercent: nil, memoryBytes: 200),
        ]
        XCTAssertEqual(GPUMetrics.primary(devices), devices[0])
        XCTAssertNil(GPUMetrics.primary([]))
    }
}
