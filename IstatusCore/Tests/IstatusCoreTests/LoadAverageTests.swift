import XCTest
@testable import IstatusCore

final class LoadAverageTests: XCTestCase {
    func testParsesRawFixedPointSlots() {
        let averages = LoadAverages(rawFixedPoint: [2560, 1280, 640], scale: 1024)
        XCTAssertEqual(averages.load1, 2.5)
        XCTAssertEqual(averages.load5, 1.25)
        XCTAssertEqual(averages.load15, 0.625, accuracy: 1e-12)
    }

    func testParsesZeroLoad() {
        let averages = LoadAverages(rawFixedPoint: [0, 0, 0], scale: 1024)
        XCTAssertEqual(averages, LoadAverages(load1: 0, load5: 0, load15: 0))
    }

    func testUsesKernelScaleNotHardcoded1024() {
        // 新内核 fscale=2048：同一 raw 值换算结果减半
        let averages = LoadAverages(rawFixedPoint: [4096, 2048, 1024], scale: 2048)
        XCTAssertEqual(averages.load1, 2)
        XCTAssertEqual(averages.load5, 1)
        XCTAssertEqual(averages.load15, 0.5)
    }

    func testCoreNormalizedRatioLow() {
        // 比例 = load1/ncpu：0.4 核 → 40% → 绿档
        XCTAssertEqual(loadUsagePercent(0.4, cores: 1), 40, accuracy: 1e-12)
        XCTAssertEqual(usagePalette(loadUsagePercent(1.6, cores: 4)), .low)
    }

    func testCoreNormalizedRatioMediumAtHalf() {
        // 0.5 核归一 → 50% → 黄档
        XCTAssertEqual(usagePalette(loadUsagePercent(2.0, cores: 4)), .medium)
    }

    func testCoreNormalizedRatioMediumAtEightTenths() {
        // 0.8 核归一 → 80%，仍未越黄档上界（>80 才红）
        XCTAssertEqual(usagePalette(loadUsagePercent(3.2, cores: 4)), .medium)
    }

    func testCoreNormalizedRatioHighAboveEightTenths() {
        XCTAssertEqual(usagePalette(loadUsagePercent(3.25, cores: 4)), .high)
    }

    func testZeroCoresDoesNotDivideByZero() {
        XCTAssertEqual(loadUsagePercent(4.0, cores: 0), 0)
    }
}
