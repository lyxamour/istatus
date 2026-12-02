import XCTest
import CoreGraphics
@testable import IstatusCore

final class CombinedCardTests: XCTestCase {
    private func entries(_ sections: [DropdownSection]) -> [DropdownEntry] { sections.map { DropdownEntry(section: $0) } }

    // 条目 = 菜单栏项 dropdown 的条目，按存储顺序（不按模块 / 目录顺序重排），同种类多个条目各自成区
    func testEntriesFollowItemDropdownOrder() {
        let list = entries([.netRate, .cpuCores, .probeList, .cpuOverview, .probeList])
        var card = CombinedCard(entries: list)
        XCTAssertEqual(card.entries, list)
        card.setEntries([list[3], list[0]])
        XCTAssertEqual(card.entries.map(\.section), [.cpuOverview, .netRate])
    }

    // 重复 id 只留首次出现的位置；空列表合法（下拉显示占位提示）
    func testDuplicateIDsKeepFirstPosition() {
        let list = entries([.diskIO, .cpuOverview])
        XCTAssertEqual(CombinedCard(entries: [list[0], list[1], list[0]]).entries, list)
        XCTAssertEqual(CombinedCard(entries: []).entries, [])
    }

    // 点条目标题展开完整卡，再点同一标题收起；不在下拉里的条目不响应
    func testToggleOpensAndClosesFlyout() {
        let list = entries([.cpuOverview, .cpuCores, .memOverview])
        var card = CombinedCard(entries: list)
        card.toggle(list[2].id)
        XCTAssertEqual(card.expandedEntry?.section, .memOverview)
        card.toggle(list[1].id)
        XCTAssertEqual(card.expandedEntry?.section.module, .cpu)
        card.toggle(list[1].id)
        XCTAssertNil(card.expanded)
        card.toggle(UUID())
        XCTAssertNil(card.expanded)
    }

    func testRemovingExpandedEntryCollapses() {
        let list = entries(DropdownSection.allCases)
        var card = CombinedCard(entries: list)
        let probe = list.last!
        card.toggle(probe.id)
        card.setEntries([list[0], probe])
        XCTAssertEqual(card.expanded, probe.id)
        card.setEntries([list[0]])
        XCTAssertNil(card.expanded)
    }

    // 本项拨测目标 = 拨测块目标（按块顺序）+ 拨测条目目标；其它块不贡献目标
    func testItemProbeTargetsCombineBlocksAndEntries() {
        var item = MenuBarItem(metrics: [.probeRTT, .cpuUsage, .probeRTT])
        item.blocks[2].probe?.host = "example.com"
        item.dropdown = [DropdownEntry(section: .probeList, probeTargets: [ProbeTarget(host: "8.8.8.8")])]
        XCTAssertEqual(item.probeTargets.map(\.host), [ProbeTarget.defaultTargets[0].host, "example.com", "8.8.8.8"])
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
