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
    private var statusItems: [NSStatusItem] = []
    private var popovers: [NSPopover] = []
    // R2：NSHostingController 懒创建——首次点开 popover 才加载 SwiftUI，稳态内存不入 SwiftUI/Charts 页
    private var popoverModules: [AppSettings.Module] = []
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
    private var lastProbeTitle: String = ""
    #if canImport(Sparkle)
    // 启动时即初始化 updater（自动周期检查）
    private let updaterWarmup = AppUpdater.isAvailable
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)
        applySettings()

        NSLog("istatus: %d status items created", statusItems.count)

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
            self?.refreshMenuBar(module: .disk)
        }
        netPathMonitor.pathUpdateHandler = { [weak self] _ in
            DispatchQueue.main.async {
                Shared.netStore.update()
                self?.refreshMenuBar(module: .net)
            }
        }
        netPathMonitor.start(queue: DispatchQueue(label: "istatus.netpath"))
        Shared.probeStore.onChange = { [weak self] in self?.refreshMenuBar(module: .probe) }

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

    // 每模块一个具名调度器 handler：关闭模块 = unregister → Reader 停止采样
    private func registerModuleHandler(_ module: AppSettings.Module) {
        let refresh = { [weak self] in self?.refreshMenuBar(module: module) }
        switch module {
        case .cpu: scheduler.register(.throughput, key: "cpu") { Shared.cpuStore.update(); refresh() }
        case .ram: scheduler.register(.capacity, key: "ram") { Shared.ramStore.update(); refresh() }
        case .net: scheduler.register(.throughput, key: "net") { Shared.netStore.update(); refresh() }
        case .load: scheduler.register(.capacity, key: "load") { Shared.loadStore.update(); refresh() }
        case .disk:
            scheduler.register(.throughput, key: "disk") { Shared.diskStore.updateIO(); refresh() }
            scheduler.register(.capacity, key: "disk") { Shared.diskStore.updateCapacity(); refresh() }
        case .gpu: scheduler.register(.throughput, key: "gpu") { Shared.gpuStore.update(); refresh() }
        case .probe: break // 拨测自驱动（每目标单发计时器，ProbeStore.onChange 刷标题），不占模块采样桶
        }
    }

    private func applySettings() {
        let settings = AppSettings.shared
        scheduler.setRateOverride(settings.rateOverride)

        // 拨测目标每次设置变更都重载（增删改即时生效）；无目标时隐藏菜单栏项（R4）
        let probeTargets = ProbeTargetBook.shared.targets
        Shared.probeStore.reload(targets: probeTargets)
        var enabled = AppSettings.Module.allCases.filter { settings.isEnabled($0) }
        if probeTargets.isEmpty { enabled.removeAll { $0 == .probe } }
        // 开关集合没变时只刷新标题（显示格式切换），不动状态栏项
        guard enabled != enabledModules else {
            refreshMenuBar()
            return
        }
        enabledModules = enabled
        for module in AppSettings.Module.allCases {
            scheduler.unregister(key: module.rawValue)
        }
        for module in enabled {
            registerModuleHandler(module)
        }

        statusItems.forEach { NSStatusBar.system.removeStatusItem($0) }
        statusItems.removeAll()
        popovers.removeAll()
        popoverModules.removeAll()
        trayViews.removeAll()
        lastSnapshots.removeAll()
        lastProbeTitle = ""
        for (index, module) in enabled.enumerated() {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            guard let button = item.button else { continue }
            button.identifier = NSUserInterfaceItemIdentifier("istatus-status-\(module.rawValue)")
            button.tag = index
            button.target = self
            button.action = #selector(togglePopover(_:))
            if module != .probe {
                // 两行托盘视图撑满按钮；宽度按快照内容算，写进 item.length（R1）
                let tray = TrayItemView(frame: button.bounds)
                tray.autoresizingMask = [.width, .height]
                button.attributedTitle = NSAttributedString()
                button.addSubview(tray)
                trayViews[module] = tray
            }
            statusItems.append(item)

            let popover = NSPopover()
            popover.contentSize = NSSize(width: 300, height: 420)
            popover.behavior = .transient
            popover.delegate = self
            popovers.append(popover)
            popoverModules.append(module)
        }
        refreshMenuBar(force: true)
    }

    private func refreshMenuBar(module: AppSettings.Module? = nil, force: Bool = false) {
        // 拨测项保持文字摘要（R2）；其余模块两行视图按快照去重刷新（R1/R3）
        // force 用于状态项重建后回填
        for (index, m) in enabledModules.enumerated() where index < statusItems.count && (module == nil || module == m) {
            if m == .probe {
                let title = probeTitle()
                if !force, lastProbeTitle == title.string { continue }
                lastProbeTitle = title.string
                statusItems[index].button?.attributedTitle = title
                continue
            }
            let snap = TraySnapshots.snapshot(for: m)
            if !force, lastSnapshots[m] == snap { continue }
            lastSnapshots[m] = snap
            if let tray = trayViews[m] {
                tray.apply(snap)
                statusItems[index].length = tray.desiredWidth
            }
        }
    }

    @objc private func togglePopover(_ sender: NSButton) {
        guard popovers.indices.contains(sender.tag) else { return }
        let popover = popovers[sender.tag]
        if popover.contentViewController == nil {
            popover.contentViewController = NSHostingController(rootView: PopoverRoot(module: popoverModules[sender.tag]))
        }
        if popover.isShown {
            popover.performClose(nil)
        } else {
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
        switch status {
        case .normal: return Color(oneDarkHex: OneDark.green)
        case .timeout: return Color(oneDarkHex: OneDark.yellow)
        case .failure: return Color(oneDarkHex: OneDark.red)
        case nil: return Color(oneDarkHex: OneDark.gray)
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

// ---- 菜单栏项文字：拨测摘要（其余模块两行视图见 TrayItemView / TraySnapshots）----

private let menuBarFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)

private func nsColor(_ palette: UsagePalette) -> NSColor {
    NSColor(srgbRed: palette.red, green: palette.green, blue: palette.blue, alpha: 1)
}

// 拨测摘要：任一失败（红）/任一超时（黄）/全部正常显示最大延迟（绿），一眼看出是否有异常。
private func probeTitle() -> NSAttributedString {
    let base: [NSAttributedString.Key: Any] = [
        .font: menuBarFont,
        .foregroundColor: NSColor.labelColor,
    ]
    let statuses = ProbeTargetBook.shared.targets.compactMap { Shared.probeStore.results[$0.id] }
    func title(_ text: String, palette: UsagePalette?) -> NSAttributedString {
        let text = NSMutableAttributedString(string: text, attributes: base)
        if let palette {
            // 着色「拨测 」之后的部分
            text.addAttribute(.foregroundColor, value: nsColor(palette), range: NSRange(location: 3, length: text.length - 3))
        }
        return text
    }
    guard !statuses.isEmpty else {
        return title("拨测 —", palette: nil)
    }
    if statuses.contains(where: { if case .failure = $0 { return true }; return false }) {
        return title("拨测 失败", palette: .high)
    }
    if statuses.contains(where: { if case .timeout = $0 { return true }; return false }) {
        return title("拨测 超时", palette: .medium)
    }
    let maxLatency = statuses.compactMap { if case .normal(let ms) = $0 { return ms }; return nil }.max() ?? 0
    return title(String(format: "拨测 %.0fms", maxLatency), palette: .low)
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

// App 层 One Dark 主题色（hex 常量见 IstatusCore.OneDark）。One Dark 为深色主题，
// 面板底色深浅色模式同用一套深色，浅色适配留 v2；文字仍走 .primary/.secondary 语义色自动适配。
private enum Theme {
    static let accent = Color(oneDarkHex: OneDark.blue)          // #61afef 曲线 accent
    static let down = Color(oneDarkHex: OneDark.cyan)            // #56b6c2 网络下行
    static let write = Color(oneDarkHex: OneDark.green)          // #98c379 磁盘写入
    static let sectionTitle = Color(oneDarkHex: OneDark.gray)    // #5c6370 分组标题
    static let track = Color(oneDarkHex: OneDark.trackGray)      // #3e4451 进度条轨道
    static let background = Color(oneDarkHex: OneDark.background) // #282c34 面板底色
}

// 曲线窗口档位标签（60 秒 / 5 分钟），面板底部 caption 与切换控件共用。
func curveWindowLabel(_ window: Int) -> String {
    window == 60 ? "60 秒" : "5 分钟"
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
                        .foregroundStyle(usagePalette(sample.total).color)
                }
            }
            .padding(.bottom, 4)
            if let sample = store.sample {
                CurveCanvas(
                    series: [store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.percent) }],
                    colors: [Theme.accent],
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
                                    .fill(usagePalette(core.percent).color)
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
                        .foregroundStyle(usagePalette(ratio(sample)).color)
                }
            }
            .padding(.bottom, 4)
            if let sample = store.sample {
                let total = MemoryUsage.gigabytes(sample.totalBytes)
                CurveCanvas(
                    series: [store.series(window: TimeInterval(curveWindow)).map { ($0.date, MemoryUsage.gigabytes($0.usedBytes)) }],
                    colors: [Theme.accent],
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
    @ObservedObject var store: NetStore
    @AppStorage("popover.curveWindow") private var curveWindow = 60
    // 上行蓝、下行青（One Dark：#61afef / #56b6c2）
    private let upColor = Theme.accent
    private let downColor = Theme.down

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("网络")
                Spacer()
                if let rate = store.sample {
                    // 十进制 MB/s
                    Text("↑ \(rate.upBytesPerSecond / 1_000_000, format: .number.precision(.fractionLength(1))) ↓ \(rate.downBytesPerSecond / 1_000_000, format: .number.precision(.fractionLength(1))) MB/s")
                        .font(.system(size: 22, weight: .semibold).monospacedDigit())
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
                        .foregroundStyle(usagePalette(sample.usagePercent).color)
                }
            }
            .padding(.bottom, 4)
            if let sample = store.sample {
                let tint = usagePalette(sample.usagePercent).color
                CurveCanvas(
                    series: [store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.load1) }],
                    colors: [Theme.accent],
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
    @ObservedObject var store: DiskStore
    @AppStorage("popover.curveWindow") private var curveWindow = 60
    // 写入绿、读取蓝（One Dark：#98c379 / #61afef）
    private let writeColor = Theme.write
    private let readColor = Theme.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("磁盘")
                Spacer()
                if let capacity = store.capacity {
                    Text("\(MemoryUsage.gigabytes(capacity.usedBytes), format: .number.precision(.fractionLength(1))) GB")
                        .font(.system(size: 28, weight: .semibold).monospacedDigit())
                        .foregroundStyle(usagePalette(capacity.usagePercent).color)
                }
            }
            .padding(.bottom, 4)
            if let capacity = store.capacity {
                let percent = capacity.usagePercent
                let tint = usagePalette(percent).color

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
                        .foregroundStyle(usagePalette(utilization).color)
                }
            }
            .padding(.bottom, 4)
            if let utilization = store.metrics?.utilizationPercent {
                CurveCanvas(
                    series: [store.series(window: TimeInterval(curveWindow)).map { ($0.date, $0.utilization) }],
                    colors: [Theme.accent],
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
