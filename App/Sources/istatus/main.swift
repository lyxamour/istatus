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

// popover 面板注册表：按模块键查面板；菜单栏内容取 menubar.config，与本表无关。
struct ModulePanelRegistry {
    static let panels: [AppSettings.Module: AnyView] = [
        .cpu: AnyView(CPUPanel(store: Shared.cpuStore)),
        .ram: AnyView(RAMPanel(store: Shared.ramStore)),
        .net: AnyView(NetPanel(store: Shared.netStore)),
        .load: AnyView(LoadPanel(store: Shared.loadStore)),
        .disk: AnyView(DiskPanel(store: Shared.diskStore)),
        .gpu: AnyView(GPUPanel(store: Shared.gpuStore)),
        .probe: AnyView(ProbePanel(store: Shared.probeStore)),
        .clock: AnyView(EmptyView()), // 时间没有完整卡片，下拉分区标题不展开
    ]

    static func panel(for module: AppSettings.Module) -> AnyView {
        panels[module]! // Module.allCases 全覆盖；漏键在启动即崩，好过静默空面板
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

/// 时间块读数：Clock 在 IstatusCore 没有 Store，适配成提供者并入折叠（时钟设置随块配置，阈值无关）。
struct ClockReadings: BlockReadingProviding {
    func blockReading(_ block: DisplayBlock, thresholds: LevelThresholds) -> MetricReading? {
        guard block.metric == .clockTime else { return nil }
        return (block.clock ?? ClockSettings()).reading(at: Date())
    }
}

// 读数接线（候选 1）：各模块在 Store 旁实现 BlockReadingProviding，App 只装配提供者并按块取读数。
// 非本模块指标各提供者返回 nil，依次询问取第一个非 nil；thresholds 由调用方传入，装配点不读全局设置。
enum MetricReadings {
    static let providers: [BlockReadingProviding] = [
        Shared.cpuStore, Shared.ramStore, Shared.diskStore, Shared.netStore,
        Shared.loadStore, Shared.probeStore, Shared.gpuStore, ClockReadings(),
    ]

    static func reading(for block: DisplayBlock, thresholds: LevelThresholds) -> MetricReading? {
        for provider in providers {
            if let reading = provider.blockReading(block, thresholds: thresholds) { return reading }
        }
        return nil
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let scheduler = Shared.scheduler
    // 状态项执行端口（候选 5）：Op 规划在 IstatusCore（MenuBarSyncPlan），增删改落 NSStatusItem 在此
    private let port = StatusBarPort()
    private var appliedOrder: [String]? // 上次刷新时状态项（自动保存名）顺序
    private var combinedItemName: String? // 下拉当前所属的状态项
    // 悬浮 3 秒自动弹下拉：hover 计时状态（tracking area 标记在 StatusBarPort.hoverItemKey）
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
    // R3：按展示块绘制模型去重——数值不变但曲线推进时快照不等，仍更新
    private var lastModels: [UUID: MenuBarRender.BlockModel] = [:]
    private var displayedConfig: MenuBarConfig?
    #if canImport(Sparkle)
    // 启动时即初始化 updater（自动周期检查）
    private let updaterWarmup = AppUpdater.isAvailable
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)
        port.hoverOwner = self
        port.wireButton = { [weak self] button in
            button.target = self
            button.action = #selector(AppDelegate.togglePopover(_:))
        }
        port.isHovering = { [weak self] name in self?.hoverItemName == name }
        port.cancelHover = { [weak self] in self?.cancelHover() }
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
            bootstrapSampling()
        }
        refreshMenuBar(force: true)
        updateClockTimer(settings.menuBarConfig)
    }

    // 启动/模块重排后的首采（用户 2026-12-05：启动先获取一遍数据用于初始展示）：
    // 第一轮建差分基线（CPU%、网速需两次采样才有读数，其余容量类读数首轮即出），
    // 0.4s 后第二轮补出差分读数并刷新菜单栏，不再等一个常规间隔（5s/3s）。
    private func bootstrapSampling() {
        scheduler.sampleAll(at: Double(DispatchTime.now().uptimeNanoseconds) / 1e9)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            self.scheduler.sampleAll(at: Double(DispatchTime.now().uptimeNanoseconds) / 1e9)
            self.refreshMenuBar(force: true)
        }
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

    // clockOnly：只重算时间块读数，其它块沿用上次模型（保持各自刷新节拍）——语义在 MenuBarSyncPlan.blockModels
    private func refreshMenuBar(force: Bool = false, clockOnly: Bool = false) {
        // 增删状态项会写 UserDefaults（位置记忆），通知回调可能重入
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        // 菜单栏只按 menubar.config 渲染（#47）：每个菜单栏项一个状态项，展示块按配置顺序排开
        let config = AppSettings.shared.menuBarConfig
        // 读数按块取：拨测块各读自己的目标（#49）；规划（增删改指令）在 IstatusCore 纯逻辑
        let thresholds = AppSettings.shared.levelThresholds
        let models = MenuBarSyncPlan.blockModels(for: config, clockOnly: clockOnly, previous: lastModels) {
            MetricReadings.reading(for: $0, thresholds: thresholds)
        }
        if !force, models == lastModels, config == displayedConfig { return }
        lastModels = models
        displayedConfig = config
        port.beginRefresh()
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

        let (ops, names) = MenuBarSyncPlan.itemOps(config: config, autoWidths: widths,
                                                   currentNames: port.currentNames, appliedOrder: appliedOrder)
        appliedOrder = names
        port.pendingViews = blockViews
        for op in ops { port.perform(op) }
        // 打开中的下拉随所属菜单栏项的 dropdown 增减 / 换序（menubar.config 变更即生效）；该项被移除时收起
        if combinedPopover?.isShown == true {
            if let name = combinedItemName, let id = port.itemIDs[name], let menuItem = config.items.first(where: { $0.id == id }) {
                combinedModel.card.setEntries(menuItem.dropdown)
            } else {
                combinedPopover?.performClose(nil)
            }
        }
    }

    // 任一菜单栏项（单 / 多模块不再区分）：弹出该项自己的下拉，分区 = 该项 dropdown，按存储顺序（#48）
    @objc private func togglePopover(_ sender: NSButton) {
        cancelHover()
        guard let name = port.items.first(where: { $0.value.button === sender })?.key, let id = port.itemIDs[name],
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
        // 这次点击就是「收起」，不再打开（否则先关后开）。判定在 IstatusCore DropdownLifecycle（可注入 now 单测）。
        switch DropdownLifecycle.toggleAction(item: item, openItem: combinedItemName, isShown: popover.isShown,
                                              activationClosedAt: activationClosedAt, now: Date()) {
        case .ignore: return
        case .close: popover.performClose(nil); return
        case .closeAndOpen: popover.close()
        case .open: break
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
        guard let name = event.trackingArea?.userInfo?[StatusBarPort.hoverItemKey] as? String,
              DropdownLifecycle.shouldPresent(item: name, openItem: combinedItemName, isShown: combinedPopover?.isShown == true) else { return }
        hoverItemName = name
        hoverTimer?.invalidate()
        hoverTimer = Timer.scheduledTimer(withTimeInterval: DropdownLifecycle.hoverInterval, repeats: false) { [weak self] _ in
            self?.showPopoverAfterHover()
        }
    }

    @objc func mouseExited(with event: NSEvent) {
        guard let name = event.trackingArea?.userInfo?[StatusBarPort.hoverItemKey] as? String,
              DropdownLifecycle.shouldCancelHover(exitItem: name, hoverItem: hoverItemName) else { return }
        cancelHover()
    }

    private func showPopoverAfterHover() {
        hoverTimer = nil
        guard let name = hoverItemName,
              DropdownLifecycle.shouldPresent(item: name, openItem: combinedItemName, isShown: combinedPopover?.isShown == true),
              let button = port.items[name]?.button, let window = button.window else { return }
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

    // 点在子卡片里不算点到弹窗外，合并卡片不随之关闭（判定在 DropdownLifecycle）
    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        guard let panel = flyoutPanel else { return true }
        return DropdownLifecycle.shouldClose(flyoutVisible: panel.isVisible, clickInFlyout: NSApp.currentEvent?.window === panel)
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
            let own = (self?.port.items.values.compactMap { $0.button?.window } ?? [])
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

// E/P 通过条形图下标标签区分（P/E），条形颜色统一走 usageTint 比例着色。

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

// 比例着色：档位判定在 IstatusCore（UsageLevel.percent，同菜单栏 TrayTint 规则）；
// 阈值设置页可配（默认 50/80 与现行为一致），三档颜色跟当前主题色板（并档位入口 levelTint）。
func usageTint(_ percent: Double) -> Color {
    levelTint(UsageLevel.percent(percent,
                                 warning: Double(AppSettings.shared.warningThreshold),
                                 critical: Double(AppSettings.shared.criticalThreshold)))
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

// 面板取色入口：读当前主题色板（面板默认 One Dark，选了固定主题随主题换）；DropdownPanel.swift 同 target 共用。
enum Theme {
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
                        bigNumber("\(Int(sample.total.rounded()))%", usageTint(sample.total))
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
                        .fill(usageTint(core.percent))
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
                Text("\(Int(core.percent.rounded()))%").foregroundStyle(usageTint(core.percent))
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
                        bigNumber("\(gb(sample.usage.used)) GB", usageTint(ratio(sample)))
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
                        bigNumber(String(format: "%.2f", sample.averages.load1), usageTint(sample.usagePercent))
                    }
                }
                if let sample = store.sample {
                    let tint = usageTint(sample.usagePercent)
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
                        bigNumber("\(gb(capacity.usedBytes)) GB", usageTint(capacity.usagePercent))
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
                        bigNumber("\(Int(utilization.rounded()))%", usageTint(utilization))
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
