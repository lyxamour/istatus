import XCTest
@testable import IstatusCore

final class MenuBarConfigTests: XCTestCase {
    private var suiteName: String = ""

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
        XCTAssertEqual(config.items[0].dropdown, [.cpuOverview, .memOverview, .netRate])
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
        XCTAssertEqual(block.label, "LOAD")
        XCTAssertNil(block.probe)
        let probe = DisplayBlock(metric: .probeRTT)
        XCTAssertEqual(probe.probe?.host, "119.29.29.29")
        XCTAssertEqual(probe.probe?.proto, .icmp)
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
        XCTAssertEqual(config.items[1].dropdown, [.gpuOverview])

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
        config.addItem(metric: .probeRTT)
        XCTAssertEqual(config.items[0].blocks.map(\.probe), [nil, target, nil])
        XCTAssertEqual(config.probeTargets.map(\.host), ["1.1.1.1", "119.29.29.29"])
    }

    // MARK: dropdown

    func testAddingBlockEnablesFirstSectionOfModuleWithoutOne() {
        var config = MenuBarConfig(items: [])
        let item = config.addItem(metric: .cpuUsage)
        config.addBlock(metric: .diskIO, to: item)
        XCTAssertEqual(config.items[0].dropdown, [.cpuOverview, .diskSpace]) // module's first section, appended
    }

    func testAddingBlockKeepsDropdownWhenModuleAlreadyShown() {
        var config = MenuBarConfig(items: [])
        let item = config.addItem(metric: .cpuUsage)
        config.items[0].dropdown = [.cpuProcesses] // user picked another CPU section
        config.addBlock(metric: .cpuUsage, to: item)
        XCTAssertEqual(config.items[0].dropdown, [.cpuProcesses])
    }

    func testRemovingBlockKeepsDropdown() throws {
        var config = MenuBarConfig(items: [])
        let item = config.addItem(metric: .cpuUsage)
        let disk = try XCTUnwrap(config.addBlock(metric: .diskUsage, to: item))
        config.removeBlock(id: disk, from: item)
        XCTAssertEqual(config.items[0].dropdown, [.cpuOverview, .diskSpace]) // dropdown stays user-owned
    }

    // MARK: persistence

    func testConfigPersistsAcrossInstances() {
        let settings = makeSettings()
        var config = settings.menuBarConfig
        let itemID = config.addItem(metric: .probeRTT)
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
        XCTAssertEqual(config.items[0].dropdown, [.loadAverage])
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
}
