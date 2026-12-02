import XCTest
@testable import IstatusCore

final class PanelMetricsTests: XCTestCase {
    // 锁定稿值：区块圆角 10（R62 D2）/ 描边 0.5（卡片外圈）/ 内边距 8·12 / 间距 8
    func testBlockMetricsMatchDesign() {
        XCTAssertEqual(PanelMetrics.cardWidth, 300)
        XCTAssertEqual(PanelMetrics.cardPadding, 8)
        XCTAssertEqual(PanelMetrics.blockCornerRadius, 10)
        XCTAssertEqual(PanelMetrics.blockStroke, 0.5)
        XCTAssertEqual(PanelMetrics.blockPaddingVertical, 8)
        XCTAssertEqual(PanelMetrics.blockPaddingHorizontal, 12)
        XCTAssertEqual(PanelMetrics.blockSpacing, 8)
    }

    // 区块头 12 + .04em；大数字 24 + -.02em
    func testTypeMetricsMatchDesign() {
        XCTAssertEqual(PanelMetrics.headerFontSize, 12)
        XCTAssertEqual(PanelMetrics.headerTracking, 0.48, accuracy: 1e-9)
        XCTAssertEqual(PanelMetrics.bigNumberFontSize, 24)
        XCTAssertEqual(PanelMetrics.bigNumberTracking, -0.48, accuracy: 1e-9)
        XCTAssertEqual(PanelMetrics.rateNumberFontSize, 22)
        XCTAssertEqual(PanelMetrics.rowFontSize, 13)
    }

    func testLightOutline() {
        XCTAssertEqual(PanelMetrics.lightOutlineOpacity, 0.18)
        XCTAssertTrue(ThemePalette.light.isLight)
        XCTAssertFalse(ThemePalette.oneDark.isLight)
        XCTAssertFalse(ThemePalette.nord.isLight)
    }
}
