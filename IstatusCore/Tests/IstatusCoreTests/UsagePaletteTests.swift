import XCTest
@testable import IstatusCore

final class UsagePaletteTests: XCTestCase {
    func testBoundaries() {
        XCTAssertEqual(usagePalette(0), .low)
        XCTAssertEqual(usagePalette(49.9), .low)
        XCTAssertEqual(usagePalette(50), .medium)
        XCTAssertEqual(usagePalette(79.9), .medium)
        XCTAssertEqual(usagePalette(80), .medium)
        XCTAssertEqual(usagePalette(80.1), .high)
        XCTAssertEqual(usagePalette(100), .high)
    }

    func testOneDarkValues() {
        // One Dark 三档：绿 #98c379 / 黄 #e5c07b / 红 #e06c75
        XCTAssertEqual(OneDark.green, 0x98c379)
        XCTAssertEqual(OneDark.yellow, 0xe5c07b)
        XCTAssertEqual(OneDark.red, 0xe06c75)
        XCTAssertEqual(UsagePalette.low, UsagePalette(hex: 0x98c379))
        XCTAssertEqual(UsagePalette.medium, UsagePalette(hex: 0xe5c07b))
        XCTAssertEqual(UsagePalette.high, UsagePalette(hex: 0xe06c75))
    }

    func testHexInit() {
        let c = UsagePalette(hex: 0x282c34)
        XCTAssertEqual(c.red, 0x28 / 255, accuracy: 1e-12)
        XCTAssertEqual(c.green, 0x2c / 255, accuracy: 1e-12)
        XCTAssertEqual(c.blue, 0x34 / 255, accuracy: 1e-12)
    }
}
