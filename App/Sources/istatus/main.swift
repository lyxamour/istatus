import AppKit
import SwiftUI
import Network
import CoreGraphics
import IOKit.ps
import IstatusCore
import CPU
import RAM
import Net
import Load
import Disk
import GPU
import Probe

// 菜单栏壳：按 menubar.config 每个菜单栏项一个 NSStatusItem（MenuBarRender），单模块项弹该模块 popover，
// 多模块项弹合并下拉（分区 = 项内模块）；统一调度器驱动读数。

// popover 面板注册表：顺序须与 AppSettings.Module.allCases 一致（按下标取）；
// 菜单栏顺序取设置 tray.order，与本表顺序无关。
struct ModulePanelRegistry {
    static let panels: [AnyView] = [
        AnyView(CPUPanel(store: Shared.cpuStore)),
        AnyView(RAMPanel(store: Shared.ramStore)),
        AnyView(NetPanel(store: Shared.netStore)),
        AnyView(LoadPanel(store: Shared.loadStore)),
        AnyView(DiskPanel(store: Shared.diskStore)),
        AnyView(GPUPanel(store: Shared.gpuStore)),
        AnyView(ProbePanel(store: Shared.probeStore)),
    ]

    static func panel(for module: AppSettings.Module) -> AnyView {
        panels[AppSettings.Module.allCases.firstIndex(of: module)!]
    }
}

// 跨窗口共享的 Store 装配点（app target 持有）。
enum Shared {
    static let scheduler = Scheduler()
    static let cpuStore = CPUStore()
    static let ramStore = RAMStore()
    static let netStore = NetStore()
    static let loadStore = LoadStore()
    static let diskStore = DiskStore()
    static let gpuStore = GPUStore()
    static let probeStore = ProbeStore(samples: ProbeSampleStore.shared)
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let scheduler = Shared.scheduler
    // 状态项按自动保存名索引：单独模式每模块一项，合并模式一项（MenuBarLayout.autosaveName）
    private var statusItems: [String: NSStatusItem] = [:]
    private var itemModules: [String: [AppSettings.Module]] = [:]
    private var chipViews: [NSView] = []
    private var appliedOrder: [String]? // 上次刷新时状态项（自动保存名）顺序
    private var combinedItemName: String? // 合并下拉当前所属的状态项
    private var popovers: [NSPopover] = []
    private var popoverModules: [AppSettings.Module] = []
    // 合并模式：唯一状态项弹出合并下拉（单列分区），点分区标题在右侧子窗口展开该模块完整卡片
    private var combinedPopover: NSPopover?
    private let combinedModel = CombinedCardModel()
    private var flyoutPanel: NSPanel?
    private var flyoutModule: AppSettings.Module?
    private var flyoutHosting: NSHostingController<PopoverRoot>?
    private var flyoutSizeObservation: NSKeyValueObservation?
    private var outsideClickMonitor: Any?
    private var appActivationObserver: NSObjectProtocol?
    private var trayTimer: DispatchSourceTimer?
    private var trayInterval = 0
    private var clock: DispatchSourceTimer?
    private var sampledModules: [AppSettings.Module]?
    private var settingsObserver: NSObjectProtocol?
    private var tierObserver: NSObjectProtocol?
    private var powerStateObserver: NSObjectProtocol?
    private var mountObserver: NSObjectProtocol?
    private var powerSourceRef: CFRunLoopSource?
    private let netPathMonitor = NWPathMonitor()
    // 各展示块的两行托盘视图（TrayItemView）
    private var trayViews: [TrayItemView] = []
    // R3：按展示块绘制模型去重——数值不变但曲线推进时快照不等，仍更新
    private var lastModels: [UUID: MenuBarRender.BlockModel] = [:]
    private var displayedConfig: MenuBarConfig?
    #if canImport(Sparkle)
    // 启动时即初始化 updater（自动周期检查）
    private let updaterWarmup = AppUpdater.isAvailable
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)
        applySettings()

        setupTrayTimer()
        NSLog("istatus: status items created (\(AppSettings.shared.menuBarConfig.items.count) menu bar items)")

        // 设置变更（开关/格式/倍率）即时生效
        settingsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.applySettings()
        }

        // ⌘, 打开设置窗口
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "," {
                self?.openSettings()
                return nil
            }
            return event
        }

        // 驱动时钟：自适应间隔（= 各活动桶最小实际间隔），不再 1Hz 空唤醒（R1b）
        let clock = DispatchSource.makeTimerSource(queue: .main)
        clock.setEventHandler { [weak self, weak scheduler] in
            guard let scheduler else { return }
            // 采样读数与 title 构建多为短命对象，池内释放压低峰值驻留
            autoreleasepool {
                scheduler.tick(at: Double(DispatchTime.now().uptimeNanoseconds) / 1e9)
            }
            self?.scheduleClock()
        }
        self.clock = clock
        clock.resume()
        // 档位变化（popover 开关/电源切换/倍率覆盖）时重排时钟
        tierObserver = NotificationCenter.default.addObserver(
            forName: .istatusTierChanged, object: nil, queue: .main
        ) { [weak self] _ in
            self?.scheduleClock()
        }

        // 事件驱动（R1c）：电源档位改 IOPS 通知、磁盘挂载改 NSWorkspace 通知、网络接口改 NWPathMonitor
        startPowerMonitor()
        // 三态档位输入：省电模式（系统低电量模式，事件驱动）+ 用户空闲秒数（tick 内注入求值）
        scheduler.setLowPower(ProcessInfo.processInfo.isLowPowerModeEnabled)
        powerStateObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            self?.scheduler.setLowPower(ProcessInfo.processInfo.isLowPowerModeEnabled)
        }
        // kCGAnyInputEventType（~0）：任意键鼠事件距当前秒数；菜单栏 app 无窗口前台概念，以用户输入空闲度分「常规/后台空闲」
        scheduler.idleDetector = {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        }
        mountObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didMountNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Shared.diskStore.updateCapacity()
        }
        netPathMonitor.pathUpdateHandler = { [weak self] _ in
            DispatchQueue.main.async {
                Shared.netStore.update()
            }
        }
        netPathMonitor.start(queue: DispatchQueue(label: "istatus.netpath"))

        scheduleClock()

        // 用户打开 app 即弹设置窗口；UI 测试经启动参数 -settings.skipOnLaunch YES 关闭，避免干扰菜单栏断言
        if !UserDefaults.standard.bool(forKey: "settings.skipOnLaunch") {
            openSettings()
        }
    }

    // 已在运行时再次打开（open / Finder / Spotlight）同样弹出设置窗口
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    // 时钟按调度器下一次到期时刻单次调度，无活动到期或档位变化后重排
    private func scheduleClock() {
        guard let clock else { return }
        let now = Double(DispatchTime.now().uptimeNanoseconds) / 1e9
        guard let delay = scheduler.nextDelay(after: now) else { return }
        clock.schedule(deadline: .now() + delay, leeway: .milliseconds(100))
    }

    // IOPS 电源源变更通知（替代原 1Hz IOPS 轮询）
    private func startPowerMonitor() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource(
            { context in
                guard let context else { return }
                Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue().powerSourceChanged()
            },
            context
        )?.takeRetainedValue() else { return }
        powerSourceRef = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, CFRunLoopMode.commonModes)
        powerSourceChanged()
    }

    private func powerSourceChanged() {
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() {
            scheduler.setPower(source as String == kIOPSBatteryPowerValue ? .battery : .ac)
        }
        scheduleClock()
    }

    private func openSettings() {
        SettingsWindowOpener.open()
    }

    // 托盘重绘节拍：间隔设置页可配（默认 15 秒），改动时重建计时器
    private func setupTrayTimer() {
        trayTimer?.cancel()
        let seconds = AppSettings.shared.trayInterval
        trayInterval = seconds
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .seconds(seconds), repeating: .seconds(seconds), leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in self?.refreshMenuBar() }
        trayTimer = timer
        timer.resume()
    }

    // 采样 handler：只更新 Store；菜单栏项由独立 15 秒节拍刷新（R2）
    private func registerModuleHandler(_ module: AppSettings.Module) {
        switch module {
        case .cpu: scheduler.register(.throughput, key: "cpu") { Shared.cpuStore.update() }
        case .ram: scheduler.register(.capacity, key: "ram") { Shared.ramStore.update() }
        case .net: scheduler.register(.throughput, key: "net") { Shared.netStore.update() }
        case .load: scheduler.register(.capacity, key: "load") { Shared.loadStore.update() }
        case .disk:
            scheduler.register(.throughput, key: "disk") { Shared.diskStore.updateIO() }
            scheduler.register(.capacity, key: "disk") { Shared.diskStore.updateCapacity() }
        case .gpu: scheduler.register(.throughput, key: "gpu") { Shared.gpuStore.update() }
        case .probe: break // 拨测自驱动（每目标单发计时器，ProbeStore.onChange 触发 refreshMenuBar）
        }
    }

    private func applySettings() {
        let settings = AppSettings.shared
        scheduler.setRateOverride(settings.rateOverride)
        scheduler.setSamplingIntervals(
            normal: settings.normalInterval,
            idleAC: settings.idleACInterval,
            idleBattery: settings.idleBatteryInterval,
            idleThreshold: TimeInterval(settings.idleThreshold)
        )
        if settings.trayInterval != trayInterval { setupTrayTimer() }

        Shared.probeStore.reload(targets: ProbeTargetBook.shared.targets)
        // 只采任一展示块用到的模块（菜单栏项的面板 / 合并下拉分区也只来自这些模块）
        let sampled = settings.menuBarConfig.sampledModules
        if sampled != sampledModules {
            sampledModules = sampled
            for module in AppSettings.Module.allCases { scheduler.unregister(key: module.rawValue) }
            for module in sampled { registerModuleHandler(module) }
        }
        refreshMenuBar(force: true)
    }

    private var isRefreshing = false

    private func refreshMenuBar(force: Bool = false) {
        // 增删状态项会写 UserDefaults（位置记忆），通知回调可能重入
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        // 菜单栏只按 menubar.config 渲染（#47）：每个菜单栏项一个状态项，展示块按配置顺序排开
        let config = AppSettings.shared.menuBarConfig
        let readings = Dictionary(uniqueKeysWithValues: Set(config.items.flatMap { $0.blocks.map(\.metric) }).map { ($0, MetricReadings.reading(for: $0)) })
        let models = Dictionary(uniqueKeysWithValues: config.items.flatMap(\.blocks).map {
            ($0.id, MenuBarRender.model(for: $0, reading: readings[$0.metric] ?? nil))
        })
        if !force, models == lastModels, config == displayedConfig { return }
        lastModels = models
        displayedConfig = config
        trayViews.forEach { $0.removeFromSuperview() }
        trayViews.removeAll()
        chipViews.forEach { $0.removeFromSuperview() }
        chipViews.removeAll()
        var blockViews: [UUID: TrayItemView] = [:]
        var widths: [UUID: CGFloat] = [:]
        for item in config.items {
            for block in item.blocks {
                guard let model = models[block.id] else { continue }
                let tray = TrayItemView(frame: .zero)
                tray.moduleAccent = model.colorHex.map { NSColor(hex: $0) }
                tray.fontSize = model.fontSize
                tray.onChip = item.blocks.count > 1
                tray.apply(model.snapshot)
                blockViews[block.id] = tray
                widths[block.id] = tray.desiredWidth
            }
        }

        let plans = MenuBarRender.plan(config, autoWidths: widths).filter { !$0.blocks.isEmpty }
        let names = plans.map { MenuBarRender.autosaveName(for: $0.itemID) }
        let orderChanged = appliedOrder.map { MenuBarLayout.visibleOrderChanged(from: $0, to: names) } ?? false
        let sync = MenuBarLayout.sync(current: Array(statusItems.keys), target: names, orderChanged: orderChanged)
        appliedOrder = names
        for name in sync.remove {
            if let item = statusItems.removeValue(forKey: name) { NSStatusBar.system.removeStatusItem(item) }
            itemModules[name] = nil
        }
        if sync.resetPositions {
            // 设置窗口是顺序的唯一来源：清掉 ⌘ 拖动记住的位置，按设置顺序重建
            for name in names {
                UserDefaults.standard.removeObject(forKey: "NSStatusItem Preferred Position \(name)")
            }
        }
        for name in sync.create {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = name
            item.isVisible = true
            item.button?.target = self
            item.button?.action = #selector(togglePopover(_:))
            statusItems[name] = item
        }

        for (plan, name) in zip(plans, names) {
            guard let item = statusItems[name], let button = item.button,
                  let menuItem = config.items.first(where: { $0.id == plan.itemID }) else { continue }
            let height = button.bounds.height
            if plan.blocks.count > 1 {
                let chip = CombinedChipView(frame: NSRect(x: 0, y: 0, width: plan.length, height: height))
                chip.dividers = plan.dividers
                button.addSubview(chip)
                chipViews.append(chip)
            }
            for frame in plan.blocks {
                guard let tray = blockViews[frame.blockID] else { continue }
                tray.frame = NSRect(x: frame.x, y: 0, width: frame.width, height: height)
                button.addSubview(tray)
                trayViews.append(tray)
            }
            item.length = max(plan.length, 1)
            itemModules[name] = MenuBarRender.modules(of: menuItem)
        }
        // 打开中的合并下拉随所属菜单栏项的模块增减；该项被移除或只剩单模块时收起
        if combinedPopover?.isShown == true {
            if let name = combinedItemName, let modules = itemModules[name], modules.count > 1 {
                combinedModel.card.setSections(modules)
            } else {
                combinedPopover?.performClose(nil)
            }
        }
    }

    @objc private func togglePopover(_ sender: NSButton) {
        // 单模块项：该模块的面板；多模块项：合并卡片（分区 = 项内模块，按块顺序）。项自己的下拉见 #48
        guard let name = statusItems.first(where: { $0.value.button === sender })?.key,
              let modules = itemModules[name], let module = modules.first else { return }
        if modules.count > 1 { toggleCombined(sender, item: name, sections: modules); return }
        let index: Int
        if let existing = popoverModules.firstIndex(of: module) { index = existing }
        else {
            let popover = NSPopover()
            popover.behavior = .transient
            popover.delegate = self
            // 首展前预排版取实际高度：contentSize 占位过高时窗口首展后按底边收缩，顶边悬空。
            let hosting = NSHostingController(rootView: PopoverRoot(module: module))
            popover.contentViewController = hosting
            popover.contentSize = hosting.view.fittingSize
            popovers.append(popover)
            popoverModules.append(module)
            index = popovers.count - 1
        }
        let popover = popovers[index]
        if popover.isShown { popover.performClose(nil) }
        else {
            // 以被点的状态项按钮为锚点，箭头指向该项
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            scheduler.setPopoverOpen(true)
        }
    }

    private func toggleCombined(_ sender: NSButton, item: String, sections: [AppSettings.Module]) {
        let popover = combinedPopover ?? {
            let popover = NSPopover()
            popover.behavior = .transient
            popover.delegate = self
            combinedModel.onChange = { [weak self] in self?.updateFlyout() }
            combinedPopover = popover
            return popover
        }()
        if popover.isShown {
            // 同一项再点 = 收起；点另一个多模块项 = 立即关掉旧的、在新项下打开
            if combinedItemName == item { popover.performClose(nil); return }
            popover.close()
        }
        combinedItemName = item
        // 每次打开子卡片收起；先按不滚动排版量自然高度，超出屏幕可见高度才改为分区滚动 + 固定高度
        combinedModel.card = CombinedCard(sections: sections)
        let natural = NSHostingController(rootView: CombinedPanel(model: combinedModel)).view.fittingSize.height
        let limit = CombinedCard.maxHeight(visibleScreenHeight: Double(sender.window?.screen?.visibleFrame.height ?? .greatestFiniteMagnitude))
        let hosting = NSHostingController(rootView: CombinedPanel(model: combinedModel, maxHeight: natural > limit ? limit : nil))
        hosting.sizingOptions = .preferredContentSize // 打开期间分区增减或内容变高时跟随
        popover.contentViewController = hosting
        popover.contentSize = hosting.view.fittingSize
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        scheduler.setPopoverOpen(true)
    }

    // 子卡片：无边框子窗口挂在合并下拉窗口上，顶边与展开分区顶边对齐（CombinedCard.flyoutFrame）
    private func updateFlyout() {
        let card = combinedModel.card
        guard let module = card.expanded, card.sections.contains(module),
              let popover = combinedPopover, popover.isShown,
              let view = popover.contentViewController?.view, let window = view.window else {
            closeFlyout()
            return
        }
        let panel = flyoutPanel ?? {
            let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.level = .popUpMenu
            panel.isReleasedWhenClosed = false
            flyoutPanel = panel
            return panel
        }()
        if flyoutModule != module || flyoutHosting == nil {
            let hosting = NSHostingController(rootView: PopoverRoot(module: module))
            // 内容随采样变高 / 变矮（「采样中…」→ 曲线、拨测目标增减）时按新尺寸重摆，顶边仍对齐分区顶
            hosting.sizingOptions = .preferredContentSize
            hosting.view.wantsLayer = true
            hosting.view.layer?.cornerRadius = PanelMetrics.cardCornerRadius
            hosting.view.layer?.masksToBounds = true
            panel.contentView = hosting.view
            flyoutHosting = hosting
            flyoutSizeObservation = hosting.observe(\.preferredContentSize, options: [.old, .new]) { [weak self] _, change in
                guard change.oldValue != change.newValue else { return }
                DispatchQueue.main.async { self?.updateFlyout() }
            }
            flyoutModule = module
        }
        let size = panel.contentView?.fittingSize ?? .zero
        let cardFrame = window.convertToScreen(view.convert(view.bounds, to: nil))
        let frame = CombinedCard.flyoutFrame(card: cardFrame, top: combinedModel.sectionTops[module] ?? 0, size: size,
                                             screen: window.screen?.visibleFrame)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if panel.parent == nil { window.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }

    private func closeFlyout() {
        guard let panel = flyoutPanel else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    // 点在子卡片里不算点到弹窗外，合并卡片不随之关闭
    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        guard let panel = flyoutPanel, panel.isVisible else { return true }
        return NSApp.currentEvent?.window !== panel
    }

    // 菜单栏 App 常不在前台（NSApp.activate 在 macOS 14+ 为协作式激活，可能被拒），transient 收不到其它 App 的
    // 点击与前台切换，弹窗关不掉；弹出期间全局监听鼠标按下 + 其它 App 激活来补「点外面 / 失焦即关」
    func popoverDidShow(_ notification: Notification) {
        guard let popover = notification.object as? NSPopover else { return }
        removeOutsideObservers()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            // 本 App 不在前台时点自己的状态项也会进全局监听；交给抬起时的 togglePopover 关，这里先关会让它再打开（先关后开）
            // 点在弹窗 / 子卡片里同理不算点到外面
            let location = NSEvent.mouseLocation
            let own = (self?.statusItems.values.compactMap { $0.button?.window } ?? [])
                + [popover.contentViewController?.view.window, self?.flyoutPanel].compactMap { $0 }
            if own.contains(where: { $0.isVisible && $0.frame.contains(location) }) { return }
            popover.close() // 不走 popoverShouldClose：其 currentEvent 可能是本进程旧事件
        }
        appActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.processIdentifier != ProcessInfo.processInfo.processIdentifier { popover.close() }
        }
    }

    private func removeOutsideObservers() {
        if let monitor = outsideClickMonitor { NSEvent.removeMonitor(monitor) }
        if let observer = appActivationObserver { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        outsideClickMonitor = nil
        appActivationObserver = nil
    }

    func popoverWillClose(_ notification: Notification) {
        removeOutsideObservers()
        if (notification.object as? NSPopover) === combinedPopover { closeFlyout() }
        scheduler.setPopoverOpen(false)
    }
}

// 档位提示状态源：订阅调度器档位变化通知（popover 开关 / 电源切换 / 倍率覆盖）。
final class TierMonitor: ObservableObject {
    @Published private(set) var hint = ""
    private var observer: NSObjectProtocol?

    init() {
        update()
        observer = NotificationCenter.default.addObserver(forName: .istatusTierChanged, object: nil, queue: .main) { [weak self] _ in
            self?.update()
        }
    }

    private func update() { hint = Shared.scheduler.tierHint }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
}

// 面板底行（稿 `.r.tier`）：左档位提示（快档 1s/10s / 常规 ×5 / 省电·电池 ×5 / 空闲 ×15/×30），右曲线窗口；
// 合并卡片（kebab）右侧换成 ⋮ 菜单。
struct PanelFooter: View {
    @StateObject private var monitor = TierMonitor()
    @AppStorage("popover.curveWindow") private var curveWindow = 60
    var kebab = false

    var body: some View {
        HStack {
            Text(monitor.hint)
            Spacer()
            if kebab { PanelKebab() } else { Text("曲线 \(curveWindowLabel(curveWindow))") }
        }
        .font(.system(size: PanelMetrics.headerFontSize).monospacedDigit())
        .foregroundStyle(Theme.secondary)
        .frame(minHeight: 20)
        .padding(.horizontal, PanelMetrics.blockPaddingHorizontal)
    }
}

// 区块头 ⋮ 菜单（稿 `kebabClick`）：曲线窗口 60 秒 / 5 分钟、设置、检查更新，替代原顶部分段控件与底部齿轮。
struct PanelKebab: View {
    @AppStorage("popover.curveWindow") private var curveWindow = 60

    var body: some View {
        Menu {
            Picker("曲线窗口", selection: $curveWindow) {
                Text("60 秒").tag(60)
                Text("5 分钟").tag(300)
            }
            .pickerStyle(.inline)
            Divider()
            Button("设置…（⌘,）") { SettingsWindowOpener.open() }
            #if canImport(Sparkle)
            if AppUpdater.isAvailable {
                Button("检查更新…") { AppUpdater.checkForUpdates() }
            }
            #endif
        } label: {
            Image(systemName: "ellipsis")
                .rotationEffect(.degrees(90))
                .foregroundStyle(Theme.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 18, height: 20)
        .help("更多")
        .accessibilityLabel("更多")
        .accessibilityIdentifier("panel.more")
    }
}

// 区块容器（稿 `.blk`）：圆角 8、0.5px 内描边、内边距 8 / 12。
struct PanelBlock<Content: View>: View {
    private let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PanelMetrics.blockCornerRadius)
        VStack(alignment: .leading, spacing: 4) { content }
            .padding(.vertical, PanelMetrics.blockPaddingVertical)
            .padding(.horizontal, PanelMetrics.blockPaddingHorizontal)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Theme.block))
            .overlay(shape.strokeBorder(Theme.line, lineWidth: PanelMetrics.blockStroke))
    }
}

// 区块头（稿 `.bh`）：[⋮] 标题 12px 加字距 … 右侧内容。
func blockHeader<Right: View>(_ title: String, kebab: Bool = false, @ViewBuilder right: () -> Right) -> some View {
    HStack(spacing: 6) {
        if kebab { PanelKebab().padding(.leading, -5) }
        Text(title)
            .font(.system(size: PanelMetrics.headerFontSize, weight: .medium))
            .tracking(PanelMetrics.headerTracking)
            .foregroundStyle(Theme.secondary)
        Spacer()
        right()
    }
    .frame(minHeight: 20)
}

func blockHeader(_ title: String, kebab: Bool = false) -> some View {
    blockHeader(title, kebab: kebab) { EmptyView() }
}

// 区块头大数字（稿 `.bh b`）：24 / 细体 / 字距 -.02em，颜色由调用方传阈值色。
func bigNumber(_ text: String, _ color: Color) -> some View {
    Text(text)
        .font(.system(size: PanelMetrics.bigNumberFontSize, weight: .light).monospacedDigit())
        .tracking(PanelMetrics.bigNumberTracking)
        .foregroundStyle(color)
}

// 正文行（稿 `.r`）：13px 标签 … 右对齐值。
func panelRow(_ label: String, _ value: String, valueColor: Color? = nil) -> some View {
    HStack {
        Text(label).foregroundStyle(Theme.text)
        Spacer()
        Text(value).foregroundStyle(valueColor ?? Theme.text)
    }
    .font(.system(size: PanelMetrics.rowFontSize).monospacedDigit())
}

// 每项一个 popover：卡片 300 宽、内边距 8，区块纵向间距 8，底行档位 + 曲线窗口。
struct PopoverRoot: View {
    @ObservedObject private var themeMgr = ThemeManager.shared
    let module: AppSettings.Module

    var body: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.blockSpacing) {
            ModulePanelRegistry.panel(for: module)
            PanelFooter()
        }
        .cardChrome(isLight: themeMgr.palette.isLight)
    }
}

extension View {
    // 卡片外壳：300 宽、内边距 8、主题底色；浅色面板外圈 18% 黑（q3：单独、合并都用）
    func cardChrome(isLight: Bool) -> some View {
        padding(PanelMetrics.cardPadding)
            .frame(width: PanelMetrics.cardWidth, alignment: .topLeading)
            .background(Theme.background)
            .overlay {
                if isLight {
                    RoundedRectangle(cornerRadius: PanelMetrics.cardCornerRadius)
                        .strokeBorder(Color.black.opacity(PanelMetrics.lightOutlineOpacity), lineWidth: PanelMetrics.blockStroke)
                }
            }
    }
}

// 合并下拉状态源：分区 / 展开状态在 IstatusCore.CombinedCard，展开变化时通知 AppDelegate 摆放子卡片。
final class CombinedCardModel: ObservableObject {
    @Published var card = CombinedCard() {
        didSet { if card.expanded != oldValue.expanded { onChange?() } }
    }
    // 各分区顶边距卡片顶（卡片坐标，随滚动更新）；子卡片顶边按此对齐，不触发重绘
    var sectionTops: [AppSettings.Module: Double] = [:]
    var onChange: (() -> Void)?
}

private struct SectionTopsKey: PreferenceKey {
    static var defaultValue: [AppSettings.Module: Double] = [:]
    static func reduce(value: inout [AppSettings.Module: Double], nextValue: () -> [AppSettings.Module: Double]) {
        value.merge(nextValue()) { $1 }
    }
}

// 合并下拉（R39c，iStat Combined 式）：单列分区，按合并页「下拉」顺序；每个分区 = 标题 + 主图 + 关键值，不用下钻即可读；
// 点分区标题在右侧展开该模块完整卡片。内容超出屏幕可见高度时（maxHeight 非 nil）分区区域滚动。底行档位 + ⋮。
struct CombinedPanel: View {
    private static let space = "combined.card"
    @ObservedObject private var themeMgr = ThemeManager.shared
    @ObservedObject var model: CombinedCardModel
    var maxHeight: Double? = nil
    @ObservedObject private var cpu = Shared.cpuStore
    @ObservedObject private var ram = Shared.ramStore
    @ObservedObject private var net = Shared.netStore
    @ObservedObject private var load = Shared.loadStore
    @ObservedObject private var disk = Shared.diskStore
    @ObservedObject private var gpu = Shared.gpuStore
    @ObservedObject private var probe = Shared.probeStore
    @ObservedObject private var book = ProbeTargetBook.shared
    @AppStorage("popover.curveWindow") private var curveWindow = 60

    var body: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.blockSpacing) {
            if maxHeight != nil {
                ScrollView { sections }
            } else {
                sections
            }
            PanelFooter(kebab: true)
        }
        .frame(height: maxHeight.map { CGFloat($0 - 2 * PanelMetrics.cardPadding) })
        .cardChrome(isLight: themeMgr.palette.isLight)
        .coordinateSpace(name: Self.space)
        .onPreferenceChange(SectionTopsKey.self) { tops in
            model.sectionTops = tops
            if model.card.expanded != nil { model.onChange?() } // 滚动后子卡片跟着分区走
        }
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.blockSpacing) {
            if model.card.sections.isEmpty {
                PanelBlock {
                    Text("合并下拉没有分区，在设置「合并」页添加。").foregroundStyle(Theme.secondary)
                }
            }
            ForEach(model.card.sections, id: \.self) { module in
                PanelBlock {
                    header(module)
                    summary(module)
                }
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: SectionTopsKey.self, value: [module: proxy.frame(in: .named(Self.space)).minY])
                })
            }
        }
    }

    // 分区标题（可点，› 提示可展开完整卡片）… 右侧主数值
    private func header(_ module: AppSettings.Module) -> some View {
        HStack(spacing: 6) {
            Button { model.card.toggle(module) } label: {
                HStack(spacing: 4) {
                    Text(module.displayName)
                        .font(.system(size: PanelMetrics.headerFontSize, weight: .medium))
                        .tracking(PanelMetrics.headerTracking)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(model.card.expanded == module ? 180 : 0))
                }
                .foregroundStyle(Theme.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("打开\(module.displayName)完整卡片")
            .accessibilityLabel(module.displayName)
            .accessibilityIdentifier("combined.section.\(module.rawValue)")
            Spacer()
            headline(module)
        }
        .frame(minHeight: 20)
    }

    @ViewBuilder
    private func headline(_ module: AppSettings.Module) -> some View {
        switch module {
        case .cpu:
            if let total = cpu.sample?.total { bigValue("\(Int(total.rounded()))", "%", usageTint(total).color) }
        case .ram:
            if let sample = ram.sample { bigValue(gb(sample.usage.used), " GB", usageTint(ramPercent(sample)).color) }
        case .gpu:
            if let utilization = gpu.metrics?.utilizationPercent { bigValue("\(Int(utilization.rounded()))", "%", usageTint(utilization).color) }
        case .load:
            if let sample = load.sample { bigValue(String(format: "%.2f", sample.averages.load1), nil, usageTint(sample.usagePercent).color) }
        case .disk:
            if let capacity = disk.capacity { bigValue(gb(capacity.usedBytes), " GB", usageTint(capacity.usagePercent).color) }
        case .probe:
            // 同菜单栏拨测块：任一失败 / 任一超时 / 最大延迟 / 无读数
            bigValue(TraySnapshots.snapshot(for: .probe).bottom.first?.text ?? "—")
        case .net:
            EmptyView()
        }
    }

    // 分区主图 + 关键值：曲线复用模块卡片的 CurveCanvas（矮版），两列速率复用 rateColumn
    @ViewBuilder
    private func summary(_ module: AppSettings.Module) -> some View {
        let window = TimeInterval(curveWindow)
        switch module {
        case .cpu:
            if let sample = cpu.sample {
                curve([cpu.series(window: window).map { ($0.date, $0.percent) }], [color(.cpu, fallback: Theme.accent)], domain: 0...100)
                panelRow("\(sample.cores.count) 个核心", "最高 \(Int((sample.cores.map(\.percent).max() ?? 0).rounded()))%")
            } else { sampling }
        case .ram:
            if let sample = ram.sample {
                usageBar(ramPercent(sample))
                panelRow("应用 · 联动 · 已压缩", "\(gb(sample.usage.application)) · \(gb(sample.usage.wired)) · \(gb(sample.usage.compressed)) GB")
            } else { sampling }
        case .gpu:
            if gpu.metrics?.utilizationPercent != nil {
                curve([gpu.series(window: window).map { ($0.date, $0.utilization) }], [color(.gpu, fallback: Theme.accent)], domain: 0...100)
                if let memory = gpu.metrics?.memoryBytes { panelRow("显存估算", String(format: "%.2f GB", MemoryUsage.gigabytes(memory))) }
            } else { sampling }
        case .load:
            if let sample = load.sample {
                curve([load.series(window: window).map { ($0.date, $0.load1) }], [color(.load, fallback: Theme.accent)])
                panelRow("1 · 5 · 15 分钟", String(format: "%.2f · %.2f · %.2f", sample.averages.load1, sample.averages.load5, sample.averages.load15))
            } else { sampling }
        case .net:
            if let rate = net.sample {
                let up = color(.net, fallback: Theme.accent), down = color(.net, fallback: Theme.down, secondary: true)
                HStack(alignment: .top, spacing: 0) {
                    rateColumn(networkRate(rate.upBytesPerSecond), up, "上行 ↑")
                    rateColumn(networkRate(rate.downBytesPerSecond), down, "下行 ↓")
                }
                let series = net.series(window: window)
                curve([series.map { ($0.date, $0.up) }, series.map { ($0.date, $0.down) }], [up, down])
            } else { sampling }
        case .disk:
            if let capacity = disk.capacity {
                usageBar(capacity.usagePercent)
                if let rate = disk.rate {
                    panelRow("读 · 写", String(format: "%.1f · %.1f MB/s", rate.readBytesPerSecond / 1_000_000, rate.writeBytesPerSecond / 1_000_000))
                }
            } else { sampling }
        case .probe:
            ForEach(book.targets) { target in
                HStack(spacing: 6) {
                    Circle().fill(probeColor(probe.results[target.id])).frame(width: 8, height: 8)
                    Text("\(target.proto.displayName) \(target.displayAddress)").lineLimit(1).truncationMode(.tail)
                    Spacer()
                    Text(probeText(probe.results[target.id])).foregroundStyle(probeColor(probe.results[target.id]))
                }
                .font(.system(size: PanelMetrics.rowFontSize).monospacedDigit())
                .foregroundStyle(Theme.text)
            }
            if book.targets.isEmpty {
                Text("无拨测目标，在设置（⌘,）中添加。").font(.system(size: PanelMetrics.headerFontSize)).foregroundStyle(Theme.secondary)
            }
        }
    }

    private var sampling: some View { Text("采样中…").foregroundStyle(Theme.secondary) }

    private func curve(_ series: [[(Date, Double)]], _ colors: [Color], domain: ClosedRange<Double>? = nil) -> some View {
        CurveCanvas(series: series, colors: colors, fillFirst: true, domain: domain, height: 44)
    }

    private func gb(_ bytes: UInt64) -> String { String(format: "%.1f", MemoryUsage.gigabytes(bytes)) }

    private func ramPercent(_ sample: RAMSample) -> Double {
        sample.totalBytes > 0 ? Double(sample.usage.used) / Double(sample.totalBytes) * 100 : 0
    }

    private func color(_ module: AppSettings.Module, fallback: Color, secondary: Bool = false) -> Color {
        moduleAccent(UserDefaults.standard.string(forKey: "module.color.\(module.rawValue)") ?? "", fallback: fallback, secondary: secondary)
    }

    private func probeColor(_ status: ProbeStatus?) -> Color {
        let palette = themeMgr.palette
        let hex: UInt32
        switch status {
        case .normal: hex = palette.green
        case .timeout: hex = palette.yellow
        case .failure: hex = palette.red
        case nil: hex = palette.gray
        }
        return Color(hexValue: hex)
    }

    private func probeText(_ status: ProbeStatus?) -> String {
        switch status {
        case .normal(let ms): return String(format: "%.0f ms", ms)
        case .timeout: return "超时"
        case .failure: return "失败"
        case nil: return "—"
        }
    }

    // 稿 `.crow .cv`：17 细体数值 + 12 次色单位
    private func bigValue(_ number: String, _ unit: String? = nil, _ color: Color? = nil) -> some View {
        (Text(number).foregroundColor(color ?? Theme.text)
            + Text(unit ?? "").font(.system(size: PanelMetrics.headerFontSize)).foregroundColor(Theme.secondary))
            .font(.system(size: 17, weight: .light).monospacedDigit())
            .tracking(-0.17)
            .lineLimit(1)
    }
}

// 用量进度条（磁盘容量、合并下拉内存 / 磁盘分区共用）：宽度按使用率填充，颜色按比例着色
func usageBar(_ percent: Double) -> some View {
    GeometryReader { geo in
        ZStack(alignment: .leading) {
            Capsule().fill(Theme.track)
            Capsule().fill(usageTint(percent).color).frame(width: geo.size.width * min(max(percent, 0), 100) / 100)
        }
    }
    .frame(height: 8)
}

// 拨测面板：各目标 名称（地址）/ 延迟 / 状态三色。
struct ProbePanel: View {
    @AppStorage("module.color.probe") private var colorKey = ""
    @ObservedObject private var themeMgr = ThemeManager.shared
    @ObservedObject var store: ProbeStore
    @ObservedObject private var book = ProbeTargetBook.shared

    var body: some View {
        PanelBlock {
            blockHeader("拨测", kebab: true) {
                Text("\(book.targets.count) 个目标")
                    .font(.system(size: PanelMetrics.headerFontSize))
                    .foregroundStyle(Theme.secondary)
            }
            ForEach(book.targets) { target in
                probeRow(target)
            }
            if book.targets.isEmpty {
                Text("无拨测目标，在设置（⌘,）中添加。")
                    .font(.system(size: PanelMetrics.headerFontSize))
                    .foregroundStyle(Theme.secondary)
            }
        }
    }

    private func probeRow(_ target: ProbeTarget) -> some View {
        let status = store.results[target.id]
        let rate = store.samples?.successRate(targetID: target.id)
        return HStack(spacing: 6) {
            Circle().fill(probeColor(status)).frame(width: 8, height: 8)
            Text("\(target.proto.displayName) \(target.displayAddress)")
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
            Text(probeText(status, rate: rate))
                .foregroundStyle(probeColor(status))
        }
        .font(.system(size: PanelMetrics.rowFontSize).monospacedDigit())
    }

    private func probeColor(_ status: ProbeStatus?) -> Color {
        let palette = themeMgr.palette
        if !colorKey.isEmpty { return moduleAccent(colorKey, fallback: Color(hexValue: palette.gray)) }
        switch status {
        case .normal: return Color(hexValue: palette.green)
        case .timeout: return Color(hexValue: palette.yellow)
        case .failure: return Color(hexValue: palette.red)
        case nil: return Color(hexValue: palette.gray)
        }
    }

    private func probeText(_ status: ProbeStatus?, rate: Double?) -> String {
        let base: String
        switch status {
        case .normal(let ms): base = String(format: "%.0f ms", ms)
        case .timeout: base = "超时"
        case .failure(let reason): base = "失败（\(reason)）"
        case nil: base = "—"
        }
        // 成功率：有样本才显示，无样本不加后缀
        guard let rate else { return base }
        return base + String(format: " · %.1f%%", rate * 100)
    }
}

// E/P 通过条形图下标标签区分（P/E），条形颜色统一走 usagePalette 比例着色。

extension UsagePalette {
    var color: Color { Color(red: red, green: green, blue: blue) }
}

// App 层主题色：跟随设置页主题（IstatusCore.ThemePalette），默认 One Dark 不变；
// ObservableObject 订阅默认库变化与系统外观变化，主题或深浅切换即时换面板色。
final class ThemeManager: ObservableObject {
    static let shared = ThemeManager()
    @Published private(set) var palette: ThemePalette
    private var observer: NSObjectProtocol?
    private var appearanceObservation: NSKeyValueObservation?

    private static var current: ThemePalette {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return AppSettings.shared.theme.panelPalette(darkAppearance: dark)
    }

    private init() {
        palette = Self.current
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.refresh() }
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { self?.refresh() }
        }
    }

    private func refresh() {
        let new = Self.current
        if new != palette { palette = new }
    }
}

// 比例着色：阈值设置页可配（默认 50/80 与现行为一致）；三档颜色跟当前主题色板。
func usageTint(_ percent: Double) -> UsagePalette {
    usagePalette(
        percent,
        medium: Double(AppSettings.shared.warningThreshold),
        high: Double(AppSettings.shared.criticalThreshold),
        palette: ThemeManager.shared.palette
    )
}

// 面板取色入口：读当前主题色板（面板默认 One Dark，选了固定主题随主题换）。
private enum Theme {
    static var accent: Color { Color(hexValue: ThemeManager.shared.palette.accent) }
    static var down: Color { Color(hexValue: ThemeManager.shared.palette.cyan) }
    static var write: Color { Color(hexValue: ThemeManager.shared.palette.green) }
    static var track: Color { Color(hexValue: ThemeManager.shared.palette.track) }
    static var background: Color { Color(hexValue: ThemeManager.shared.palette.background) }
    static var block: Color { Color(hexValue: ThemeManager.shared.palette.block) }
    // line 高字节是 alpha（稿 rgba 描边）
    static var line: Color {
        let hex = ThemeManager.shared.palette.line
        return Color(hexValue: hex).opacity(Double(hex >> 24) / 255)
    }
    static var text: Color { Color(hexValue: ThemeManager.shared.palette.text) }
    static var secondary: Color { Color(hexValue: ThemeManager.shared.palette.secondary) }
}

// 曲线窗口档位标签（60 秒 / 5 分钟），面板底部 caption 与切换控件共用。
func curveWindowLabel(_ window: Int) -> String {
    window == 60 ? "60 秒" : "5 分钟"
}

// 模块主色（module.color.*）取色入口：nil/非法回退主题色；secondary = 按面板底色明暗派生的次序列色。
func moduleAccent(_ key: String, fallback: Color, secondary: Bool = false) -> Color {
    guard key.count == 6, let hex = UInt32(key, radix: 16) else { return fallback }
    guard secondary else { return Color(hexValue: hex) }
    let onDark = ModuleColor.luminance(ThemeManager.shared.palette.background) < 0.5
    return Color(hexValue: ModuleColor.secondaryVariant(of: hex, onDark: onDark))
}

// 轻量曲线：Canvas 自绘折线 + 首序列填充（替代 SwiftUI Charts，省掉 Charts 框架常驻内存）。
// domain 缺省时 Y 轴从 0 到数据最大值。
struct CurveCanvas: View {
    let series: [[(Date, Double)]]
    let colors: [Color]
    var fillFirst = false
    var domain: ClosedRange<Double>? = nil
    var height: CGFloat = 90

    var body: some View {
        Canvas { context, size in
            let lines = series.filter { $0.count > 1 }
            guard !lines.isEmpty else { return }
            let dates = lines.flatMap { [$0[0].0, $0[$0.count - 1].0] }
            guard let minDate = dates.min(), let maxDate = dates.max(), maxDate > minDate else { return }
            let lo: Double
            let hi: Double
            if let domain {
                lo = domain.lowerBound
                hi = domain.upperBound
            } else {
                let values = lines.flatMap { $0.map(\.1) }
                let vmax = values.max() ?? 1
                lo = 0
                hi = vmax > 0 ? vmax : 1
            }
            func position(_ point: (Date, Double)) -> CGPoint {
                CGPoint(
                    x: size.width * point.0.timeIntervalSince(minDate) / maxDate.timeIntervalSince(minDate),
                    y: size.height * (1 - (point.1 - lo) / (hi - lo))
                )
            }
            for (i, line) in lines.enumerated() {
                let color = colors[min(i, colors.count - 1)]
                let points = line.map(position)
                var path = Path()
                path.move(to: points[0])
                points.dropFirst().forEach { path.addLine(to: $0) }
                if fillFirst && i == 0 {
                    var area = path
                    area.addLine(to: CGPoint(x: points[points.count - 1].x, y: size.height))
                    area.addLine(to: CGPoint(x: points[0].x, y: size.height))
                    area.closeSubpath()
                    context.fill(area, with: .color(color.opacity(0.15)))
                }
                context.stroke(path, with: .color(color), lineWidth: 1.5)
            }
        }
        .frame(height: height)
    }
}

struct CPUPanel: View {
    @ObservedObject private var themeMgr = ThemeManager.shared
    @AppStorage("module.color.cpu") private var colorKey = ""
    @ObservedObject var store: CPUStore
    @AppStorage("popover.curveWindow") private var curveWindow = 60

    var body: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.blockSpacing) {
            PanelBlock {
                blockHeader("CPU", kebab: true) {
                    if let sample = store.sample {
                        bigNumber("\(Int(sample.total.rounded()))%", usageTint(sample.total).color)
                    }
                }
                if store.sample != nil {
                    CurveCanvas(
                        series: [store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.percent) }],
                        colors: [moduleAccent(colorKey, fallback: Theme.accent)],
                        fillFirst: true,
                        domain: 0...100
                    )
                } else {
                    Text("采样中…").foregroundStyle(Theme.secondary)
                }
            }
            if let sample = store.sample {
                // 每核条形图：高度按占比填充，颜色按比例着色
                PanelBlock {
                    HStack(spacing: 2) {
                        ForEach(Array(sample.cores.enumerated()), id: \.offset) { index, core in
                            VStack(spacing: 1) {
                                ZStack(alignment: .bottom) {
                                    Capsule().fill(Theme.track)
                                    Capsule()
                                        .fill(usageTint(core.percent).color)
                                        .frame(height: max(2, 30 * core.percent / 100))
                                }
                                .frame(height: 30)
                                Text(coreLabel(index, core.kind))
                                    .font(.system(size: 7))
                                    .foregroundStyle(Theme.secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    panelRow("\(sample.cores.count) 个核心",
                             "最高 \(Int((sample.cores.map(\.percent).max() ?? 0).rounded()))%")
                }
            }
        }
    }

    private func coreLabel(_ index: Int, _ kind: CoreKind) -> String {
        switch kind {
        case .performance: return "P\(index)"
        case .efficiency: return "E\(index)"
        case .unknown: return "\(index)"
        }
    }
}

struct RAMPanel: View {
    @ObservedObject private var themeMgr = ThemeManager.shared
    @AppStorage("module.color.ram") private var colorKey = ""
    @ObservedObject var store: RAMStore
    @AppStorage("popover.curveWindow") private var curveWindow = 60

    var body: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.blockSpacing) {
            PanelBlock {
                blockHeader("内存", kebab: true) {
                    if let sample = store.sample {
                        bigNumber("\(gb(sample.usage.used)) GB", usageTint(ratio(sample)).color)
                    }
                }
                if store.sample == nil {
                    Text("采样中…").foregroundStyle(Theme.secondary)
                }
            }
            if let sample = store.sample {
                let total = MemoryUsage.gigabytes(sample.totalBytes)
                PanelBlock {
                    panelRow("应用内存", "\(gb(sample.usage.application)) GB")
                    panelRow("联动内存", "\(gb(sample.usage.wired)) GB")
                    panelRow("已压缩", "\(gb(sample.usage.compressed)) GB")
                    panelRow("总内存", "\(String(format: "%.0f", total)) GB")
                }
                PanelBlock {
                    blockHeader("历史")
                    CurveCanvas(
                        series: [store.series(window: TimeInterval(curveWindow)).map { ($0.date, MemoryUsage.gigabytes($0.usedBytes)) }],
                        colors: [moduleAccent(colorKey, fallback: Theme.accent)],
                        fillFirst: true,
                        domain: 0...total
                    )
                }
            }
        }
    }

    private func gb(_ bytes: UInt64) -> String {
        String(format: "%.1f", MemoryUsage.gigabytes(bytes))
    }

    // 比例 = 已使用 / 总内存
    private func ratio(_ sample: RAMSample) -> Double {
        MemoryUsage.gigabytes(sample.usage.used) / MemoryUsage.gigabytes(sample.totalBytes) * 100
    }
}

struct NetPanel: View {
    @ObservedObject private var themeMgr = ThemeManager.shared
    @AppStorage("module.color.net") private var colorKey = ""
    @ObservedObject var store: NetStore
    @AppStorage("popover.curveWindow") private var curveWindow = 60
    // 上行主色、下行亮度派生变体（无主色时：One Dark 蓝/青）
    private var upColor: Color { moduleAccent(colorKey, fallback: Theme.accent) }
    private var downColor: Color { moduleAccent(colorKey, fallback: Theme.down, secondary: true) }

    var body: some View {
        PanelBlock {
            blockHeader("网络", kebab: true)
            if let rate = store.sample {
                // 稿 `.two`：上行 / 下行两列大数字 + 图例
                HStack(alignment: .top, spacing: 0) {
                    rateColumn(networkRate(rate.upBytesPerSecond), upColor, "上行 ↑")
                    rateColumn(networkRate(rate.downBytesPerSecond), downColor, "下行 ↓")
                }
                CurveCanvas(
                    series: [
                        store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.up) },
                        store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.down) },
                    ],
                    colors: [upColor, downColor]
                )
            } else {
                Text("采样中…").foregroundStyle(Theme.secondary)
            }
        }
    }
}

// 两列速率（稿 `.two`，网络 / 磁盘共用）：22 细体数字居中 + 色点标签。
func rateColumn(_ value: String, _ color: Color, _ label: String) -> some View {
    VStack(spacing: 2) {
        Text(value)
            .font(.system(size: PanelMetrics.rateNumberFontSize, weight: .light).monospacedDigit())
            .foregroundStyle(Theme.text)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label)
                .font(.system(size: PanelMetrics.headerFontSize))
                .foregroundStyle(Theme.secondary)
        }
    }
    .frame(maxWidth: .infinity)
}

struct LoadPanel: View {
    @ObservedObject private var themeMgr = ThemeManager.shared
    @AppStorage("module.color.load") private var colorKey = ""
    @ObservedObject var store: LoadStore
    @AppStorage("popover.curveWindow") private var curveWindow = 60

    var body: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.blockSpacing) {
            PanelBlock {
                blockHeader("负载", kebab: true) {
                    if let sample = store.sample {
                        bigNumber(String(format: "%.2f", sample.averages.load1), usageTint(sample.usagePercent).color)
                    }
                }
                if store.sample != nil {
                    CurveCanvas(
                        series: [store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.load1) }],
                        colors: [moduleAccent(colorKey, fallback: Theme.accent)],
                        fillFirst: true
                    )
                } else {
                    Text("采样中…").foregroundStyle(Theme.secondary)
                }
            }
            if let sample = store.sample {
                let tint = usageTint(sample.usagePercent).color
                PanelBlock {
                    panelRow("1 分钟", String(format: "%.2f", sample.averages.load1), valueColor: tint)
                    panelRow("5 分钟", String(format: "%.2f", sample.averages.load5), valueColor: tint)
                    panelRow("15 分钟", String(format: "%.2f", sample.averages.load15), valueColor: tint)
                    panelRow("\(sample.cores) 核 · 比例", "\(Int(sample.usagePercent.rounded()))%", valueColor: tint)
                }
            }
        }
    }
}

struct DiskPanel: View {
    @ObservedObject private var themeMgr = ThemeManager.shared
    @AppStorage("module.color.disk") private var colorKey = ""
    @ObservedObject var store: DiskStore
    @AppStorage("popover.curveWindow") private var curveWindow = 60
    // 写入主色、读取亮度派生变体（无主色时：One Dark 绿/蓝）
    private var writeColor: Color { moduleAccent(colorKey, fallback: Theme.write) }
    private var readColor: Color { moduleAccent(colorKey, fallback: Theme.accent, secondary: true) }

    var body: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.blockSpacing) {
            PanelBlock {
                blockHeader("磁盘", kebab: true) {
                    if let capacity = store.capacity {
                        bigNumber("\(gb(capacity.usedBytes)) GB", usageTint(capacity.usagePercent).color)
                    }
                }
                if let capacity = store.capacity {
                    let percent = capacity.usagePercent
                    usageBar(percent)
                    Text("已用 \(String(format: "%.0f", percent))% · 可用 \(gb(capacity.availableBytes)) GB / 总 \(String(format: "%.0f", MemoryUsage.gigabytes(capacity.totalBytes))) GB")
                        .font(.system(size: PanelMetrics.headerFontSize))
                        .foregroundStyle(Theme.secondary)
                } else {
                    Text("采样中…").foregroundStyle(Theme.secondary)
                }
            }
            if store.capacity != nil, let rate = store.rate {
                PanelBlock {
                    // 十进制 MB/s
                    HStack(alignment: .top, spacing: 0) {
                        rateColumn(String(format: "%.1f MB/s", rate.readBytesPerSecond / 1_000_000), readColor, "读取")
                        rateColumn(String(format: "%.1f MB/s", rate.writeBytesPerSecond / 1_000_000), writeColor, "写入")
                    }
                    if !store.history.isEmpty {
                        CurveCanvas(
                            series: [
                                store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.write) },
                                store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.read) },
                            ],
                            colors: [writeColor, readColor]
                        )
                    }
                }
            }
        }
    }

    private func gb(_ bytes: UInt64) -> String {
        String(format: "%.1f", MemoryUsage.gigabytes(bytes))
    }
}

struct GPUPanel: View {
    @ObservedObject private var themeMgr = ThemeManager.shared
    @AppStorage("module.color.gpu") private var colorKey = ""
    @ObservedObject var store: GPUStore
    @AppStorage("popover.curveWindow") private var curveWindow = 60

    var body: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.blockSpacing) {
            PanelBlock {
                blockHeader("GPU", kebab: true) {
                    if let utilization = store.metrics?.utilizationPercent {
                        bigNumber("\(Int(utilization.rounded()))%", usageTint(utilization).color)
                    }
                }
                if store.metrics?.utilizationPercent != nil {
                    CurveCanvas(
                        series: [store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.utilization) }],
                        colors: [moduleAccent(colorKey, fallback: Theme.accent)],
                        fillFirst: true,
                        domain: 0...100
                    )
                } else {
                    Text("采样中…").foregroundStyle(Theme.secondary)
                }
            }
            if let memory = store.metrics?.memoryBytes {
                PanelBlock {
                    panelRow("显存估算", String(format: "%.2f GB", MemoryUsage.gigabytes(memory)))
                    Text("Apple Silicon GPU 占用系统内存近似值")
                        .font(.system(size: PanelMetrics.headerFontSize))
                        .foregroundStyle(Theme.secondary)
                }
            }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
