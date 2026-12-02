import XCTest
@testable import IstatusCore

/// #47：菜单栏按配置渲染——每个菜单栏项一个状态项，展示块按顺序排开，宽度 / 文案 / 颜色 / 字号 / 形式取自块配置。
final class MenuBarRenderTests: XCTestCase {
    private func item(_ metrics: [Metric]) -> MenuBarItem { MenuBarItem(metrics: metrics) }

    // 两个菜单栏项 → 两个状态项计划；块按配置顺序排开，固定宽度（>0）优先于自动宽度
    func testPlanHasOneStatusItemPerMenuBarItemWithBlocksInOrder() {
        var first = item([.netBoth, .cpuUsage])
        first.blocks[1].width = 50
        let second = item([.memUsage])
        let config = MenuBarConfig(items: [first, second])
        let auto: [UUID: CGFloat] = [first.blocks[0].id: 70, first.blocks[1].id: 30, second.blocks[0].id: 40]

        let plans = MenuBarRender.plan(config, autoWidths: auto)

        XCTAssertEqual(plans.map(\.itemID), [first.id, second.id])
        XCTAssertEqual(plans[0].blocks.map(\.blockID), [first.blocks[0].id, first.blocks[1].id])
        XCTAssertEqual(plans[0].blocks.map(\.x), [0, 72])
        XCTAssertEqual(plans[0].blocks.map(\.width), [70, 50])
        XCTAssertEqual(plans[0].length, 122)
        XCTAssertEqual(plans[0].dividers, [71])
        XCTAssertEqual(plans[1].length, 40)
        XCTAssertEqual(plans[1].dividers, [])
    }

    // R49：同一状态项内相邻块内容间距固定 2pt（前块右边距 + 块间距 + 后块左边距）；两端边距同单块（左 4、右 10）
    func testAdjacentBlocksAreTwoPointsApart() {
        let count = 3
        for i in 0..<(count - 1) {
            let gap = MenuBarRender.padding(index: i, count: count).trailing + MenuBarRender.blockGap
                + MenuBarRender.padding(index: i + 1, count: count).leading
            XCTAssertEqual(gap, 2, "块 \(i) 与块 \(i + 1) 的内容间距")
        }
        XCTAssertEqual(MenuBarRender.padding(index: 0, count: count).leading, 4)
        XCTAssertEqual(MenuBarRender.padding(index: count - 1, count: count).trailing, 10)
        XCTAssertTrue(MenuBarRender.padding(index: 0, count: 1) == (4, 10), "单块边距不变")
    }

    private let cpuReading = MetricReading(parts: [TraySnapshot.TextPart("42"), TraySnapshot.TextPart("%", unit: true)],
                                           fraction: 0.42, series: [10, 20, 42])

    // 文字形式：上行是块的文案（弱化），下行是读数；颜色、字号原样带给绘制层；不画迷你图
    func testTextBlockUsesConfiguredLabelColourAndFontSize() {
        var block = DisplayBlock(metric: .cpuUsage)
        block.label = "处理器"
        block.colorHex = 0xFF8800
        block.fontSize = 13

        let model = MenuBarRender.model(for: block, reading: cpuReading)

        XCTAssertEqual(model.snapshot, TraySnapshot(top: [TraySnapshot.TextPart("处理器", role: .dim)],
                                                    bottom: [TraySnapshot.TextPart("42"), TraySnapshot.TextPart("%", unit: true)],
                                                    spark: .hidden))
        XCTAssertEqual(model.colorHex, 0xFF8800)
        XCTAssertEqual(model.fontSize, 13)
    }

    private func spark(_ metric: Metric, _ form: BlockForm, _ reading: MetricReading) -> TraySnapshot.Spark {
        var block = DisplayBlock(metric: metric)
        block.form = form
        return MenuBarRender.model(for: block, reading: reading).snapshot.spark
    }

    // 形式决定迷你图：曲线 = 面积折线（网络双向 = 上下行双波）、柱 = 占比细条、图标 = 指标图标；拨测文字带状态点
    func testFormSelectsSparkPerMetric() {
        let net = MetricReading(parts: [TraySnapshot.TextPart("↓ 1.0 MB/s", role: .down)], series: [1, 2], downSeries: [3, 4])
        let probe = MetricReading(parts: [TraySnapshot.TextPart("12ms")], probeStatus: 1)

        XCTAssertEqual(spark(.cpuUsage, .sparkline, cpuReading), .line([10, 20, 42], filled: true))
        XCTAssertEqual(spark(.netBoth, .sparkline, net), .dual(up: [1, 2], down: [3, 4]))
        XCTAssertEqual(spark(.cpuUsage, .bar, cpuReading), .bar(fraction: 0.42))
        XCTAssertEqual(spark(.diskUsage, .icon, cpuReading), .icon(symbol: "internaldrive"))
        XCTAssertEqual(spark(.probeRTT, .text, probe), .probe(status: 1, text: "12ms"))
    }

    // R50：拨测曲线形式 = 延迟曲线在左 + 读数旁仍带状态点
    func testProbeSparklineCarriesSeriesAndStatus() {
        let probe = MetricReading(parts: [TraySnapshot.TextPart("36ms")], series: [30, 41, 36], probeStatus: 2)
        let result = spark(.probeRTT, .sparkline, probe)
        XCTAssertEqual(result, .probeLine([30, 41, 36], status: 2, text: "36ms"))
        XCTAssertEqual(result.probeDot?.status, 2)
        XCTAssertEqual(result.probeDot?.text, "36ms")
        XCTAssertNil(TraySnapshot.Spark.line([1, 2], filled: true).probeDot)
    }

    // 状态项自动保存名按项 id 固定
    func testItemAutosaveName() {
        let item = item([.netDown, .cpuUsage])
        XCTAssertEqual(MenuBarRender.autosaveName(for: item.id), "istatus.item.\(item.id.uuidString)")
    }

    // 读数还没到：文案 + 「—」，不画图
    func testMissingReadingShowsPlaceholder() {
        var block = DisplayBlock(metric: .gpuUsage)
        block.form = .bar
        XCTAssertEqual(MenuBarRender.model(for: block, reading: nil).snapshot, .placeholder("GPU"))
    }

    // R44/R45：绘制模型带出块的行数与对齐，默认两行左对齐
    func testModelCarriesLinesAndAlignment() {
        var block = DisplayBlock(metric: .cpuUsage)
        XCTAssertEqual(MenuBarRender.model(for: block, reading: cpuReading).lines, .two)
        XCTAssertEqual(MenuBarRender.model(for: block, reading: cpuReading).alignment, .leading)
        block.lines = .one
        block.alignment = .trailing
        let model = MenuBarRender.model(for: block, reading: cpuReading)
        XCTAssertEqual(model.lines, .one)
        XCTAssertEqual(model.alignment, .trailing)
        XCTAssertEqual(MenuBarRender.model(for: block, reading: nil).lines, .one)
    }

    // R46：网络上下行两行 = 第一行下行、第二行上行、无文案；一行 = 文案 ↓ 下行 ↑ 上行（文案为空不显示）
    func testNetBothLinesSplitDownThenUp() {
        let down = TraySnapshot.TextPart("↓ 20.1 KB/s", role: .down)
        let up = TraySnapshot.TextPart("↑ 51.4 KB/s", role: .up)
        let reading = MetricReading(parts: [down, TraySnapshot.TextPart(" "), up])
        var block = DisplayBlock(metric: .netBoth)
        block.alignment = .center
        let two = MenuBarRender.model(for: block, reading: reading)
        XCTAssertEqual(two.snapshot.top, [down])
        XCTAssertEqual(two.snapshot.bottom, [up])
        XCTAssertEqual(two.alignment, .center)

        block.lines = .one
        let one = MenuBarRender.model(for: block, reading: reading).snapshot
        XCTAssertEqual(one.top, [TraySnapshot.TextPart("NET", role: .dim)])
        XCTAssertEqual(one.bottom, [down, TraySnapshot.TextPart(" "), up])
        block.label = ""
        XCTAssertEqual(MenuBarRender.model(for: block, reading: reading).snapshot.top, [])
    }
}
