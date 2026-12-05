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
        XCTAssertEqual(plans[0].blocks.map(\.x), [0, 73])
        XCTAssertEqual(plans[0].blocks.map(\.width), [70, 50])
        XCTAssertEqual(plans[0].length, 123)
        XCTAssertEqual(plans[1].length, 40)
    }

    // plan 按配置的间距累加块宽（默认 3pt，这里自定义 10pt）
    func testPlanUsesConfiguredBlockGap() {
        var first = item([.netBoth, .cpuUsage])
        first.blocks[1].width = 50
        var config = MenuBarConfig(items: [first])
        config.blockGap = 10
        let auto: [UUID: CGFloat] = [first.blocks[0].id: 70]

        let plans = MenuBarRender.plan(config, autoWidths: auto)

        XCTAssertEqual(plans[0].blocks.map(\.x), [0, 80])
        XCTAssertEqual(plans[0].length, 130)
    }

    // 旧配置（无 blockGap 键）解码后取默认 3pt，不丢已有项
    func testDecodingLegacyConfigDefaultsBlockGapToThree() throws {
        let item = MenuBarItem(metrics: [.cpuUsage])
        let encoded = try JSONEncoder().encode(MenuBarConfig(items: [item]))
        var json = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        json.removeValue(forKey: "blockGap")
        let data = try JSONSerialization.data(withJSONObject: json)

        let config = try JSONDecoder().decode(MenuBarConfig.self, from: data)

        XCTAssertEqual(config.blockGap, 3)
        XCTAssertEqual(config.items, [item])

        json["blockGap"] = 12
        let valid = try JSONDecoder().decode(MenuBarConfig.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(try JSONDecoder().decode(MenuBarConfig.self, from: JSONEncoder().encode(valid)), valid)
        XCTAssertEqual(valid.blockGap, 12)
        for (input, expected) in [(-100.0, CGFloat(0)), (1e100, CGFloat(20))] {
            json["blockGap"] = input
            let decoded = try JSONDecoder().decode(MenuBarConfig.self, from: JSONSerialization.data(withJSONObject: json))
            XCTAssertEqual(decoded.blockGap, expected)
            XCTAssertEqual(decoded.items, [item])
        }
    }

    // R62 D2（原 R57 为 5pt，现为可配置）：同一状态项内相邻块内容间距 = 前块右边距 + 配置间距 + 后块左边距，
    // 无底色无分隔线；默认 3pt 时中间间距即 3pt；两端边距同单块（左 4、右 10）
    func testAdjacentBlocksAreElevenPointsApart() {
        let count = 3
        for i in 0..<(count - 1) {
            let gap = MenuBarRender.padding(index: i, count: count).trailing + MenuBarConfig(items: []).blockGap
                + MenuBarRender.padding(index: i + 1, count: count).leading
            XCTAssertEqual(gap, 3, "块 \(i) 与块 \(i + 1) 的内容间距")
        }
        XCTAssertEqual(MenuBarRender.padding(index: 0, count: count).leading, 4)
        XCTAssertEqual(MenuBarRender.padding(index: count - 1, count: count).trailing, 10)
        XCTAssertTrue(MenuBarRender.padding(index: 0, count: 1) == (4, 10), "单块边距不变")
    }

    private let cpuReading = MetricReading(parts: [TraySnapshot.TextPart("42"), TraySnapshot.TextPart("%", unit: true)],
                                           fraction: 0.42, series: [10, 20, 42], ceiling: 100)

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

        let top = 4 * MenuBarRender.headroom // up and down share the larger peak plus headroom
        XCTAssertEqual(spark(.cpuUsage, .sparkline, cpuReading), .line([0.1, 0.2, 0.42], style: .line))
        XCTAssertEqual(spark(.netBoth, .sparkline, net), .dual(up: [1 / top, 2 / top], down: [3 / top, 4 / top]))
        XCTAssertEqual(spark(.cpuUsage, .bar, cpuReading), .bar(fraction: 0.42))
        XCTAssertEqual(spark(.diskUsage, .icon, cpuReading), .icon(symbol: "internaldrive"))
        XCTAssertEqual(spark(.probeRTT, .text, probe), .probe(status: 1, text: "12ms"))
    }

    // R50：拨测曲线形式 = 延迟曲线在左 + 读数旁仍带状态点；延迟按窗口峰值 ×1.15 折成占比
    func testProbeSparklineCarriesSeriesAndStatus() {
        let probe = MetricReading(parts: [TraySnapshot.TextPart("36ms")], series: [30, 41, 36], probeStatus: 2)
        let result = spark(.probeRTT, .sparkline, probe)
        let top = 41 * MenuBarRender.headroom
        XCTAssertEqual(result, .probeLine([30 / top, 41 / top, 36 / top], status: 2, text: "36ms"))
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
        // R62 q7：菜单栏紧凑单位，箭头与单位为单位样式（不着色），只有数字按档着色
        XCTAssertEqual(both.parts.map(\.text), ["↓ ", "60", "MB/s", " ", "↑ ", "1.0", "MB/s"])
        XCTAssertEqual(both.parts.map(\.level), [nil, .high, nil, nil, nil, .low, nil])
        XCTAssertEqual(both.parts.map(\.isUnit), [true, false, true, false, true, false, true])
        XCTAssertEqual(both.series, [3, 4])
        XCTAssertEqual(both.downSeries, [1, 2])
        func down(_ bps: Double) -> UsageLevel? { MetricReading.netRate(.netDown, down: bps, up: 0, downSeries: [], upSeries: [], thresholds: t).parts[1].level }
        func up(_ bps: Double) -> UsageLevel? { MetricReading.netRate(.netUp, down: 0, up: bps, downSeries: [], upSeries: [], thresholds: t).parts[1].level }
        XCTAssertEqual([down(9_999_999), down(10_000_000), down(49_999_999), down(50_000_000)], [.low, .medium, .medium, .high])
        XCTAssertEqual([up(1_999_999), up(2_000_000), up(9_999_999), up(10_000_000)], [.low, .medium, .medium, .high])
        for p in palettes {
            XCTAssertEqual(TrayTint.text(both.parts[1], block: nil, palette: p), p.red)
            XCTAssertEqual(TrayTint.text(both.parts[5], block: nil, palette: p), p.green, "上行低档为绿，不再固定黄")
            XCTAssertNil(TrayTint.text(both.parts[0], block: nil, palette: p), "箭头保持基础色")
        }
        // 两行网速：上行一行、下行一行，双曲线各取本方向的档
        var block = DisplayBlock(metric: .netBoth)
        block.form = .sparkline
        block.lines = .two
        let snapshot = MenuBarRender.model(for: block, reading: both).snapshot
        XCTAssertEqual(snapshot.level(.down), .high)
        XCTAssertEqual(snapshot.level(.up), .low)
        XCTAssertEqual(snapshot.level(), .high)
        XCTAssertEqual(snapshot.top.map(\.text), ["↑ ", "1.0", "MB/s"])
        XCTAssertEqual(snapshot.bottom.map(\.text), ["↓ ", "60", "MB/s"])
    }

    // R62 q7：紧凑网速——十进制，≥ 10 取整，< 10 一位小数；≥ 999.5K 进位为 M、≥ 999.5M 进位为 G，单位为速度（KB/s / MB/s / GB/s）
    func testCompactRate() {
        let cases: [(Double, String, String)] = [
            (0, "0.0", "KB/s"), (512, "0.5", "KB/s"), (9_940, "9.9", "KB/s"), (9_960, "10", "KB/s"), (120_000, "120", "KB/s"),
            (999_400, "999", "KB/s"), (999_500, "1.0", "MB/s"), (2_400_000, "2.4", "MB/s"), (62_000_000, "62", "MB/s"),
            (999_500_000, "1.0", "GB/s"), (2_400_000_000, "2.4", "GB/s"), (-5, "0.0", "KB/s"),
        ]
        for (bytes, number, unit) in cases {
            let rate = compactRate(bytes)
            XCTAssertEqual("\(rate.number)\(rate.unit)", number + unit, "\(bytes) B/s")
        }
    }

    // R62 F6：百分比按 0–100 绝对刻度；无固定刻度按窗口峰值 ×1.15；负值按 0、超出夹到 1、全零保持 0
    func testScaledSeries() {
        XCTAssertEqual(MenuBarRender.scaled([23, 23, 23], ceiling: 100), [0.23, 0.23, 0.23], "平稳的 23% 不画成满格")
        XCTAssertEqual(MenuBarRender.scaled([0, 2.3], ceiling: nil), [0, 2.3 / (2.3 * 1.15)])
        XCTAssertEqual(MenuBarRender.scaled([-1, 150], ceiling: 100), [0, 1])
        XCTAssertEqual(MenuBarRender.scaled([0, 0], ceiling: nil), [0, 0])
        XCTAssertEqual(MenuBarRender.scaled([1, 3], ceiling: 8), [0.125, 0.375], "负载按核数刻度")
    }

    // R62 F5：读数按模板位数用数字宽空格左补齐，宽度不随读数跳动；无数字的文字不补
    func testFixedWidthPadsToTemplateDigits() {
        XCTAssertEqual(MenuBarRender.fixedWidth("7", digits: 3), "\u{2007}\u{2007}7")
        XCTAssertEqual(MenuBarRender.fixedWidth("2.4", digits: 3), "\u{2007}2.4")
        XCTAssertEqual(MenuBarRender.fixedWidth("100", digits: 3), "100")
        XCTAssertEqual(MenuBarRender.fixedWidth("失败", digits: 3), "失败")
        XCTAssertEqual(MenuBarRender.templateDigits(.cpuUsage), 3)
        XCTAssertNil(MenuBarRender.templateDigits(.clockTime))
        // Units and labels stay untouched; clock text is not padded
        var block = DisplayBlock(metric: .memUsage)
        block.form = .icon
        let model = MenuBarRender.model(for: block, reading: .percent(5, series: [], thresholds: t)).snapshot
        XCTAssertEqual(model.bottom.map(\.text), ["\u{2007}\u{2007}5", "%"])
        XCTAssertEqual(model.top, [], "R62 图标形式：字形代替文案")
    }

    func testLeadingTwoLineMovesPaddingAfterUnit() {
        var block = DisplayBlock(metric: .memUsage)
        let reading = MetricReading.percent(5, series: [], thresholds: t)
        let leading = MenuBarRender.model(for: block, reading: reading).snapshot
        XCTAssertEqual(leading.bottom.map(\.text), ["5", "%"])
        block.width = 80
        XCTAssertEqual(MenuBarRender.model(for: block, reading: reading).snapshot.bottom.map(\.text), ["5", "%", "\u{2007}\u{2007}"])
        block.width = 0
        for alignment in [BlockAlignment.center, .trailing] {
            block.alignment = alignment
            XCTAssertEqual(MenuBarRender.model(for: block, reading: reading).snapshot.bottom.map(\.text), ["\u{2007}\u{2007}5", "%"])
        }
        block.alignment = .leading
        block.lines = .one
        XCTAssertEqual(MenuBarRender.model(for: block, reading: reading).snapshot.bottom.map(\.text), ["\u{2007}\u{2007}5", "%"])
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

    // MARK: 预览 = 实际（C4：示例读数下沉后，包级断言预览判档与运行时规则、渲染管线一致）

    private let thresholds = LevelThresholds(
        usageWarning: 50, usageCritical: 80, downWarning: 10_000_000, downCritical: 50_000_000,
        upWarning: 2_000_000, upCritical: 10_000_000, latencyWarning: 100, latencyCritical: 300
    )

    // 预览示例读数的档位 = 运行时对同值的判档（同一套阈值函数；改 sampleParts 硬编码档位会在此断）
    func testSampleReadingLevelsMatchRuntimeRules() {
        let t = thresholds
        // 百分比类单段含 %（sampleValue 整串一段）
        XCTAssertEqual(Metric.cpuUsage.sampleReading(t).parts.map(\.level), [t.usage(23)])
        XCTAssertEqual(Metric.gpuUsage.sampleReading(t).parts.map(\.level), [t.usage(8)])
        XCTAssertEqual(Metric.memUsage.sampleReading(t).parts.map(\.level), [t.usage(61)])
        XCTAssertEqual(Metric.diskUsage.sampleReading(t).parts.map(\.level), [t.usage(48)])
        XCTAssertEqual(Metric.loadOne.sampleReading(t).parts.map(\.level), [t.usage(45)])
        XCTAssertEqual(Metric.memPressure.sampleReading(t).parts.map(\.level), [UsageLevel.memoryPressure(1)])
        XCTAssertEqual(Metric.diskIO.sampleReading(t).parts.map(\.level), [nil])
        XCTAssertEqual(Metric.clockTime.sampleReading(t).parts.map(\.level), [nil])
        XCTAssertEqual(Metric.netDown.sampleReading(t).parts.map(\.level), [t.download(2_400_000)])
        XCTAssertEqual(Metric.netUp.sampleReading(t).parts.map(\.level), [t.upload(120_000)])
        XCTAssertEqual(Metric.netBoth.sampleReading(t).parts.map(\.level), [t.download(2_400_000), nil, t.upload(120_000)])
        XCTAssertEqual(Metric.probeRTT.sampleReading(t).parts.map(\.level), [t.probe(statusCode: 1, latencyMs: 18)])
    }

    // 非 dim、非单位段档位数组（按档排序比较，netBoth 拆行后顺序对调）
    private func readingLevels(_ parts: [TraySnapshot.TextPart]) -> [UsageLevel] {
        parts.filter { $0.role != .dim && !$0.isUnit }.compactMap(\.level).sorted()
    }

    // 同 config 同读数下，MenuBarRender.model 快照的档位与读数一致（预览与托盘 TrayItemView 同走 TrayTint.text）
    func testModelKeepsReadingLevels() {
        for metric in Metric.allCases {
            let reading = metric.sampleReading(thresholds)
            let model = MenuBarRender.model(for: DisplayBlock(metric: metric), reading: reading)
            XCTAssertEqual(readingLevels(model.snapshot.top + model.snapshot.bottom),
                           readingLevels(reading.parts), "\(metric)")
        }
    }

    // MARK: 堆积柱槽桶化（stackedColumns，网络下拉）

    // 超窗样本钳进最旧槽不丢弃；未来时间戳（时钟偏差）按最新槽；槽内后写覆盖 = 取最新样本；
    // 上下行共用刻度取窗内槽合计较大者；全空窗口刻度为 0
    func testStackedColumnsClampFutureAndSharedScale() {
        let now = Date(timeIntervalSinceReferenceDate: 750_000_000)
        let up: [(Date, Double)] = [
            (now.addingTimeInterval(-120), 5),  // 超窗（窗 60s）→ 钳进最旧槽
            (now.addingTimeInterval(-10.5), 2), // slot 49
            (now.addingTimeInterval(-0.5), 3),  // 最新槽（slot 59）
            (now.addingTimeInterval(9), 4),     // 未来 → 最新槽，覆盖 3
        ]
        let down: [(Date, Double)] = [(now.addingTimeInterval(-10.5), 7)]
        let result = MenuBarRender.stackedColumns(interfaces: [("en0", up, down)], window: 60, now: now, slots: 60)
        let ups = result.slotValues.up[0], downs = result.slotValues.down[0]
        XCTAssertEqual(ups[0], 5)
        XCTAssertEqual(ups[49], 2)
        XCTAssertEqual(ups[59], 4)
        XCTAssertEqual(downs[49], 7)
        XCTAssertNil(downs[59])
        XCTAssertEqual(result.scale, 7) // 槽 49 下行 7 > 上行 2，刻度取较大者
        XCTAssertEqual(MenuBarRender.stackedColumns(interfaces: [("en0", [], [])], window: 60, now: now, slots: 60).scale, 0)
    }

    // 网卡配色：同接口名稳定（进程重启不变），结果落在色板内，色板 8 色
    func testInterfaceColorStableAndInPalette() {
        XCTAssertEqual(MenuBarRender.stackedPalette.count, 8)
        for name in ["en0", "en1", "utun3", "bridge0", ""] {
            let color = MenuBarRender.interfaceColor(name)
            XCTAssertEqual(MenuBarRender.interfaceColor(name), color, name)
            XCTAssertTrue(MenuBarRender.stackedPalette.contains(color), name)
        }
    }

    // 快照等价：原 Canvas 闭包内联逻辑（抄自 DropdownPanel StackedColumnsCanvas 旧实现）与核心函数同输入同输出
    func testStackedColumnsMatchesLegacyClosureLogic() {
        func legacy(_ interfaces: [(name: String, up: [(Date, Double)], down: [(Date, Double)])],
                    window: TimeInterval, now: Date, slots: Int) -> (up: [[Double?]], down: [[Double?]], scale: Double) {
            func bucket(_ points: [(Date, Double)]) -> [Double?] {
                var buckets: [Double?] = .init(repeating: nil, count: slots)
                for (date, value) in points {
                    let age = max(0, now.timeIntervalSince(date))
                    let index = slots - 1 - min(Int(age / (window / TimeInterval(slots))), slots - 1)
                    buckets[index] = value
                }
                return buckets
            }
            let ups = interfaces.map { bucket($0.up) }
            let downs = interfaces.map { bucket($0.down) }
            let totals = (0..<slots).map { s in max(ups.compactMap { $0[s] }.reduce(0, +), downs.compactMap { $0[s] }.reduce(0, +)) }
            return (ups, downs, totals.max() ?? 0)
        }
        // 确定性输入：多网卡、超窗 / 未来 / 同槽多样本（后写覆盖）/ 空序列混合，槽数含边界 1
        let now = Date(timeIntervalSinceReferenceDate: 750_000_000)
        var en0Up: [(Date, Double)] = (0..<80).map { (now.addingTimeInterval(TimeInterval(-$0) * 1.3), Double($0 % 7) + 0.5) }
        en0Up.append((now.addingTimeInterval(-200), 9))
        en0Up.append((now.addingTimeInterval(5), 0.25))
        let en0Down: [(Date, Double)] = (0..<55).map { (now.addingTimeInterval(TimeInterval(-$0)), Double($0 % 5) * 2) }
        let utunUp: [(Date, Double)] = [(now.addingTimeInterval(-10), 1.5), (now.addingTimeInterval(-10), 2.5)]
        let interfaces: [(name: String, up: [(Date, Double)], down: [(Date, Double)])] =
            [("en0", en0Up, en0Down), ("utun3", utunUp, []), ("lo0", [], [])]
        for slots in [1, 7, 60] {
            let got = MenuBarRender.stackedColumns(interfaces: interfaces, window: 60, now: now, slots: slots)
            let want = legacy(interfaces, window: 60, now: now, slots: slots)
            XCTAssertEqual(got.slotValues.up, want.up, "slots \(slots)")
            XCTAssertEqual(got.slotValues.down, want.down, "slots \(slots)")
            XCTAssertEqual(got.scale, want.scale, "slots \(slots)")
        }
    }
}
