import XCTest

// UI 自动化：菜单栏按 menubar.config 渲染（#47 / #48）与菜单栏设置页（#50）。
// 每个测试经启动参数把 menubar.config 交给 app：-istatus.defaultsSuite 让 app 改用测试专用套件（每次启动清空），
// -istatus.uitest.menubarConfig 是该套件的初始 menubar.config。不读也不写用户自己的设置。
// 测试运行器在沙盒里，读不到 app 的套件，编辑结果只按界面（设置页预览、菜单栏状态项与下拉）断言。
// 注：NSStatusBarButton 的 accessibility identifier 不透出到 XCUITest statusItems 查询，菜单栏只按数量断言。
final class StatusBarUITests: XCTestCase {
    // MARK: 配置与启动

    /// 固定 id：状态项 autosave 名随项 id，固定后不会在默认库里每跑一次留一批新键。
    private static func id(_ n: Int) -> String { String(format: "00000000-0000-0000-0000-%012d", n) }

    private static func block(_ n: Int, _ metric: String, label: String, probe: [String: Any]? = nil) -> [String: Any] {
        var block: [String: Any] = ["id": id(n), "metric": metric, "form": "text", "label": label, "width": 0, "fontSize": 11]
        if let probe { block["probe"] = probe }
        return block
    }

    /// dropdown 元素：旧格式分区名（String，走旧配置迁移）或新格式条目（entry(...)）。
    private static func item(_ n: Int, blocks: [[String: Any]], dropdown: [Any]) -> [String: Any] {
        ["id": id(n), "blocks": blocks, "dropdown": dropdown]
    }

    private static func entry(_ n: Int, _ section: String, _ extra: [String: Any] = [:]) -> [String: Any] {
        extra.merging(["id": id(n), "section": section]) { $1 }
    }

    private static let cpu = block(101, "cpu.usage", label: "CPU")
    private static let mem = block(102, "mem.usage", label: "MEM")
    private static let net = block(103, "net.both", label: "NET")
    // 拨测块指向本机回环，测试不向外网发包
    private static let ping = block(104, "probe.rtt", label: "PING",
                                    probe: ["id": id(201), "host": "127.0.0.1", "proto": "tcp", "port": 9, "intervalSeconds": 30, "timeoutSeconds": 1])
    private static let cpuOnly = [item(1, blocks: [cpu], dropdown: ["cpu.overview"])]

    private func launchApp(items: [[String: Any]], openSettings: Bool = false) -> XCUIApplication {
        let json = try! JSONSerialization.data(withJSONObject: ["items": items])
        // 参数域按属性列表解析：<十六进制> 即 Data
        let data = "<" + json.map { String(format: "%02x", $0) }.joined() + ">"
        let app = XCUIApplication()
        app.launchArguments = ["-istatus.defaultsSuite", "com.istatus.app.uitest", "-istatus.uitest.menubarConfig", data]
            + (openSettings ? [] : ["-settings.skipOnLaunch", "YES"])
        app.launch()
        if !items.isEmpty {
            XCTAssertTrue(app.statusItems.firstMatch.waitForExistence(timeout: 15), "菜单栏状态项应存在")
        }
        return app
    }

    private func waitCount(_ query: XCUIElementQuery, _ count: Int, _ message: String) {
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == \(count)"), object: query)
        XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 5), .completed, message)
    }

    private func waitGone(_ element: XCUIElement, _ message: String) {
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 5), .completed, message)
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    /// 点预览条左端空白处关闭浮层（transient 点外即关）。
    private func closePopover(_ app: XCUIApplication) {
        element(app, "menubar.strip").coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)).click()
    }

    /// 点第一个状态项打开它的下拉，断言出现 / 不出现的分区，再点一次收起。
    private func checkMenuBarDropdown(_ app: XCUIApplication, shows: [String], hides: [String] = [], _ message: String) {
        app.statusItems.firstMatch.click()
        for section in shows {
            XCTAssertTrue(element(app, "combined.section.\(section)").waitForExistence(timeout: 5), "\(message)：下拉应有 \(section)")
        }
        for section in hides {
            XCTAssertFalse(element(app, "combined.section.\(section)").exists, "\(message)：下拉不应有 \(section)")
        }
        app.statusItems.firstMatch.click()
        waitGone(element(app, "panel.more"), "\(message)：再点状态项应收起下拉")
    }

    // MARK: 菜单栏与下拉

    // #47：每个菜单栏项一个状态项
    func testStatusItemsFollowMenuBarConfig() {
        let app = launchApp(items: [
            Self.item(1, blocks: [Self.cpu], dropdown: ["cpu.overview"]),
            Self.item(2, blocks: [Self.mem], dropdown: ["mem.overview"]),
            Self.item(3, blocks: [Self.net], dropdown: ["net.rate"]),
        ])
        waitCount(app.statusItems, 3, "三个菜单栏项应有三个状态项")
        app.terminate()
    }

    // #48 / R48：下拉按该项 dropdown 条目顺序单列显示，未添加的内容不出现；拨测条目列自己的目标；点条目标题在旁边展开该模块完整卡片
    func testDropdownShowsSectionsInConfiguredOrder() {
        let order = ["net.rate", "cpu.overview", "probe.list"]
        let probe: [String: Any] = ["probeTargets": [["id": Self.id(202), "host": "127.0.0.2", "proto": "tcp", "port": 9, "intervalSeconds": 30, "timeoutSeconds": 1]]]
        let entries = [Self.entry(301, order[0]), Self.entry(302, order[1], ["curveWindow": 300]), Self.entry(303, order[2], probe)]
        let app = launchApp(items: [Self.item(1, blocks: [Self.cpu], dropdown: entries)])
        app.statusItems.firstMatch.click()
        let sections = order.map { element(app, "combined.section.\($0)") }
        XCTAssertTrue(sections[0].waitForExistence(timeout: 5), "下拉应有网络分区")
        let tops = sections.map(\.frame.minY)
        XCTAssertEqual(tops, tops.sorted(), "分区应自上而下按 \(order) 排列")
        XCTAssertEqual(Set(tops).count, order.count)
        XCTAssertTrue(app.staticTexts["TCP 127.0.0.2:9"].exists || app.staticTexts.containing(NSPredicate(format: "label CONTAINS '127.0.0.2'")).count > 0,
                      "拨测条目应列出自己的目标")
        for hidden in ["cpu.cores", "mem.overview", "net.ifaces"] {
            XCTAssertFalse(element(app, "combined.section.\(hidden)").exists, "未启用的 \(hidden) 分区不应出现")
        }
        let more = app.descendants(matching: .any).matching(identifier: "panel.more")
        XCTAssertEqual(more.count, 1, "只有下拉底行的 ⋮")
        sections[1].click()
        waitCount(more, 2, "点 CPU 分区标题应展开 CPU 完整卡片（带 ⋮）")
        app.terminate()
    }

    // R39d：istatus 不在前台、下拉开着时再点状态项，下拉应关闭（不能先关后开）；单块、多块菜单栏项都测
    func testStatusItemClickClosesPopoverWhenNotFrontmost() {
        let configs = [
            ("单块", Self.cpuOnly),
            ("多块", [Self.item(2, blocks: [Self.cpu, Self.mem, Self.ping], dropdown: ["cpu.overview", "mem.overview", "probe.list"])]),
        ]
        for (name, items) in configs {
            let app = launchApp(items: items)
            let frame = app.statusItems.firstMatch.frame
            // XCUIElement.click 会先激活目标 App；改用前台 Finder 的屏幕坐标点状态项，模拟用户在别的 App 里直接点
            let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
            finder.activate()
            let item = finder.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX - finder.frame.minX, dy: frame.midY - finder.frame.minY))
            let more = element(app, "panel.more")
            item.click()
            XCTAssertTrue(more.waitForExistence(timeout: 5), "\(name)：首次点击应弹出下拉")
            item.click()
            let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: more)
            XCTAssertEqual(XCTWaiter().wait(for: [closed], timeout: 3), .completed, "\(name)：再次点击应关闭下拉")
            Thread.sleep(forTimeInterval: 1) // 先关后开的重开发生在鼠标抬起之后，留出时间
            XCTAssertFalse(more.exists, "\(name)：下拉关闭后不应被重新打开")
            app.terminate()
        }
    }

    // MARK: 设置窗口与菜单栏设置页

    // #51：从下拉 ⋮ 菜单打开设置窗口，侧栏三页（菜单栏、通用、调度），默认打开菜单栏页
    func testSettingsWindowHasThreePagesAndOpensOnMenuBar() {
        let app = launchApp(items: Self.cpuOnly)
        app.statusItems.firstMatch.click()
        let more = element(app, "panel.more")
        XCTAssertTrue(more.waitForExistence(timeout: 5), "下拉应有 ⋮ 更多菜单")
        more.click()
        let open = app.menuItems["设置…（⌘,）"]
        XCTAssertTrue(open.waitForExistence(timeout: 5), "更多菜单应有设置入口")
        open.click()
        for page in ["menubar", "usage", "theme"] {
            XCTAssertTrue(app.buttons["settings.page.\(page)"].waitForExistence(timeout: 5), "设置侧栏缺少 \(page) 页")
        }
        XCTAssertTrue(element(app, "menubar.strip").waitForExistence(timeout: 5), "设置窗口应打开在菜单栏页")
        XCTAssertFalse(app.buttons["settings.page.combined"].exists, "合并页已移除")
        app.terminate()
    }

    // R52：通用页每张主题卡都有完整样例（菜单栏各处 + 下拉面板各处）；只读断言，不点卡片（主题写在用户默认库）
    func testEveryThemeCardShowsFullSample() {
        let app = launchApp(items: Self.cpuOnly, openSettings: true)
        let general = app.buttons["settings.page.theme"]
        XCTAssertTrue(general.waitForExistence(timeout: 10), "设置侧栏应有主题页")
        general.click()
        let parts = ["menubar", "label", "low", "medium", "high", "netDown", "netUp", "sparkline", "bar", "icon", "probe",
                     "panel", "panel.text", "panel.secondary", "panel.curve"]
        // 默认选中 system（索引 0），±2 张内为 system / dark / oneLight；远卡按设计隐藏
        for theme in ["system", "dark", "oneLight"] {
            XCTAssertTrue(element(app, "settings.theme.\(theme)").waitForExistence(timeout: 5), "缺少主题卡 \(theme)")
        }
        // 封面流：仅选中卡 ±2 张内的卡片带完整样例；更远的卡透明度归零并按设计从辅助功能树隐藏
        let nearThemes = ["system", "dark", "oneLight"]
        for theme in nearThemes {
            for part in parts {
                XCTAssertTrue(element(app, "settings.theme.\(theme).sample.\(part)").exists, "主题 \(theme) 的样例缺少 \(part)")
            }
        }
        // 卡片横向排列（默认选中 system 在中间，dark / oneLight 依次偏右），同一水平中线
        let frames = nearThemes.map { element(app, "settings.theme.\($0)").frame }
        for (left, right) in zip(frames, frames.dropFirst()) {
            XCTAssertLessThan(left.minX, right.minX, "封面流卡片应自左向右排列")
            XCTAssertEqual(left.midY, right.midY, accuracy: 30, "主题卡应居同一水平中线")
        }
        app.terminate()
    }

    // #50：预览条末尾 + 先选指标再建项；新项同时出现在预览条和菜单栏
    func testAddItemViaMetricMenu() {
        let app = launchApp(items: Self.cpuOnly, openSettings: true)
        let add = element(app, "menubar.addItem")
        XCTAssertTrue(add.waitForExistence(timeout: 10), "预览条应有添加菜单栏项的 +")
        add.click()
        let metric = app.menuItems["内存占用"]
        XCTAssertTrue(metric.waitForExistence(timeout: 5), "+ 应弹出指标菜单")
        metric.click()
        XCTAssertTrue(element(app, "menubar.item.1").waitForExistence(timeout: 5), "预览条应出现第二个菜单栏项")
        waitCount(app.statusItems, 2, "菜单栏应跟随出现第二个状态项")
        app.terminate()
    }

    // #50：点展示块弹出系统浮层（NSPopover，带箭头），文案按配置显示，移除展示块。
    // 不用 typeText：testmanagerd 合成按键前会在系统层切换输入源，唤起用户输入法的授权弹窗；
    // 「改文案写入配置」链路由 MenuBarConfigTests 的单元测试覆盖
    func testAddEditAndRemoveBlock() {
        let ui = Self.block(110, "load.1", label: "UI")
        let app = launchApp(items: [Self.item(1, blocks: [Self.cpu, ui], dropdown: ["cpu.overview"])], openSettings: true)
        let added = element(app, "menubar.item.0.block.1")
        XCTAssertTrue(added.waitForExistence(timeout: 10), "项内应有第二个展示块")
        // 预览条文案不透出到 a11y（blockChip 的 accessibilityLabel 固定为「指标名 展示块」，内层 Text 不暴露），
        // 配置文案的正确性由下方浮层输入框读回断言覆盖；渲染由 MenuBarRenderTests 覆盖。

        added.click()
        XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 5), "展示块设置应是系统浮层（带箭头）")
        for id in ["menubar.block.metric", "menubar.block.form", "menubar.block.color.0", "menubar.block.width", "menubar.block.fontSize", "menubar.block.remove"] {
            XCTAssertTrue(element(app, id).exists, "浮层缺少 \(id)")
        }
        XCTAssertEqual(element(app, "menubar.block.label").value as? String, "UI", "浮层输入框应读回配置文案")

        element(app, "menubar.block.remove").click()
        waitGone(added, "移除后展示块应从预览条消失")
        XCTAssertTrue(element(app, "menubar.item.0.block.0").exists, "CPU 块应保留")
        waitCount(app.statusItems, 1, "菜单栏项仍在")
        app.terminate()
    }

    // R44：浮层把展示块改成一行，菜单栏状态项跟随变宽（文案与读数并排，宽度 = 两者之和）
    func testSwitchBlockToOneLineWidensStatusItem() {
        let app = launchApp(items: Self.cpuOnly, openSettings: true)
        let chip = element(app, "menubar.item.0.block.0")
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "预览条应有 CPU 展示块")
        let twoLineWidth = app.statusItems.firstMatch.frame.width
        chip.click()
        XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 5), "点展示块应弹出浮层")
        let lines = element(app, "menubar.block.lines")
        XCTAssertTrue(lines.exists, "浮层缺少行数选择")
        XCTAssertTrue(element(app, "menubar.block.alignment").exists, "浮层缺少对齐选择")
        lines.descendants(matching: .any)["一行"].firstMatch.click()
        var width = twoLineWidth
        let deadline = Date().addingTimeInterval(5)
        while width <= twoLineWidth, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            width = app.statusItems.firstMatch.frame.width
        }
        XCTAssertGreaterThan(width, twoLineWidth, "改成一行后状态项应变宽")
        app.terminate()
    }

    // R48：下拉预览 + 添加条目（添加后弹出条目设置），改设置；点条目弹出设置并移除；菜单栏下拉跟随
    func testAddEditAndRemoveDropdownEntry() {
        let app = launchApp(items: Self.cpuOnly, openSettings: true)
        let add = element(app, "menubar.dropdown.add")
        XCTAssertTrue(add.waitForExistence(timeout: 10), "下拉预览应有 +")
        XCTAssertGreaterThanOrEqual(add.frame.minY, element(app, "menubar.dropdown.entry.0").frame.maxY, "+ 应在最后一个条目下方")
        XCTAssertGreaterThanOrEqual(add.frame.width, element(app, "menubar.dropdown").frame.width - 24, "+ 应占满下拉列表宽度")
        add.click()
        let kind = app.menuItems["CPU 每核"]
        XCTAssertTrue(kind.waitForExistence(timeout: 5), "+ 应弹出内容菜单")
        XCTAssertFalse(app.menuItems["CPU 进程排行"].exists, "无数据源的内容不应出现在 + 菜单")
        kind.click()
        XCTAssertTrue(element(app, "menubar.dropdown.entry.1").waitForExistence(timeout: 5), "预览应出现第二个条目")
        XCTAssertGreaterThanOrEqual(add.frame.minY, element(app, "menubar.dropdown.entry.1").frame.maxY, "添加后 + 仍在最后一个条目下方")
        XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 5), "添加后应弹出条目设置浮层")
        let style = element(app, "menubar.entry.coreStyle")
        XCTAssertTrue(style.exists, "CPU 每核条目应有样式设置")
        style.descendants(matching: .any)["数字"].firstMatch.click()
        closePopover(app)
        waitGone(app.popovers.firstMatch, "点外面应关闭浮层")
        checkMenuBarDropdown(app, shows: ["cpu.overview", "cpu.cores"], "添加 CPU 每核后")

        element(app, "menubar.dropdown.entry.0").click()
        let remove = element(app, "menubar.entry.remove")
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "点条目应弹出带移除的设置浮层")
        remove.click()
        waitGone(element(app, "menubar.dropdown.entry.1"), "移除后预览只剩一个条目")
        XCTAssertEqual(element(app, "menubar.dropdown.entry.0").label, "CPU 每核")
        checkMenuBarDropdown(app, shows: ["cpu.cores"], hides: ["cpu.overview"], "移除 CPU 概览后")
        app.terminate()
    }

    /// 等元素的 accessibilityValue 变成 expected（设置页预览按配置标出当前形式）；超时时把实际 value 写进失败信息。
    private func waitValue(_ element: XCUIElement, _ expected: String, _ message: String) {
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: element)
        let result = XCTWaiter().wait(for: [done], timeout: 5)
        guard result != .completed else { XCTAssertEqual(result, .completed, message); return }
        let actual = element.value.map(String.init(describing:)) ?? "nil"
        XCTAssertEqual(result, .completed, "\(message)（实际 value=\(actual)）")
    }

    // R56：展示块与下拉条目的「形式」都能切成柱状图（选项含环形等 CPU 能画的形式）；菜单栏下拉按条目形式画柱状图
    func testSwitchBlockAndDropdownEntryToColumnForm() {
        let app = launchApp(items: Self.cpuOnly, openSettings: true)
        let chip = element(app, "menubar.item.0.block.0")
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "预览条应有 CPU 展示块")
        chip.click()
        XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 5), "点展示块应弹出浮层")
        element(app, "menubar.block.form").click()
        XCTAssertTrue(app.menuItems["环形"].waitForExistence(timeout: 5), "CPU 使用率的形式应含环形")
        XCTAssertTrue(app.menuItems["图标"].exists, "展示块的形式应含图标")
        app.menuItems["柱状图"].click()
        waitValue(chip, "柱状图", "展示块应切成柱状图")
        closePopover(app)
        waitGone(app.popovers.firstMatch, "点外面应关闭展示块浮层")

        let entry = element(app, "menubar.dropdown.entry.0")
        waitValue(entry, "面积图", "CPU 概览条目默认是面积图（同改动前的曲线填充）")
        entry.click()
        let form = element(app, "menubar.entry.form")
        XCTAssertTrue(form.waitForExistence(timeout: 5), "条目浮层应有形式选择")
        form.click()
        XCTAssertTrue(app.menuItems["进度条"].waitForExistence(timeout: 5), "CPU 概览的形式应含进度条")
        XCTAssertFalse(app.menuItems["图标"].exists, "下拉条目没有图标形式")
        app.menuItems["柱状图"].click()
        waitValue(entry, "柱状图", "条目应切成柱状图")
        closePopover(app)
        waitGone(app.popovers.firstMatch, "点外面应关闭条目浮层")

        // 设置页预览也可能透出同 id 的图形：按打开下拉前后的数量差断言菜单栏下拉里多了一个柱状图
        let columns = app.descendants(matching: .any).matching(identifier: "entry.graphic.column")
        let before = columns.count
        app.statusItems.firstMatch.click()
        XCTAssertTrue(element(app, "combined.section.cpu.overview").waitForExistence(timeout: 5), "下拉应有 CPU 概览")
        waitCount(columns, before + 1, "菜单栏下拉的 CPU 概览应画柱状图")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "entry.graphic.area").count, 0, "不应再画面积图")
        app.statusItems.firstMatch.click()
        waitGone(element(app, "panel.more"), "再点状态项应收起下拉")
        app.terminate()
    }

    // R58：加当前时间块，浮层有显示部分 / 小时制 / 国家（带搜索）/ 时区（带搜索）；选国家后文案为旗帜 + 中文国名、
    // 时区只列该国；下拉加时间条目，菜单栏下拉显示时间。
    // 不在搜索框里输入：testmanagerd 合成按键前在系统层切换输入源，触发「启用微信输入法」授权弹窗宿主
    // （System Settings 残留进程）激活、设置窗口失 key，transient 浮层按标准 AppKit 行为随之关闭（实测约 1 秒），
    // 非产品缺陷——真实键入（osascript keystroke 走本机输入法，r206 实证）浮层不关闭。见 .scratch r206 诊断记录。
    // 搜索过滤由 ClockTests.testSearchByChineseOrEnglishName 覆盖
    func testAddClockBlockWithCountryAndDropdownEntry() {
        let app = launchApp(items: Self.cpuOnly, openSettings: true)
        let add = element(app, "menubar.item.0.addBlock")
        XCTAssertTrue(add.waitForExistence(timeout: 10), "菜单栏项应有添加展示块的 +")
        let metric = app.menuItems["当前时间"]
        add.click()
        // 首个测试启动后设置窗口刚出现，偶发第一下点击没弹出菜单（2026-12-02 两次）：菜单没开才补点一次
        if !metric.waitForExistence(timeout: 3), app.menus.count == 0 {
            add.click()
        }
        XCTAssertTrue(metric.waitForExistence(timeout: 5), "指标菜单应有当前时间")
        metric.click()
        let chip = element(app, "menubar.item.0.block.1")
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "项内应出现时间块")
        chip.click()
        XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 5), "点时间块应弹出浮层")
        // r209：选国家生效后文案变宽、预览条重排，浮层随之关闭且关闭后约 2 秒内的再点不可靠；
        // 点击也可能被吞（浮层瞬关）。以浮层回读文案为判据，未生效就沉降 2.5 秒重开浮层再点，4 次上限；
        // 浮层内元素一律先 waitForExistence 再点，避免浮层消失导致查询硬失败。
        let labelField = element(app, "menubar.block.label")
        let countryButton = {
            app.popovers.firstMatch.buttons
                .matching(NSPredicate(format: "identifier BEGINSWITH 'menubar.block.clock.country.option.' AND NOT identifier ENDSWITH '.none'"))
                .firstMatch
        }
        var applied = false
        var name = ""
        for _ in 0..<4 where !applied {
            if !app.popovers.firstMatch.exists {
                RunLoop.current.run(until: Date().addingTimeInterval(2.5))
                chip.click()
                XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 3), "重开展示块浮层")
            }
            let country = countryButton()
            guard country.waitForExistence(timeout: 2) else { continue }
            name = country.label
            country.click()
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            if app.popovers.firstMatch.exists {
                applied = labelField.waitForExistence(timeout: 2) && (labelField.value as? String) == name
            } else {
                RunLoop.current.run(until: Date().addingTimeInterval(2.5))
                chip.click()
                if app.popovers.firstMatch.waitForExistence(timeout: 3) {
                    applied = labelField.waitForExistence(timeout: 2) && (labelField.value as? String) == name
                }
            }
        }
        XCTAssertTrue(applied, "选国家应生效：文案=旗帜+国名（4 次内）")
        if !app.popovers.firstMatch.exists {
            RunLoop.current.run(until: Date().addingTimeInterval(2.5))
            chip.click()
            XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 3), "重开展示块浮层")
        }
        for id in ["time", "seconds", "date", "weekday", "hourCycle", "country.search", "zone.search"] {
            XCTAssertTrue(element(app, "menubar.block.clock.\(id)").exists, "浮层缺少 \(id)")
        }
        XCTAssertTrue(element(app, "menubar.block.clock.zone.option.none").exists, "时区列表应有本地时区")
        let zones = app.popovers.firstMatch.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'menubar.block.clock.zone.option.'"))
        waitValue(labelField, name, "选国家后文案应为旗帜 + 中文国名")
        XCTAssertTrue(name.unicodeScalars.first.map { (0x1F1E6...0x1F1FF).contains($0.value) } ?? false, "文案应以国旗开头：\(name)")
        let narrowed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count < 10"), object: zones)
        XCTAssertEqual(XCTWaiter().wait(for: [narrowed], timeout: 5), .completed, "选国家后时区只列本地时区与该国时区")
        closePopover(app)
        waitGone(app.popovers.firstMatch, "点外面应关闭浮层")

        element(app, "menubar.dropdown.add").click()
        let kind = app.menuItems["时间"]
        XCTAssertTrue(kind.waitForExistence(timeout: 5), "+ 菜单应有时间")
        kind.click()
        XCTAssertTrue(element(app, "menubar.entry.clock.zone.search").waitForExistence(timeout: 5), "时间条目浮层应有时区搜索")
        closePopover(app)
        waitGone(app.popovers.firstMatch, "点外面应关闭条目浮层")
        let texts = app.descendants(matching: .any).matching(identifier: "entry.clock.text")
        let before = texts.count
        app.statusItems.firstMatch.click()
        XCTAssertTrue(element(app, "combined.section.clock.time").waitForExistence(timeout: 5), "下拉应有时间分区")
        waitCount(texts, before + 1, "菜单栏下拉的时间分区应显示时间")
        app.statusItems.firstMatch.click()
        waitGone(element(app, "panel.more"), "再点状态项应收起下拉")
        app.terminate()
    }

    // R59：上下行展示块与网络条目可选进度条 / 环形；条目切成环形后菜单栏下拉画环形
    func testNetBothOffersBarAndRingForms() {
        let app = launchApp(items: [Self.item(3, blocks: [Self.net], dropdown: [Self.entry(301, "net.rate")])], openSettings: true)
        let chip = element(app, "menubar.item.0.block.0")
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "预览条应有网络展示块")
        chip.click()
        XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 5), "点展示块应弹出浮层")
        element(app, "menubar.block.form").click()
        XCTAssertTrue(app.menuItems["进度条"].waitForExistence(timeout: 5), "上下行的形式应含进度条")
        app.menuItems["环形"].click()
        waitValue(chip, "环形", "展示块应切成环形")
        closePopover(app)
        waitGone(app.popovers.firstMatch, "点外面应关闭展示块浮层")

        let entry = element(app, "menubar.dropdown.entry.0")
        entry.click()
        let form = element(app, "menubar.entry.form")
        XCTAssertTrue(form.waitForExistence(timeout: 5), "网络条目浮层应有形式选择")
        form.click()
        XCTAssertTrue(app.menuItems["进度条"].waitForExistence(timeout: 5), "网络条目的形式应含进度条")
        app.menuItems["环形"].click()
        waitValue(entry, "环形", "条目应切成环形")
        closePopover(app)
        waitGone(app.popovers.firstMatch, "点外面应关闭条目浮层")

        let rings = app.descendants(matching: .any).matching(identifier: "entry.graphic.ring")
        let before = rings.count
        app.statusItems.firstMatch.click()
        XCTAssertTrue(element(app, "combined.section.net.rate").waitForExistence(timeout: 5), "下拉应有网络分区")
        waitCount(rings, before + 1, "菜单栏下拉的网络分区应画环形")
        app.statusItems.firstMatch.click()
        waitGone(element(app, "panel.more"), "再点状态项应收起下拉")
        app.terminate()
    }

    // R48：拖动下拉条目，松手后次序 = 预览次序
    func testDragReordersDropdownEntries() {
        let app = launchApp(items: [Self.item(1, blocks: [Self.cpu], dropdown: ["cpu.overview", "mem.overview", "net.rate"])], openSettings: true)
        let last = element(app, "menubar.dropdown.entry.2")
        XCTAssertTrue(last.waitForExistence(timeout: 10), "预览应有三个条目")
        let order = { (0..<3).map { self.element(app, "menubar.dropdown.entry.\($0)").label } }
        let original = order()
        element(app, "menubar.dropdown.entry.0").coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
            .click(forDuration: 0.6, thenDragTo: last.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        let expected = [original[1], original[2], original[0]]
        let deadline = Date().addingTimeInterval(5)
        while order() != expected, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertEqual(order(), expected, "松手后条目次序应等于拖动预览次序")
        app.terminate()
    }

    // R47：拖动菜单栏项，经过的项让位（实时预览），松手后次序 = 预览次序；拖到预览条外松手取消，回到原序
    func testDragReordersItemsAndCancelRestores() {
        let app = launchApp(items: [
            Self.item(1, blocks: [Self.cpu], dropdown: ["cpu.overview"]),
            Self.item(2, blocks: [Self.mem], dropdown: ["mem.overview"]),
            Self.item(3, blocks: [Self.net], dropdown: ["net.rate"]),
        ], openSettings: true)
        XCTAssertTrue(element(app, "menubar.item.2").waitForExistence(timeout: 10), "预览条应有三个菜单栏项")
        let order = { (0..<3).map { self.element(app, "menubar.item.\($0).block.0").label } }
        let original = order()
        // 按在项左内边距（不落在展示块上）拖动整项，慢速移动让经过的项收到 dropEntered
        func drag(item index: Int, to target: XCUICoordinate) {
            let item = element(app, "menubar.item.\(index)")
            item.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 2, dy: 0))
                .click(forDuration: 0.6, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        func waitOrder(_ expected: [String], _ message: String) {
            let deadline = Date().addingTimeInterval(5)
            while order() != expected, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
            XCTAssertEqual(order(), expected, message)
        }

        // 取消：经过第二项（预览让位）后拖到预览条上方松手，次序还原
        let third = element(app, "menubar.item.2")
        drag(item: 0, to: third.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: -10)))
        waitOrder(original, "拖到预览条外松手应取消排序")

        // 提交：拖到第三项上松手，第一项排到最后
        drag(item: 0, to: third.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        waitOrder([original[1], original[2], original[0]], "松手后次序应等于拖动中预览的次序")
        app.terminate()
    }

    // #50：移除唯一的菜单栏项 → 设置页显示空态，菜单栏没有 istatus 的状态项
    func testRemoveItemShowsEmptyState() {
        let app = launchApp(items: Self.cpuOnly, openSettings: true)
        let remove = element(app, "menubar.selected.remove")
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "选中项卡片应有移除项")
        remove.click()
        XCTAssertTrue(element(app, "menubar.empty").waitForExistence(timeout: 5), "移除唯一项后应显示空态")
        waitCount(app.statusItems, 0, "菜单栏应没有 istatus 的状态项")
        app.terminate()
    }
}
