import XCTest
@testable import IstatusCore

/// R3：托盘刷新按「视图模型快照」去重——同快照跳过、新采样（数值或曲线推进）不等则更新。
final class TraySnapshotTests: XCTestCase {
    private func cpu(percent: Double, curve: [Double]) -> TraySnapshot {
        TraySnapshot(
            top: [TraySnapshot.TextPart("CPU", role: .dim)],
            bottom: [TraySnapshot.TextPart(String(format: "%.0f", percent)), TraySnapshot.TextPart("%", unit: true)],
            spark: .line(curve, filled: true)
        )
    }

    // 同数值 + 同曲线 → 快照相等 → 跳过重绘
    func testSameValuesAndCurveAreEqual() {
        XCTAssertEqual(cpu(percent: 12, curve: [1, 2, 3]), cpu(percent: 12, curve: [1, 2, 3]))
    }

    // 数值不变但曲线推进（新采样入列）→ 快照不等 → 仍更新
    func testCurveAdvanceBreaksEquality() {
        XCTAssertNotEqual(cpu(percent: 12, curve: [1, 2, 3]), cpu(percent: 12, curve: [2, 3, 4]))
    }

    // 新采样改变数值 → 快照不等
    func testValueChangeBreaksEquality() {
        XCTAssertNotEqual(cpu(percent: 12, curve: [1, 2, 3]), cpu(percent: 13, curve: [1, 2, 3]))
    }

    // 曲线点数变化（首个采样入列）→ 快照不等
    func testPointCountChangeBreaksEquality() {
        XCTAssertNotEqual(cpu(percent: 12, curve: [1, 2, 3]), cpu(percent: 12, curve: [1, 2, 3, 4]))
    }

    // role / unit 影响展示，参与相等性
    func testRoleAndUnitAffectEquality() {
        let a = TraySnapshot(top: [TraySnapshot.TextPart("↑1.2", role: .up)], bottom: [], spark: .hidden)
        let b = TraySnapshot(top: [TraySnapshot.TextPart("↑1.2", role: .down)], bottom: [], spark: .hidden)
        let c = TraySnapshot(top: [TraySnapshot.TextPart("1.2", role: .up)], bottom: [], spark: .hidden)
        XCTAssertNotEqual(a, b)
        XCTAssertNotEqual(a, c)
    }

    // dual 双波上下行次序参与相等性
    func testDualOrderAffectEquality() {
        let a = TraySnapshot.Spark.dual(up: [1], down: [2])
        let b = TraySnapshot.Spark.dual(up: [2], down: [1])
        XCTAssertNotEqual(a, b)
    }

    // 迷你图变体互换 → 不等（text/graphic 切换后必然重绘，R4）
    func testSparkVariantAffectEquality() {
        let a = TraySnapshot(top: [], bottom: [], spark: .hidden)
        let b = TraySnapshot(top: [], bottom: [], spark: .line([1, 2], filled: true))
        XCTAssertNotEqual(a, b)
    }

    // 占位快照（无读数）相等
    func testPlaceholderEquality() {
        XCTAssertEqual(TraySnapshot.placeholder("NET"), TraySnapshot.placeholder("NET"))
        XCTAssertNotEqual(TraySnapshot.placeholder("NET"), TraySnapshot.placeholder("CPU"))
    }
}
