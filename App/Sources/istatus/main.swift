import AppKit
import Combine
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
// 波次 3 起 App 目标零 SwiftUI（设置窗 / 下拉 / 飞出 / 托盘全部 AppKit 手绘）：
// 原 SwiftUI 面板、ModulePanelRegistry、PopoverRoot、PanelBlock 等死代码已删，语义件与共用符号留在本文件。

// GB 数字（下拉与模块卡共用）：一位小数。
func gb(_ bytes: UInt64) -> String { String(format: "%.1f", MemoryUsage.gigabytes(bytes)) }

// 拨测状态文案（下拉分区与拨测卡片共用）：延迟 / 超时 / 失败（带原因）/ 无读数；给成功率带「 · x.x%」后缀。
func probeStatusText(_ status: ProbeStatus?, rate: Double? = nil) -> String {
    let base: String
    switch status {
    case .normal(let ms): base = String(format: "%.0f ms", ms)
    case .timeout: base = L10n.str("超时")
    case .failure(let reason): base = L10n.str("失败（%1$@）", reason)
    case nil: base = "—"
    }
    guard let rate else { return base }
    return base + String(format: " · %.1f%%", rate * 100)
}

// 两列速率图例：色点，或与曲线同线型的短线（实线 / 虚线）——DropdownPanelAppKit 的 rateColumn 用。
enum RateLegend { case dot, solid, dashed }

// 版式常量（SwiftUI 版 CombinedPanel 已删）：宽度与两列行宽仍被 FlyoutPanelAppKit / 设置页下拉预览引用。
enum CombinedPanel {
    static let width: CGFloat = 380
    static func entryWidth(_ row: [DropdownEntry]) -> CGFloat {
        let content = width - 2 * PanelMetrics.cardPadding
        return row.count == 2 || row.first?.columns == 1 ? (content - PanelMetrics.blockSpacing) / 2 : content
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
    private var flyoutController: FlyoutPanelController?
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
        // 波次 1：合并卡片改 AppKit 手绘面板（无 SwiftUI 树）；preferredContentSize 变化由 NSPopover 跟随，
        // 等价原 hosting.sizingOptions = .preferredContentSize（DropdownPanelController.viewDidLayout 维护）
        let naturalPanel = DropdownPanelController(model: combinedModel)
        let natural = naturalPanel.view.fittingSize.height
        let limit = CombinedCard.maxHeight(visibleScreenHeight: Double(sender.window?.screen?.visibleFrame.height ?? .greatestFiniteMagnitude))
        let panelController = natural > limit ? DropdownPanelController(model: combinedModel, maxHeight: limit) : naturalPanel
        popover.contentViewController = panelController
        popover.contentSize = panelController.view.fittingSize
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
        if flyoutModule != module || flyoutController == nil {
            // 波次 2：飞出卡片改 AppKit 手绘（无 SwiftUI 树）；内容尺寸变化经 onContentSizeChange 上报重摆
            let controller = FlyoutPanelController(module: module)
            controller.onContentSizeChange = { [weak self] in self?.updateFlyout() }
            controller.view.wantsLayer = true
            controller.view.layer?.cornerRadius = PanelMetrics.cardCornerRadius
            controller.view.layer?.masksToBounds = true
            panel.contentView = controller.view
            flyoutController = controller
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
        // 关闭即释放内容树（波次 2 起为 AppKit 视图，不再有 SwiftUI AttributeGraph），下次打开重建
        flyoutController = nil
        panel.contentView = nil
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

    // 关闭后释放内容树（下次打开重建）；异步避开关闭动画期间换内容
    func popoverDidClose(_ notification: Notification) {
        guard (notification.object as? NSPopover) === combinedPopover else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let popover = self.combinedPopover, !popover.isShown else { return }
            popover.contentViewController = nil
        }
    }
}

// 档位提示状态源：订阅调度器档位变化通知（popover 开关 / 电源切换 / 倍率覆盖）。
// FlyoutPanelAppKit 的底行（FlyoutFooterView）也用它。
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

// 曲线窗口档位标签（60 秒 / 5 分钟），面板底部 caption 与切换控件共用。
func curveWindowLabel(_ window: Int) -> String {
    window == 60 ? L10n.str("60 秒") : L10n.str("5 分钟")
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

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
