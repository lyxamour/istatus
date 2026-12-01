import XCTest
import CoreGraphics
@testable import IstatusCore

final class CombinedCardTests: XCTestCase {
    private let all = AppSettings.Module.allCases

    func testRowsFollowEnabledModules() {
        var card = CombinedCard(rows: all)
        XCTAssertEqual(card.rows.count, 7)
        card.setRows(all.filter { $0 != .gpu })
        XCTAssertEqual(card.rows.count, 6)
        XCTAssertFalse(card.rows.contains(.gpu))
    }

    func testOpenSelectsAndExpands() {
        var card = CombinedCard(rows: all)
        card.open(2)
        XCTAssertEqual(card.selected, 2)
        XCTAssertEqual(card.expanded, .net)
        card.open(99)
        XCTAssertEqual(card.expanded, .net)
    }

    func testArrowsClampAtEnds() {
        var card = CombinedCard(rows: [.cpu, .ram, .net])
        XCTAssertEqual(card.selected, 0)
        XCTAssertTrue(card.handle(.up))
        XCTAssertEqual(card.selected, 0)
        XCTAssertTrue(card.handle(.down))
        XCTAssertTrue(card.handle(.down))
        XCTAssertTrue(card.handle(.down))
        XCTAssertEqual(card.selected, 2)
        XCTAssertTrue(card.handle(.up))
        XCTAssertEqual(card.selected, 1)
    }

    func testRightExpandsEscapeCollapses() {
        var card = CombinedCard(rows: [.cpu, .ram, .net])
        _ = card.handle(.down)
        XCTAssertTrue(card.handle(.right))
        XCTAssertEqual(card.expanded, .ram)
        XCTAssertTrue(card.handle(.escape))
        XCTAssertNil(card.expanded)
        // 已收起时 Esc 不消费，交给弹窗关闭
        XCTAssertFalse(card.handle(.escape))
    }

    func testArrowCollapsesFlyout() {
        var card = CombinedCard(rows: [.cpu, .ram])
        card.open(0)
        _ = card.handle(.down)
        XCTAssertNil(card.expanded)
        XCTAssertEqual(card.selected, 1)
    }

    func testDisablingExpandedModuleCollapses() {
        var card = CombinedCard(rows: all)
        card.open(6)
        card.setRows(Array(all.prefix(3)))
        XCTAssertNil(card.expanded)
        XCTAssertEqual(card.selected, 2)
        card.open(1)
        card.setRows([.ram, .cpu])
        XCTAssertEqual(card.expanded, .ram)
        XCTAssertEqual(card.selected, 0)
    }

    func testKeyCodes() {
        XCTAssertEqual(CombinedCard.Key(keyCode: 126), .up)
        XCTAssertEqual(CombinedCard.Key(keyCode: 125), .down)
        XCTAssertEqual(CombinedCard.Key(keyCode: 124), .right)
        XCTAssertEqual(CombinedCard.Key(keyCode: 53), .escape)
        XCTAssertNil(CombinedCard.Key(keyCode: 123))
    }

    /// 子卡片顶边 = 行顶边（差 0px）：行顶 = 卡片顶 − (8 + 4 + 36 × index)
    func testFlyoutTopAlignsWithRowTop() {
        let card = CGRect(x: 100, y: 300, width: 300, height: 400)
        let size = CGSize(width: 300, height: 200)
        for index in 0..<7 {
            let frame = CombinedCard.flyoutFrame(card: card, rowIndex: index, size: size, screen: nil)
            let rowTop = card.maxY - (8 + 4 + 36 * Double(index))
            XCTAssertEqual(frame.maxY - rowTop, 0)
            XCTAssertEqual(frame.minX, card.maxX + 8)
        }
    }

    func testFlyoutFlipsLeftAndStaysOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 800, height: 600)
        let card = CGRect(x: 450, y: 100, width: 300, height: 480)
        let frame = CombinedCard.flyoutFrame(card: card, rowIndex: 6, size: CGSize(width: 300, height: 400), screen: screen)
        XCTAssertEqual(frame.maxX, card.minX - 8)
        XCTAssertEqual(frame.minY, 0)
    }
}
