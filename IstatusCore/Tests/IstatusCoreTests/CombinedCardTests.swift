import XCTest
import CoreGraphics
@testable import IstatusCore

final class CombinedCardTests: XCTestCase {
    private let all = AppSettings.Module.allCases

    func testSectionsFollowMenuModules() {
        var card = CombinedCard(sections: [.net, .cpu])
        XCTAssertEqual(card.sections, [.net, .cpu])
        card.setSections([.cpu, .ram, .net])
        XCTAssertEqual(card.sections, [.cpu, .ram, .net])
    }

    // 点分区标题展开完整卡，再点同一标题收起；不在下拉里的模块不响应
    func testToggleOpensAndClosesFlyout() {
        var card = CombinedCard(sections: [.cpu, .ram, .net])
        card.toggle(.ram)
        XCTAssertEqual(card.expanded, .ram)
        card.toggle(.net)
        XCTAssertEqual(card.expanded, .net)
        card.toggle(.net)
        XCTAssertNil(card.expanded)
        card.toggle(.gpu)
        XCTAssertNil(card.expanded)
    }

    func testHidingExpandedSectionCollapses() {
        var card = CombinedCard(sections: all)
        card.toggle(.probe)
        card.setSections([.cpu, .probe])
        XCTAssertEqual(card.expanded, .probe)
        card.setSections([.cpu])
        XCTAssertNil(card.expanded)
    }

    /// 子卡片顶边 = 分区顶边（差 0px），放在卡片右侧 8px；负的 top（分区滚出顶边）夹到卡片顶
    func testFlyoutTopAlignsWithSectionTop() {
        let card = CGRect(x: 100, y: 300, width: 300, height: 400)
        let size = CGSize(width: 300, height: 200)
        for top in [8.0, 120.5, 390] {
            let frame = CombinedCard.flyoutFrame(card: card, top: top, size: size, screen: nil)
            XCTAssertEqual(frame.maxY, card.maxY - top)
            XCTAssertEqual(frame.minX, card.maxX + 8)
        }
        XCTAssertEqual(CombinedCard.flyoutFrame(card: card, top: -40, size: size, screen: nil).maxY, card.maxY)
    }

    func testFlyoutFlipsLeftAndStaysOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 800, height: 600)
        let card = CGRect(x: 450, y: 100, width: 300, height: 480)
        let frame = CombinedCard.flyoutFrame(card: card, top: 400, size: CGSize(width: 300, height: 400), screen: screen)
        XCTAssertEqual(frame.maxX, card.minX - 8)
        XCTAssertEqual(frame.minY, 0)
    }

    func testMaxHeightLeavesRoomForArrow() {
        XCTAssertEqual(CombinedCard.maxHeight(visibleScreenHeight: 875), 843)
    }
}
