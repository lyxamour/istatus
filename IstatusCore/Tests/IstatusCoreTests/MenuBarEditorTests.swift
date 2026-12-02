import XCTest
@testable import IstatusCore

/// 菜单栏设置页的编辑操作（#50）：块编辑规整、下拉分区开关与排序。
final class MenuBarEditorTests: XCTestCase {
    private func oneItem(_ metrics: [Metric]) -> (MenuBarConfig, UUID) {
        let item = MenuBarItem(metrics: metrics)
        return (MenuBarConfig(items: [item]), item.id)
    }

    func testFormOutsideMetricFormsFallsBackToText() {
        var (config, item) = oneItem([.netDown])
        let block = config.items[0].blocks[0].id
        config.updateBlock(id: block, in: item) { $0.form = .bar } // 速率没有柱
        XCTAssertEqual(config.items[0].blocks[0].form, .text)
        config.updateBlock(id: block, in: item) { $0.form = .sparkline }
        XCTAssertEqual(config.items[0].blocks[0].form, .sparkline)
    }

    func testChangingMetricDropsUnsupportedForm() {
        var (config, item) = oneItem([.cpuUsage])
        let block = config.items[0].blocks[0].id
        config.updateBlock(id: block, in: item) { $0.form = .bar }
        config.updateBlock(id: block, in: item) { $0.metric = .loadOne }
        XCTAssertEqual(config.items[0].blocks[0].form, .text)
    }

    func testFontSizeAndWidthAreClamped() {
        var (config, item) = oneItem([.cpuUsage])
        let block = config.items[0].blocks[0].id
        config.updateBlock(id: block, in: item) { $0.fontSize = 20; $0.width = 500 }
        XCTAssertEqual(config.items[0].blocks[0].fontSize, 12)
        XCTAssertEqual(config.items[0].blocks[0].width, 160)
        config.updateBlock(id: block, in: item) { $0.fontSize = 2; $0.width = 5 }
        XCTAssertEqual(config.items[0].blocks[0].fontSize, 8)
        XCTAssertEqual(config.items[0].blocks[0].width, 24)
        config.updateBlock(id: block, in: item) { $0.width = -3 }
        XCTAssertEqual(config.items[0].blocks[0].width, 0) // 自动
    }

    // R44：字号上限随行数：一行 14、两行 12；切回两行时夹回 12
    func testFontSizeRangeDependsOnLineCount() {
        XCTAssertEqual(DisplayBlock.fontSizeRange(.one), 8...14)
        XCTAssertEqual(DisplayBlock.fontSizeRange(.two), 8...12)
        var (config, item) = oneItem([.cpuUsage])
        let block = config.items[0].blocks[0].id
        config.updateBlock(id: block, in: item) { $0.lines = .one; $0.fontSize = 20 }
        XCTAssertEqual(config.items[0].blocks[0].fontSize, 14)
        config.updateBlock(id: block, in: item) { $0.lines = .two }
        XCTAssertEqual(config.items[0].blocks[0].fontSize, 12)
        XCTAssertEqual(config.items[0].blocks[0].lines, .two)
    }

    // R45：对齐原样保存，一行时也保留
    func testAlignmentIsKeptInBothLineModes() {
        var (config, item) = oneItem([.cpuUsage])
        let block = config.items[0].blocks[0].id
        config.updateBlock(id: block, in: item) { $0.alignment = .center; $0.lines = .one }
        XCTAssertEqual(config.items[0].blocks[0].alignment, .center)
        XCTAssertEqual(config.items[0].blocks[0].lines, .one)
    }

    func testChangingMetricUpdatesDefaultLabelOnly() {
        var (config, item) = oneItem([.cpuUsage, .memUsage])
        let cpu = config.items[0].blocks[0].id
        let mem = config.items[0].blocks[1].id
        config.updateBlock(id: cpu, in: item) { $0.metric = .gpuUsage }
        XCTAssertEqual(config.items[0].blocks[0].label, "GPU")
        config.updateBlock(id: mem, in: item) { $0.label = "我的" }
        config.updateBlock(id: mem, in: item) { $0.metric = .memPressure }
        XCTAssertEqual(config.items[0].blocks[1].label, "我的")
    }

    func testChangingMetricToProbeAddsTargetAndBackClearsIt() {
        var (config, item) = oneItem([.cpuUsage])
        let block = config.items[0].blocks[0].id
        config.updateBlock(id: block, in: item) { $0.metric = .probeRTT }
        XCTAssertEqual(config.items[0].blocks[0].probe?.host, ProbeTarget.defaultTargets[0].host)
        config.updateBlock(id: block, in: item) { $0.probe?.host = "127.0.0.1" }
        XCTAssertEqual(config.probeTargets.map(\.host), ["127.0.0.1"])
        config.updateBlock(id: block, in: item) { $0.metric = .netUp }
        XCTAssertNil(config.items[0].blocks[0].probe)
    }

    func testChangingMetricToNewModuleEnablesItsFirstSection() {
        var (config, item) = oneItem([.cpuUsage])
        let block = config.items[0].blocks[0].id
        config.updateBlock(id: block, in: item) { $0.metric = .diskIO }
        XCTAssertEqual(config.items[0].dropdown, [.cpuOverview, .diskSpace])
        config.updateBlock(id: block, in: item) { $0.metric = .diskUsage } // 同模块不再追加
        XCTAssertEqual(config.items[0].dropdown, [.cpuOverview, .diskSpace])
    }

    func testSectionToggleAppendsAndRemoves() {
        var (config, item) = oneItem([.cpuUsage, .memUsage])
        XCTAssertEqual(config.items[0].dropdown, [.cpuOverview, .memOverview])
        config.setSection(.cpuCores, enabled: true, in: item)
        config.setSection(.cpuOverview, enabled: true, in: item) // 已开不动
        XCTAssertEqual(config.items[0].dropdown, [.cpuOverview, .memOverview, .cpuCores])
        config.setSection(.cpuOverview, enabled: false, in: item)
        XCTAssertEqual(config.items[0].dropdown, [.memOverview, .cpuCores])
        config.setSection(.probeList, enabled: true, in: item) // 下拉可开块里没有的模块
        XCTAssertEqual(config.items[0].dropdown, [.memOverview, .cpuCores, .probeList])
    }

    func testMoveSection() {
        var (config, item) = oneItem([.cpuUsage, .memUsage, .netBoth])
        config.moveSection(in: item, from: 2, to: 0)
        XCTAssertEqual(config.items[0].dropdown, [.netRate, .cpuOverview, .memOverview])
    }

    func testEditsOnUnknownIDsAreIgnored() {
        var (config, _) = oneItem([.cpuUsage])
        let before = config
        config.updateBlock(id: UUID(), in: config.items[0].id) { $0.label = "x" }
        config.setSection(.cpuCores, enabled: true, in: UUID())
        XCTAssertEqual(config, before)
    }

    // R47：拖动中悬停即预览新次序（来回悬停按当前预览累积），松手提交的移动得到与预览相同的次序
    func testReorderPreviewMatchesCommittedOrder() {
        let config = MenuBarConfig(items: [.cpuUsage, .memUsage, .netBoth, .loadOne].map { MenuBarItem(metrics: [$0]) })
        let ids = config.items.map(\.id)
        var preview = ReorderPreview(original: ids, dragged: ids[0])
        preview.hover(over: ids[3])
        XCTAssertEqual(preview.order, [ids[1], ids[2], ids[3], ids[0]])
        preview.hover(over: ids[2])
        XCTAssertEqual(preview.order, [ids[1], ids[0], ids[2], ids[3]])
        preview.hover(over: ids[0]) // 悬停在自己上不动
        XCTAssertEqual(preview.order, [ids[1], ids[0], ids[2], ids[3]])
        let move = try! XCTUnwrap(preview.move)
        var committed = config
        committed.moveItem(from: move.from, to: move.to)
        XCTAssertEqual(committed.items.map(\.id), preview.order)
        XCTAssertEqual(preview.original, ids, "取消（丢弃预览）回到原序")
    }

    // R47：拖回原位或只悬停自己 = 无移动；不在列表里的目标不改预览
    func testReorderPreviewWithoutNetMoveCommitsNothing() {
        let sections: [DropdownSection] = [.cpuOverview, .memOverview, .netRate]
        var preview = ReorderPreview(original: sections, dragged: .netRate)
        preview.hover(over: .cpuOverview)
        preview.hover(over: .probeList)
        XCTAssertEqual(preview.order, [.netRate, .cpuOverview, .memOverview])
        preview.hover(over: .memOverview)
        XCTAssertEqual(preview.order, sections)
        XCTAssertNil(preview.move)
    }

    // R47：让位后光标仍在同一元素上（拖动中持续回调）不换回；移到别的元素（含被拖元素）再回来才算新悬停
    func testReorderPreviewRepeatedHoverOnSameTargetKeepsOrder() {
        var preview = ReorderPreview(original: [1, 2, 3], dragged: 1)
        preview.hover(over: 2)
        preview.hover(over: 2)
        XCTAssertEqual(preview.order, [2, 1, 3])
        preview.hover(over: 3)
        preview.hover(over: 3)
        XCTAssertEqual(preview.order, [2, 3, 1])
        preview.hover(over: 1)
        preview.hover(over: 3)
        XCTAssertEqual(preview.order, [2, 1, 3])
    }
}
