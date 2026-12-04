import XCTest
@testable import Brightness

final class CombinedBrightnessMathTests: XCTestCase {
    /// 滑条 0–100 → 尼特：50% × 400nit 参考屏 = 200nit；越界截断。
    func testTargetNitsMapsAndClamps() {
        XCTAssertEqual(CombinedBrightnessMath.targetNits(combined: 50, referenceMaxNits: 400), 200, accuracy: 0.001)
        XCTAssertEqual(CombinedBrightnessMath.targetNits(combined: 0, referenceMaxNits: 400), 0, accuracy: 0.001)
        XCTAssertEqual(CombinedBrightnessMath.targetNits(combined: 100, referenceMaxNits: 400), 400, accuracy: 0.001)
        XCTAssertEqual(CombinedBrightnessMath.targetNits(combined: 150, referenceMaxNits: 400), 400, accuracy: 0.001)
        XCTAssertEqual(CombinedBrightnessMath.targetNits(combined: -10, referenceMaxNits: 400), 0, accuracy: 0.001)
    }

    /// 目标尼特 ÷ 各屏 maxNits：顶格屏保持 1.0，暗屏按比例。
    func testTargetFractionScalesAndClamps() {
        XCTAssertEqual(CombinedBrightnessMath.targetFraction(targetNits: 200, displayMaxNits: 400) ?? -1, 0.5, accuracy: 0.001)
        // 顶格：target 400nit，屏只有 250nit → 1.0（不动，不拉爆）
        XCTAssertEqual(CombinedBrightnessMath.targetFraction(targetNits: 400, displayMaxNits: 250) ?? -1, 1.0, accuracy: 0.001)
        XCTAssertEqual(CombinedBrightnessMath.targetFraction(targetNits: 100, displayMaxNits: 250) ?? -1, 0.4, accuracy: 0.001)
        XCTAssertNil(CombinedBrightnessMath.targetFraction(targetNits: 200, displayMaxNits: 0), "maxNits 缺失返回 nil 走退化")
    }

    /// maxNits 缺失屏退化：按参考屏比例缩放；旧参考为 0 时 1:1 直通；越界截断。
    func testFallbackFractionFollowsReferenceRatio() {
        // 参考屏 0.5 → 0.75（×1.5），缺失屏 0.4 → 0.6
        XCTAssertEqual(
            CombinedBrightnessMath.fallbackFraction(displayCurrentFraction: 0.4, oldRefFraction: 0.5, newRefFraction: 0.75),
            0.6, accuracy: 0.001
        )
        // 顶格截断：缺失屏已 1.0，右拉不再变
        XCTAssertEqual(
            CombinedBrightnessMath.fallbackFraction(displayCurrentFraction: 1.0, oldRefFraction: 0.5, newRefFraction: 0.75),
            1.0, accuracy: 0.001
        )
        // 左拉到参考屏 0：缺失屏也归零
        XCTAssertEqual(
            CombinedBrightnessMath.fallbackFraction(displayCurrentFraction: 0.4, oldRefFraction: 0.5, newRefFraction: 0),
            0, accuracy: 0.001
        )
        // 旧参考为 0：1:1 直通
        XCTAssertEqual(
            CombinedBrightnessMath.fallbackFraction(displayCurrentFraction: 0.2, oldRefFraction: 0, newRefFraction: 0.3),
            0.3, accuracy: 0.001
        )
    }

    /// 总控初值反推：某屏 0.5 × 400nit = 200nit ÷ 参考 400nit = 50%。
    func testCombinedPercentageRoundTrip() {
        XCTAssertEqual(
            CombinedBrightnessMath.combinedPercentage(fraction: 0.5, displayMaxNits: 400, referenceMaxNits: 400),
            50, accuracy: 0.001
        )
        // 非参考屏：0.5 × 250nit = 125 ÷ 400 = 31.25%
        XCTAssertEqual(
            CombinedBrightnessMath.combinedPercentage(fraction: 0.5, displayMaxNits: 250, referenceMaxNits: 400),
            31.25, accuracy: 0.001
        )
        // 全缺 maxNits（refMax 传 100 兜底）：fraction 直通百分比
        XCTAssertEqual(
            CombinedBrightnessMath.combinedPercentage(fraction: 0.4, displayMaxNits: 100, referenceMaxNits: 100),
            40, accuracy: 0.001
        )
    }
}
