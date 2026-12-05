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
import Brightness
import KeepAwake

// 菜单栏壳：按 menubar.config 每个菜单栏项一个 NSStatusItem（MenuBarRender），点任一项弹该项下拉
// （分区 = 该项 dropdown，按存储顺序）；统一调度器驱动读数。

// popover 面板注册表：顺序须与 AppSettings.Module.allCases 一致（按下标取）；
// 菜单栏内容取 menubar.config，与本表顺序无关。
struct ModulePanelRegistry {
    static let panels: [AnyView] = [
        AnyView(CPUPanel(store: Shared.cpuStore)),
        AnyView(RAMPanel(store: Shared.ramStore)),
        AnyView(NetPanel(store: Shared.netStore)),
        AnyView(LoadPanel(store: Shared.loadStore)),
        AnyView(DiskPanel(store: Shared.diskStore)),
        AnyView(GPUPanel(store: Shared.gpuStore)),
        AnyView(ProbePanel(store: Shared.probeStore)),
        AnyView(EmptyView()), // 时间没有完整卡片，下拉分区标题不展开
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
    @MainActor static let brightnessStore = BrightnessStore()
    @MainActor static let brightnessKeys = BrightnessKeys(store: brightnessStore)
    @MainActor static let keepAwakeStore = KeepAwakeStore()
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let scheduler = Shared.scheduler
    // 状态项按自动保存名索引：每个菜单栏项一项（MenuBarRender.autosaveName）
    private var statusItems: [String: NSStatusItem] = [:]
    private var itemIDs: [String: UUID] = [:] // 状态项 -> 菜单栏项 id（下拉内容按 id 从 menubar.config 取）
    private var appliedOrder: [String]? // 上次刷新时状态项（自动保存名）顺序
    private var combinedItemName: String? // 下拉当前所属的状态项
    // 悬浮 3 秒自动弹下拉：tracking area 标记 + hover 计时状态
    private static let hoverItemKey = "istatus.hoverItem"
    private var hoverTimer: Timer?
    private var hoverItemName: String?
    // 每个菜单栏项点开同一个下拉（单列分区 = 该项 dropdown），点分区标题在右侧子窗口展开所属模块完整卡片
    private var combinedPopover: NSPopover?
    private let combinedModel = CombinedCardModel()
    private var flyoutPanel: NSPanel?
    private var flyoutModule: AppSettings.Module?
    private var flyoutHosting: NSHostingController<PopoverRoot>?
    private var flyoutSizeObservation: NSKeyValueObservation?
    private var outsideClickMonitor: Any?
    private var appActivationObserver: NSObjectProtocol?
    private var activationClosedAt = Date.distantPast
    private var trayTimer: DispatchSourceTimer?
    private var trayInterval = 0
    private var clock: DispatchSourceTimer?
    // 有当前时间块时每秒（对齐整秒）只重算时间块
    private var clockTimer: DispatchSourceTimer?
    private var sampledModules: [AppSettings.Module]?
    private var settingsObserver: NSObjectProtocol?
    private var tierObserver: NSObjectProtocol?
    private var powerStateObserver: NSObjectProtocol?
    private var mountObserver: NSObjectProtocol?
    private var powerSourceRef: CFRunLoopSource?
    private let netPathMonitor = NWPathMonitor()
    // 各展示块的托盘视图（TrayItemView）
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
        L10n.sync(AppSettings.shared.language)
        Shared.keepAwakeStore.restore()
        Shared.brightnessKeys.start()
        applySettings()

        setupTrayTimer()
        NSLog("istatus: status items created (\(AppSettings.shared.menuBarConfig.items.count) menu bar items)")

        // 设置变更（开关/格式/倍率）即时生效
        settingsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // 增删状态项时 AppKit 清 / 写自动保存位置会同步发回本通知；进行中重入 applySettings
            // 会再次增删状态项，形成自持循环（r209：双块项 + 设置窗口主线程 100% 卡死，见 sample）
            guard let self, !self.isRefreshing else { return }
            L10n.sync(AppSettings.shared.language)
            self.applySettings()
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

    func applicationDidBecomeActive(_ notification: Notification) {
        Shared.brightnessKeys.start()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        Shared.brightnessKeys.refreshDisplays()
    }

    func applicationWillTerminate(_ notification: Notification) {
        Shared.brightnessKeys.stop()
        Shared.brightnessStore.restoreSoftwareDim()
        Shared.keepAwakeStore.releaseForTermination()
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
        case .net: scheduler.register(.network, key: "net") { Shared.netStore.update() }
        case .load: scheduler.register(.capacity, key: "load") { Shared.loadStore.update() }
        case .disk:
            scheduler.register(.throughput, key: "disk") { Shared.diskStore.updateIO() }
            scheduler.register(.capacity, key: "disk") { Shared.diskStore.updateCapacity() }
        case .gpu: scheduler.register(.throughput, key: "gpu") { Shared.gpuStore.update() }
        case .clock: break // 时间不采样，由 clockTimer 每秒刷新时间块
        case .probe: break // 拨测自驱动（每目标单发计时器，ProbeStore.onChange 触发 refreshMenuBar）
        }
    }

    private func applySettings() {
        let settings = AppSettings.shared
        scheduler.networkInterval = settings.networkInterval
        scheduler.setRateOverride(settings.rateOverride)
        scheduler.setSamplingIntervals(
            normal: settings.normalInterval,
            idleAC: settings.idleACInterval,
            idleBattery: settings.idleBatteryInterval,
            idleThreshold: TimeInterval(settings.idleThreshold)
        )
        if settings.trayInterval != trayInterval { setupTrayTimer() }

        Shared.probeStore.reload(targets: settings.menuBarConfig.probeTargets) // 拨测目标 = 拨测展示块与拨测下拉条目自带目标
        // 只采任一展示块或下拉条目用到的模块
        let sampled = settings.menuBarConfig.sampledModules
        if sampled != sampledModules {
            sampledModules = sampled
            for module in AppSettings.Module.allCases { scheduler.unregister(key: module.rawValue) }
            for module in sampled { registerModuleHandler(module) }
        }
        refreshMenuBar(force: true)
        updateClockTimer(settings.menuBarConfig)
    }

    private func updateClockTimer(_ config: MenuBarConfig) {
        let needed = config.items.contains { $0.blocks.contains { $0.metric == .clockTime } }
        guard needed != (clockTimer != nil) else { return }
        clockTimer?.cancel()
        clockTimer = nil
        guard needed else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        let fraction = Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1)
        timer.schedule(wallDeadline: .now() + (1 - fraction) + 0.02, repeating: 1, leeway: .milliseconds(20))
        timer.setEventHandler { [weak self] in self?.refreshMenuBar(clockOnly: true) }
        clockTimer = timer
        timer.resume()
    }

    private var isRefreshing = false

    // clockOnly：只重算时间块读数，其它块沿用上次模型（保持各自刷新节拍）
    private func refreshMenuBar(force: Bool = false, clockOnly: Bool = false) {
        // 增删状态项会写 UserDefaults（位置记忆），通知回调可能重入
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        // 菜单栏只按 menubar.config 渲染（#47）：每个菜单栏项一个状态项，展示块按配置顺序排开
        let config = AppSettings.shared.menuBarConfig
        // 读数按块取：拨测块各读自己的目标（#49）
        let models = Dictionary(uniqueKeysWithValues: config.items.flatMap(\.blocks).map { block in
            (block.id, clockOnly && block.metric != .clockTime ? lastModels[block.id]
                ?? MenuBarRender.model(for: block, reading: MetricReadings.reading(for: block))
                : MenuBarRender.model(for: block, reading: MetricReadings.reading(for: block)))
        })
        if !force, models == lastModels, config == displayedConfig { return }
        lastModels = models
        displayedConfig = config
        trayViews.forEach { $0.removeFromSuperview() }
        trayViews.removeAll()
        var blockViews: [UUID: TrayItemView] = [:]
        var widths: [UUID: CGFloat] = [:]
        for item in config.items {
            for (index, block) in item.blocks.enumerated() {
                guard let model = models[block.id] else { continue }
                let tray = TrayItemView(frame: .zero)
                (tray.leadingPad, tray.trailingPad) = MenuBarRender.padding(index: index, count: item.blocks.count)
                tray.moduleAccent = model.colorHex.map { NSColor(hex: $0) }
                tray.fontSize = model.fontSize
                tray.lines = model.lines
                tray.alignment = model.alignment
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
            if hoverItemName == name { cancelHover() }
            if let item = statusItems.removeValue(forKey: name) {
                if let button = item.button {
                    for area in button.trackingAreas where area.userInfo?[Self.hoverItemKey] != nil {
                        button.removeTrackingArea(area)
                    }
                }
                NSStatusBar.system.removeStatusItem(item)
            }
            itemIDs[name] = nil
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
            item.button?.addTrackingArea(NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: [Self.hoverItemKey: name]
            ))
            statusItems[name] = item
        }

        for (plan, name) in zip(plans, names) {
            guard let item = statusItems[name], let button = item.button else { continue }
            let height = button.bounds.height
            for frame in plan.blocks {
                guard let tray = blockViews[frame.blockID] else { continue }
                tray.frame = NSRect(x: frame.x, y: 0, width: frame.width, height: height)
                button.addSubview(tray)
                trayViews.append(tray)
            }
            item.length = max(plan.length, 1)
            itemIDs[name] = plan.itemID
        }
        // 打开中的下拉随所属菜单栏项的 dropdown 增减 / 换序（menubar.config 变更即生效）；该项被移除时收起
        if combinedPopover?.isShown == true {
            if let name = combinedItemName, let id = itemIDs[name], let menuItem = config.items.first(where: { $0.id == id }) {
                combinedModel.card.setEntries(menuItem.dropdown)
            } else {
                combinedPopover?.performClose(nil)
            }
        }
    }

    // 任一菜单栏项（单 / 多模块不再区分）：弹出该项自己的下拉，分区 = 该项 dropdown，按存储顺序（#48）
    @objc private func togglePopover(_ sender: NSButton) {
        cancelHover()
        guard let name = statusItems.first(where: { $0.value.button === sender })?.key, let id = itemIDs[name],
              let menuItem = AppSettings.shared.menuBarConfig.items.first(where: { $0.id == id }) else { return }
        toggleCombined(sender, item: name, menuItem: menuItem)
    }

    private func toggleCombined(_ sender: NSButton, item: String, menuItem: MenuBarItem) {
        let popover = combinedPopover ?? {
            let popover = NSPopover()
            popover.behavior = .transient
            popover.delegate = self
            combinedModel.onChange = { [weak self] in self?.updateFlyout() }
            combinedPopover = popover
            return popover
        }()
        // 点状态项的同一刻有别的 App 被激活（UI 测试实测：激活监听关闭比本次 toggle 早约 65ms），弹窗已被上面的激活监听关掉；
        // 这次点击就是「收起」，不再打开（否则先关后开）
        if !popover.isShown, combinedItemName == item, Date().timeIntervalSince(activationClosedAt) < 0.3 { return }
        if popover.isShown {
            // 同一项再点 = 收起；点另一个菜单栏项 = 立即关掉旧的、在新项下打开
            if combinedItemName == item { popover.performClose(nil); return }
            popover.close()
        }
        combinedItemName = item
        // 每次打开子卡片收起；先按不滚动排版量自然高度，超出屏幕可见高度才改为分区滚动 + 固定高度
        combinedModel.itemID = menuItem.id
        combinedModel.card = CombinedCard(entries: menuItem.dropdown)
        let natural = NSHostingController(rootView: CombinedPanel(model: combinedModel)).view.fittingSize.height
        let limit = CombinedCard.maxHeight(visibleScreenHeight: Double(sender.window?.screen?.visibleFrame.height ?? .greatestFiniteMagnitude))
        let hosting = NSHostingController(rootView: CombinedPanel(model: combinedModel, maxHeight: natural > limit ? limit : nil))
        hosting.sizingOptions = .preferredContentSize // 打开期间分区增减或内容变高时跟随
        popover.contentViewController = hosting
        popover.contentSize = hosting.view.fittingSize
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        cancelHover() // 该项已弹出：悬浮计时作废，不重复弹
        scheduler.setPopoverOpen(true)
    }

    // 悬浮 3 秒自动弹下拉：moveIn 启计时、moveOut 作废；触发走既有 toggleCombined（不激活 app）
    @objc func mouseEntered(with event: NSEvent) {
        guard let name = event.trackingArea?.userInfo?[Self.hoverItemKey] as? String else { return }
        guard combinedPopover?.isShown != true || combinedItemName != name else { return } // 该项已弹不重复弹
        hoverItemName = name
        hoverTimer?.invalidate()
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            self?.showPopoverAfterHover()
        }
    }

    @objc func mouseExited(with event: NSEvent) {
        guard let name = event.trackingArea?.userInfo?[Self.hoverItemKey] as? String,
              hoverItemName == name else { return }
        cancelHover()
    }

    private func showPopoverAfterHover() {
        hoverTimer = nil
        guard let name = hoverItemName,
              combinedPopover?.isShown != true || combinedItemName != name,
              let button = statusItems[name]?.button, let window = button.window else { return }
        let location = button.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        guard button.visibleRect.contains(location) else { cancelHover(); return }
        togglePopover(button)
    }

    private func cancelHover() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        hoverItemName = nil
    }

    // 子卡片：无边框子窗口挂在合并下拉窗口上，顶边与展开分区顶边对齐（CombinedCard.flyoutFrame）
    private func updateFlyout() {
        let card = combinedModel.card
        guard let entry = card.expandedEntry,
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
        guard let module = entry.section.module else { return }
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
        let frame = CombinedCard.flyoutFrame(card: cardFrame, top: combinedModel.sectionTops[entry.id] ?? 0, size: size,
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
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            self?.activationClosedAt = Date()
            popover.close()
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
            if kebab { PanelKebab() } else {
                Text(L10n.str("曲线 %1$@", curveWindowLabel(curveWindow)))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.secondary.opacity(0.12), in: Capsule())
            }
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
            Picker(L10n.str("曲线窗口"), selection: $curveWindow) {
                Text(L10n.str("60 秒")).tag(60)
                Text(L10n.str("5 分钟")).tag(300)
            }
            .pickerStyle(.inline)
            Divider()
            Button(L10n.str("设置…（⌘,）")) { SettingsWindowOpener.open() }
            #if canImport(Sparkle)
            if AppUpdater.isAvailable {
                Button(L10n.str("检查更新…")) { AppUpdater.checkForUpdates() }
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
        .help(L10n.str("更多"))
        .accessibilityLabel(L10n.str("更多"))
        .accessibilityIdentifier("panel.more")
    }
}

// 区块容器（R62 D2 稿）：圆角 10、块底色、无描边、内边距 8 / 12。
struct PanelBlock<Content: View>: View {
    private let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) { content }
            .padding(.vertical, PanelMetrics.blockPaddingVertical)
            .padding(.horizontal, PanelMetrics.blockPaddingHorizontal)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: PanelMetrics.blockCornerRadius)
                    .fill(Theme.block.opacity(0.76))
                    .overlay {
                        RoundedRectangle(cornerRadius: PanelMetrics.blockCornerRadius)
                            .strokeBorder(Theme.line, lineWidth: PanelMetrics.blockStroke)
                    }
            }
    }
}

// 区块头（稿 `.bh`）：[⋮] 标题 12px 加字距 … 右侧内容。
func blockHeader<Right: View>(_ title: String, kebab: Bool = false, @ViewBuilder right: () -> Right) -> some View {
    HStack(spacing: 6) {
        Text(title)
            .font(.system(size: PanelMetrics.headerFontSize, weight: .medium))
            .tracking(PanelMetrics.headerTracking)
            .foregroundStyle(Theme.secondary)
        Spacer()
        right()
        if kebab { PanelKebab() }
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
        Text(label).foregroundStyle(Theme.text).lineLimit(1).help(label)
        Spacer(minLength: 2)
        Text(value).foregroundStyle(valueColor ?? Theme.text).lineLimit(1).help(value)
    }
    .font(.system(size: PanelMetrics.rowFontSize).monospacedDigit())
}

func panelEmptyState(_ title: String, detail: String) -> some View {
    VStack(spacing: 6) {
        Text(title).font(.system(size: PanelMetrics.rowFontSize, weight: .medium)).foregroundStyle(Theme.text)
        Text(detail).font(.system(size: PanelMetrics.headerFontSize)).foregroundStyle(Theme.secondary)
        Button(L10n.str("打开设置")) { SettingsWindowOpener.open() }
            .buttonStyle(.borderless)
            .font(.system(size: PanelMetrics.headerFontSize, weight: .medium))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Theme.secondary.opacity(0.12), in: Capsule())
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 8)
}

// 每项一个 popover：区块纵向排列，底行显示档位和曲线窗口。
struct PopoverRoot: View {
    @ObservedObject private var themeMgr = ThemeManager.shared
    let module: AppSettings.Module

    var body: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.blockSpacing) {
            ModulePanelRegistry.panel(for: module)
            PanelFooter()
        }
        .cardChrome(isLight: themeMgr.palette.isLight)
        // 语义色（.primary / .secondary）随主题深浅，不随系统（固定浅色主题 + 深色系统时白字不可读）
        .environment(\.colorScheme, themeMgr.palette.isLight ? .light : .dark)
    }
}

// 系统 popover 材质（R62：全部主题的面板都用它，不再用主题底色）；材质深浅随主题（用户拍板：主题纳入面板容器）
struct PopoverMaterial: NSViewRepresentable {
    let dark: Bool

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    }
}

extension AppSettings.Module {
    // R62 D2：下拉块头「字形 + 名称」用的 SF Symbol，同 Metric.symbol 的取法
    var symbol: String {
        switch self {
        case .cpu: return "cpu"
        case .ram: return "memorychip"
        case .gpu: return "square.stack.3d.up"
        case .disk: return "internaldrive"
        case .net: return "network"
        case .load: return "chart.bar"
        case .probe: return "dot.radiowaves.left.and.right"
        case .clock: return "clock"
        }
    }
}

extension View {
    // 卡片外壳：300 宽、内边距 8、系统 popover 材质（R62）；浅色面板外圈 18% 黑（q3：单独、合并都用）
    // solid: 设置窗口预览用实色底（popover 材质在普通窗口透出桌面，与设计稿平色不一致）；色值取材质平色实测（深 #2E3137 / 浅 #EFEFEF）
    func cardChrome(isLight: Bool, solid: Bool = false) -> some View {
        padding(PanelMetrics.cardPadding)
            .frame(width: CombinedPanel.width, alignment: .topLeading)
            .background {
                if solid {
                    // 实色容器：主题条底（卡片色向正文混 8%），比内部 PanelBlock 的卡片色浅一档
                    RoundedRectangle(cornerRadius: PanelMetrics.cardCornerRadius)
                        .fill(Palette.wash)
                } else {
                    PopoverMaterial(dark: !isLight)
                }
            }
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
    var itemID: UUID?
    @Published var card = CombinedCard() {
        didSet { if card.expanded != oldValue.expanded { onChange?() } }
    }
    // 各条目顶边距卡片顶（卡片坐标，随滚动更新）；子卡片顶边按此对齐，不触发重绘
    var sectionTops: [UUID: Double] = [:]
    var onChange: (() -> Void)?
}

private struct SectionTopsKey: PreferenceKey {
    static var defaultValue: [UUID: Double] = [:]
    static func reduce(value: inout [UUID: Double], nextValue: () -> [UUID: Double]) {
        value.merge(nextValue()) { $1 }
    }
}

// 菜单栏项下拉（R39c iStat Combined 式，#48 起分区 = 该项 dropdown，按存储顺序）：每个分区 = 标题 + 主图 + 关键值，不用下钻即可读；
// 点分区标题在右侧展开所属模块完整卡片。内容超出屏幕可见高度时（maxHeight 非 nil）分区区域滚动。底行档位 + ⋮。
struct CombinedPanel: View {
    private static let space = "combined.card"
    static let width: CGFloat = 380
    static func entryWidth(_ row: [DropdownEntry]) -> CGFloat {
        let content = width - 2 * PanelMetrics.cardPadding
        return row.count == 2 || row.first?.columns == 1 ? (content - PanelMetrics.blockSpacing) / 2 : content
    }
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
    @AppStorage("popover.curveWindow") private var curveWindow = 60
    @State private var editingProbe: UUID?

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
        .environment(\.colorScheme, themeMgr.palette.isLight ? .light : .dark)
        .coordinateSpace(name: Self.space)
        .onPreferenceChange(SectionTopsKey.self) { tops in
            model.sectionTops = tops
            if model.card.expanded != nil { model.onChange?() } // 滚动后子卡片跟着分区走
        }
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.blockSpacing) {
            if model.card.entries.isEmpty {
                // 空 dropdown 仍弹出下拉：点击有反馈，底行 ⋮（设置 / 退出）照常可用
                PanelBlock {
                    panelEmptyState(L10n.str("此菜单栏项的下拉没有内容"), detail: L10n.str("在设置中添加下拉内容。"))
                }
            }
            // R62 D2 两列网格：相邻半宽条目并排一行，落单半宽 / 整宽条目占满一行（CombinedCard.rows）
            ForEach(Array(model.card.rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: PanelMetrics.blockSpacing) {
                    ForEach(row) { entry in
                        entryBlock(entry)
                        .frame(width: Self.entryWidth(row), alignment: .leading)
                        .clipped()
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: SectionTopsKey.self, value: [entry.id: proxy.frame(in: .named(Self.space)).minY])
                        })
                    }
                }
            }
        }
    }

    @ViewBuilder
    func entryBlock(_ entry: DropdownEntry, preview: Bool = false) -> some View {
        if let module = entry.section.module {
            PanelBlock {
                header(entry, module: module)
                if entry.section == .first(of: module) { headline(module, entry: entry) }
                summary(entry)
            }
        } else {
            PanelBlock {
                switch entry.section {
                case .brightness: BrightnessCard(preview: preview, showKeepAwake: entry.showKeepAwake ?? true)
                case .keepAwake: KeepAwakeCard(preview: preview)
                default: EmptyView()
                }
            }
        }
    }

    // 分区标题（可点，› 提示可展开所属模块完整卡片）… 右侧主数值（只在该模块的首个分区，如「CPU 概览」）
    private func header(_ entry: DropdownEntry, module: AppSettings.Module) -> some View {
        let section = entry.section
        return HStack(spacing: 6) {
            // 时间没有完整卡片：标题不展开、不带 ›
            Button { if module != .clock { model.card.toggle(entry.id) } } label: {
                HStack(spacing: 4) {
                    // R62 D2：块头 = 字形 + 名称
                    Image(systemName: module.symbol)
                        .font(.system(size: 10, weight: .medium))
                    Text(section.title)
                        .font(.system(size: PanelMetrics.headerFontSize, weight: .medium))
                        .tracking(PanelMetrics.headerTracking)
                    if module != .clock {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees(model.card.expanded == entry.id ? 180 : 0))
                    }
                }
                .foregroundStyle(Theme.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.str("打开%1$@完整卡片", module.displayName))
            .accessibilityLabel(section.title)
            .accessibilityIdentifier("combined.section.\(section.rawValue)")
            Spacer(minLength: 2)
            if section == .probeList {
                Menu {
                    Button(L10n.str("配置目标…")) { editingProbe = entry.id }
                    Button(L10n.str("立即拨测")) { probe.probeImmediately(targets: entry.probeTargets) }
                        .disabled(entry.probeTargets.isEmpty)
                } label: { Image(systemName: "ellipsis").rotationEffect(.degrees(90)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(L10n.str("拨测操作")).accessibilityLabel(L10n.str("拨测操作"))
                .popover(isPresented: Binding(get: { editingProbe == entry.id }, set: { if !$0 { editingProbe = nil } })) {
                    probeEditor(entry.id)
                }
            } else if entry.form.needsHistory && !section.forms.isEmpty {
                Menu {
                    Picker(L10n.str("曲线窗口"), selection: Binding(
                        get: { entry.curveWindow ?? 0 },
                        set: { value in updateEntry(entry.id) { $0.curveWindow = value == 0 ? nil : value } }
                    )) {
                        Text(L10n.str("跟随全局（%1$@）", curveWindowLabel(curveWindow))).tag(0)
                        Text(L10n.str("60 秒")).tag(60)
                        Text(L10n.str("5 分钟")).tag(300)
                    }
                } label: { Image(systemName: "ellipsis").rotationEffect(.degrees(90)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(L10n.str("曲线窗口")).accessibilityLabel(L10n.str("曲线窗口"))
            }
        }
        .frame(minHeight: 20)
    }

    private func updateEntry(_ id: UUID, _ change: (inout DropdownEntry) -> Void) {
        guard let itemID = model.itemID else { return }
        var config = AppSettings.shared.menuBarConfig
        config.updateEntry(id: id, in: itemID, change)
        guard let entries = config.items.first(where: { $0.id == itemID })?.dropdown else { return }
        model.card.setEntries(entries)
        AppSettings.shared.menuBarConfig = config
    }

    @ViewBuilder
    private func probeEditor(_ id: UUID) -> some View {
        if let entry = model.card.entries.first(where: { $0.id == id }) {
            EntryEditor(entry: entry, update: { change in updateEntry(id, change) }, remove: {
                guard let itemID = model.itemID else { return }
                var config = AppSettings.shared.menuBarConfig
                config.removeEntry(id: id, from: itemID)
                if let entries = config.items.first(where: { $0.id == itemID })?.dropdown {
                    model.card.setEntries(entries)
                }
                AppSettings.shared.menuBarConfig = config
                editingProbe = nil
            })
        }
    }

    @ViewBuilder
    private func headline(_ module: AppSettings.Module, entry: DropdownEntry) -> some View {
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
            if let capacity = capacity(entry) { bigValue(gb(capacity.usedBytes), " GB", usageTint(capacity.usagePercent).color) }
        case .net, .probe, .clock:
            EmptyView() // 拨测分区逐目标列出延迟，不另给汇总
        }
    }

    // 分区主图 + 关键值：曲线复用模块卡片的 CurveCanvas（矮版），两列速率复用 rateColumn，每核复用 coreBars
    @ViewBuilder
    private func summary(_ entry: DropdownEntry) -> some View {
        let window = TimeInterval(entry.curveWindow ?? curveWindow)
        switch entry.section {
        case .cpuOverview:
            if let total = cpu.sample?.total {
                EntryGraphic(form: entry.form, series: [cpu.series(window: window).map { ($0.date, $0.percent) }], domain: 0...100, percent: total)
                if entry.form == .text { panelRow(L10n.str("使用率"), "\(Int(total.rounded()))%", valueColor: usageTint(total).color) }
            } else { sampling }
        case .cpuCores:
            if let sample = cpu.sample {
                if entry.coreStyle == .numbers { coreNumbers(sample) } else { coreBars(sample) }
            } else { sampling }
        case .cpuProcesses, .memProcesses:
            // shortcut: 还没有进程排行数据源，分区只占位；接上数据源时换成排行
            Text(L10n.str("暂无数据")).font(.system(size: PanelMetrics.headerFontSize)).foregroundStyle(Theme.secondary)
        case .netInterfaces:
            interfaceRows
        case .memOverview:
            if let sample = ram.sample {
                let total = Double(max(sample.totalBytes, 1))
                EntryGraphic(form: entry.form, series: [ram.series(window: window).map { ($0.date, Double($0.usedBytes) / total * 100) }],
                             domain: 0...100, percent: ramPercent(sample))
                panelRow(L10n.str("应用 · 联动 · 已压缩"), "\(gb(sample.usage.application)) · \(gb(sample.usage.wired)) · \(gb(sample.usage.compressed)) GB")
            } else { sampling }
        case .gpuOverview:
            if let utilization = gpu.metrics?.utilizationPercent {
                EntryGraphic(form: entry.form, series: [gpu.series(window: window).map { ($0.date, $0.utilization) }], domain: 0...100, percent: utilization)
                if entry.form == .text { panelRow(L10n.str("使用率"), "\(Int(utilization.rounded()))%", valueColor: usageTint(utilization).color) }
                if let memory = gpu.metrics?.memoryBytes { panelRow(L10n.str("显存估算"), String(format: "%.2f GB", MemoryUsage.gigabytes(memory))) }
            } else { sampling }
        case .loadAverage:
            if let sample = load.sample {
                EntryGraphic(form: entry.form, series: [load.series(window: window).map { ($0.date, $0.load1) }])
                panelRow(L10n.str("1 · 5 · 15 分钟"), String(format: "%.2f · %.2f · %.2f", sample.averages.load1, sample.averages.load5, sample.averages.load15))
            } else { sampling }
        case .netRate:
            if let rate = entry.interface.map({ net.interfaceSamples[$0] }) ?? net.sample {
                let up = netTint(rate, up: true), down = netTint(rate, up: false)
                if let name = entry.interface { panelRow(L10n.str("接口"), name) }
                if entry.interface == nil { interfaceRows } // 汇总条目带接口明细；单接口条目不重复
                // 曲线形式图例同线型：上行虚线、下行实线
                let line = entry.form == .sparkline
                HStack(alignment: .top, spacing: 0) {
                    rateColumn(networkRate(rate.upBytesPerSecond), up, L10n.str("上行 ↑"), valueColor: up, legend: line ? .dashed : .dot)
                    rateColumn(networkRate(rate.downBytesPerSecond), down, L10n.str("下行 ↓"), valueColor: down, legend: line ? .solid : .dot)
                }
                if entry.form == .stacked {
                    // 堆积柱：按网卡堆叠，每网卡上下行同色不同深浅，网卡间色相区分
                    EntryGraphic(form: entry.form, interfaces: stackedInterfaces(window: window, selected: entry.interface), window: window)
                } else {
                    let series = net.series(window: window, interface: entry.interface)
                    EntryGraphic(form: entry.form, series: [series.map { ($0.date, $0.up) }, series.map { ($0.date, $0.down) }], colors: [up, down])
                }
            } else { sampling }
        case .diskSpace:
            if let capacity = capacity(entry) {
                if let volume = entry.volume { panelRow(L10n.str("卷"), volume) }
                EntryGraphic(form: entry.form, percent: capacity.usagePercent)
                panelRow(L10n.str("已用 %1$@%%", String(format: "%.0f", capacity.usagePercent)), L10n.str("可用 %1$@ GB", gb(capacity.availableBytes)))
            } else { sampling }
        case .diskIO:
            if let rate = disk.rate {
                EntryGraphic(form: entry.form, series: [disk.series(window: window).map { ($0.date, $0.read + $0.write) }])
                panelRow(L10n.str("读 · 写"), String(format: "%.1f · %.1f MB/s", rate.readBytesPerSecond / 1_000_000, rate.writeBytesPerSecond / 1_000_000))
            } else { sampling }
        case .probeList:
            ForEach(Array(entry.probeTargets.enumerated()), id: \.offset) { _, target in
                let status = probeStatus(target)
                HStack(spacing: 6) {
                    Circle().fill(probeColor(status)).frame(width: 8, height: 8)
                    Text("\(target.proto.displayName) \(target.displayAddress)")
                        .lineLimit(1).truncationMode(.tail)
                        .help(target.displayAddress)
                        .accessibilityLabel("\(target.proto.displayName) \(target.displayAddress)")
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(probeText(status)).foregroundStyle(probeColor(status))
                        if let rate = probe.samples?.successRate(targetID: target.id) {
                            Text(String(format: "%.1f%%", rate * 100))
                                .font(.system(size: PanelMetrics.headerFontSize))
                                .foregroundStyle(Theme.secondary)
                        }
                    }
                }
                .font(.system(size: PanelMetrics.rowFontSize).monospacedDigit())
                .foregroundStyle(Theme.text)
            }
            if entry.probeTargets.isEmpty {
                panelEmptyState(L10n.str("没有拨测目标"), detail: L10n.str("在设置中添加目标，查看连接状态。"))
            }
        case .clockTime:
            ClockEntryRow(entry: entry)
        case .brightness, .keepAwake:
            EmptyView()
        }
    }

    // 根卷读采样值；其它卷按需现读（随磁盘采样重绘刷新）
    private func capacity(_ entry: DropdownEntry) -> DiskCapacity? {
        entry.volume.map { DiskCapacity.of(volume: $0) } ?? disk.capacity
    }

    private func probeStatus(_ target: ProbeTarget) -> ProbeStatus? {
        probe.status(for: target)
    }

    private var sampling: some View { Text(L10n.str("采样中…")).foregroundStyle(Theme.secondary) }

    // R62：网络接口明细——每个活动接口一行（名称 … 右对齐上下行速率，完整单位）；最多 3 行，按上下行合计降序
    private var interfaceRows: some View {
        let busiest = NetRate.busiest(net.interfaceSamples)
        return ForEach(busiest.indices, id: \.self) { i in
            panelRow(busiest[i].name,
                     "↑ \(networkRate(busiest[i].rate.upBytesPerSecond)) · ↓ \(networkRate(busiest[i].rate.downBytesPerSecond))",
                     valueColor: netTint(busiest[i].rate, up: true))
        }
    }

    /// 堆积柱数据：窗口内每网卡的上行 / 下行序列；指定接口只取该接口，汇总条目取全部有历史的接口（名字排序保证颜色稳定）。
    private func stackedInterfaces(window: TimeInterval, selected: String?)
        -> [(name: String, up: [(Date, Double)], down: [(Date, Double)])] {
        let cutoff = Date().addingTimeInterval(-window)
        let names = selected.map { [$0] } ?? net.interfaceHistory.keys.sorted()
        return names.compactMap { name in
            guard let points = net.interfaceHistory[name]?.filter({ $0.date >= cutoff }), !points.isEmpty else { return nil }
            return (name, points.map { ($0.date, $0.up) }, points.map { ($0.date, $0.down) })
        }
    }

    private func gb(_ bytes: UInt64) -> String { String(format: "%.1f", MemoryUsage.gigabytes(bytes)) }

    private func ramPercent(_ sample: RAMSample) -> Double {
        sample.totalBytes > 0 ? Double(sample.usage.used) / Double(sample.totalBytes) * 100 : 0
    }

    private func probeColor(_ status: ProbeStatus?) -> Color { levelTint(probeLevel(status)) }

    private func probeText(_ status: ProbeStatus?) -> String {
        switch status {
        case .normal(let ms): return String(format: "%.0f ms", ms)
        case .timeout: return L10n.str("超时")
        case .failure: return L10n.str("失败")
        case nil: return "—"
        }
    }

    // 稿 `.crow .cv`：17 细体数值 + 12 次色单位
    private func bigValue(_ number: String, _ unit: String? = nil, _ color: Color? = nil) -> some View {
        (Text(number).foregroundColor(color ?? Theme.text)
            + Text(unit ?? "").font(.system(size: PanelMetrics.headerFontSize)).foregroundColor(Theme.secondary))
            .font(.system(size: 24, weight: .light).monospacedDigit())
            .tracking(-0.24)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

// 下拉「时间」条目：文案（国家旗帜 + 国名 / 城市名，空则不显示）… 右侧时间，每秒刷新。菜单栏下拉与设置页预览共用。
struct ClockEntryRow: View {
    let entry: DropdownEntry

    var body: some View {
        TimelineView(.periodic(from: .clockEpoch, by: 1)) { context in
            HStack {
                // nil 文案 = 跟随默认（旗帜 + 国名 / 城市名，随语言实时变化）；空串 = 不显示
                let label = entry.label ?? (entry.clock?.autoLabel() ?? "")
                if !label.isEmpty {
                    Text(label)
                        .font(.system(size: PanelMetrics.rowFontSize))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(label)
                        .accessibilityLabel(label)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Spacer(minLength: 0)
                }
                Text((entry.clock ?? ClockSettings()).text(at: context.date))
                    .font(.system(size: 17, weight: .light).monospacedDigit())
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .help((entry.clock ?? ClockSettings()).text(at: context.date))
                    .layoutPriority(1)
                    .accessibilityIdentifier("entry.clock.text")
            }
        }
    }
}

extension Date {
    // 时间刷新节拍起点：固定整秒，视图重绘时节拍不变（.now 每次重绘都换起点）
    static let clockEpoch = Date(timeIntervalSinceReferenceDate: 0)
}

// 下拉条目主图（R56）：按条目形式画曲线 / 面积图 / 柱状图 / 进度条 / 环形，文字形式不画图。
// 菜单栏下拉与设置页下拉预览共用（预览 = 实际）；colors 为空用主题强调色，柱状图与曲线同 domain 上限归一。
// 两条序列 = 上下行（上行在前）：柱状图 / 面积图以中线上下镜像，曲线同一坐标轴（上行虚线），
// 进度条两根半高细条、环形同心双环（外环下行），刻度共用两者窗内较大值（MenuBarRender.mirrored）。
struct EntryGraphic: View {
    let form: BlockForm
    var series: [[(Date, Double)]] = []
    var colors: [Color] = []
    var domain: ClosedRange<Double>? = nil
    var percent: Double? = nil
    /// 堆积柱（网络下拉）用：每网卡的上行 / 下行时间序列
    var interfaces: [(name: String, up: [(Date, Double)], down: [(Date, Double)])] = []
    var window: TimeInterval = 60

    var body: some View {
        if form != .text, form != .icon {
            content
                .accessibilityElement()
                .accessibilityLabel(form.title)
                .accessibilityIdentifier("entry.graphic.\(form.rawValue)")
        }
    }

    @ViewBuilder private var content: some View {
        let colors = self.colors.isEmpty ? [Theme.accent] : self.colors
        let dual = series.count == 2
        let mirrored = dual ? MenuBarRender.mirrored(up: series[0].map(\.1), down: series[1].map(\.1), count: .max) : (up: [], down: [])
        switch form {
        case .area where dual:
            MirroredCanvas(up: mirrored.0, down: mirrored.1, colors: colors, columns: false)
        case .sparkline, .area:
            CurveCanvas(series: series, colors: colors, fillFirst: form == .area, dashedFirst: dual, domain: domain, height: 44)
        case .column where dual:
            MirroredCanvas(up: mirrored.0, down: mirrored.1, colors: colors, columns: true)
        case .column:
            ColumnCanvas(series: series.map { $0.map(\.1) }, colors: colors, ceiling: domain?.upperBound, height: 44)
        case .stacked:
            StackedColumnsCanvas(interfaces: interfaces, window: window)
        case .bar where dual:
            VStack(spacing: 2) {
                fractionBar(mirrored.0.last ?? 0, colors[0])
                fractionBar(mirrored.1.last ?? 0, colors[min(1, colors.count - 1)])
            }
        case .bar:
            usageBar(percent ?? 0)
        case .ring where dual:
            DualRing(up: mirrored.0.last ?? 0, down: mirrored.1.last ?? 0, colors: (colors[0], colors[min(1, colors.count - 1)]))
        case .ring:
            UsageRing(percent: percent ?? 0)
        case .text, .icon:
            EmptyView()
        }
    }
}

// 半高细条（上下行进度条）：高 4（单根进度条 8 的一半），按占比填充
private func fractionBar(_ fraction: Double, _ color: Color) -> some View {
    GeometryReader { geo in
        ZStack(alignment: .leading) {
            Capsule().fill(Theme.track)
            Capsule().fill(color).frame(width: geo.size.width * min(max(fraction, 0), 1))
        }
    }
    .frame(height: 4)
}

// 上下行镜像图：中线以上上行（向上长）、以下下行（向下长），占比已按共同刻度归一（MenuBarRender.mirrored）；
// 柱状图每个样本一根柱（最多 60 根，新的在右），面积图折线 + 15% 填充到中线。
struct MirroredCanvas: View {
    let up: [Double]
    let down: [Double]
    let colors: [Color]
    let columns: Bool

    var body: some View {
        Canvas { context, size in
            let mid = size.height / 2
            let upColor = colors[0], downColor = colors[min(1, colors.count - 1)]
            if columns {
                let slots = 60
                let slot = size.width / CGFloat(slots)
                let n = min(slots, up.count)
                for i in 0..<n {
                    let x = size.width - CGFloat(n - i) * slot
                    let (u, d) = (up[up.count - n + i], down[down.count - n + i])
                    let w = max(1, slot - 1.5)
                    let hu = max(0.5, CGFloat(u) * mid), hd = max(0.5, CGFloat(d) * mid)
                    context.fill(Path(CGRect(x: x, y: mid - hu, width: w, height: hu)), with: .color(upColor))
                    context.fill(Path(CGRect(x: x, y: mid, width: w, height: hd)), with: .color(downColor))
                }
                return
            }
            guard up.count > 1 else { return }
            let step = size.width / CGFloat(up.count - 1)
            for (values, color, sign) in [(up, upColor, CGFloat(-1)), (down, downColor, CGFloat(1))] {
                let points = values.enumerated().map { CGPoint(x: CGFloat($0.offset) * step, y: mid + sign * CGFloat($0.element) * mid) }
                var line = Path()
                line.addLines(points)
                var area = line
                area.addLine(to: CGPoint(x: points[points.count - 1].x, y: mid))
                area.addLine(to: CGPoint(x: points[0].x, y: mid))
                area.closeSubpath()
                context.fill(area, with: .color(color.opacity(0.15)))
                context.stroke(line, with: .color(color), lineWidth: 1.5)
            }
        }
        .frame(height: 44)
    }
}

// 上下行环形：同心双环，外环下行、内环上行，自顶部顺时针按占比（共同刻度）填充
struct DualRing: View {
    let up: Double
    let down: Double
    let colors: (Color, Color)

    var body: some View {
        HStack {
            ZStack {
                ring(down, colors.1).frame(width: 44, height: 44)
                ring(up, colors.0).frame(width: 30, height: 30)
            }
            .frame(width: 44, height: 44)
            Spacer(minLength: 0)
        }
    }

    private func ring(_ fraction: Double, _ color: Color) -> some View {
        ZStack {
            Circle().stroke(Theme.track, lineWidth: 5)
            Circle().trim(from: 0, to: min(max(fraction, 0), 1))
                .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

// 柱状图：每个样本一根柱（最多 60 根，新的在右），多序列同列堆叠；几何同菜单栏（MenuBarRender.columns）。
// shortcut: 窗口样本多于 60 时只画最近 60 个；要整窗可先按 CurveSeries 降采样再画。
struct ColumnCanvas: View {
    let series: [[Double]]
    let colors: [Color]
    var ceiling: Double? = nil
    var height: CGFloat = 44

    var body: some View {
        Canvas { context, size in
            let slots = 60
            let slot = size.width / CGFloat(slots)
            let columns = MenuBarRender.columns(series, count: slots, ceiling: ceiling)
            for (i, column) in columns.enumerated() {
                let x = size.width - CGFloat(columns.count - i) * slot
                var y = size.height
                for (j, fraction) in column.enumerated() {
                    let h = max(1, CGFloat(fraction) * size.height)
                    y -= h
                    context.fill(Path(CGRect(x: x, y: y, width: max(1, slot - 1.5), height: h)),
                                 with: .color(colors[min(j, colors.count - 1)]))
                }
            }
        }
        .frame(height: height)
    }
}

// 堆积柱状图（网络下拉）：每个时间槽一根柱，段 = 网卡；上半自中线上行、下半下行，中线即分割线。
// 同一网卡上下行同色不同深浅（实色 = 上行、半透明 = 下行），网卡间色相区分，避免把不同来源误读成同一色。
// shortcut: 时间槽内多样本只取最后一个（同 ColumnCanvas 取尾样本）；窗口样本对齐精度受采样间隔限制。
struct StackedColumnsCanvas: View {
    let interfaces: [(name: String, up: [(Date, Double)], down: [(Date, Double)])]
    let window: TimeInterval
    var height: CGFloat = 44

    /// 网卡色板（色相互异的固定 8 色）；颜色按接口名的稳定哈希分配，进程重启不变。
    private static let palette: [Color] = [0x61afef, 0x98c379, 0xe5c07b, 0xc678dd, 0x56b6c2, 0xe06c75, 0xd19a66, 0x61d345].map { Color(hexValue: $0) }
    static func color(for name: String) -> Color {
        var hash: UInt64 = 5381
        for byte in name.utf8 { hash = hash &* 33 &+ UInt64(byte) }
        return palette[Int(hash % UInt64(palette.count))]
    }

    var body: some View {
        Canvas { context, size in
            let mid = size.height / 2
            // 中线：上 / 下行的分割线
            context.fill(Path(CGRect(x: 0, y: mid - 0.5, width: size.width, height: 1)), with: .color(Theme.secondary))
            guard !interfaces.isEmpty, window > 0 else { return }
            let slots = 60
            let slotDuration = window / TimeInterval(slots)
            let now = Date()
            // 按时间槽桶化（槽内取最后一个样本），返回每槽各网卡的值（nil = 该槽无样本）
            func bucket(_ points: [(Date, Double)]) -> [Double?] {
                var slots_: [Double?] = .init(repeating: nil, count: slots)
                for (date, value) in points {
                    let age = max(0, now.timeIntervalSince(date))
                    let index = slots - 1 - min(Int(age / slotDuration), slots - 1)
                    slots_[index] = value  // 样本按时间升序，后写覆盖 = 槽内最新
                }
                return slots_
            }
            let ups = interfaces.map { bucket($0.up) }
            let downs = interfaces.map { bucket($0.down) }
            // 上下行共用一个刻度（窗口内槽合计较大者），保证两半可比
            let totals = (0..<slots).map { s in max(ups.compactMap { $0[s] }.reduce(0, +), downs.compactMap { $0[s] }.reduce(0, +)) }
            let scale = totals.max() ?? 0
            guard scale > 0 else { return }
            let slot = size.width / CGFloat(slots)
            for s in 0..<slots {
                let x = size.width - CGFloat(slots - s) * slot
                let w = max(1, slot - 1.5)
                var upY = mid
                var downY = mid
                for i in 0..<interfaces.count {
                    let color = Self.color(for: interfaces[i].name)
                    if let v = ups[i][s] {
                        let h = max(0.5, CGFloat(v / scale) * mid)
                        upY -= h
                        context.fill(Path(CGRect(x: x, y: upY, width: w, height: h)), with: .color(color))
                    }
                    if let v = downs[i][s] {
                        let h = max(0.5, CGFloat(v / scale) * mid)
                        context.fill(Path(CGRect(x: x, y: downY, width: w, height: h)), with: .color(color.opacity(0.5)))
                        downY += h
                    }
                }
            }
        }
        .frame(height: height)
    }
}

// 环形：按百分比自顶部顺时针填充，中间百分比读数；颜色按用量档（同进度条）。
struct UsageRing: View {
    let percent: Double

    var body: some View {
        let clamped = min(max(percent, 0), 100)
        HStack {
            ZStack {
                Circle().stroke(Theme.track, lineWidth: 6)
                Circle().trim(from: 0, to: clamped / 100)
                    .stroke(usageTint(percent).color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int(percent.rounded()))%")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.text)
            }
            .frame(width: 44, height: 44)
            Spacer(minLength: 0)
        }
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
    @ObservedObject private var themeMgr = ThemeManager.shared
    @ObservedObject var store: ProbeStore

    // 列出全部拨测展示块的目标（去重后，即正在探测的集合，#49）
    var body: some View {
        PanelBlock {
            blockHeader(L10n.str("拨测")) {
                Text(L10n.str("%1$lld 个目标", store.targets.count))
                    .font(.system(size: PanelMetrics.headerFontSize))
                    .foregroundStyle(Theme.secondary)
                Menu {
                    Button(L10n.str("在设置中配置目标…")) { SettingsWindowOpener.open() }
                    Button(L10n.str("立即拨测")) { store.probeImmediately(targets: store.targets) }
                        .disabled(store.targets.isEmpty)
                } label: { Image(systemName: "ellipsis").rotationEffect(.degrees(90)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(L10n.str("拨测操作")).accessibilityLabel(L10n.str("拨测操作"))
            }
            ForEach(store.targets) { target in
                probeRow(target)
            }
            if store.targets.isEmpty {
                panelEmptyState(L10n.str("没有拨测目标"), detail: L10n.str("在设置中添加拨测展示块。"))
            }
        }
    }

    private func probeRow(_ target: ProbeTarget) -> some View {
        let status = store.status(for: target)
        let rate = store.samples?.successRate(targetID: target.id)
        return HStack(spacing: 6) {
            Circle().fill(probeColor(status)).frame(width: 8, height: 8)
            Text("\(target.proto.displayName) \(target.displayAddress)")
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(target.displayAddress)
                .accessibilityLabel("\(target.proto.displayName) \(target.displayAddress)")
            Spacer()
            Text(probeText(status, rate: rate))
                .foregroundStyle(probeColor(status))
        }
        .font(.system(size: PanelMetrics.rowFontSize).monospacedDigit())
    }

    private func probeColor(_ status: ProbeStatus?) -> Color { levelTint(probeLevel(status)) }

    private func probeText(_ status: ProbeStatus?, rate: Double?) -> String {
        let base: String
        switch status {
        case .normal(let ms): base = String(format: "%.0f ms", ms)
        case .timeout: base = L10n.str("超时")
        case .failure(let reason): base = L10n.str("失败（%1$@）", reason)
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
        if new != palette {
            palette = new
            SettingsWindowOpener.syncAppearance()
        }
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

// 负载档着色（规则同菜单栏 TrayTint，面板不用块色）：低绿、中黄、高红取当前主题色板；无档为主题灰。
func levelTint(_ level: UsageLevel?) -> Color {
    let palette = ThemeManager.shared.palette
    return Color(hexValue: level?.hex(in: palette) ?? palette.gray)
}

// 网速按方向阈值判档着色（设置页可配）；方向由「上行 ↑ / 下行 ↓」标签区分。
func netTint(_ rate: NetRate, up: Bool) -> Color {
    let thresholds = AppSettings.shared.levelThresholds
    return levelTint(up ? thresholds.upload(rate.upBytesPerSecond) : thresholds.download(rate.downBytesPerSecond))
}

// 面板取色入口：读当前主题色板（面板默认 One Dark，选了固定主题随主题换）。
private enum Theme {
    static var accent: Color { Color(hexValue: ThemeManager.shared.palette.accent) }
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
    window == 60 ? L10n.str("60 秒") : L10n.str("5 分钟")
}

// 轻量曲线：Canvas 自绘折线 + 首序列填充（替代 SwiftUI Charts，省掉 Charts 框架常驻内存）。
// domain 缺省时 Y 轴从 0 到数据最大值。
struct CurveCanvas: View {
    let series: [[(Date, Double)]]
    let colors: [Color]
    var fillFirst = false
    // 首序列画虚线（上下行曲线的上行）
    var dashedFirst = false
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
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.5, dash: dashedFirst && i == 0 ? [3, 2] : []))
            }
        }
        .frame(height: height)
    }
}

struct CPUPanel: View {
    @ObservedObject private var themeMgr = ThemeManager.shared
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
                        colors: [Theme.accent],
                        fillFirst: true,
                        domain: 0...100
                    )
                    if let sample = store.sample {
                        Divider().overlay(Theme.line)
                        blockHeader(L10n.str("每核使用率"))
                        coreBars(sample)
                    }
                } else {
                    Text(L10n.str("采样中…")).foregroundStyle(Theme.secondary)
                }
            }
        }
    }
}

// 每核条形图 + 核心数 / 最高占用行（CPU 卡片与下拉「CPU 每核」分区共用）：高度按占比填充，颜色按比例着色
@ViewBuilder
func coreBars(_ sample: CPUSample) -> some View {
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
    panelRow(L10n.str("%1$lld 个核心", sample.cores.count),
             L10n.str("最高 %1$lld%%", Int((sample.cores.map(\.percent).max() ?? 0).rounded())))
}

// 下拉「CPU 每核」条目的数字样式：每核一格「核名 占用%」，按占比着色
func coreNumbers(_ sample: CPUSample) -> some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), alignment: .leading, spacing: 2) {
        ForEach(Array(sample.cores.enumerated()), id: \.offset) { index, core in
            HStack(spacing: 3) {
                Text(coreLabel(index, core.kind)).foregroundStyle(Theme.secondary)
                Text("\(Int(core.percent.rounded()))%").foregroundStyle(usageTint(core.percent).color)
            }
            .font(.system(size: PanelMetrics.headerFontSize).monospacedDigit())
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

struct RAMPanel: View {
    @ObservedObject private var themeMgr = ThemeManager.shared
    @ObservedObject var store: RAMStore
    @AppStorage("popover.curveWindow") private var curveWindow = 60

    var body: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.blockSpacing) {
            PanelBlock {
                blockHeader(L10n.str("内存"), kebab: true) {
                    if let sample = store.sample {
                        bigNumber("\(gb(sample.usage.used)) GB", usageTint(ratio(sample)).color)
                    }
                }
                if let sample = store.sample {
                    let total = MemoryUsage.gigabytes(sample.totalBytes)
                    HStack(spacing: 12) {
                        UsageRing(percent: ratio(sample)).frame(width: 44)
                        VStack(alignment: .leading, spacing: 4) {
                            panelRow(L10n.str("应用内存"), "\(gb(sample.usage.application)) GB")
                            panelRow(L10n.str("联动内存"), "\(gb(sample.usage.wired)) GB")
                            panelRow(L10n.str("已压缩"), "\(gb(sample.usage.compressed)) GB")
                            panelRow(L10n.str("总内存"), "\(String(format: "%.0f", total)) GB")
                        }
                    }
                    blockHeader(L10n.str("历史"))
                    CurveCanvas(
                        series: [store.series(window: TimeInterval(curveWindow)).map { ($0.date, MemoryUsage.gigabytes($0.usedBytes)) }],
                        colors: [Theme.accent],
                        fillFirst: true,
                        domain: 0...max(total, 1)
                    )
                } else {
                    Text(L10n.str("采样中…")).foregroundStyle(Theme.secondary)
                }
            }
        }
    }

    private func gb(_ bytes: UInt64) -> String {
        String(format: "%.1f", MemoryUsage.gigabytes(bytes))
    }

    // 比例 = 已使用 / 总内存
    private func ratio(_ sample: RAMSample) -> Double {
        sample.totalBytes > 0 ? Double(sample.usage.used) / Double(sample.totalBytes) * 100 : 0
    }
}

struct NetPanel: View {
    @ObservedObject private var themeMgr = ThemeManager.shared
    @ObservedObject var store: NetStore
    @AppStorage("popover.curveWindow") private var curveWindow = 60
    var body: some View {
        PanelBlock {
            blockHeader(L10n.str("网络"), kebab: true)
            if let rate = store.sample {
                // 稿 `.two`：上行 / 下行两列大数字 + 图例；颜色按各自方向的网速阈值判档
                let upColor = netTint(rate, up: true), downColor = netTint(rate, up: false)
                HStack(alignment: .top, spacing: 0) {
                    rateColumn(networkRate(rate.upBytesPerSecond), upColor, L10n.str("上行 ↑"), valueColor: upColor)
                    rateColumn(networkRate(rate.downBytesPerSecond), downColor, L10n.str("下行 ↓"), valueColor: downColor)
                }
                CurveCanvas(
                    series: [
                        store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.up) },
                        store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.down) },
                    ],
                    colors: [upColor, downColor]
                )
            } else {
                Text(L10n.str("采样中…")).foregroundStyle(Theme.secondary)
            }
        }
    }
}

// 两列速率图例：色点，或与曲线同线型的短线（实线 / 虚线）
enum RateLegend { case dot, solid, dashed }

// 两列速率（稿 `.two`，网络 / 磁盘共用）：22 细体数字居中 + 色点标签；valueColor 缺省为正文色。
func rateColumn(_ value: String, _ color: Color, _ label: String, valueColor: Color? = nil, legend: RateLegend = .dot) -> some View {
    VStack(spacing: 2) {
        Text(value)
            .font(.system(size: PanelMetrics.rateNumberFontSize, weight: .light).monospacedDigit())
            .foregroundStyle(valueColor ?? Theme.text)
            .lineLimit(1)
            // 半宽卡（单列条目）里两列速率各约 80pt：22px 数字需缩到一半才放得下
            .minimumScaleFactor(0.5)
        HStack(spacing: 5) {
            if legend == .dot {
                Circle().fill(color).frame(width: 8, height: 8)
            } else {
                Path { $0.move(to: CGPoint(x: 0, y: 1)); $0.addLine(to: CGPoint(x: 12, y: 1)) }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.5, dash: legend == .dashed ? [3, 2] : []))
                    .frame(width: 12, height: 2)
            }
            Text(label)
                .font(.system(size: PanelMetrics.headerFontSize))
                .foregroundStyle(Theme.secondary)
        }
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 6)
    .background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
    .padding(.horizontal, 2)
}

struct LoadPanel: View {
    @ObservedObject private var themeMgr = ThemeManager.shared
    @ObservedObject var store: LoadStore
    @AppStorage("popover.curveWindow") private var curveWindow = 60

    var body: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.blockSpacing) {
            PanelBlock {
                blockHeader(L10n.str("负载"), kebab: true) {
                    if let sample = store.sample {
                        bigNumber(String(format: "%.2f", sample.averages.load1), usageTint(sample.usagePercent).color)
                    }
                }
                if let sample = store.sample {
                    let tint = usageTint(sample.usagePercent).color
                    HStack(spacing: 4) {
                        rateColumn(String(format: "%.2f", sample.averages.load1), tint, L10n.str("1 分钟"))
                        rateColumn(String(format: "%.2f", sample.averages.load5), tint, L10n.str("5 分钟"))
                        rateColumn(String(format: "%.2f", sample.averages.load15), tint, L10n.str("15 分钟"))
                    }
                    panelRow(L10n.str("%1$lld 核 · 比例", sample.cores), "\(Int(sample.usagePercent.rounded()))%", valueColor: tint)
                    CurveCanvas(
                        series: [store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.load1) }],
                        colors: [Theme.accent],
                        fillFirst: true
                    )
                } else {
                    Text(L10n.str("采样中…")).foregroundStyle(Theme.secondary)
                }
            }
        }
    }
}

struct DiskPanel: View {
    @ObservedObject private var themeMgr = ThemeManager.shared
    @ObservedObject var store: DiskStore
    @AppStorage("popover.curveWindow") private var curveWindow = 60
    // 写入主色、读取亮度派生变体（无主色时：One Dark 绿/蓝）
    private var writeColor: Color { Theme.write }
    private var readColor: Color { Theme.accent }

    var body: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.blockSpacing) {
            PanelBlock {
                blockHeader(L10n.str("磁盘"), kebab: true) {
                    if let capacity = store.capacity {
                        bigNumber("\(gb(capacity.usedBytes)) GB", usageTint(capacity.usagePercent).color)
                    }
                }
                if let capacity = store.capacity {
                    let percent = capacity.usagePercent
                    usageBar(percent)
                    Text(L10n.str("已用 %1$@%% · 可用 %2$@ GB / 总 %3$@ GB",
                                  String(format: "%.0f", percent), gb(capacity.availableBytes),
                                  String(format: "%.0f", MemoryUsage.gigabytes(capacity.totalBytes))))
                        .font(.system(size: PanelMetrics.headerFontSize))
                        .foregroundStyle(Theme.secondary)
                } else {
                    Text(L10n.str("采样中…")).foregroundStyle(Theme.secondary)
                }
            }
            if store.capacity != nil, let rate = store.rate {
                PanelBlock {
                    // 十进制 MB/s
                    HStack(alignment: .top, spacing: 0) {
                        rateColumn(String(format: "%.1f MB/s", rate.readBytesPerSecond / 1_000_000), readColor, L10n.str("读取"))
                        rateColumn(String(format: "%.1f MB/s", rate.writeBytesPerSecond / 1_000_000), writeColor, L10n.str("写入"))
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
    @ObservedObject var store: GPUStore
    @AppStorage("popover.curveWindow") private var curveWindow = 60

    var body: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.blockSpacing) {
            PanelBlock {
                blockHeader(L10n.str("GPU"), kebab: true) {
                    if let utilization = store.metrics?.utilizationPercent {
                        bigNumber("\(Int(utilization.rounded()))%", usageTint(utilization).color)
                    }
                }
                if store.metrics?.utilizationPercent != nil {
                    CurveCanvas(
                        series: [store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.utilization) }],
                        colors: [Theme.accent],
                        fillFirst: true,
                        domain: 0...100
                    )
                } else {
                    Text(L10n.str("采样中…")).foregroundStyle(Theme.secondary)
                }
            }
            if let memory = store.metrics?.memoryBytes {
                PanelBlock {
                    panelRow(L10n.str("显存估算"), String(format: "%.2f GB", MemoryUsage.gigabytes(memory)))
                    Text(L10n.str("Apple Silicon GPU 占用系统内存近似值"))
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
