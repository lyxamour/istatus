import XCTest
@testable import IstatusCore

final class AppSettingsTests: XCTestCase {
    private var suiteName: String = ""

    private func makeSettings() -> AppSettings {
        suiteName = "test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return AppSettings(defaults: defaults)
    }

    override func tearDown() {
        if !suiteName.isEmpty {
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
        }
    }

    func testDefaults() {
        let settings = makeSettings()
        for module in AppSettings.Module.allCases {
            XCTAssertTrue(settings.isEnabled(module), "\(module) 默认应开启")
        }
        XCTAssertTrue(AppSettings.Module.allCases.contains(.probe)) // 第 7 项「拨测」
        for module in AppSettings.Module.allCases {
            XCTAssertEqual(settings.format(module), .graphic)
        }
        XCTAssertNil(settings.rateOverride) // 默认自适应
        XCTAssertEqual(settings.curveWindow, 60)
    }

    func testToggleAndFormatPersistAcrossInstances() {
        let settings = makeSettings()
        settings.setEnabled(.net, false)
        settings.setFormat(.cpu, .text)

        let defaults = UserDefaults(suiteName: suiteName)!
        let reloaded = AppSettings(defaults: defaults)
        XCTAssertFalse(reloaded.isEnabled(.net))
        XCTAssertEqual(reloaded.format(.cpu), .text)
        XCTAssertTrue(reloaded.isEnabled(.cpu)) // 其他模块不受影响
    }

    func testRateOverrideRoundTrip() {
        let settings = makeSettings()
        settings.rateOverride = 5
        XCTAssertEqual(settings.rateOverride, 5)
        settings.rateOverride = nil
        XCTAssertNil(settings.rateOverride) // 恢复自适应
    }

    func testCurveWindowPersist() {
        let settings = makeSettings()
        settings.setCurveWindow(300)
        let reloaded = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertEqual(reloaded.curveWindow, 300)
    }

    // 新四组配置：缺省 = 现行为（默认值钉死）
    func testNewGroupsDefaultsMatchCurrentBehavior() {
        let settings = makeSettings()
        XCTAssertEqual(settings.moduleOrder, AppSettings.defaultModuleOrder)
        XCTAssertEqual(settings.theme, .system)
        XCTAssertEqual(settings.warningThreshold, 50)
        XCTAssertEqual(settings.criticalThreshold, 80)
        XCTAssertEqual(settings.normalInterval, 5)
        XCTAssertEqual(settings.idleACInterval, 15)
        XCTAssertEqual(settings.idleBatteryInterval, 30)
        XCTAssertEqual(settings.idleThreshold, 300)
        XCTAssertEqual(settings.trayInterval, 15)
    }

    func testModuleOrderRoundTrip() {
        let settings = makeSettings()
        settings.moduleOrder = [.net, .cpu, .probe]
        let reloaded = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertEqual(reloaded.moduleOrder, [.net, .cpu, .probe] + [.ram, .gpu, .load, .disk])
    }

    // #40：菜单栏显示模式默认单独，写入后新实例读回；非法值回退单独
    func testBarModeDefaultAndRoundTrip() {
        let settings = makeSettings()
        XCTAssertEqual(settings.barMode, .single)
        settings.barMode = .combined
        XCTAssertEqual(AppSettings(defaults: UserDefaults(suiteName: suiteName)!).barMode, .combined)
        settings.defaults.set("bogus", forKey: "tray.barMode")
        XCTAssertEqual(settings.barMode, .single)
    }

    // R39a：合并菜单栏 / 合并下拉首次使用 = 单独模式当前「顺序 ∩ 启用」
    func testCombinedListsMigrateFromSingleModeOnFirstUse() {
        suiteName = "test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.set(["probe", "net", "cpu"], forKey: "tray.order")
        defaults.set(false, forKey: "module.enabled.net")
        let settings = AppSettings(defaults: defaults)
        let expected: [AppSettings.Module] = [.probe, .cpu, .ram, .gpu, .load, .disk]
        XCTAssertEqual(settings.combinedBarModules, expected)
        XCTAssertEqual(settings.combinedMenuModules, expected)
    }

    // R39a：迁移后合并两张列表与单独模式互不影响；清空的列表不会被再次迁移
    func testCombinedListsIndependentOfSingleMode() {
        let settings = makeSettings()
        settings.combinedBarModules = [.net, .cpu]
        settings.combinedMenuModules = []
        settings.moduleOrder = [.probe, .disk]
        settings.setEnabled(.net, false)
        let reloaded = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertEqual(reloaded.combinedBarModules, [.net, .cpu])
        XCTAssertEqual(reloaded.combinedMenuModules, [])
        reloaded.defaults.set(["ram", "bogus", "ram"], forKey: "combined.menu.modules")
        XCTAssertEqual(reloaded.combinedMenuModules, [.ram])
        XCTAssertEqual(reloaded.moduleOrder.prefix(2), [.probe, .disk])
        XCTAssertFalse(reloaded.isEnabled(.net))
        XCTAssertTrue(reloaded.isEnabled(.cpu))
    }

    // R39a：采样集合 = 任一处显示的模块；哪里都不显示的停采
    func testSampledModulesFollowWhereShown() {
        let settings = makeSettings()
        settings.setEnabled(.gpu, false)
        settings.combinedBarModules = [.cpu]
        settings.combinedMenuModules = [.net, .cpu]
        XCTAssertEqual(settings.sampledModules, AppSettings.Module.allCases.filter { $0 != .gpu })
        settings.barMode = .combined
        XCTAssertEqual(settings.sampledModules, [.cpu, .net])
        settings.combinedBarModules = []
        settings.combinedMenuModules = []
        XCTAssertEqual(settings.sampledModules, [])
    }

    // 迁移：缺字段/非法值/重复项不影响读取，缺省项按默认顺序补齐
    func testModuleOrderMigrationDropsInvalidAndDuplicates() {
        let settings = makeSettings()
        settings.defaults.set(["net", "bogus", "net", "cpu"], forKey: "tray.order")
        XCTAssertEqual(settings.moduleOrder, [.net, .cpu] + [.ram, .gpu, .load, .disk, .probe])
    }

    func testThemeAndThresholdsRoundTrip() {
        let settings = makeSettings()
        settings.theme = .nord
        settings.defaults.set(60, forKey: "appearance.warning")
        settings.defaults.set(90, forKey: "appearance.critical")
        let reloaded = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertEqual(reloaded.theme, .nord)
        XCTAssertEqual(reloaded.warningThreshold, 60)
        XCTAssertEqual(reloaded.criticalThreshold, 90)
    }

    // 阈值边界：中阈值封顶 99，高阈值不小于中阈值 + 1
    func testThresholdClamps() {
        let settings = makeSettings()
        settings.defaults.set(0, forKey: "appearance.warning")
        settings.defaults.set(120, forKey: "appearance.critical")
        XCTAssertEqual(settings.warningThreshold, 50) // 非正数回默认
        XCTAssertEqual(settings.criticalThreshold, 100)
        settings.defaults.set(95, forKey: "appearance.warning")
        settings.defaults.set(50, forKey: "appearance.critical")
        XCTAssertEqual(settings.warningThreshold, 95)
        XCTAssertEqual(settings.criticalThreshold, 96)
    }

    func testSamplingIntervalsRoundTripAndClamp() {
        let settings = makeSettings()
        settings.defaults.set(10, forKey: "sampling.normal")
        settings.defaults.set(20, forKey: "sampling.idleAC")
        settings.defaults.set(45, forKey: "sampling.idleBattery")
        settings.defaults.set(600, forKey: "sampling.idleThreshold")
        settings.defaults.set(5, forKey: "tray.interval")
        let reloaded = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertEqual(reloaded.normalInterval, 10)
        XCTAssertEqual(reloaded.idleACInterval, 20)
        XCTAssertEqual(reloaded.idleBatteryInterval, 45)
        XCTAssertEqual(reloaded.idleThreshold, 600)
        XCTAssertEqual(reloaded.trayInterval, 5)
        reloaded.defaults.set(0, forKey: "sampling.normal")
        XCTAssertEqual(reloaded.normalInterval, 5) // 非正数回默认
    }

    // 阈值接线：usagePalette 按传入阈值分档，默认参数仍是 50/80
    func testUsagePaletteCustomThresholds() {
        XCTAssertEqual(usagePalette(55, medium: 60, high: 90), .low)
        XCTAssertEqual(usagePalette(60, medium: 60, high: 90), .medium)
        XCTAssertEqual(usagePalette(91, medium: 60, high: 90), .high)
    }

    // 主题解析：托盘跟随系统按外观切换；固定主题深浅一致
    func testThemePaletteResolution() {
        XCTAssertEqual(AppSettings.ThemeChoice.system.trayPalette(darkAppearance: true), .oneDark)
        XCTAssertEqual(AppSettings.ThemeChoice.system.trayPalette(darkAppearance: false), .light)
        XCTAssertEqual(AppSettings.ThemeChoice.dark.trayPalette(darkAppearance: false), .oneDark)
        XCTAssertEqual(AppSettings.ThemeChoice.light.trayPalette(darkAppearance: true), .light)
        XCTAssertEqual(AppSettings.ThemeChoice.nord.panelPalette(darkAppearance: true), .nord)
        // 面色字段取 v3.1 稿 THEMES 值；line 为 0xAARRGGBB（稿 rgba，alpha = round(a*255)）
        let expected: [(ThemePalette, block: UInt32, line: UInt32, text: UInt32, secondary: UInt32)] = [
            (.oneDark, 0x2f343e, 0x12ffffff, 0xdfe3ea, 0xa0a8b7),
            (.light, 0xffffff, 0x17000000, 0x1f2328, 0x57606a),
            (.nord, 0x3b4252, 0x12ffffff, 0xeceff4, 0xb9c1cf),
            (.systemLight, 0xffffff, 0x14000000, 0x1d1d1f, 0x636366),
        ]
        for (p, block, line, text, secondary) in expected {
            XCTAssertEqual(p.block, block)
            XCTAssertEqual(p.line, line)
            XCTAssertEqual(p.text, text)
            XCTAssertEqual(p.secondary, secondary)
        }
    }

    // 正文 / 次要色对区块底色达 WCAG AA（≥4.5:1）
    func testPanelTextContrastOnBlock() {
        for p in [ThemePalette.oneDark, .light, .nord, .systemLight] {
            XCTAssertGreaterThanOrEqual(ModuleColor.contrastRatio(p.text, p.block), 4.5)
            XCTAssertGreaterThanOrEqual(ModuleColor.contrastRatio(p.secondary, p.block), 4.5)
        }
    }

    // #38：跟随系统面板随外观深浅（深 One Dark / 浅系统浅色）；显式主题不随系统（D2）
    func testSystemPanelFollowsAppearance() {
        XCTAssertEqual(AppSettings.ThemeChoice.system.panelPalette(darkAppearance: true), .oneDark)
        XCTAssertEqual(AppSettings.ThemeChoice.system.panelPalette(darkAppearance: false), .systemLight)
        XCTAssertEqual(AppSettings.ThemeChoice.nord.panelPalette(darkAppearance: false), .nord)
        XCTAssertEqual(AppSettings.ThemeChoice.dark.panelPalette(darkAppearance: false), .oneDark)
        XCTAssertEqual(AppSettings.ThemeChoice.light.panelPalette(darkAppearance: true), .light)
        // 浅色面板外圈 18% 黑按 isLight 判定，系统浅色须命中
        XCTAssertTrue(ThemePalette.systemLight.isLight)
    }

    // #38：系统浅色的低 / 中 / 高、正文、次要文字对区块底和面板底 ≥4.5:1；
    // 例外：稿值中档 #a95f00 对面板底 #efeff1 仅 4.23，按 24px 大数字门槛 3:1 验
    func testSystemLightContrast() {
        let p = ThemePalette.systemLight
        for fg in [p.green, p.yellow, p.red, p.text, p.secondary] {
            for bg in [p.block, p.background] {
                let min = (fg == p.yellow && bg == p.background) ? 3.0 : 4.5
                XCTAssertGreaterThanOrEqual(ModuleColor.contrastRatio(fg, bg), min,
                                            String(format: "%06x on %06x", fg, bg))
            }
        }
    }

    // 调度接线：设置档位间隔生效，空闲档保留插电/电池区分，快档不变
    func testSchedulerConfigurableIntervals() {
        let scheduler = Scheduler()
        scheduler.setSamplingIntervals(normal: 8, idleAC: 20, idleBattery: 45, idleThreshold: 600)
        XCTAssertEqual(scheduler.interval(for: .throughput), 8)
        XCTAssertEqual(scheduler.interval(for: .capacity), 8)
        scheduler.idleDetector = { 700 }
        scheduler.tick(at: 0)
        XCTAssertEqual(scheduler.interval(for: .throughput), 20)
        scheduler.setPower(.battery)
        XCTAssertEqual(scheduler.interval(for: .throughput), 45)
        scheduler.setPopoverOpen(true)
        XCTAssertEqual(scheduler.interval(for: .throughput), 1) // 快档不受设置影响
        XCTAssertEqual(scheduler.interval(for: .capacity), 10)
        XCTAssertEqual(scheduler.tierHint, "快档 1s/10s")
        scheduler.setPopoverOpen(false)
        scheduler.setPower(.ac)
        scheduler.idleDetector = { 0 }
        scheduler.tick(at: 1) // 用户回来 → 常规档用新间隔
        XCTAssertEqual(scheduler.interval(for: .throughput), 8)
        XCTAssertEqual(scheduler.tierHint, "常规档 ×8")
    }

    // 每模块主色：默认 nil（跟随主题）、往返持久、置 nil 清除回跟随主题
    func testModuleColorDefaultNilAndRoundTrip() {
        let settings = makeSettings()
        for module in AppSettings.Module.allCases {
            XCTAssertNil(settings.colorHex(for: module), "\(module) 默认应跟随主题")
        }
        settings.setColorHex(0x61afef, for: .net)
        settings.setColorHex(0xe06c75, for: .disk)
        let reloaded = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertEqual(reloaded.colorHex(for: .net), 0x61afef)
        XCTAssertEqual(reloaded.colorHex(for: .disk), 0xe06c75)
        XCTAssertNil(reloaded.colorHex(for: .cpu)) // 其他模块不受影响
        reloaded.setColorHex(nil, for: .net)
        let cleared = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertNil(cleared.colorHex(for: .net))
    }

    // 非法主色值回退跟随主题；次序列色深色底偏亮、浅色底偏暗
    func testModuleColorInvalidAndSecondaryVariant() {
        let settings = makeSettings()
        settings.defaults.set("zzzzzz", forKey: "module.color.cpu")
        XCTAssertNil(settings.colorHex(for: .cpu))
        let primary = UInt32(0x61afef)
        XCTAssertGreaterThan(ModuleColor.secondaryVariant(of: primary, onDark: true) & 0xff, primary & 0xff)
        XCTAssertLessThan(ModuleColor.secondaryVariant(of: primary, onDark: false) & 0xff, primary & 0xff)
    }

    // 用户指定绿 #1a7a34：深色面板与浅色菜单栏上，下行色对底色、对上行色的对比度都 ≥ 3:1
    func testSecondaryVariantContrastForDarkGreen() {
        let primary = UInt32(0x1a7a34)
        for (background, onDark) in [(OneDark.background, true), (UInt32(0xffffff), false)] {
            let secondary = ModuleColor.secondaryVariant(of: primary, onDark: onDark)
            let vsBackground = ModuleColor.contrastRatio(secondary, background)
            let vsPrimary = ModuleColor.contrastRatio(secondary, primary)
            XCTAssertGreaterThanOrEqual(vsBackground, 3, String(format: "onDark=%d secondary=%06x vsBackground=%.2f", onDark ? 1 : 0, secondary, vsBackground))
            XCTAssertGreaterThanOrEqual(vsPrimary, 3, String(format: "onDark=%d secondary=%06x vsPrimary=%.2f", onDark ? 1 : 0, secondary, vsPrimary))
        }
    }

    // 托盘可读色：逐行对照 v3.1 稿 progress-v3.md「状态栏字色设计值」表（原色 → 达标色，单独 / 合并 × 浅 / 深底）。
    // 稿按 5% 步长向黑 / 白混合，取值量化到混合步；实现走 OKLCH 亮度 0.01 步，
    // 故允许 OKLCH L 偏差 ≤ 稿的一个混合步在 L 上的跨度 + 一个 OKLCH 步（0.01）。
    func testReadableTrayColor() {
        let (sl, sd) = (ModuleColor.menuBarLight, ModuleColor.menuBarDark)
        let (cl, cd) = (ModuleColor.combinedLight, ModuleColor.combinedDark)
        XCTAssertEqual([sl, sd, cl, cd], [0xf4f4f6, 0x1e1e20, 0xe6e6e8, 0x2a2a2b])
        XCTAssertEqual(ModuleColor.trayBackground(dark: false, combined: false), sl)
        XCTAssertEqual(ModuleColor.trayBackground(dark: true, combined: false), sd)
        XCTAssertEqual(ModuleColor.trayBackground(dark: false, combined: true), cl)
        XCTAssertEqual(ModuleColor.trayBackground(dark: true, combined: true), cd)
        let rows: [(name: String, bg: UInt32, source: UInt32, expected: UInt32)] = [
            ("默认", sl, 0x3c3c43, 0x3c3c43), ("中性色", sl, 0x8c8878, 0x706d60), ("蓝", sl, 0x61afef, 0x3f729b),
            ("青", sl, 0x56b6c2, 0x38767e), ("绿", sl, 0x1a7a34, 0x1a7a34), ("黄", sl, 0xe5c07b, 0x7e6a44),
            ("橙", sl, 0xd19a66, 0x886442), ("红", sl, 0xe06c75, 0xa85158), ("紫", sl, 0xc678dd, 0x8b549b),
            ("粉", sl, 0xef8fa3, 0x8f5662), ("Nord fg", sl, 0xd8dee9, 0x616469),
            ("默认", sd, 0xabb2bf, 0xabb2bf), ("绿", sd, 0x1a7a34, 0x539b67), ("高对比亮色 fg", sd, 0x3a3f45, 0x898c8f),
            ("蓝", sd, 0x61afef, 0x61afef), ("青", sd, 0x56b6c2, 0x56b6c2), ("黄", sd, 0xe5c07b, 0xe5c07b),
            ("橙", sd, 0xd19a66, 0xd19a66), ("红", sd, 0xe06c75, 0xe06c75), ("紫", sd, 0xc678dd, 0xc678dd),
            ("粉", sd, 0xef8fa3, 0xef8fa3),
            ("默认", cl, 0x3c3c43, 0x3c3c43), ("蓝", cl, 0x61afef, 0x3a698f), ("青", cl, 0x56b6c2, 0x346d74),
            ("绿", cl, 0x1a7a34, 0x197431), ("黄", cl, 0xe5c07b, 0x73603e), ("橙", cl, 0xd19a66, 0x7d5c3d),
            ("红", cl, 0xe06c75, 0x9d4c52), ("紫", cl, 0xc678dd, 0x814e90), ("粉", cl, 0xef8fa3, 0x834f5a),
            ("默认", cd, 0xabb2bf, 0xabb2bf), ("绿", cd, 0x1a7a34, 0x5fa271), ("红", cd, 0xe06c75, 0xe2737c),
            ("高对比亮色 fg", cd, 0x3a3f45, 0x939599), ("蓝", cd, 0x61afef, 0x61afef), ("青", cd, 0x56b6c2, 0x56b6c2),
            ("黄", cd, 0xe5c07b, 0xe5c07b), ("橙", cd, 0xd19a66, 0xd19a66), ("紫", cd, 0xc678dd, 0xc678dd),
            ("粉", cd, 0xef8fa3, 0xef8fa3),
        ]
        for row in rows {
            let got = ModuleColor.readable(row.source, on: row.bg, minimum: ModuleColor.trayTextMinimum)
            let dL = ModuleColor.oklch(got).l - ModuleColor.oklch(row.expected).l
            let tolerance = designMixStepL(row.source, row.expected, on: row.bg) + 0.01
            let info = String(format: "%@ bg=%06x src=%06x 稿=%06x(%.2f) 实=%06x(%.2f) ΔL=%.3f 容差=%.3f", row.name, row.bg,
                              row.source, row.expected, ModuleColor.contrastRatio(row.expected, row.bg), got,
                              ModuleColor.contrastRatio(got, row.bg), dL, tolerance)
            XCTAssertGreaterThanOrEqual(ModuleColor.contrastRatio(row.expected, row.bg), 4.5, info)
            XCTAssertGreaterThanOrEqual(ModuleColor.contrastRatio(got, row.bg), ModuleColor.trayTextMinimum, info)
            XCTAssertLessThanOrEqual(abs(dL), tolerance, info)
            if row.expected == row.source { XCTAssertEqual(got, row.source, info) } // 已达标原样返回
        }
    }

    /// 稿值是原色向黑（浅底）/ 白（深底）混合 k×5% 的结果：找出 k，返回第 k-1 步到第 k 步的 OKLCH L 跨度（原样行为 0）
    private func designMixStepL(_ source: UInt32, _ expected: UInt32, on bg: UInt32) -> Double {
        guard source != expected else { return 0 }
        let target: UInt32 = ModuleColor.luminance(bg) > 0.18 ? 0x000000 : 0xffffff
        func close(_ x: UInt32, _ y: UInt32) -> Bool {
            [16, 8, 0].allSatisfy { abs(Int((x >> UInt32($0)) & 0xff) - Int((y >> UInt32($0)) & 0xff)) <= 1 }
        }
        for k in 1...20 {
            let step = ModuleColor.composite(source, alpha: 1 - Double(k) * 0.05, over: target)
            guard close(step, expected) else { continue }
            let previous = ModuleColor.composite(source, alpha: 1 - Double(k - 1) * 0.05, over: target)
            return abs(ModuleColor.oklch(step).l - ModuleColor.oklch(previous).l)
        }
        XCTFail(String(format: "稿值 %06x 不是 %06x 的 5%% 混合步", expected, source))
        return 0
    }

    // 托盘上/下行（文字 4.6、曲线 3）：One Dark 黄/绿在单独 / 合并 × 浅 / 深参照底上对比度达标且 OKLab ΔE ≥ 0.10；预置 #1a7a34 调整后色相不变
    func testReadableTrayPairDistinct() {
        for bg in [ModuleColor.menuBarLight, ModuleColor.menuBarDark, ModuleColor.combinedLight, ModuleColor.combinedDark] {
            for minimum in [ModuleColor.trayTextMinimum, 3] {
                let (up, down) = ModuleColor.readablePair(OneDark.yellow, OneDark.green, on: bg, minimum: minimum)
                let info = String(format: "bg=%06x min=%.1f up=%06x down=%06x ΔE=%.3f", bg, minimum, up, down, ModuleColor.deltaE(up, down))
                XCTAssertGreaterThanOrEqual(ModuleColor.contrastRatio(up, bg), minimum, info)
                XCTAssertGreaterThanOrEqual(ModuleColor.contrastRatio(down, bg), minimum, info)
                XCTAssertGreaterThanOrEqual(ModuleColor.deltaE(up, down), 0.10, info)
            }
            let preset = ModuleColor.readable(0x1a7a34, on: bg, minimum: 4.5)
            let hueShift = abs(ModuleColor.oklch(preset).h - ModuleColor.oklch(0x1a7a34).h) * 180 / .pi
            XCTAssertLessThan(hueShift, 2, String(format: "%06x", preset))
        }
    }
}
