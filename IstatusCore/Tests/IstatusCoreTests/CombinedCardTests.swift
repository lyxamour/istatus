import XCTest
import CoreGraphics
@testable import IstatusCore

final class CombinedCardTests: XCTestCase {
    private let all = DropdownSection.allCases

    // 分区 = 菜单栏项 dropdown 的分区，按存储顺序（不按模块 / 目录顺序重排），同模块多个分区各自成区
    func testSectionsFollowItemDropdownOrder() {
        var item = MenuBarItem(metrics: [.cpuUsage, .netBoth])
        item.dropdown = [.netRate, .cpuCores, .probeList, .cpuOverview]
        var card = CombinedCard(sections: item.dropdown)
        XCTAssertEqual(card.sections, [.netRate, .cpuCores, .probeList, .cpuOverview])
        card.setSections([.loadAverage, .netRate])
        XCTAssertEqual(card.sections, [.loadAverage, .netRate])
    }

    // 重复分区只留首次出现的位置；空列表合法（下拉显示占位提示）
    func testDuplicateSectionsKeepFirstPosition() {
        XCTAssertEqual(CombinedCard(sections: [.diskIO, .cpuOverview, .diskIO, .cpuOverview]).sections, [.diskIO, .cpuOverview])
        var card = CombinedCard(sections: [.cpuOverview])
        card.setSections([.memOverview, .cpuOverview, .memOverview])
        XCTAssertEqual(card.sections, [.memOverview, .cpuOverview])
        XCTAssertEqual(CombinedCard(sections: []).sections, [])
    }

    // 点分区标题展开完整卡，再点同一标题收起；不在下拉里的分区不响应
    func testToggleOpensAndClosesFlyout() {
        var card = CombinedCard(sections: [.cpuOverview, .cpuCores, .memOverview])
        card.toggle(.memOverview)
        XCTAssertEqual(card.expanded, .memOverview)
        card.toggle(.cpuCores)
        XCTAssertEqual(card.expanded?.module, .cpu)
        card.toggle(.cpuCores)
        XCTAssertNil(card.expanded)
        card.toggle(.gpuOverview)
        XCTAssertNil(card.expanded)
    }

    func testHidingExpandedSectionCollapses() {
        var card = CombinedCard(sections: all)
        card.toggle(.probeList)
        card.setSections([.cpuOverview, .probeList])
        XCTAssertEqual(card.expanded, .probeList)
        card.setSections([.cpuOverview])
        XCTAssertNil(card.expanded)
    }

    // 拨测分区列出本项拨测展示块自带的目标，按块顺序；其它块不贡献目标
    func testProbeSectionListsItemProbeBlockTargets() {
        var item = MenuBarItem(metrics: [.probeRTT, .cpuUsage, .probeRTT])
        item.blocks[2].probe?.host = "example.com"
        XCTAssertEqual(item.probeTargets.map(\.host), [ProbeTarget.defaultTargets[0].host, "example.com"])
        XCTAssertEqual(MenuBarItem(metrics: [.cpuUsage]).probeTargets, [])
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
