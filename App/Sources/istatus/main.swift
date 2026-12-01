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

// 菜单栏壳：单独模式每个启用模块一个 NSStatusItem + 单模块 popover，合并模式只有一项 + 合并卡片
// （见 MenuBarLayout）；统一调度器驱动读数。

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
    private var appliedOrder: [AppSettings.Module]? // 上次刷新时可见模块顺序
    private var appliedMode: MenuBarLayout.Mode?
    private var popovers: [NSPopover] = []
    private var popoverModules: [AppSettings.Module] = []
    // 合并模式：唯一状态项弹出合并卡片，悬停 / 点击 / → 在右侧子窗口展开该模块完整卡片
    private var combinedPopover: NSPopover?
    private let combinedModel = CombinedCardModel()
    private var flyoutPanel: NSPanel?
    private var flyoutModule: AppSettings.Module?
    private var flyoutHosting: NSHostingController<PopoverRoot>?
    private var flyoutSizeObservation: NSKeyValueObservation?
    private var previousFrontApp: NSRunningApplication?
    private var outsideClickMonitor: Any?
    private var appActivationObserver: NSObjectProtocol?
    private var trayTimer: DispatchSourceTimer?
    private var trayInterval = 0
    private var clock: DispatchSourceTimer?
    private var enabledModules: [AppSettings.Module] = []
    private var settingsObserver: NSObjectProtocol?
    private var tierObserver: NSObjectProtocol?
    private var powerStateObserver: NSObjectProtocol?
    private var mountObserver: NSObjectProtocol?
    private var powerSourceRef: CFRunLoopSource?
    private let netPathMonitor = NWPathMonitor()
    // 两行托盘视图（TrayItemView），按模块索引；拨测项保持 attributedTitle 文字摘要（R2）
    private var trayViews: [AppSettings.Module: TrayItemView] = [:]
    // R3：按「视图模型快照」去重——数值不变但曲线推进时快照不等，仍更新
    private var lastSnapshots: [AppSettings.Module: TraySnapshot] = [:]
    private var displayedModules: [AppSettings.Module] = []
    #if canImport(Sparkle)
    // 启动时即初始化 updater（自动周期检查）
    private let updaterWarmup = AppUpdater.isAvailable
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)
        applySettings()

        setupTrayTimer()
        NSLog("istatus: status items created (mode \(AppSettings.shared.barMode.rawValue))")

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
            // 合并卡片键盘（D3）：↑↓ 选行、→ 展开、Esc 收起；只吃合并卡片 / 子卡片自己窗口的键，
            // 设置窗口等其它窗口的方向键照常下发；未消费的键（如已收起时的 Esc）照常下发
            if let self, self.combinedPopover?.isShown == true,
               let window = event.window,
               window === self.combinedPopover?.contentViewController?.view.window || window === self.flyoutPanel,
               let key = CombinedCard.Key(keyCode: event.keyCode), self.combinedModel.card.handle(key) {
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
        let enabled = AppSettings.Module.allCases.filter { settings.isEnabled($0) }
        if enabled != enabledModules {
            enabledModules = enabled
            for module in AppSettings.Module.allCases { scheduler.unregister(key: module.rawValue) }
            for module in enabled { registerModuleHandler(module) }
        }
        refreshMenuBar(force: true)
    }

    private var isRefreshing = false

    private func refreshMenuBar(force: Bool = false) {
        // 增删状态项会写 UserDefaults（位置记忆），通知回调可能重入
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let settings = AppSettings.shared
        let order = settings.moduleOrder
        let mode = settings.barMode
        let modules = MenuBarLayout.modules(order: order, enabled: enabledModules)
        let snapshots = Dictionary(uniqueKeysWithValues: modules.map { ($0, TraySnapshots.snapshot(for: $0)) })
        if !force, snapshots == lastSnapshots, modules == displayedModules, mode == appliedMode { return }
        lastSnapshots = snapshots
        displayedModules = modules
        trayViews.values.forEach { $0.removeFromSuperview() }
        trayViews.removeAll()
        chipViews.forEach { $0.removeFromSuperview() }
        chipViews.removeAll()
        var widths: [AppSettings.Module: CGFloat] = [:]
        for module in modules {
            guard let snap = snapshots[module] else { continue }
            let tray = TrayItemView(frame: .zero)
            tray.moduleAccent = settings.colorHex(for: module).map { NSColor(hex: $0) }
            tray.apply(snap)
            trayViews[module] = tray
            widths[module] = tray.desiredWidth
        }

        let plans = MenuBarLayout.plan(order: order, enabled: enabledModules, widths: widths, mode: mode)
        let names = plans.map { MenuBarLayout.autosaveName(for: $0, mode: mode) }
        let sync = MenuBarLayout.sync(current: Array(statusItems.keys), target: names,
                                      orderChanged: appliedOrder.map { MenuBarLayout.visibleOrderChanged(from: $0, to: modules) } ?? false)
        appliedOrder = modules
        appliedMode = mode
        for name in sync.remove {
            if let item = statusItems.removeValue(forKey: name) { NSStatusBar.system.removeStatusItem(item) }
            itemModules[name] = nil
        }
        if sync.resetPositions {
            // 设置窗口是顺序的唯一来源：清掉 ⌘ 拖动记住的位置，按设置顺序重建
            for module in AppSettings.Module.allCases {
                UserDefaults.standard.removeObject(forKey: "NSStatusItem Preferred Position istatus.\(module.rawValue)")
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
            guard let item = statusItems[name], let button = item.button else { continue }
            let height = button.bounds.height
            if mode == .combined {
                let chip = CombinedChipView(frame: NSRect(x: 0, y: 0, width: plan.length, height: height))
                chip.dividers = plan.dividers
                button.addSubview(chip)
                chipViews.append(chip)
            }
            for segment in plan.segments {
                guard let tray = trayViews[segment.module] else { continue }
                tray.frame = NSRect(x: segment.x, y: 0, width: segment.width, height: height)
                button.addSubview(tray)
            }
            item.length = max(plan.length, 1)
            itemModules[name] = plan.segments.map(\.module)
        }
        // 合并卡片行随启用模块增减；切回单独模式时收起合并卡片
        if mode == .combined { combinedModel.card.setRows(modules) }
        else if combinedPopover?.isShown == true { combinedPopover?.performClose(nil) }
    }

    @objc private func togglePopover(_ sender: NSButton) {
        // 单独模式：该项自己的模块；合并模式：合并卡片
        guard let name = statusItems.first(where: { $0.value.button === sender })?.key,
              let modules = itemModules[name], let module = modules.first else { return }
        if appliedMode == .combined { toggleCombined(sender, rows: modules); return }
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

    private func toggleCombined(_ sender: NSButton, rows: [AppSettings.Module]) {
        let popover = combinedPopover ?? {
            let popover = NSPopover()
            popover.behavior = .transient
            popover.delegate = self
            combinedModel.onChange = { [weak self] in self?.updateFlyout() }
            combinedPopover = popover
            return popover
        }()
        if popover.isShown { popover.performClose(nil); return }
        // 每次打开从首行高亮、子卡片收起开始；新建 hosting 让首展前 fittingSize 取到当前行数的实际高度
        combinedModel.card = CombinedCard(rows: rows)
        let hosting = NSHostingController(rootView: CombinedPanel(model: combinedModel))
        hosting.sizingOptions = .preferredContentSize // 打开期间行数变化时跟随
        popover.contentViewController = hosting
        popover.contentSize = hosting.view.fittingSize
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        // 菜单栏 App 需激活并让弹窗成为 key，键盘（↑↓→Esc）才送到本进程；关闭时把前台还给原 App（popoverDidClose）
        previousFrontApp = NSApp.isActive ? nil : NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)
        hosting.view.window?.makeKey()
        scheduler.setPopoverOpen(true)
    }

    // 子卡片：无边框子窗口挂在合并卡片窗口上，顶边与展开行顶边对齐（CombinedCard.flyoutFrame）
    private func updateFlyout() {
        let card = combinedModel.card
        guard let module = card.expanded, let index = card.rows.firstIndex(of: module),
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
            // 内容随采样变高 / 变矮（「采样中…」→ 曲线、拨测目标增减）时按新尺寸重摆，顶边仍对齐行顶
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
        let frame = CombinedCard.flyoutFrame(card: cardFrame, rowIndex: index, size: size, screen: window.screen?.visibleFrame)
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
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { _ in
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

    // 合并卡片关闭后仍是本 App 在前台、且没有别的窗口接着成为 key（如经 ⌘, 打开的设置窗口）时，激活打开前的 App
    func popoverDidClose(_ notification: Notification) {
        guard (notification.object as? NSPopover) === combinedPopover, let app = previousFrontApp else { return }
        previousFrontApp = nil
        if NSApp.isActive, NSApp.keyWindow == nil { app.activate(options: []) }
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

// 合并卡片状态源：行选择 / 展开状态在 IstatusCore.CombinedCard，展开变化时通知 AppDelegate 摆放子卡片。
final class CombinedCardModel: ObservableObject {
    @Published var card = CombinedCard() {
        didSet { if card.expanded != oldValue.expanded || card.selected != oldValue.selected { onChange?() } }
    }
    var onChange: (() -> Void)?
}

// 合并卡片（稿 v3.1 `.pop.combo`）：每个启用模块一行（标签 40 / 迷你柱 72×20 / 右对齐值 / ›），行高 36、行间 0.5px 分隔；
// 悬停或点击一行展开右侧子卡片（D3），底行档位 + ⋮。
struct CombinedPanel: View {
    @ObservedObject private var themeMgr = ThemeManager.shared
    @ObservedObject var model: CombinedCardModel
    @ObservedObject private var cpu = Shared.cpuStore
    @ObservedObject private var ram = Shared.ramStore
    @ObservedObject private var net = Shared.netStore
    @ObservedObject private var load = Shared.loadStore
    @ObservedObject private var disk = Shared.diskStore
    @ObservedObject private var gpu = Shared.gpuStore
    @ObservedObject private var probe = Shared.probeStore
    @ObservedObject private var book = ProbeTargetBook.shared

    var body: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.blockSpacing) {
            if model.card.rows.isEmpty {
                PanelBlock {
                    Text("所有模块都已关闭。").foregroundStyle(Theme.secondary)
                }
            } else {
                let shape = RoundedRectangle(cornerRadius: PanelMetrics.blockCornerRadius)
                VStack(spacing: 0) {
                    ForEach(Array(model.card.rows.enumerated()), id: \.element) { index, module in
                        row(index, module)
                    }
                }
                .padding(CombinedCard.blockPadding)
                .background(shape.fill(Theme.block))
                .overlay(shape.strokeBorder(Theme.line, lineWidth: PanelMetrics.blockStroke))
            }
            PanelFooter(kebab: true)
        }
        .cardChrome(isLight: themeMgr.palette.isLight)
    }

    private func row(_ index: Int, _ module: AppSettings.Module) -> some View {
        let selected = model.card.selected
        let highlighted = selected == index
        // 高亮行及其下一行不画分隔线（稿 `.crow[aria-expanded=true]+.crow`）
        let divider = index > 0 && !highlighted && selected != index - 1
        return HStack(spacing: 10) {
            Text(module.displayName)
                .font(.system(size: PanelMetrics.headerFontSize, weight: .medium))
                .tracking(PanelMetrics.headerTracking)
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
                .frame(width: CombinedCard.labelWidth, alignment: .leading)
            graph(module)
                .frame(width: CurveSeries.miniBarsSize.width, height: CurveSeries.miniBarsSize.height)
            value(module)
                .frame(maxWidth: .infinity, alignment: .trailing)
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.secondary)
                .frame(width: 6)
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .frame(height: CombinedCard.rowHeight)
        .background(RoundedRectangle(cornerRadius: 6).fill(highlighted ? Theme.line : Color.clear))
        .overlay(alignment: .top) {
            if divider { Rectangle().fill(Theme.line).frame(height: PanelMetrics.blockStroke) }
        }
        .contentShape(Rectangle())
        .onHover { if $0 { model.card.open(index) } }
        .onTapGesture { model.card.open(index) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(module.displayName)，打开完整卡片")
        .accessibilityAddTraits(.isButton)
    }

    private func color(_ module: AppSettings.Module, fallback: Color, secondary: Bool = false) -> Color {
        moduleAccent(UserDefaults.standard.string(forKey: "module.color.\(module.rawValue)") ?? "", fallback: fallback, secondary: secondary)
    }

    @ViewBuilder
    private func graph(_ module: AppSettings.Module) -> some View {
        switch module {
        case .cpu:
            MiniBarsView(top: CurveSeries.miniBars(cpu.series(window: 60).map(\.percent), max: 100),
                         topColor: color(.cpu, fallback: Theme.accent))
        case .ram:
            let total = Double(ram.sample?.totalBytes ?? 0)
            MiniBarsView(top: total > 0 ? CurveSeries.miniBars(ram.series(window: 60).map { Double($0.usedBytes) / total * 100 }, max: 100) : [],
                         topColor: color(.ram, fallback: Theme.accent))
        case .gpu:
            MiniBarsView(top: CurveSeries.miniBars(gpu.series(window: 60).map(\.utilization), max: 100),
                         topColor: color(.gpu, fallback: Theme.accent))
        case .load:
            let values = load.series(window: 60).map(\.load1)
            MiniBarsView(top: CurveSeries.miniBars(values, max: max(10, values.max() ?? 0)),
                         topColor: color(.load, fallback: Theme.accent))
        case .net:
            let series = net.series(window: 60)
            let bars = CurveSeries.mirroredMiniBars(series.map(\.up), series.map(\.down))
            MiniBarsView(top: bars.top, topColor: color(.net, fallback: Theme.accent),
                         bottom: bars.bottom, bottomColor: color(.net, fallback: Theme.down, secondary: true))
        case .disk:
            // 同磁盘面板：写入主色、读取派生色
            let series = disk.series(window: 60)
            let bars = CurveSeries.mirroredMiniBars(series.map(\.read), series.map(\.write))
            MiniBarsView(top: bars.top, topColor: color(.disk, fallback: Theme.accent, secondary: true),
                         bottom: bars.bottom, bottomColor: color(.disk, fallback: Theme.write))
        case .probe:
            HStack(spacing: 3) {
                ForEach(book.targets) { target in
                    Circle().fill(probeColor(probe.results[target.id])).frame(width: 6, height: 6)
                }
                Spacer(minLength: 0)
            }
        }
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

    @ViewBuilder
    private func value(_ module: AppSettings.Module) -> some View {
        switch module {
        case .cpu:
            if let total = cpu.sample?.total { bigValue("\(Int(total.rounded()))", "%", usageTint(total).color) } else { bigValue("—") }
        case .ram:
            if let sample = ram.sample, sample.totalBytes > 0 {
                let percent = Double(sample.usage.used) / Double(sample.totalBytes) * 100
                bigValue("\(Int(percent.rounded()))", "%", usageTint(percent).color)
            } else { bigValue("—") }
        case .gpu:
            if let utilization = gpu.metrics?.utilizationPercent {
                bigValue("\(Int(utilization.rounded()))", "%", usageTint(utilization).color)
            } else { bigValue("—") }
        case .load:
            if let sample = load.sample {
                bigValue(String(format: "%.2f", sample.averages.load1), nil, usageTint(sample.usagePercent).color)
            } else { bigValue("—") }
        case .net:
            if let rate = net.sample {
                twoValues(("↑", networkRate(rate.upBytesPerSecond)), ("↓", networkRate(rate.downBytesPerSecond)))
            } else { bigValue("—") }
        case .disk:
            if let rate = disk.rate {
                twoValues(("读", String(format: "%.1f MB/s", rate.readBytesPerSecond / 1_000_000)),
                          ("写", String(format: "%.1f MB/s", rate.writeBytesPerSecond / 1_000_000)))
            } else { bigValue("—") }
        case .probe:
            // 同菜单栏拨测块：任一失败 / 任一超时 / 最大延迟 / 无读数
            bigValue(TraySnapshots.snapshot(for: .probe).bottom.first?.text ?? "—")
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

    // 稿 `.crow .cv.two`：两行 12px（↑/↓ 或 读/写）
    private func twoValues(_ first: (String, String), _ second: (String, String)) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 4, verticalSpacing: 0) {
            GridRow {
                Text(first.0).foregroundStyle(Theme.secondary)
                Text(first.1).foregroundStyle(Theme.text)
            }
            GridRow {
                Text(second.0).foregroundStyle(Theme.secondary)
                Text(second.1).foregroundStyle(Theme.text)
            }
        }
        .font(.system(size: PanelMetrics.headerFontSize).monospacedDigit())
        .lineLimit(1)
    }
}

// 合并卡片行内迷你柱（72×20，左上原点；柱数据由 CurveSeries.miniBars / mirroredMiniBars 算好）
struct MiniBarsView: View {
    let top: [CurveSeries.MiniBar]
    let topColor: Color
    var bottom: [CurveSeries.MiniBar] = []
    var bottomColor: Color = .clear

    var body: some View {
        Canvas { context, _ in
            for (bars, color) in [(top, topColor), (bottom, bottomColor)] {
                for bar in bars {
                    context.fill(Path(CGRect(x: bar.x, y: bar.y, width: CurveSeries.miniBarWidth, height: bar.height)),
                                 with: .color(color))
                }
            }
        }
    }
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
        .frame(height: 90)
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
                    // 容量进度条：宽度按使用率填充，颜色按比例着色
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.track)
                            Capsule().fill(usageTint(percent).color).frame(width: geo.size.width * percent / 100)
                        }
                    }
                    .frame(height: 8)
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
