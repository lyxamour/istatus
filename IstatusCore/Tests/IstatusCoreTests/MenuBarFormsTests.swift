import XCTest
@testable import IstatusCore

/// R56：展示块与下拉条目共用一组形式（文字、曲线、柱状图、面积图、进度条、环形；展示块另有图标），按能力过滤：
/// 没有历史序列不给曲线 / 柱状图 / 面积图，没有百分比不给进度条 / 环形。
final class MenuBarFormsTests: XCTestCase {
    private let allEntryForms: [BlockForm] = [.text, .sparkline, .column, .area, .bar, .ring]

    // MARK: 能力过滤

    func testBlockFormsFollowMetricCapability() {
        XCTAssertEqual(Metric.cpuUsage.forms, allEntryForms + [.icon])
        XCTAssertEqual(Metric.netBoth.forms, allEntryForms + [.icon]) // 上下行按共同刻度折成占比
        XCTAssertEqual(Metric.netDown.forms, [.text, .sparkline, .column, .area, .icon])
        XCTAssertEqual(Metric.memPressure.forms, [.text, .bar, .ring, .icon])
        XCTAssertEqual(Metric.diskUsage.forms, [.text, .bar, .ring, .icon]) // 容量没有历史序列
        for metric in Metric.allCases {
            XCTAssertEqual(metric.forms.contains(where: \.needsHistory), metric.hasHistory, "\(metric)")
            XCTAssertEqual(metric.forms.contains(where: \.needsPercent), metric.hasPercent, "\(metric)")
            XCTAssertTrue(metric.forms.contains(.text), "\(metric)")
            XCTAssertEqual(metric.forms.contains(.icon), metric != .clockTime, "\(metric)") // 当前时间只有文字
            XCTAssertFalse(metric.forms.contains(.stacked), "\(metric) 展示块没有每网卡数据，不给堆积柱")
        }
    }

    func testEntryFormsFollowSectionCapability() {
        XCTAssertEqual(DropdownSection.cpuOverview.forms, allEntryForms)
        XCTAssertEqual(DropdownSection.memOverview.forms, allEntryForms)
        XCTAssertEqual(DropdownSection.netRate.forms, [.text, .sparkline, .column, .area, .stacked, .bar, .ring]) // 网络速率另有堆积柱（每网卡堆叠、上下行分半）
        XCTAssertEqual(DropdownSection.loadAverage.forms, [.text, .sparkline, .column, .area])
        XCTAssertEqual(DropdownSection.diskIO.forms, [.text, .sparkline, .column, .area])
        XCTAssertEqual(DropdownSection.diskSpace.forms, [.text, .bar, .ring])
        for section: DropdownSection in [.cpuCores, .cpuProcesses, .memProcesses, .netInterfaces, .probeList] {
            XCTAssertEqual(section.forms, [], "\(section) 自有布局，不给形式选择")
        }
        for section in DropdownSection.allCases {
            XCTAssertFalse(section.forms.contains(.icon), "下拉条目没有图标形式")
            if !section.forms.isEmpty { XCTAssertTrue(section.forms.contains(section.defaultForm), "\(section)") }
        }
    }

    // 默认形式 = 加形式之前的样子：带曲线的是面积图，内存 / 磁盘容量是进度条，磁盘读写只有文字
    func testNewEntryUsesSectionDefaultForm() {
        XCTAssertEqual(DropdownEntry(section: .cpuOverview).form, .area)
        XCTAssertEqual(DropdownEntry(section: .netRate).form, .area)
        XCTAssertEqual(DropdownEntry(section: .memOverview).form, .bar)
        XCTAssertEqual(DropdownEntry(section: .diskSpace).form, .bar)
        XCTAssertEqual(DropdownEntry(section: .diskIO).form, .text)
    }

    func testEntryEditKeepsOnlySupportedForm() {
        let item = MenuBarItem(metrics: [.netBoth])
        var config = MenuBarConfig(items: [item])
        config.addEntry(.cpuOverview, to: item.id)
        let net = config.items[0].dropdown[0].id, cpu = config.items[0].dropdown[1].id
        config.updateEntry(id: cpu, in: item.id) { $0.form = .column }
        XCTAssertEqual(config.items[0].dropdown[1].form, .column)
        config.updateEntry(id: net, in: item.id) { $0.form = .icon } // 下拉条目没有图标形式
        XCTAssertEqual(config.items[0].dropdown[0].form, .area)
    }

    // 旧配置（条目没有 form、块的形式已不被支持、未知形式名）照常解码，不回落默认配置
    func testDecodeFallsBackInvalidFormsWithoutResettingConfig() throws {
        let json = #"""
        {"items":[{"id":"00000000-0000-0000-0000-000000000001",
          "blocks":[
            {"id":"00000000-0000-0000-0000-000000000101","metric":"disk.usage","form":"sparkline","label":"SSD","width":0,"fontSize":11},
            {"id":"00000000-0000-0000-0000-000000000102","metric":"cpu.usage","form":"column","label":"CPU","width":0,"fontSize":11},
            {"id":"00000000-0000-0000-0000-000000000103","metric":"cpu.usage","form":"pie","label":"C2","width":0,"fontSize":11}],
          "dropdown":[
            {"id":"00000000-0000-0000-0000-000000000301","section":"cpu.overview"},
            {"id":"00000000-0000-0000-0000-000000000302","section":"net.rate","form":"icon"},
            {"id":"00000000-0000-0000-0000-000000000303","section":"mem.overview","form":"pie"},
            {"id":"00000000-0000-0000-0000-000000000304","section":"disk.space","form":"ring"}]}]}
        """#
        let config = try JSONDecoder().decode(MenuBarConfig.self, from: Data(json.utf8))
        XCTAssertEqual(config.items[0].blocks.map(\.form), [.text, .column, .text])
        XCTAssertEqual(config.items[0].blocks.map(\.label), [nil, nil, "C2"])  // 默认文案迁移成 nil（跟随语言），自定义保留
        XCTAssertEqual(config.items[0].dropdown.map(\.form), [.area, .area, .bar, .ring])
    }

    func testEntryFormRoundTrips() throws {
        var entry = DropdownEntry(section: .gpuOverview)
        entry.form = .column
        let decoded = try JSONDecoder().decode(DropdownEntry.self, from: JSONEncoder().encode(entry))
        XCTAssertEqual(decoded, entry)
    }

    // MARK: 绘制模型

    private func spark(_ metric: Metric, _ form: BlockForm, _ reading: MetricReading) -> TraySnapshot.Spark {
        var block = DisplayBlock(metric: metric)
        block.form = form
        return MenuBarRender.model(for: block, reading: reading).snapshot.spark
    }

    func testFormSelectsSeriesStyleAndRing() {
        let cpu = MetricReading(parts: [TraySnapshot.TextPart("42%")], fraction: 0.42, series: [10, 20, 42], ceiling: 100)
        let net = MetricReading(parts: [TraySnapshot.TextPart("↓1M", role: .down)], series: [1, 2], downSeries: [3, 4])
        let probe = MetricReading(parts: [TraySnapshot.TextPart("36ms")], series: [30, 41, 36], probeStatus: 1)
        let netTop = 4 * MenuBarRender.headroom, probeTop = 41 * MenuBarRender.headroom

        XCTAssertEqual(spark(.cpuUsage, .sparkline, cpu), .line([0.1, 0.2, 0.42], style: .line))
        XCTAssertEqual(spark(.cpuUsage, .column, cpu), .line([0.1, 0.2, 0.42], style: .columns))
        XCTAssertEqual(spark(.cpuUsage, .area, cpu), .line([0.1, 0.2, 0.42], style: .area))
        XCTAssertEqual(spark(.cpuUsage, .ring, cpu), .ring(fraction: 0.42))
        XCTAssertEqual(spark(.netBoth, .column, net), .dual(up: [1 / netTop, 2 / netTop], down: [3 / netTop, 4 / netTop], style: .columns))
        XCTAssertEqual(spark(.probeRTT, .area, probe),
                       .probeLine([30 / probeTop, 41 / probeTop, 36 / probeTop], status: 1, text: "36ms", style: .area))
        XCTAssertEqual(spark(.probeRTT, .column, probe).probeDot?.text, "36ms")
    }

    // R59：上下行进度条 / 环形——两向最新值按共同刻度（两者窗内较大值）折成占比
    func testNetBothBarAndRingUseSharedScale() {
        let net = MetricReading(parts: [TraySnapshot.TextPart("↓1M", role: .down)], series: [2, 1], downSeries: [4, 2])
        XCTAssertEqual(spark(.netBoth, .bar, net), .dualBar(up: 0.25, down: 0.5))
        XCTAssertEqual(spark(.netBoth, .ring, net), .dualRing(up: 0.25, down: 0.5))
        let top = 4 * MenuBarRender.headroom // R62 F6：上下行共用刻度 = 较大峰值 ×1.15
        XCTAssertEqual(spark(.netBoth, .sparkline, net), .dual(up: [2 / top, 1 / top], down: [4 / top, 2 / top], style: .line))
        XCTAssertEqual(spark(.netBoth, .area, net), .dual(up: [2 / top, 1 / top], down: [4 / top, 2 / top], style: .area))
        let idle = MetricReading(parts: [], series: [0, 0], downSeries: [0, 0])
        XCTAssertEqual(spark(.netBoth, .bar, idle), .dualBar(up: 0, down: 0))
    }

    // R59-F1：菜单栏是非翻转坐标，上升的序列画出来也要上升（曾按翻转坐标算，曲线 / 面积图上下颠倒）
    func testLinePointsRiseWithValues() {
        let points = MenuBarRender.linePoints([38, 92], in: CGRect(x: 0, y: 0, width: 36, height: 17), lo: 0, hi: 100)
        XCTAssertEqual(points.map(\.x), [0, 36])
        XCTAssertEqual(points[0].y, 1.5 + 0.38 * 14, accuracy: 1e-9)
        XCTAssertEqual(points[1].y, 1.5 + 0.92 * 14, accuracy: 1e-9)
        XCTAssertGreaterThan(points[1].y, points[0].y)
        XCTAssertEqual(MenuBarRender.linePoints([5], in: .zero, lo: 0, hi: 1), [])
    }

    // R59：上下行镜像图几何——取末尾 count 个样本，两半共用刻度（较大的一方满格），负值按 0
    func testMirroredSharesScaleAcrossDirections() {
        let m = MenuBarRender.mirrored(up: [1, 2, 3], down: [6, 3, 0], count: 3)
        XCTAssertEqual(m.up, [1.0 / 6, 2.0 / 6, 0.5])
        XCTAssertEqual(m.down, [1, 0.5, 0])
        let tail = MenuBarRender.mirrored(up: [9, 1, 2], down: [4], count: 5) // 按末尾对齐，窗外的 9 不参与刻度
        XCTAssertEqual(tail.up, [0.5])
        XCTAssertEqual(tail.down, [1])
        XCTAssertEqual(MenuBarRender.mirrored(up: [-1, 0], down: [0, 0], count: 2).up, [0, 0])
        XCTAssertEqual(MenuBarRender.mirrored(up: [], down: [], count: 2).up, [])
    }

    // R67：网络图形上半侧 = 上行、下半侧 = 下行。镜像几何的首序列对应中线上方（TrayItemView / 下拉 MirroredCanvas 都把首序列画在上半），
    // 进度条 / 环形把上行折成 up（上半 / 内环）；两行文字的行序由 testNetRateLevelsPerDirection 锁定。
    func testNetworkUpperHalfIsUpload() {
        XCTAssertEqual(MenuBarRender.mirrored(up: [2], down: [1], count: 2).up, [1], "镜像首序列 = 上行，画在中线上方")
        let reading = MetricReading(parts: [], series: [2], downSeries: [1])
        let top = 2 * MenuBarRender.headroom // 柱状共用刻度 = 较大峰值 ×1.15
        XCTAssertEqual(spark(.netBoth, .column, reading), .dual(up: [2 / top], down: [1 / top], style: .columns))
        XCTAssertEqual(spark(.netBoth, .bar, reading), .dualBar(up: 1, down: 0.5), "dualBar.up = 上半侧")
        XCTAssertEqual(spark(.netBoth, .ring, reading), .dualRing(up: 1, down: 0.5))
    }

    // 柱状图：每个样本一根柱，新的在右；按窗内最大值（或给定上限）归一，多序列（上下行）同列堆叠
    func testColumnsKeepNewestOnRightAndNormalise() {
        XCTAssertEqual(MenuBarRender.columns([[1, 2, 3, 4]], count: 3), [[0.5], [0.75], [1]])
        XCTAssertEqual(MenuBarRender.columns([[50, 100, 150]], count: 5, ceiling: 100), [[0.5], [1], [1]])
        XCTAssertEqual(MenuBarRender.columns([[1, 1], [3, 1]], count: 2), [[0.25, 0.75], [0.25, 0.25]]) // 列和 4 与 2，按 4 归一
        XCTAssertEqual(MenuBarRender.columns([[1, 2, 3], [4]], count: 5), [[3.0 / 7, 4.0 / 7]]) // 按末尾对齐
        XCTAssertEqual(MenuBarRender.columns([[0, -1]], count: 2), [[0], [0]])
        XCTAssertEqual(MenuBarRender.columns([], count: 2), [])
        XCTAssertEqual(MenuBarRender.columns([[1, 2]], count: 0), [])
    }
}
