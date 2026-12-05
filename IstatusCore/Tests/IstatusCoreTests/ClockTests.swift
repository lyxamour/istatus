import XCTest
@testable import IstatusCore

/// R58：当前时间展示块 / 下拉条目——显示部分、小时制、时区、国家（旗帜 + 国名文案）。
final class ClockTests: XCTestCase {
    // 2026-12-02（周三）14:03:27 UTC
    private let date = Date(timeIntervalSince1970: 1_796_220_207)

    override func setUp() {
        L10n.sync(.zhHans)  // Clock 的 locale 跟随 L10n.language，断言按中文 ICU 输出
        super.setUp()
    }

    override func tearDown() {
        L10n.sync(.zhHans)
        super.tearDown()
    }

    private func settings(_ edit: (inout ClockSettings) -> Void) -> ClockSettings {
        var clock = ClockSettings()
        clock.timeZone = "UTC"
        edit(&clock)
        return clock
    }

    func testTextShowsSelectedPartsInZone() {
        XCTAssertEqual(settings { $0.hourCycle = .h24 }.text(at: date), "12/02 周三 14:03:27")
        XCTAssertEqual(settings { $0.hourCycle = .h24; $0.showSeconds = false }.text(at: date), "12/02 周三 14:03")
        XCTAssertEqual(settings { $0.hourCycle = .h24; $0.showDate = false; $0.showWeekday = false }.text(at: date), "14:03:27")
        XCTAssertEqual(settings { $0.hourCycle = .h12; $0.showDate = false; $0.showWeekday = false }.text(at: date), "下午2:03:27")
        XCTAssertEqual(settings { $0.hourCycle = .h24; $0.timeZone = "Asia/Tokyo" }.text(at: date), "12/02 周三 23:03:27")
        // 跟随系统：按系统小时制
        XCTAssertEqual(settings { $0.showDate = false; $0.showWeekday = false }.text(at: date, systemUses24Hour: false), "下午2:03:27")
        XCTAssertEqual(settings { $0.showDate = false; $0.showWeekday = false }.text(at: date, systemUses24Hour: true), "14:03:27")
    }

    func testNewClockDefaultsToAllPartsLocalZone() {
        let clock = ClockSettings()
        XCTAssertTrue(clock.showTime && clock.showSeconds && clock.showDate && clock.showWeekday)
        XCTAssertEqual(clock.hourCycle, .system)
        XCTAssertNil(clock.timeZone)
        XCTAssertNil(clock.country)
        XCTAssertEqual(clock.autoLabel(), "")
    }

    func testCountrySelectsItsZoneAndLabel() {
        var clock = ClockSettings()
        clock.timeZone = "Europe/Paris"
        clock.select(country: "JP")
        XCTAssertEqual(clock.timeZone, "Asia/Tokyo")
        XCTAssertEqual(clock.autoLabel(), "🇯🇵 日本")
        XCTAssertEqual(ClockSettings.zones(country: "JP"), ["Asia/Tokyo"])
        XCTAssertTrue(ClockSettings.zones(country: "US").contains("America/Los_Angeles"))
        XCTAssertEqual(ClockSettings.zones(country: nil), TimeZone.knownTimeZoneIdentifiers)
        // 已在该国的时区保留
        clock.timeZone = "America/Chicago"
        clock.select(country: "US")
        XCTAssertEqual(clock.timeZone, "America/Chicago")
        clock.select(country: nil)
        XCTAssertEqual(clock.autoLabel(), "芝加哥")
    }

    func testSearchByChineseOrEnglishName() {
        XCTAssertTrue(ClockSettings.matches(zone: "Asia/Tokyo", query: "东京"))
        XCTAssertTrue(ClockSettings.matches(zone: "America/Los_Angeles", query: "los angeles"))
        XCTAssertFalse(ClockSettings.matches(zone: "Asia/Tokyo", query: "巴黎"))
        XCTAssertTrue(ClockSettings.countries.filter { ClockSettings.matches(country: $0, query: "日本") }.contains("JP"))
        XCTAssertGreaterThan(ClockSettings.countries.count, 200)
    }

    func testClockIsTextOnlyAndAddable() {
        XCTAssertEqual(Metric.clockTime.forms, [.text])
        XCTAssertEqual(Metric.clockTime.module, .clock)
        XCTAssertEqual(DropdownSection.clockTime.forms, [])
        XCTAssertTrue(DropdownSection.clockTime.isAddable)
        XCTAssertEqual(MenuBarItem(metrics: [.clockTime]).dropdown.map(\.section), [.clockTime])
        XCTAssertNotNil(DisplayBlock(metric: .clockTime).clock)
        XCTAssertNil(DisplayBlock(metric: .cpuUsage).clock)
    }

    // nil 文案跟随国家 / 时区（渲染时取 ClockSettings.autoLabel），用户自定义文案不被覆盖
    func testBlockLabelFollowsDefaultUntilEdited() {
        let item = MenuBarItem(metrics: [.clockTime])
        var config = MenuBarConfig(items: [item])
        let block = item.blocks[0].id
        XCTAssertNil(config.items[0].blocks[0].label)
        config.updateBlock(id: block, in: item.id) { $0.clock?.select(country: "JP") }
        XCTAssertNil(config.items[0].blocks[0].label)
        config.updateBlock(id: block, in: item.id) { $0.clock?.select(country: "FR") }
        XCTAssertNil(config.items[0].blocks[0].label)
        config.updateBlock(id: block, in: item.id) { $0.label = "家" }
        config.updateBlock(id: block, in: item.id) { $0.clock?.select(country: "JP") }
        XCTAssertEqual(config.items[0].blocks[0].label, "家")
        // 换成别的指标清掉时间设置
        config.updateBlock(id: block, in: item.id) { $0.metric = .cpuUsage }
        XCTAssertNil(config.items[0].blocks[0].clock)
    }

    func testEntryLabelFollowsDefault() {
        let item = MenuBarItem(metrics: [.cpuUsage])
        var config = MenuBarConfig(items: [item])
        let id = config.addEntry(.clockTime, to: item.id)!
        XCTAssertNotNil(config.items[0].dropdown[1].clock)
        config.updateEntry(id: id, in: item.id) { $0.clock?.timeZone = "Asia/Tokyo" }
        XCTAssertNil(config.items[0].dropdown[1].label)
        config.updateEntry(id: id, in: item.id) { $0.label = "自定义" }
        XCTAssertEqual(config.items[0].dropdown[1].label, "自定义")
    }

    // displayLabel 三态（单源规则）：nil 跟随默认 autoLabel、空串不显示、自定义优先
    func testDisplayLabelThreeStates() {
        var clock = ClockSettings()
        clock.country = "JP"
        XCTAssertEqual(ClockSettings.displayLabel(nil, clock: clock), clock.autoLabel())
        XCTAssertEqual(ClockSettings.displayLabel("", clock: clock), "")
        XCTAssertEqual(ClockSettings.displayLabel("自定义", clock: clock), "自定义")
        XCTAssertEqual(ClockSettings.displayLabel(nil, clock: nil), "")
    }

    // 旧配置把自动文案写实了：解码迁移成 nil（跟随默认），自定义文案保留
    func testDecodeLegacyDefaultLabels() throws {
        let blockID = UUID().uuidString, entryID = UUID().uuidString, customID = UUID().uuidString
        let json = """
        {"items":[{"id":"\(UUID().uuidString)",
          "blocks":[
            {"id":"\(blockID)","metric":"clock.time","form":"text","label":"🇯🇵 日本","width":0,"fontSize":11,"clock":{"timeZone":"Asia/Tokyo","country":"JP"}},
            {"id":"\(customID)","metric":"clock.time","form":"text","label":"家","width":0,"fontSize":11}
          ],
          "dropdown":[
            {"id":"\(entryID)","section":"clock.time","clock":{"timeZone":"Asia/Tokyo"},"label":"东京"},
            {"id":"\(UUID().uuidString)","section":"clock.time","clock":{"timeZone":"Asia/Tokyo"},"label":"自定义"}
          ]}]}
        """
        let config = try JSONDecoder().decode(MenuBarConfig.self, from: Data(json.utf8))
        XCTAssertNil(config.items[0].blocks.first(where: { $0.id == UUID(uuidString: blockID) })?.label)
        XCTAssertEqual(config.items[0].blocks.first(where: { $0.id == UUID(uuidString: customID) })?.label, "家")
        XCTAssertNil(config.items[0].dropdown[0].label)
        XCTAssertEqual(config.items[0].dropdown[1].label, "自定义")
        // 非时间指标的默认文案（含各语言译文）同样迁移成 nil
        let legacy = """
        {"items":[{"id":"\(UUID().uuidString)","blocks":[
            {"id":"\(UUID().uuidString)","metric":"mem.pressure","form":"text","label":"压力","width":0,"fontSize":11},
            {"id":"\(UUID().uuidString)","metric":"load.1","form":"sparkline","label":"LOAD","width":0,"fontSize":11}
          ],"dropdown":[]}]}
        """
        let decoded = try JSONDecoder().decode(MenuBarConfig.self, from: Data(legacy.utf8))
        XCTAssertTrue(decoded.items[0].blocks.allSatisfy { $0.label == nil })
    }

    func testReadingUsesClockText() {
        let block = DisplayBlock(metric: .clockTime)
        let model = MenuBarRender.model(for: block, reading: settings { $0.hourCycle = .h24 }.reading(at: date))
        XCTAssertEqual(model.snapshot.top, []) // 本地时区默认无文案
        XCTAssertEqual(model.snapshot.bottom.map(\.text), ["12/02 周三 14:03:27"])
        XCTAssertEqual(model.snapshot.spark, .hidden)
    }

    // 旧配置 / 缺字段：时间块、条目缺 clock 键取默认设置；设置缺字段取默认值
    func testDecodeMissingClockFields() throws {
        let id = UUID().uuidString, entry = UUID().uuidString
        let json = """
        {"items":[{"id":"\(UUID().uuidString)",
          "blocks":[{"id":"\(id)","metric":"clock.time","form":"text","label":"","width":0,"fontSize":11}],
          "dropdown":[{"id":"\(entry)","section":"clock.time"},{"id":"\(UUID().uuidString)","section":"cpu.overview"}]}]}
        """
        let config = try JSONDecoder().decode(MenuBarConfig.self, from: Data(json.utf8))
        XCTAssertEqual(config.items[0].blocks[0].clock, ClockSettings())
        XCTAssertEqual(config.items[0].dropdown[0].clock, ClockSettings())
        XCTAssertNil(config.items[0].blocks[0].label)  // 旧默认空文案迁移成跟随默认
        XCTAssertNil(config.items[0].dropdown[0].label)
        XCTAssertNil(config.items[0].dropdown[1].clock)
        let partial = try JSONDecoder().decode(ClockSettings.self, from: Data(#"{"showSeconds":false,"timeZone":"Asia/Tokyo"}"#.utf8))
        XCTAssertFalse(partial.showSeconds)
        XCTAssertTrue(partial.showDate)
        XCTAssertEqual(partial.hourCycle, .system)
        XCTAssertEqual(partial.timeZone, "Asia/Tokyo")
        // 编码再解码不变
        let data = try JSONEncoder().encode(config)
        XCTAssertEqual(try JSONDecoder().decode(MenuBarConfig.self, from: data), config)
    }
}
