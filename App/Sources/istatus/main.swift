import AppKit
import SwiftUI
import Charts
import IOKit.ps
import IstatusCore
import CPU
import RAM
import Net
import Load
import Disk
import GPU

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
    ]

    static func panel(for module: AppSettings.Module) -> AnyView {
        panels[AppSettings.Module.allCases.firstIndex(of: module)!]
    }
}

// 每模块一个菜单栏项：title 产出该项文字/图形（读显示格式设置）。
enum StatusItemRegistry {
    static let titles: [AppSettings.Module: () -> NSAttributedString] = [
        .cpu: cpuTitle,
        .ram: ramTitle,
        .net: netTitle,
        .load: loadTitle,
        .disk: diskTitle,
        .gpu: gpuTitle,
    ]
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
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let scheduler = Shared.scheduler
    private var statusItems: [NSStatusItem] = []
    private var popovers: [NSPopover] = []
    private var clock: DispatchSourceTimer?
    private var enabledModules: [AppSettings.Module] = []
    private var settingsObserver: NSObjectProtocol?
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

        // 驱动时钟：1s 粒度喂 tick，桶间隔由调度器按倍率/快档决定
        let clock = DispatchSource.makeTimerSource(queue: .main)
        clock.schedule(deadline: .now() + 1, repeating: 1)
        clock.setEventHandler { [weak scheduler] in
            guard let scheduler else { return }
            if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
               let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() {
                scheduler.setPower(source as String == kIOPSBatteryPowerValue ? .battery : .ac)
            }
            scheduler.tick(at: Double(DispatchTime.now().uptimeNanoseconds) / 1e9)
        }
        clock.resume()
        self.clock = clock
    }

    private func openSettings() {
        SettingsWindowOpener.open()
    }

    // 每模块一个具名调度器 handler：关闭模块 = unregister → Reader 停止采样
    private func registerModuleHandler(_ module: AppSettings.Module) {
        let refresh = { [weak self] in self?.refreshMenuBar() }
        switch module {
        case .cpu: scheduler.register(.throughput, key: "cpu") { Shared.cpuStore.update(); refresh() }
        case .ram: scheduler.register(.capacity, key: "ram") { Shared.ramStore.update(); refresh() }
        case .net: scheduler.register(.throughput, key: "net") { Shared.netStore.update(); refresh() }
        case .load: scheduler.register(.capacity, key: "load") { Shared.loadStore.update(); refresh() }
        case .disk:
            scheduler.register(.throughput, key: "disk") { Shared.diskStore.updateIO(); refresh() }
            scheduler.register(.capacity, key: "disk") { Shared.diskStore.updateCapacity(); refresh() }
        case .gpu: scheduler.register(.throughput, key: "gpu") { Shared.gpuStore.update(); refresh() }
        }
    }

    private func applySettings() {
        let settings = AppSettings.shared
        scheduler.setRateOverride(settings.rateOverride)

        let enabled = AppSettings.Module.allCases.filter { settings.isEnabled($0) }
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
        for (index, module) in enabled.enumerated() {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            guard let button = item.button else { continue }
            button.identifier = NSUserInterfaceItemIdentifier("istatus-status-\(module.rawValue)")
            button.tag = index
            button.target = self
            button.action = #selector(togglePopover(_:))
            statusItems.append(item)

            let popover = NSPopover()
            popover.contentSize = NSSize(width: 300, height: 420)
            popover.behavior = .transient
            popover.contentViewController = NSHostingController(rootView: PopoverRoot(module: module))
            popover.delegate = self
            popovers.append(popover)
        }
        refreshMenuBar()
    }

    private func refreshMenuBar() {
        // 每模块独立项：CPU 进度条图形+百分比（填充按比例着色）、RAM 文字 GB、网络 ↑↓ 文字
        for (index, module) in enabledModules.enumerated() where index < statusItems.count {
            statusItems[index].button?.attributedTitle = (StatusItemRegistry.titles[module] ?? { NSAttributedString() })()
        }
    }

    @objc private func togglePopover(_ sender: NSButton) {
        guard popovers.indices.contains(sender.tag) else { return }
        let popover = popovers[sender.tag]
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

// 面板顶部档位提示：快档 1s/10s 或慢档 ×5/×10。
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

// ---- 菜单栏项文字：CPU（进度条图形+百分比，填充按比例着色）/ RAM / 网络 ----

private let menuBarFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)

private func nsColor(_ palette: UsagePalette) -> NSColor {
    NSColor(srgbRed: palette.red, green: palette.green, blue: palette.blue, alpha: 1)
}

private func cpuTitle() -> NSAttributedString {
    let base: [NSAttributedString.Key: Any] = [
        .font: menuBarFont,
        .foregroundColor: NSColor.labelColor,
    ]
    guard let cpu = Shared.cpuStore.sample?.total else {
        return NSAttributedString(string: "CPU —", attributes: base)
    }
    // 文字格式：纯文字百分比，不带进度条图形
    if AppSettings.shared.format(.cpu) == .text {
        return NSAttributedString(string: "CPU \(String(format: "%.0f%%", cpu))", attributes: base)
    }
    let segments = 10
    let filled = min(segments, Int((cpu / 100 * Double(segments)).rounded()))
    let bar = String(repeating: "▰", count: filled) + String(repeating: "▱", count: segments - filled)
    let text = NSMutableAttributedString(string: "\(bar) \(String(format: "%.0f%%", cpu))", attributes: base)
    let range = (text.string as NSString).range(of: bar)
    if range.location != NSNotFound {
        text.addAttribute(.foregroundColor, value: nsColor(usagePalette(cpu)), range: range)
    }
    return text
}

private func ramTitle() -> NSAttributedString {
    let base: [NSAttributedString.Key: Any] = [
        .font: menuBarFont,
        .foregroundColor: NSColor.labelColor,
    ]
    guard let sample = Shared.ramStore.sample else {
        return NSAttributedString(string: "RAM —", attributes: base)
    }
    return NSAttributedString(string: "RAM \(String(format: "%.1f", MemoryUsage.gigabytes(sample.usage.used)))GB", attributes: base)
}

private func netTitle() -> NSAttributedString {
    let base: [NSAttributedString.Key: Any] = [
        .font: menuBarFont,
        .foregroundColor: NSColor.labelColor,
    ]
    guard let rate = Shared.netStore.sample else {
        return NSAttributedString(string: "↑— ↓—MB/s", attributes: base)
    }
    // 十进制 MB/s
    return NSAttributedString(string: String(format: "↑%.1f ↓%.1fMB/s", rate.upBytesPerSecond / 1_000_000, rate.downBytesPerSecond / 1_000_000), attributes: base)
}

private func loadTitle() -> NSAttributedString {
    let base: [NSAttributedString.Key: Any] = [
        .font: menuBarFont,
        .foregroundColor: NSColor.labelColor,
    ]
    guard let sample = Shared.loadStore.sample else {
        return NSAttributedString(string: "负载 —", attributes: base)
    }
    let value = String(format: "%.1f", sample.averages.load1)
    let text = NSMutableAttributedString(string: "负载 \(value)", attributes: base)
    // 数值按 load1/核数 比例着色（文字格式不着色）
    let range = AppSettings.shared.format(.load) == .graphic ? (text.string as NSString).range(of: value) : NSRange(location: NSNotFound, length: 0)
    if range.location != NSNotFound {
        text.addAttribute(.foregroundColor, value: nsColor(usagePalette(sample.usagePercent)), range: range)
    }
    return text
}

private func diskTitle() -> NSAttributedString {
    let base: [NSAttributedString.Key: Any] = [
        .font: menuBarFont,
        .foregroundColor: NSColor.labelColor,
    ]
    // 有 IO 读数显示读写速率（写↑/读↓）；无读数回退容量百分比
    if let rate = Shared.diskStore.rate {
        return NSAttributedString(string: String(format: "磁盘 ↑%.1f ↓%.1fMB/s", rate.writeBytesPerSecond / 1_000_000, rate.readBytesPerSecond / 1_000_000), attributes: base)
    }
    guard let capacity = Shared.diskStore.capacity else {
        return NSAttributedString(string: "磁盘 —", attributes: base)
    }
    return NSAttributedString(string: String(format: "磁盘 %.0f%%", capacity.usagePercent), attributes: base)
}

private func gpuTitle() -> NSAttributedString {
    let base: [NSAttributedString.Key: Any] = [
        .font: menuBarFont,
        .foregroundColor: NSColor.labelColor,
    ]
    guard let utilization = Shared.gpuStore.metrics?.utilizationPercent else {
        return NSAttributedString(string: "GPU —", attributes: base)
    }
    let value = String(format: "%.0f%%", utilization)
    let text = NSMutableAttributedString(string: "GPU \(value)", attributes: base)
    // 百分比按 usagePalette 比例着色（文字格式不着色）
    let range = AppSettings.shared.format(.gpu) == .graphic ? (text.string as NSString).range(of: value) : NSRange(location: NSNotFound, length: 0)
    if range.location != NSNotFound {
        text.addAttribute(.foregroundColor, value: nsColor(usagePalette(utilization)), range: range)
    }
    return text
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
                Chart(store.series(window: TimeInterval(curveWindow)), id: \.date) { point in
                    AreaMark(
                        x: .value("时间", point.date),
                        y: .value("CPU", point.percent)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(Theme.accent.opacity(0.15))
                    LineMark(
                        x: .value("时间", point.date),
                        y: .value("CPU", point.percent)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(Theme.accent)
                }
                .chartYScale(domain: 0...100)
                .frame(height: 90)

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
                Chart(store.series(window: TimeInterval(curveWindow)), id: \.date) { point in
                    AreaMark(
                        x: .value("时间", point.date),
                        y: .value("内存", MemoryUsage.gigabytes(point.usedBytes))
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(Theme.accent.opacity(0.15))
                    LineMark(
                        x: .value("时间", point.date),
                        y: .value("内存", MemoryUsage.gigabytes(point.usedBytes))
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(Theme.accent)
                }
                .chartYScale(domain: 0...total)
                .frame(height: 90)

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
                Chart(store.series(window: TimeInterval(curveWindow)), id: \.date) { point in
                    LineMark(
                        x: .value("时间", point.date),
                        y: .value("上行", point.up),
                        series: .value("上行", "up")
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(upColor)
                    LineMark(
                        x: .value("时间", point.date),
                        y: .value("下行", point.down),
                        series: .value("下行", "down")
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(downColor)
                }
                .frame(height: 90)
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
                Chart(store.series(window: TimeInterval(curveWindow)), id: \.date) { point in
                    AreaMark(
                        x: .value("时间", point.date),
                        y: .value("负载", point.load1)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(Theme.accent.opacity(0.15))
                    LineMark(
                        x: .value("时间", point.date),
                        y: .value("负载", point.load1)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(Theme.accent)
                }
                .frame(height: 90)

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
                    Chart(store.series(window: TimeInterval(curveWindow)), id: \.date) { point in
                        LineMark(
                            x: .value("时间", point.date),
                            y: .value("写入", point.write),
                            series: .value("写入", "write")
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(writeColor)
                        LineMark(
                            x: .value("时间", point.date),
                            y: .value("读取", point.read),
                            series: .value("读取", "read")
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(readColor)
                    }
                    .frame(height: 90)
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
                Chart(store.series(window: TimeInterval(curveWindow)), id: \.date) { point in
                    AreaMark(
                        x: .value("时间", point.date),
                        y: .value("GPU", point.utilization)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(Theme.accent.opacity(0.15))
                    LineMark(
                        x: .value("时间", point.date),
                        y: .value("GPU", point.utilization)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(Theme.accent)
                }
                .chartYScale(domain: 0...100)
                .frame(height: 90)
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
