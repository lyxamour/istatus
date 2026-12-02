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
        XCTAssertEqual(plans[0].blocks.map(\.x), [0, 75])
        XCTAssertEqual(plans[0].blocks.map(\.width), [70, 50])
        XCTAssertEqual(plans[0].length, 125)
        XCTAssertEqual(plans[0].dividers, [72.5])
        XCTAssertEqual(plans[1].length, 40)
        XCTAssertEqual(plans[1].dividers, [])
    }

    // R57（原 R49 为 2pt）：同一状态项内相邻块内容间距固定 5pt（前块右边距 + 块间距 + 后块左边距）；两端边距同单块（左 4、右 10）
    func testAdjacentBlocksAreFivePointsApart() {
        let count = 3
        for i in 0..<(count - 1) {
            let gap = MenuBarRender.padding(index: i, count: count).trailing + MenuBarRender.blockGap
                + MenuBarRender.padding(index: i + 1, count: count).leading
            XCTAssertEqual(gap, 5, "块 \(i) 与块 \(i + 1) 的内容间距")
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

    // 形式决定迷你图：曲线 = 折线（网络双向 = 上下行双波）、柱 = 占比细条、图标 = 指标图标；拨测文字带状态点
    func testFormSelectsSparkPerMetric() {
        let net = MetricReading(parts: [TraySnapshot.TextPart("↓ 1.0 MB/s", role: .down)], series: [1, 2], downSeries: [3, 4])
        let probe = MetricReading(parts: [TraySnapshot.TextPart("12ms")], probeStatus: 1)

        XCTAssertEqual(spark(.cpuUsage, .sparkline, cpuReading), .line([10, 20, 42], style: .line))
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
        XCTAssertNil(TraySnapshot.Spark.line([1, 2], style: .area).probeDot)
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

    // R46 / R63：网络上下行两行 = 第一行上行、第二行下行、无文案；一行 = 文案 ↓ 下行 ↑ 上行（文案为空不显示）
    func testNetBothLinesSplitUpThenDown() {
        let down = TraySnapshot.TextPart("↓ 20.1 KB/s", role: .down)
        let up = TraySnapshot.TextPart("↑ 51.4 KB/s", role: .up)
        let reading = MetricReading(parts: [down, TraySnapshot.TextPart(" "), up])
        var block = DisplayBlock(metric: .netBoth)
        block.alignment = .center
        let two = MenuBarRender.model(for: block, reading: reading)
        XCTAssertEqual(two.snapshot.top, [up])
        XCTAssertEqual(two.snapshot.bottom, [down])
        XCTAssertEqual(two.alignment, .center)

        block.lines = .one
        let one = MenuBarRender.model(for: block, reading: reading).snapshot
        XCTAssertEqual(one.top, [TraySnapshot.TextPart("NET", role: .dim)])
        XCTAssertEqual(one.bottom, [down, TraySnapshot.TextPart(" "), up])
        block.label = ""
        XCTAssertEqual(MenuBarRender.model(for: block, reading: reading).snapshot.top, [])
    }
}

/// R53 / R54：菜单栏读数文字与图形按负载档着色（绿 / 黄 / 红取主题色板）；文案行与单位保持标签色；
/// 块色只在低档生效，黄 / 红档压过块色。
final class MenuBarLevelColorTests: XCTestCase {
    private let palettes: [ThemePalette] = [.oneDark, .light, .systemLight, .nord]
    private let t = LevelThresholds.standard

    private func readingColor(_ reading: MetricReading, block: UInt32? = nil, palette: ThemePalette) -> UInt32? {
        TrayTint.text(reading.parts[0], block: block, palette: palette)
    }

    // CPU 100% 在每个主题下都是红色（不是标签色 nil），23% 绿、65% 黄；单位不着色
    func testPercentReadingFollowsLoadForEveryTheme() {
        for p in palettes {
            let full = MetricReading.percent(100, series: [], thresholds: t)
            XCTAssertEqual(full.parts.map(\.text), ["100", "%"])
            XCTAssertEqual(readingColor(full, palette: p), p.red)
            XCTAssertNil(TrayTint.text(full.parts[1], block: nil, palette: p), "单位保持标签色")
            XCTAssertEqual(readingColor(.percent(23, series: [], thresholds: t), palette: p), p.green)
            XCTAssertEqual(readingColor(.percent(65, series: [], thresholds: t), palette: p), p.yellow)
            XCTAssertEqual(full.fraction, 1)
        }
    }

    // 用量边界同 usagePalette：≥ 黄色起点为黄，> 红色起点为红
    func testUsageBoundaries() {
        XCTAssertEqual(t.usage(49.9), .low)
        XCTAssertEqual(t.usage(50), .medium)
        XCTAssertEqual(t.usage(80), .medium)
        XCTAssertEqual(t.usage(80.1), .high)
        XCTAssertEqual(UsageLevel.memoryPressure(1), .low)
        XCTAssertEqual(UsageLevel.memoryPressure(2), .medium)
        XCTAssertEqual(UsageLevel.memoryPressure(4), .high)
    }

    // 图形（曲线 / 柱 / 图标）与读数同档同色；无档读数（磁盘读写）图形仍用块色或主题回退色
    func testGraphicFollowsReadingLevelInEveryForm() {
        for p in palettes {
            for form in BlockForm.allCases {
                var block = DisplayBlock(metric: .cpuUsage)
                block.form = form
                let snapshot = MenuBarRender.model(for: block, reading: .percent(95, series: [1, 2], thresholds: t)).snapshot
                XCTAssertEqual(snapshot.level(), .high, "\(form)")
                XCTAssertEqual(TrayTint.graphic(snapshot.level(), block: nil, palette: p, fallback: \.accent), p.red)
            }
            XCTAssertEqual(TrayTint.graphic(nil, block: nil, palette: p, fallback: \.foreground), p.foreground)
            XCTAssertEqual(TrayTint.graphic(nil, block: 0x61afef, palette: p, fallback: \.accent), 0x61afef)
        }
    }

    // 块色：低档用块色，黄 / 红档用主题黄 / 红；文案行不着色；无档读数用块色
    func testBlockColourAppliesOnlyAtLowLevel() {
        let block: UInt32 = 0xc678dd
        for p in palettes {
            XCTAssertEqual(readingColor(.percent(10, series: [], thresholds: t), block: block, palette: p), block)
            XCTAssertEqual(readingColor(.percent(60, series: [], thresholds: t), block: block, palette: p), p.yellow)
            XCTAssertEqual(readingColor(.percent(100, series: [], thresholds: t), block: block, palette: p), p.red)
            XCTAssertNil(TrayTint.text(TraySnapshot.TextPart("CPU", role: .dim), block: block, palette: p))
            XCTAssertEqual(TrayTint.text(TraySnapshot.TextPart("1.2 MB/s"), block: block, palette: p), block)
            XCTAssertNil(TrayTint.text(TraySnapshot.TextPart("1.2 MB/s"), block: nil, palette: p))
            XCTAssertEqual(TrayTint.graphic(.high, block: block, palette: p, fallback: \.accent), p.red)
            XCTAssertEqual(TrayTint.graphic(.low, block: block, palette: p, fallback: \.accent), block)
        }
    }

    // 网速：下行 / 上行各按自己的阈值判档（黄 ≥ 10 / 2 MB/s，红 ≥ 50 / 10 MB/s），不再有固定方向色
    func testNetRateLevelsPerDirection() {
        let both = MetricReading.netRate(.netBoth, down: 60_000_000, up: 1_000_000, downSeries: [1, 2], upSeries: [3, 4], thresholds: t)
        XCTAssertEqual(both.parts.map(\.text), ["↓ 60.0 MB/s", " ", "↑ 1.0 MB/s"])
        XCTAssertEqual(both.parts.map(\.level), [.high, nil, .low])
        XCTAssertEqual(both.series, [3, 4])
        XCTAssertEqual(both.downSeries, [1, 2])
        func down(_ bps: Double) -> UsageLevel? { MetricReading.netRate(.netDown, down: bps, up: 0, downSeries: [], upSeries: [], thresholds: t).parts[0].level }
        func up(_ bps: Double) -> UsageLevel? { MetricReading.netRate(.netUp, down: 0, up: bps, downSeries: [], upSeries: [], thresholds: t).parts[0].level }
        XCTAssertEqual([down(9_999_999), down(10_000_000), down(49_999_999), down(50_000_000)], [.low, .medium, .medium, .high])
        XCTAssertEqual([up(1_999_999), up(2_000_000), up(9_999_999), up(10_000_000)], [.low, .medium, .medium, .high])
        for p in palettes {
            XCTAssertEqual(TrayTint.text(both.parts[0], block: nil, palette: p), p.red)
            XCTAssertEqual(TrayTint.text(both.parts[2], block: nil, palette: p), p.green, "上行低档为绿，不再固定黄")
        }
        // 两行网速：上行一行、下行一行，双曲线各取本方向的档
        var block = DisplayBlock(metric: .netBoth)
        block.form = .sparkline
        block.lines = .two
        let snapshot = MenuBarRender.model(for: block, reading: both).snapshot
        XCTAssertEqual(snapshot.level(.down), .high)
        XCTAssertEqual(snapshot.level(.up), .low)
        XCTAssertEqual(snapshot.level(), .high)
    }

    // 拨测：失败恒红、超时恒黄；正常按延迟判档（黄 ≥ 100 ms，红 ≥ 300 ms）；无读数无档（灰）
    func testProbeLatencyLevels() {
        XCTAssertEqual(t.probe(statusCode: 3, latencyMs: nil), .high)
        XCTAssertEqual(t.probe(statusCode: 2, latencyMs: nil), .medium)
        XCTAssertEqual(t.probe(statusCode: 1, latencyMs: 99), .low)
        XCTAssertEqual(t.probe(statusCode: 1, latencyMs: 100), .medium)
        XCTAssertEqual(t.probe(statusCode: 1, latencyMs: 299), .medium)
        XCTAssertEqual(t.probe(statusCode: 1, latencyMs: 300), .high)
        XCTAssertNil(t.probe(statusCode: 0, latencyMs: nil))
        for p in palettes {
            XCTAssertEqual(TrayTint.graphic(t.probe(statusCode: 3, latencyMs: nil), block: 0x61afef, palette: p, fallback: \.gray), p.red,
                           "块色不再盖住失败")
            XCTAssertEqual(TrayTint.graphic(nil, block: nil, palette: p, fallback: \.gray), p.gray)
        }
    }

    // 跟随系统的托盘色板与改前硬编码值一致（深色 One Dark、浅色高对比亮色线）
    func testSystemTrayPaletteMatchesFormerHardCodedColours() {
        let dark = AppSettings.ThemeChoice.system.trayPalette(darkAppearance: true)
        XCTAssertEqual([dark.yellow, dark.green, dark.accent, dark.foreground], [OneDark.yellow, OneDark.green, OneDark.blue, OneDark.foreground])
        let light = AppSettings.ThemeChoice.system.trayPalette(darkAppearance: false)
        XCTAssertEqual([light.yellow, light.green, light.accent, light.foreground], [0x9a6700, 0x1a7f37, 0x4c7ed9, 0x8c8878])
    }
}
