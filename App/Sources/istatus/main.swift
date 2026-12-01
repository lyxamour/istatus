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

// 菜单栏壳：每模块一个 NSStatusItem + 一个单模块 popover（变体 A），统一调度器驱动读数。
// CPU 与 RAM Reader/Store 接入真实读数。

// popover 面板注册表：模块在这里登记即可；顺序即菜单栏项顺序（CPU→RAM→网络→负载→磁盘→GPU）。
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
    private var appliedOrder: [AppSettings.Module]?
    private var appliedMode: MenuBarLayout.Mode?
    private var popovers: [NSPopover] = []
    private var popoverModules: [AppSettings.Module] = []
    private var trayTimer: DispatchSourceTimer?
    private var trayInterval = 0
    private var appliedTheme: AppSettings.ThemeChoice?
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
        if settings.theme != appliedTheme {
            appliedTheme = settings.theme
            refreshMenuBar(force: true)
        }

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
            tray.moduleAccent = settings.colorHex(for: module).map { color in
                NSColor(srgbRed: Double((color >> 16) & 0xff) / 255,
                        green: Double((color >> 8) & 0xff) / 255,
                        blue: Double(color & 0xff) / 255, alpha: 1)
            }
            tray.apply(snap)
            trayViews[module] = tray
            widths[module] = tray.desiredWidth
        }

        let plans = MenuBarLayout.plan(order: order, enabled: enabledModules, widths: widths, mode: mode)
        let names = plans.map { MenuBarLayout.autosaveName(for: $0, mode: mode) }
        let sync = MenuBarLayout.sync(current: Array(statusItems.keys), target: names,
                                      orderChanged: appliedOrder.map { $0 != order } ?? false)
        appliedOrder = order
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
    }

    @objc private func togglePopover(_ sender: NSButton) {
        // 单独模式：该项自己的模块；合并模式：合并卡片票（T6）前先占位为第一个模块的面板
        guard let name = statusItems.first(where: { $0.value.button === sender })?.key,
              let module = itemModules[name]?.first else { return }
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

    func popoverWillClose(_ notification: Notification) {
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

// 面板顶部档位提示：快档 1s/10s（popover 打开）/ 常规 ×5 / 省电·电池 ×5 / 空闲 ×15/×30。
struct TierHint: View {
    @StateObject private var monitor = TierMonitor()

    var body: some View {
        Text(monitor.hint)
            .font(.caption2)
            .foregroundStyle(.secondary)
    }
}

// 曲线窗口切换：60 秒 / 5 分钟两档，写入 popover.curveWindow。
struct CurveWindowToggle: View {
    @AppStorage("popover.curveWindow") private var curveWindow = 60

    var body: some View {
        Picker("曲线窗口", selection: $curveWindow) {
            Text("60 秒").tag(60)
            Text("5 分钟").tag(300)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.mini)
        .frame(width: 110)
    }
}

// 每项一个 popover：只渲染当前模块 + 设置齿轮入口，宽度收窄到 ~300pt。
struct PopoverRoot: View {
    @ObservedObject private var themeMgr = ThemeManager.shared
    let module: AppSettings.Module

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TierHint()
                Spacer()
                CurveWindowToggle()
            }
            .padding(.top, 12)
            .padding(.horizontal, 16)
            ModulePanelRegistry.panel(for: module)
                .padding(16)
                .frame(width: 300, alignment: .topLeading)
                .background(Theme.background)
            HStack {
                Spacer()
                #if canImport(Sparkle)
                if AppUpdater.isAvailable {
                    Button {
                        AppUpdater.checkForUpdates()
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("检查更新")
                }
                #endif
                Button {
                    SettingsWindowOpener.open()
                } label: {
                    Image(systemName: "gearshape")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("设置（⌘,）")
                .padding(.trailing, 12)
                .padding(.bottom, 8)
            }
        }
    }
}

struct PlaceholderPanel: View {
    let text: String
    var body: some View {
        Text(text).foregroundStyle(.secondary)
    }
}

// 拨测面板：各目标 名称（地址）/ 延迟 / 状态三色。
struct ProbePanel: View {
    @AppStorage("module.color.probe") private var colorKey = ""
    @ObservedObject private var themeMgr = ThemeManager.shared
    @ObservedObject var store: ProbeStore
    @ObservedObject private var book = ProbeTargetBook.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("拨测")
                Spacer()
                Text("\(book.targets.count) 个目标")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(book.targets) { target in
                probeRow(target)
            }
            if book.targets.isEmpty {
                Text("无拨测目标，在设置（⌘,）中添加。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func probeRow(_ target: ProbeTarget) -> some View {
        let status = store.results[target.id]
        let rate = store.samples?.successRate(targetID: target.id)
        return HStack {
            Circle().fill(probeColor(status)).frame(width: 6, height: 6)
            Text("\(target.proto.displayName) \(target.displayAddress)").font(.caption)
            Spacer()
            Text(probeText(status, rate: rate))
                .font(.caption.monospacedDigit())
                .foregroundStyle(probeColor(status))
        }
    }

    private func probeColor(_ status: ProbeStatus?) -> Color {
        let palette = themeMgr.palette
        if !colorKey.isEmpty { return moduleAccent(colorKey, fallback: Color(paletteHex: palette.gray)) }
        switch status {
        case .normal: return Color(paletteHex: palette.green)
        case .timeout: return Color(paletteHex: palette.yellow)
        case .failure: return Color(paletteHex: palette.red)
        case nil: return Color(paletteHex: palette.gray)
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

// 分组标题小字，弱于大数字。
func sectionTitle(_ name: String) -> some View {
    Text(name)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Theme.sectionTitle)
}

extension UsagePalette {
    var color: Color { Color(red: red, green: green, blue: blue) }
}

extension Color {
    init(oneDarkHex hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xff) / 255,
            green: Double((hex >> 8) & 0xff) / 255,
            blue: Double(hex & 0xff) / 255
        )
    }
}

// App 层主题色：跟随设置页主题（IstatusCore.ThemePalette），默认 One Dark 不变；
// ObservableObject 订阅默认库变化，主题切换即时换面板色。
final class ThemeManager: ObservableObject {
    static let shared = ThemeManager()
    @Published private(set) var palette: ThemePalette
    private var observer: NSObjectProtocol?

    private init() {
        palette = AppSettings.shared.theme.panelPalette
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            let new = AppSettings.shared.theme.panelPalette
            if new != self?.palette { self?.palette = new }
        }
    }
}

// 比例着色：阈值设置页可配（默认 50/80 与现行为一致）。
func usageTint(_ percent: Double) -> UsagePalette {
    usagePalette(
        percent,
        medium: Double(AppSettings.shared.warningThreshold),
        high: Double(AppSettings.shared.criticalThreshold)
    )
}

private extension Color {
    init(paletteHex hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xff) / 255,
            green: Double((hex >> 8) & 0xff) / 255,
            blue: Double(hex & 0xff) / 255
        )
    }
}

// 面板取色入口：读当前主题色板（面板默认 One Dark，选了固定主题随主题换）。
private enum Theme {
    static var accent: Color { Color(paletteHex: ThemeManager.shared.palette.accent) }
    static var down: Color { Color(paletteHex: ThemeManager.shared.palette.cyan) }
    static var write: Color { Color(paletteHex: ThemeManager.shared.palette.green) }
    static var sectionTitle: Color { Color(paletteHex: ThemeManager.shared.palette.gray) }
    static var track: Color { Color(paletteHex: ThemeManager.shared.palette.track) }
    static var background: Color { Color(paletteHex: ThemeManager.shared.palette.background) }
    static var block: Color { Color(paletteHex: ThemeManager.shared.palette.block) }
    // line 高字节是 alpha（稿 rgba 描边）
    static var line: Color {
        let hex = ThemeManager.shared.palette.line
        return Color(paletteHex: hex).opacity(Double(hex >> 24) / 255)
    }
    static var text: Color { Color(paletteHex: ThemeManager.shared.palette.text) }
    static var secondary: Color { Color(paletteHex: ThemeManager.shared.palette.secondary) }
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("CPU")
                Spacer()
                if let sample = store.sample {
                    Text("\(sample.total, format: .number.precision(.fractionLength(0)))%")
                        .font(.system(size: 28, weight: .semibold).monospacedDigit())
                        .foregroundStyle(usageTint(sample.total).color)
                }
            }
            .padding(.bottom, 4)
            if let sample = store.sample {
                CurveCanvas(
                    series: [store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.percent) }],
                    colors: [moduleAccent(colorKey, fallback: Theme.accent)],
                    fillFirst: true,
                    domain: 0...100
                )

                // 每核条形图：高度按占比填充，颜色按比例着色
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
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            } else {
                Text("采样中…").foregroundStyle(.secondary)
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
    private func coreSummary(_ cores: [CoreUsage]) -> String {
        let p = cores.filter { $0.kind == .performance }.count
        let e = cores.filter { $0.kind == .efficiency }.count
        return p + e > 0 ? "\(p + e) 核（P \(p) · E \(e)）" : "\(cores.count) 核"
    }
}

struct RAMPanel: View {
    @ObservedObject private var themeMgr = ThemeManager.shared
    @AppStorage("module.color.ram") private var colorKey = ""
    @ObservedObject var store: RAMStore
    @AppStorage("popover.curveWindow") private var curveWindow = 60

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("内存")
                Spacer()
                if let sample = store.sample {
                    Text("\(MemoryUsage.gigabytes(sample.usage.used), format: .number.precision(.fractionLength(1))) GB")
                        .font(.system(size: 28, weight: .semibold).monospacedDigit())
                        .foregroundStyle(usageTint(ratio(sample)).color)
                }
            }
            .padding(.bottom, 4)
            if let sample = store.sample {
                let total = MemoryUsage.gigabytes(sample.totalBytes)
                CurveCanvas(
                    series: [store.series(window: TimeInterval(curveWindow)).map { ($0.date, MemoryUsage.gigabytes($0.usedBytes)) }],
                    colors: [moduleAccent(colorKey, fallback: Theme.accent)],
                    fillFirst: true,
                    domain: 0...total
                )

                VStack(alignment: .leading, spacing: 4) {
                    detailRow("应用内存", sample.usage.application, total: total)
                    detailRow("联动内存", sample.usage.wired, total: total)
                    detailRow("已压缩", sample.usage.compressed, total: total)
                }
                Text("总内存 \(String(format: "%.0f", total)) GB")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("采样中…").foregroundStyle(.secondary)
            }
        }
    }

    // 比例 = 已使用 / 总内存
    private func ratio(_ sample: RAMSample) -> Double {
        MemoryUsage.gigabytes(sample.usage.used) / MemoryUsage.gigabytes(sample.totalBytes) * 100
    }

    private func detailRow(_ label: String, _ bytes: UInt64, total: Double) -> some View {
        HStack {
            Text(label).font(.caption)
            Spacer()
            Text("\(MemoryUsage.gigabytes(bytes), format: .number.precision(.fractionLength(1))) GB")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("网络")
                Spacer()
                if let rate = store.sample {
                    VStack(alignment: .trailing) {
                        Text("↑ " + networkRate(rate.upBytesPerSecond)).foregroundStyle(upColor)
                        Text("↓ " + networkRate(rate.downBytesPerSecond)).foregroundStyle(downColor)
                    }
                    .font(.system(size: 16, weight: .medium).monospacedDigit())
                }
            }
            if store.sample != nil {
                CurveCanvas(
                    series: [
                        store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.up) },
                        store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.down) },
                    ],
                    colors: [upColor, downColor]
                )
                HStack(spacing: 12) {
                    legendDot(upColor, "上行")
                    legendDot(downColor, "下行")
                    Spacer()
                    Text(curveWindowLabel(curveWindow)).font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                Text("采样中…").foregroundStyle(.secondary)
            }
        }
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct LoadPanel: View {
    @ObservedObject private var themeMgr = ThemeManager.shared
    @AppStorage("module.color.load") private var colorKey = ""
    @ObservedObject var store: LoadStore
    @AppStorage("popover.curveWindow") private var curveWindow = 60

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("负载")
                Spacer()
                if let sample = store.sample {
                    Text("\(sample.averages.load1, format: .number.precision(.fractionLength(2)))")
                        .font(.system(size: 28, weight: .semibold).monospacedDigit())
                        .foregroundStyle(usageTint(sample.usagePercent).color)
                }
            }
            .padding(.bottom, 4)
            if let sample = store.sample {
                let tint = usageTint(sample.usagePercent).color
                CurveCanvas(
                    series: [store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.load1) }],
                    colors: [moduleAccent(colorKey, fallback: Theme.accent)],
                    fillFirst: true
                )

                VStack(alignment: .leading, spacing: 4) {
                    avgRow("1 分钟", sample.averages.load1, tint)
                    avgRow("5 分钟", sample.averages.load5, tint)
                    avgRow("15 分钟", sample.averages.load15, tint)
                }
                Text("\(sample.cores) 核 · 比例 \(sample.usagePercent, format: .number.precision(.fractionLength(0)))%")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("采样中…").foregroundStyle(.secondary)
            }
        }
    }

    private func avgRow(_ label: String, _ value: Double, _ tint: Color) -> some View {
        HStack {
            Text(label).font(.caption)
            Spacer()
            Text("\(value, format: .number.precision(.fractionLength(2)))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(tint)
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("磁盘")
                Spacer()
                if let capacity = store.capacity {
                    Text("\(MemoryUsage.gigabytes(capacity.usedBytes), format: .number.precision(.fractionLength(1))) GB")
                        .font(.system(size: 28, weight: .semibold).monospacedDigit())
                        .foregroundStyle(usageTint(capacity.usagePercent).color)
                }
            }
            .padding(.bottom, 4)
            if let capacity = store.capacity {
                let percent = capacity.usagePercent
                let tint = usageTint(percent).color

                // 容量进度条：宽度按使用率填充，颜色按比例着色
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.track)
                        Capsule().fill(tint).frame(width: geo.size.width * percent / 100)
                    }
                }
                .frame(height: 8)

                Text("已用 \(String(format: "%.0f", percent))% · 可用 \(MemoryUsage.gigabytes(capacity.availableBytes), format: .number.precision(.fractionLength(1))) GB / 总 \(String(format: "%.0f", MemoryUsage.gigabytes(capacity.totalBytes))) GB")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let rate = store.rate {
                    // 十进制 MB/s
                    Text("↑ \(rate.writeBytesPerSecond / 1_000_000, format: .number.precision(.fractionLength(1))) ↓ \(rate.readBytesPerSecond / 1_000_000, format: .number.precision(.fractionLength(1))) MB/s")
                        .font(.system(size: 22, weight: .semibold).monospacedDigit())
                }

                if !store.history.isEmpty {
                    CurveCanvas(
                        series: [
                            store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.write) },
                            store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.read) },
                        ],
                        colors: [writeColor, readColor]
                    )
                    HStack(spacing: 12) {
                        legendDot(writeColor, "写入")
                        legendDot(readColor, "读取")
                        Spacer()
                        Text(curveWindowLabel(curveWindow)).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("采样中…").foregroundStyle(.secondary)
            }
        }
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct GPUPanel: View {
    @ObservedObject private var themeMgr = ThemeManager.shared
    @AppStorage("module.color.gpu") private var colorKey = ""
    @ObservedObject var store: GPUStore
    @AppStorage("popover.curveWindow") private var curveWindow = 60

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("GPU")
                Spacer()
                if let utilization = store.metrics?.utilizationPercent {
                    Text("\(utilization, format: .number.precision(.fractionLength(0)))%")
                        .font(.system(size: 28, weight: .semibold).monospacedDigit())
                        .foregroundStyle(usageTint(utilization).color)
                }
            }
            .padding(.bottom, 4)
            if let utilization = store.metrics?.utilizationPercent {
                CurveCanvas(
                    series: [store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.utilization) }],
                    colors: [moduleAccent(colorKey, fallback: Theme.accent)],
                    fillFirst: true,
                    domain: 0...100
                )
                HStack {
                    Spacer()
                    Text(curveWindowLabel(curveWindow)).font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                Text("采样中…").foregroundStyle(.secondary)
            }
            if let memory = store.metrics?.memoryBytes {
                HStack {
                    Text("显存估算").font(.caption)
                    Spacer()
                    Text("\(MemoryUsage.gigabytes(memory), format: .number.precision(.fractionLength(2))) GB")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text("Apple Silicon GPU 占用系统内存近似值")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
