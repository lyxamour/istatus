import XCTest
@testable import IstatusCore

final class MenuBarConfigTests: XCTestCase {
    private var suiteName: String = ""

    override func setUp() {
        L10n.sync(.zhHans)  // addGroup 等标题断言按中文原文
        super.setUp()
    }

    private func makeSettings() -> AppSettings {
        suiteName = NSTemporaryDirectory() + "test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return AppSettings(defaults: defaults)
    }

    override func tearDown() {
        if !suiteName.isEmpty {
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
            // 套件名是临时目录下的绝对路径，plist 写在 <suiteName>.plist 而不进 ~/Library/Preferences：
            // cfprefsd 在 tearDown 删文件之后还会异步写回空 plist，删文件本身挡不住堆积
            try? FileManager.default.removeItem(atPath: suiteName + ".plist")
        }
    }

    // MARK: defaults

    func testFreshInstallHasOneItemWithCPUMemoryNetwork() {
        let config = makeSettings().menuBarConfig
        XCTAssertEqual(config.items.count, 1)
        XCTAssertEqual(config.items[0].blocks.map(\.metric), [.cpuUsage, .memUsage, .netBoth])
        XCTAssertEqual(config.items[0].dropdown.map(\.section), [.cpuOverview, .memOverview, .netRate])
        XCTAssertEqual(config.sampledModules, [.cpu, .ram, .net])
    }

    // #51：升级不迁移旧设置；旧模型的键在启动时删掉，其余键保留
    func testUpgradeRemovesOldKeysWithoutMigrating() {
        suiteName = NSTemporaryDirectory() + "test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let old: [String: Any] = [
            "tray.barMode": "combined", "tray.order": ["probe", "net"],
            "combined.bar.modules": ["gpu", "probe"], "combined.menu.modules": ["gpu"],
            "probe.targets": Data(), "module.enabled.cpu": false, "module.format.ram": "text",
            "module.color.net": "61afef", "NSStatusItem Preferred Position istatus.cpu": 1200.0,
            "NSStatusItem Visible istatus.combined": true,
        ]
        old.forEach { defaults.set($1, forKey: $0) }
        defaults.set(5, forKey: "tray.interval")
        let config = AppSettings(defaults: defaults).menuBarConfig
        XCTAssertEqual(config.items.map { $0.blocks.map(\.metric) }, [[.cpuUsage, .memUsage, .netBoth]])
        XCTAssertEqual(config.sampledModules, [.cpu, .ram, .net])
        for key in old.keys { XCTAssertNil(defaults.object(forKey: key), key) }
        XCTAssertEqual(defaults.integer(forKey: "tray.interval"), 5)
    }

    func testNewBlockTakesMetricDefaults() {
        let block = DisplayBlock(metric: .loadOne)
        XCTAssertEqual(block.form, .text)
        XCTAssertNil(block.colorHex) // nil = follow theme / usage palette
        XCTAssertNil(block.label) // 默认文案不落盘，渲染时跟随语言
        XCTAssertNil(block.probe)
        // 拨测目标由调用方注入（Probe 包工厂），核心不造默认值
        XCTAssertNil(DisplayBlock(metric: .probeRTT).probe)
        var injected = DisplayBlock(metric: .probeRTT)
        injected.probe = ProbeTarget(host: "119.29.29.29")
        XCTAssertEqual(injected.probe?.proto, .icmp)
    }

    func testDefaultIDsStableAcrossReads() {
        let settings = makeSettings()
        XCTAssertEqual(settings.menuBarConfig, settings.menuBarConfig)
    }

    // MARK: catalogue

    func testCatalogueCoversEveryModuleWithMetricsAndSections() {
        XCTAssertEqual(Set(Metric.allCases.map(\.module)), Set(AppSettings.Module.allCases))
        for module in AppSettings.Module.allCases {
            XCTAssertNotNil(DropdownSection.first(of: module), "\(module) needs a dropdown section")
        }
        XCTAssertEqual(DropdownSection.first(of: .ram), .memOverview)
        XCTAssertTrue(Metric.cpuUsage.forms.contains(.bar))
        XCTAssertFalse(Metric.netDown.forms.contains(.bar)) // unbounded rate: no bar
        XCTAssertTrue(Metric.allCases.allSatisfy { $0.forms.contains(.text) })
    }

    // MARK: items

    func testAddRemoveAndReorderItems() {
        var config = MenuBarConfig(items: [])
        let a = config.addItem(metric: .cpuUsage)
        let b = config.addItem(metric: .gpuUsage)
        let c = config.addItem(metric: .probeRTT)
        XCTAssertEqual(config.items.map(\.id), [a, b, c])
        XCTAssertEqual(config.items[1].dropdown.map(\.section), [.gpuOverview])

        config.moveItem(from: 2, to: 0)
        XCTAssertEqual(config.items.map(\.id), [c, a, b])

        config.removeItem(id: a)
        XCTAssertEqual(config.items.map(\.id), [c, b])
        XCTAssertEqual(config.sampledModules, [.gpu, .probe])
    }

    // MARK: blocks

    func testSameMetricMayAppearInSeveralBlocks() {
        var config = MenuBarConfig(items: [])
        let item = config.addItem(metric: .cpuUsage)
        config.addBlock(metric: .cpuUsage, to: item)
        XCTAssertEqual(config.items[0].blocks.map(\.metric), [.cpuUsage, .cpuUsage])
        XCTAssertNotEqual(config.items[0].blocks[0].id, config.items[0].blocks[1].id)
    }

    func testAddRemoveAndReorderBlocks() throws {
        var config = MenuBarConfig(items: [])
        let item = config.addItem(metric: .cpuUsage)
        let load = try XCTUnwrap(config.addBlock(metric: .loadOne, to: item))
        let net = config.addBlock(metric: .netDown, to: item)
        config.moveBlock(in: item, from: 2, to: 0)
        XCTAssertEqual(config.items[0].blocks.map(\.metric), [.netDown, .cpuUsage, .loadOne])

        config.removeBlock(id: load, from: item)
        XCTAssertEqual(config.items[0].blocks.map(\.metric), [.netDown, .cpuUsage])
        XCTAssertEqual(config.sampledModules, [.cpu, .net])
        XCTAssertEqual(config.items[0].blocks[0].id, net)
    }

    func testRemovingLastBlockRemovesItem() {
        var config = MenuBarConfig(items: [])
        let item = config.addItem(metric: .cpuUsage)
        config.removeBlock(id: config.items[0].blocks[0].id, from: item)
        XCTAssertEqual(config.items, []) // zero items is valid
        XCTAssertEqual(config.sampledModules, [])
    }

    // #49: probe blocks carry their target; the config's probe targets are every probe block's target in order
    func testProbeBlockCreatedWithTargetAndListedInProbeTargets() {
        var config = MenuBarConfig(items: [])
        let item = config.addItem(metric: .cpuUsage)
        let target = ProbeTarget(host: "1.1.1.1", proto: .tcp, port: 443)
        config.addBlock(metric: .probeRTT, to: item, probe: target)
        config.addBlock(metric: .cpuUsage, to: item, probe: target) // ignored for non-probe metric
        config.addItem(metric: .probeRTT, probe: ProbeTarget(host: "119.29.29.29")) // injected via Probe factory at the call site
        XCTAssertEqual(config.items[0].blocks.map(\.probe), [nil, target, nil])
        // the new probe item's block target, then its injected probe entry's own target (ProbeStore dedupes by endpoint)
        XCTAssertEqual(config.probeTargets.map(\.host), ["1.1.1.1", "119.29.29.29", "119.29.29.29"])
    }

    // 默认目标由使用点注入：核心构造不造默认值；addItem 的注入同时进拨测展示块与拨测下拉条目
    func testProbeDefaultsAreInjectedNotFabricated() {
        var config = MenuBarConfig(items: [])
        let item = config.addItem(metric: .cpuUsage)
        config.addBlock(metric: .probeRTT, to: item)
        config.addEntry(.probeList, to: item)
        XCTAssertNil(config.items[0].blocks[1].probe)
        XCTAssertEqual(config.items[0].dropdown[1].probeTargets, [])

        let defaultProbe = ProbeTarget(host: "119.29.29.29")
        config.addBlock(metric: .probeRTT, to: item, probe: defaultProbe)
        config.addEntry(.probeList, to: item, probeTargets: [defaultProbe])
        XCTAssertEqual(config.items[0].blocks[2].probe?.host, "119.29.29.29")
        XCTAssertEqual(config.items[0].dropdown[2].probeTargets.map(\.host), ["119.29.29.29"])

        let probeItem = config.addItem(metric: .probeRTT, probe: defaultProbe)
        let probeIndex = config.items.firstIndex { $0.id == probeItem }!
        XCTAssertEqual(config.items[probeIndex].blocks[0].probe?.host, "119.29.29.29")
        XCTAssertEqual(config.items[probeIndex].dropdown[0].probeTargets.map(\.host), ["119.29.29.29"])

        // 换指标规整：换到非拨测清掉目标，换回不补默认
        let blockID = config.items[0].blocks[2].id
        config.updateBlock(id: blockID, in: item) { $0.metric = .cpuUsage }
        XCTAssertNil(config.items[0].blocks[2].probe)
        config.updateBlock(id: blockID, in: item) { $0.metric = .probeRTT }
        XCTAssertNil(config.items[0].blocks[2].probe)
    }

    // MARK: dropdown

    // R48: a new item gets one default entry for its initial metric; blocks never change the dropdown afterwards
    func testNewItemGetsOneDefaultEntryAndBlocksNeverChangeDropdown() throws {
        var config = MenuBarConfig(items: [])
        let item = config.addItem(metric: .cpuUsage)
        XCTAssertEqual(config.items[0].dropdown.map(\.section), [.cpuOverview])
        let before = config.items[0].dropdown
        let disk = try XCTUnwrap(config.addBlock(metric: .diskIO, to: item))
        config.addBlock(metric: .probeRTT, to: item)
        XCTAssertEqual(config.items[0].dropdown, before)
        config.removeBlock(id: disk, from: item)
        XCTAssertEqual(config.items[0].dropdown, before)
        XCTAssertEqual(MenuBarItem(metrics: [.loadOne, .cpuUsage]).dropdown.map(\.section), [.loadAverage])
        XCTAssertEqual(MenuBarItem(metrics: []).dropdown, [])
    }

    func testAddRemoveMoveEntriesAllowsSameKindTwice() throws {
        var config = MenuBarConfig(items: [])
        let item = config.addItem(metric: .cpuUsage)
        let first = config.items[0].dropdown[0].id
        let a = try XCTUnwrap(config.addEntry(.probeList, to: item))
        let b = try XCTUnwrap(config.addEntry(.probeList, to: item))
        let net = try XCTUnwrap(config.addEntry(.netRate, to: item))
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(config.items[0].dropdown.map(\.id), [first, a, b, net])
        XCTAssertEqual(config.items[0].dropdown[1].probeTargets, []) // 拨测目标由使用点注入，核心不造默认值

        config.moveEntry(in: item, from: 3, to: 0)
        XCTAssertEqual(config.items[0].dropdown.map(\.id), [net, first, a, b])
        config.removeEntry(id: a, from: item)
        XCTAssertEqual(config.items[0].dropdown.map(\.id), [net, first, b])
        XCTAssertNil(config.addEntry(.cpuCores, to: UUID()))
    }

    func testEntrySettingsKeepIdAndKind() {
        var config = MenuBarConfig(items: [MenuBarItem(metrics: [.netBoth])])
        let item = config.items[0].id
        let entry = config.items[0].dropdown[0]
        config.updateEntry(id: entry.id, in: item) {
            $0.interface = "en0"
            $0.curveWindow = 300
            $0.id = UUID()
            $0.section = .cpuCores
        }
        XCTAssertEqual(config.items[0].dropdown[0].id, entry.id)
        XCTAssertEqual(config.items[0].dropdown[0].section, .netRate)
        XCTAssertEqual(config.items[0].dropdown[0].interface, "en0")
        XCTAssertEqual(config.items[0].dropdown[0].curveWindow, 300)
    }

    // R48 q4: probe entries carry their own targets; the scheduler gets block targets + entry targets
    func testProbeEntryTargetsMergeIntoSchedulerTargets() throws {
        var config = MenuBarConfig(items: [])
        let item = config.addItem(metric: .cpuUsage)
        config.addBlock(metric: .probeRTT, to: item, probe: ProbeTarget(host: "1.1.1.1"))
        let entry = try XCTUnwrap(config.addEntry(.probeList, to: item))
        config.updateEntry(id: entry, in: item) {
            $0.probeTargets = [ProbeTarget(host: "8.8.8.8", proto: .tcp, port: 53), ProbeTarget(host: "1.1.1.1")]
        }
        XCTAssertEqual(config.probeTargets.map(\.host), ["1.1.1.1", "8.8.8.8", "1.1.1.1"]) // ProbeStore dedupes by endpoint
        XCTAssertEqual(config.items[0].blocks.compactMap(\.probe).map(\.host), ["1.1.1.1"]) // blocks untouched
    }

    // R48: modules used only by dropdown entries are sampled too
    func testSampledModulesIncludeDropdownEntryModules() {
        var config = MenuBarConfig(items: [])
        let item = config.addItem(metric: .cpuUsage)
        config.addEntry(.diskSpace, to: item)
        config.addEntry(.probeList, to: item)
        XCTAssertEqual(config.sampledModules, [.cpu, .disk, .probe])
    }

    // R48 migration: old dropdown = array of section names; decode into default-parameter entries in order,
    // the old probe section lists the item's probe block targets, nothing falls back to the default config
    func testOldSectionArrayMigratesToEntries() throws {
        let settings = makeSettings()
        let json = #"{"items":[{"id":"00000000-0000-0000-0000-000000000001","dropdown":["net.rate","cpu.procs","probe.list","cpu.overview"],"blocks":[{"id":"00000000-0000-0000-0000-000000000101","metric":"probe.rtt","form":"text","label":"DNS","width":0,"fontSize":11,"probe":{"id":"00000000-0000-0000-0000-000000000201","host":"9.9.9.9","proto":"icmp","intervalSeconds":5,"timeoutSeconds":2}}]}]}"#
        settings.defaults.set(Data(json.utf8), forKey: AppSettings.menuBarConfigKey)

        let config = settings.menuBarConfig

        XCTAssertNotEqual(config, .makeDefault())
        let entries = config.items[0].dropdown
        XCTAssertEqual(entries.map(\.section), [.netRate, .cpuProcesses, .probeList, .cpuOverview])
        XCTAssertEqual(Set(entries.map(\.id)).count, 4)
        XCTAssertEqual(entries[2].probeTargets.map(\.host), ["9.9.9.9"])
        XCTAssertTrue(entries.allSatisfy { $0.curveWindow == nil && $0.interface == nil && $0.volume == nil && $0.coreStyle == .bars })
        XCTAssertEqual(config.items[0].blocks[0].label, "DNS")

        // saved back in the new shape, it reads identically
        settings.menuBarConfig = config
        XCTAssertEqual(AppSettings(defaults: settings.defaults).menuBarConfig, config)
    }

    // 解码兼容：legacy probe.list 且该项没有拨测块 → 目标空数组（迁移前后的解码行为一致，核心不造默认值）
    func testLegacyProbeListWithoutBlockTargetsDecodesEmpty() throws {
        let settings = makeSettings()
        let json = #"{"items":[{"id":"00000000-0000-0000-0000-000000000001","dropdown":["probe.list","net.rate"],"blocks":[{"id":"00000000-0000-0000-0000-000000000101","metric":"cpu.usage","form":"text","width":0,"fontSize":11}]}]}"#
        settings.defaults.set(Data(json.utf8), forKey: AppSettings.menuBarConfigKey)

        let config = settings.menuBarConfig

        XCTAssertEqual(config.items[0].dropdown.map(\.section), [.probeList, .netRate])
        XCTAssertEqual(config.items[0].dropdown[0].probeTargets, [])
        XCTAssertNil(config.items[0].blocks[0].probe)
        XCTAssertEqual(config.probeTargets, [])
    }

    // 解码兼容：新格式配置缺 probe / probeTargets 键 → nil / 空数组，不回落默认配置
    func testProbeFieldsMissingKeysDecodeAsEmpty() throws {
        let json = #"{"id":"00000000-0000-0000-0000-000000000401","metric":"probe.rtt","form":"text","width":0,"fontSize":11}"#
        let block = try JSONDecoder().decode(DisplayBlock.self, from: Data(json.utf8))
        XCTAssertNil(block.probe)

        let entryJSON = #"{"id":"00000000-0000-0000-0000-000000000402","section":"probe.list"}"#
        let entry = try JSONDecoder().decode(DropdownEntry.self, from: Data(entryJSON.utf8))
        XCTAssertEqual(entry.section, .probeList)
        XCTAssertEqual(entry.probeTargets, [])
    }

    func testEntryWithoutParameterKeysDecodesWithDefaults() throws {
        let json = #"{"id":"00000000-0000-0000-0000-000000000301","section":"cpu.cores"}"#
        let entry = try JSONDecoder().decode(DropdownEntry.self, from: Data(json.utf8))
        XCTAssertEqual(entry.section, .cpuCores)
        XCTAssertEqual(entry.coreStyle, .bars)
        XCTAssertEqual(entry.probeTargets, [])
    }

    func testEntrySettingsRoundTrip() throws {
        var config = MenuBarConfig(items: [MenuBarItem(metrics: [.cpuUsage])])
        let item = config.items[0].id
        for section in [DropdownSection.cpuCores, .diskSpace, .netRate, .loadAverage, .probeList] { config.addEntry(section, to: item) }
        config.updateEntry(id: config.items[0].dropdown[1].id, in: item) { $0.coreStyle = .numbers }
        config.updateEntry(id: config.items[0].dropdown[2].id, in: item) { $0.volume = "/Volumes/Data" }
        config.updateEntry(id: config.items[0].dropdown[3].id, in: item) { $0.interface = "en0"; $0.curveWindow = 60 }
        config.updateEntry(id: config.items[0].dropdown[4].id, in: item) { $0.curveWindow = 300 }
        config.updateEntry(id: config.items[0].dropdown[5].id, in: item) { $0.probeTargets = [ProbeTarget(host: "119.29.29.29"), ProbeTarget(host: "example.com", proto: .http, url: "https://example.com")] }

        let decoded = try JSONDecoder().decode(MenuBarConfig.self, from: JSONEncoder().encode(config))

        XCTAssertEqual(decoded, config)
        XCTAssertEqual(decoded.items[0].dropdown[1].coreStyle, .numbers)
        XCTAssertEqual(decoded.items[0].dropdown[2].volume, "/Volumes/Data")
        XCTAssertEqual(decoded.items[0].dropdown[3].interface, "en0")
        XCTAssertEqual(decoded.items[0].dropdown[5].probeTargets.count, 2)
    }

    func testAddMenuHidesKindsWithoutDataSource() {
        XCTAssertEqual(DropdownSection.allCases.filter { !$0.isAddable }, [.cpuProcesses, .memProcesses, .netInterfaces])
        XCTAssertEqual(DropdownSection.allCases.filter(\.hasCurve), [.cpuOverview, .gpuOverview, .netRate, .loadAverage])
    }

    func testKeepAwakeVisibilityIsSavedPerBrightnessEntry() throws {
        var config = MenuBarConfig.makeDefault()
        let owner = try XCTUnwrap(config.items.first?.id)
        let hidden = try XCTUnwrap(config.addEntry(.brightness, to: owner))
        let inherited = try XCTUnwrap(config.addEntry(.brightness, to: owner))
        let standalone = try XCTUnwrap(config.addEntry(.keepAwake, to: owner))
        config.updateEntry(id: hidden, in: owner) { $0.showKeepAwake = false }

        let restored = try JSONDecoder().decode(MenuBarConfig.self, from: JSONEncoder().encode(config))
        let entries = Dictionary(uniqueKeysWithValues: restored.items[0].dropdown.map { ($0.id, $0) })
        XCTAssertEqual(entries[hidden]?.showKeepAwake, false)
        XCTAssertTrue(try XCTUnwrap(entries[inherited]).showKeepAwake ?? true)
        XCTAssertEqual(entries[standalone]?.section, .keepAwake)
    }

    func testBrightnessCanBeAddedAndPersistsInScreenGroup() throws {
        var config = MenuBarConfig.makeDefault()
        let item = try XCTUnwrap(config.items.first)
        let id = try XCTUnwrap(config.addEntry(.brightness, to: item.id))
        let restored = try JSONDecoder().decode(MenuBarConfig.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(restored.items[0].dropdown.first { $0.id == id }?.section, .brightness)
        XCTAssertEqual(DropdownSection.brightness.addGroup, "屏幕")
        XCTAssertTrue(DropdownSection.addGroups.contains("屏幕"))
        XCTAssertNil(DropdownSection.brightness.module)
        XCTAssertFalse(DropdownSection.brightness.isHalfWidth)
    }

    // MARK: persistence

    func testConfigPersistsAcrossInstances() {
        let settings = makeSettings()
        var config = settings.menuBarConfig
        let itemID = config.addItem(metric: .probeRTT, probe: ProbeTarget(host: "119.29.29.29"))
        let index = config.items.firstIndex { $0.id == itemID }!
        config.items[index].blocks[0].colorHex = 0x61afef
        config.items[index].blocks[0].form = .sparkline
        config.items[index].blocks[0].label = "DNS"
        config.items[index].blocks[0].width = 40
        config.items[index].blocks[0].fontSize = 13
        config.items[index].blocks[0].probe?.proto = .tcp
        settings.menuBarConfig = config

        let reloaded = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertEqual(reloaded.menuBarConfig, config)
    }

    // R44/R45：旧配置没有 lines / alignment 键，解码取两行、左对齐，其余字段原样保留，不回落默认配置
    func testSavedConfigWithoutLinesAndAlignmentDecodesAsTwoLinesLeading() {
        let settings = makeSettings()
        let json = #"{"items":[{"id":"00000000-0000-0000-0000-000000000001","dropdown":["load.avg"],"blocks":[{"id":"00000000-0000-0000-0000-000000000101","metric":"load.1","form":"sparkline","label":"L1","width":44,"fontSize":9,"colorHex":6402031}]}]}"#
        settings.defaults.set(Data(json.utf8), forKey: AppSettings.menuBarConfigKey)

        let config = settings.menuBarConfig

        XCTAssertNotEqual(config, .makeDefault())
        XCTAssertEqual(config.items.count, 1)
        XCTAssertEqual(config.items[0].dropdown.map(\.section), [.loadAverage])
        let block = config.items[0].blocks[0]
        XCTAssertEqual(block.metric, .loadOne)
        XCTAssertEqual(block.form, .sparkline)
        XCTAssertEqual(block.label, "L1")
        XCTAssertEqual(block.width, 44)
        XCTAssertEqual(block.fontSize, 9)
        XCTAssertEqual(block.colorHex, 0x61afef)
        XCTAssertEqual(block.lines, .two)
        XCTAssertEqual(block.alignment, .leading)
    }

    func testLinesAndAlignmentRoundTrip() throws {
        var config = MenuBarConfig(items: [MenuBarItem(metrics: [.cpuUsage, .netBoth])])
        config.items[0].blocks[0].lines = .one
        config.items[0].blocks[0].alignment = .trailing
        config.items[0].blocks[1].alignment = .center

        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(MenuBarConfig.self, from: data)

        XCTAssertEqual(decoded, config)
        XCTAssertEqual(decoded.items[0].blocks.map(\.lines), [.one, .two])
        XCTAssertEqual(decoded.items[0].blocks.map(\.alignment), [.trailing, .center])
    }

    func testNewBlockDefaultsToTwoLinesLeading() {
        let block = DisplayBlock(metric: .gpuUsage)
        XCTAssertEqual(block.lines, .two)
        XCTAssertEqual(block.alignment, .leading)
    }

    func testZeroItemsPersistsAsEmptyNotDefault() {
        let settings = makeSettings()
        settings.menuBarConfig = MenuBarConfig(items: [])
        XCTAssertEqual(AppSettings(defaults: settings.defaults).menuBarConfig.items, [])
    }

    // MARK: ReorderCancel（C6 下沉：拖拽取消状态机，时间与按下状态注入）

    // 松手未 drop：记下本次拖动，宽限 0.3s 内不取消，满 0.3s 取消（View 据此回原序）
    func testReleaseWithoutDropCancelsAfterGrace() {
        var cancel = ReorderCancel()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        cancel.poll(pressed: true, drag: 1, at: start) // 仍按下：不记
        XCTAssertNil(cancel.armedDrag)
        cancel.poll(pressed: false, drag: 1, at: start.addingTimeInterval(1)) // 松手：记下待取消
        XCTAssertEqual(cancel.armedDrag, 1)
        XCTAssertFalse(cancel.shouldCancel(activeDrag: 1, at: start.addingTimeInterval(1.299)))
        XCTAssertTrue(cancel.shouldCancel(activeDrag: 1, at: start.addingTimeInterval(1.3)))
    }

    // 其间又开始的新拖动不受上一次的待取消影响：序号不同不命中，重新轮询按新序号记
    func testNewDragDuringGraceIsUnaffected() {
        var cancel = ReorderCancel()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        cancel.poll(pressed: false, drag: 1, at: start)
        XCTAssertFalse(cancel.shouldCancel(activeDrag: 2, at: start.addingTimeInterval(1)))
        cancel.poll(pressed: true, drag: 2, at: start.addingTimeInterval(0.05))
        cancel.poll(pressed: false, drag: 2, at: start.addingTimeInterval(0.1))
        XCTAssertTrue(cancel.shouldCancel(activeDrag: 2, at: start.addingTimeInterval(0.4)))
        XCTAssertFalse(cancel.shouldCancel(activeDrag: 1, at: start.addingTimeInterval(0.4)))
        cancel.disarm()
        XCTAssertFalse(cancel.shouldCancel(activeDrag: 2, at: start.addingTimeInterval(0.5)))
    }
}
