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
}
