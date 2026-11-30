import AppKit
import SwiftUI
import IstatusCore
import Probe

// 设置窗口（方向二「命令台」版式）：近黑双栏，左分类右表单，数值右对齐。
// @AppStorage 与 AppSettings 写同一批 UserDefaults key，改即生效（AppDelegate 观察默认库变化）。

struct SettingsView: View {
    private enum Tab: String, CaseIterable, Identifiable {
        case modules = "模块", tray = "托盘", appearance = "主题", scheduler = "调度", probe = "拨测"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .modules: return "square.grid.2x2"
            case .tray: return "menubar.dock.rectangle"
            case .appearance: return "paintpalette"
            case .scheduler: return "timer"
            case .probe: return "dot.radiowaves.left.and.right"
            }
        }
    }

    @State private var tab: Tab = .modules

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            Group {
                switch tab {
                case .modules: ModulesPage()
                case .tray: TrayPage()
                case .appearance: AppearancePage()
                case .scheduler: SchedulerPage()
                case .probe: ProbePage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(20)
        }
        .frame(width: 700, height: 480)
        .formStyle(.grouped)
        .background(Color(red: 0.12, green: 0.12, blue: 0.13))
        .preferredColorScheme(.dark)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("istatus 设置")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(12)
            ForEach(Tab.allCases) { item in
                Button {
                    tab = item
                } label: {
                    Label(item.rawValue, systemImage: item.symbol)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(tab == item ? Color.white.opacity(0.12) : .clear)
                .foregroundStyle(tab == item ? .primary : .secondary)
            }
            Spacer()
            Text("面板内按 ⌘ , 打开本窗口 · 改动即生效")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(12)
        }
        .frame(width: 140)
        .background(Color.white.opacity(0.03))
    }
}

// MARK: - 模块页（开关 + 显示格式，现状保留）

struct ModulesPage: View {
    @AppStorage("module.enabled.cpu") private var cpuEnabled = true
    @AppStorage("module.enabled.ram") private var ramEnabled = true
    @AppStorage("module.enabled.net") private var netEnabled = true
    @AppStorage("module.enabled.load") private var loadEnabled = true
    @AppStorage("module.enabled.disk") private var diskEnabled = true
    @AppStorage("module.enabled.gpu") private var gpuEnabled = true
    @AppStorage("module.enabled.probe") private var probeEnabled = true

    @AppStorage("module.format.cpu") private var cpuFormat = AppSettings.DisplayFormat.graphic.rawValue
    @AppStorage("module.format.ram") private var ramFormat = AppSettings.DisplayFormat.text.rawValue
    @AppStorage("module.format.net") private var netFormat = AppSettings.DisplayFormat.text.rawValue
    @AppStorage("module.format.load") private var loadFormat = AppSettings.DisplayFormat.text.rawValue
    @AppStorage("module.format.disk") private var diskFormat = AppSettings.DisplayFormat.text.rawValue
    @AppStorage("module.format.gpu") private var gpuFormat = AppSettings.DisplayFormat.text.rawValue

    var body: some View {
        Form {
            Section {
                moduleRow("CPU", $cpuEnabled, $cpuFormat)
                moduleRow("内存", $ramEnabled, $ramFormat)
                moduleRow("网络", $netEnabled, $netFormat)
                moduleRow("负载", $loadEnabled, $loadFormat)
                moduleRow("磁盘", $diskEnabled, $diskFormat)
                moduleRow("GPU", $gpuEnabled, $gpuFormat)
                Toggle("拨测", isOn: $probeEnabled)
            } header: {
                pageHeader("模块开关与显示格式", "module.enabled.* / module.format.*")
            }
        }
    }

    private func moduleRow(_ name: String, _ enabled: Binding<Bool>, _ format: Binding<String>) -> some View {
        HStack {
            Toggle(name, isOn: enabled)
            Spacer()
            Picker("显示", selection: format) {
                Text("文字").tag(AppSettings.DisplayFormat.text.rawValue)
                Text("图形").tag(AppSettings.DisplayFormat.graphic.rawValue)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 140)
            .disabled(!enabled.wrappedValue)
        }
    }
}

func pageHeader(_ title: String, _ key: String? = nil) -> some View {
    VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.system(size: 13, weight: .semibold))
        if let key {
            Text(key).font(.caption2.monospaced()).foregroundStyle(.secondary)
        }
    }
    .padding(.bottom, 2)
}

// MARK: - 托盘页（模块顺序 / 显隐 / 重绘节流）

// 顺序编辑模型：up/down 排列 + 显隐开关，写 tray.order 与 module.enabled.*
final class ModuleOrderModel: ObservableObject {
    struct Entry: Identifiable {
        let module: AppSettings.Module
        var visible: Bool
        var id: String { module.rawValue }
        var name: String {
            switch module {
            case .cpu: return "CPU"
            case .ram: return "内存 RAM"
            case .net: return "网络 NET"
            case .load: return "负载 LOAD"
            case .disk: return "磁盘 DISK"
            case .gpu: return "GPU"
            case .probe: return "拨测"
            }
        }
    }

    @Published var entries: [Entry] {
        didSet { persist() }
    }

    init() {
        let settings = AppSettings.shared
        entries = settings.moduleOrder.map { Entry(module: $0, visible: settings.isEnabled($0)) }
    }

    private func persist() {
        let settings = AppSettings.shared
        settings.moduleOrder = entries.map(\.module)
        for entry in entries { settings.setEnabled(entry.module, entry.visible) }
    }

    func move(_ entry: Entry, up: Bool) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        let target = up ? index - 1 : index + 1
        guard entries.indices.contains(target) else { return }
        entries.swapAt(index, target)
    }
}

struct TrayPage: View {
    @StateObject private var order = ModuleOrderModel()
    @AppStorage("tray.interval") private var trayInterval = 15

    var body: some View {
        Form {
            Section {
                ForEach(order.entries) { entry in
                    HStack {
                        Toggle(entry.name, isOn: binding(for: entry))
                        Spacer()
                        Button {
                            order.move(entry, up: true)
                        } label: { Image(systemName: "chevron.up") }
                            .buttonStyle(.plain)
                            .disabled(order.entries.first?.id == entry.id)
                        Button {
                            order.move(entry, up: false)
                        } label: { Image(systemName: "chevron.down") }
                            .buttonStyle(.plain)
                            .disabled(order.entries.last?.id == entry.id)
                    }
                }
            } header: {
                pageHeader("托盘模块顺序与显隐", "tray.order / module.enabled.*")
            }
            Section {
                HStack {
                    Text("托盘重绘节流")
                    Spacer()
                    TextField("", value: $trayInterval, format: .number.grouping(.never))
                        .frame(width: 60)
                        .multilineTextAlignment(.trailing)
                    Text("秒").foregroundStyle(.secondary)
                }
                Text("缩短更实时、更耗电；默认 15 秒。").font(.caption).foregroundStyle(.secondary)
            } header: {
                pageHeader("菜单栏刷新", "tray.interval")
            }
        }
    }

    private func binding(for entry: ModuleOrderModel.Entry) -> Binding<Bool> {
        Binding(
            get: { order.entries.first { $0.id == entry.id }?.visible ?? true },
            set: {
                if let index = order.entries.firstIndex(where: { $0.id == entry.id }) {
                    order.entries[index].visible = $0
                }
            }
        )
    }
}

// MARK: - 主题页（主题配色 / 用量三档阈值）

struct AppearancePage: View {
    @AppStorage("appearance.theme") private var theme = AppSettings.ThemeChoice.system.rawValue
    @AppStorage("appearance.warning") private var warning = 50
    @AppStorage("appearance.critical") private var critical = 80

    var body: some View {
        Form {
            Section {
                Picker("托盘与面板主题", selection: $theme) {
                    ForEach(AppSettings.ThemeChoice.allCases, id: \.self) { choice in
                        Text(choice.displayName).tag(choice.rawValue)
                    }
                }
                swatches((AppSettings.ThemeChoice(rawValue: theme) ?? .system).panelPalette)
            } header: {
                pageHeader("主题", "appearance.theme")
            }
            Section {
                HStack {
                    Text("中阈值（黄起）")
                    Spacer()
                    TextField("", value: $warning, format: .number.grouping(.never))
                        .frame(width: 50)
                        .multilineTextAlignment(.trailing)
                    Text("%").foregroundStyle(.secondary)
                }
                HStack {
                    Text("高阈值（红起）")
                    Spacer()
                    TextField("", value: $critical, format: .number.grouping(.never))
                        .frame(width: 50)
                        .multilineTextAlignment(.trailing)
                    Text("%").foregroundStyle(.secondary)
                }
                Text("默认 50% · 80%；作用于托盘数字、面板大数字与进度条的比例着色。")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                pageHeader("用量三档配色阈值", "appearance.warning / appearance.critical")
            }
        }
    }

    private func swatches(_ palette: ThemePalette) -> some View {
        HStack(spacing: 6) {
            swatch(palette.accent, "强调")
            swatch(palette.green, "低")
            swatch(palette.yellow, "中")
            swatch(palette.red, "高")
            swatch(palette.cyan, "下行")
            swatch(palette.background, "底色")
        }
    }

    private func swatch(_ hex: UInt32, _ label: String) -> some View {
        VStack(spacing: 2) {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(red: Double((hex >> 16) & 0xff) / 255,
                            green: Double((hex >> 8) & 0xff) / 255,
                            blue: Double(hex & 0xff) / 255))
                .frame(width: 28, height: 18)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.2)))
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

// MARK: - 调度页（采样倍率 / 档位间隔 / 曲线窗口）

struct SchedulerPage: View {
    @AppStorage("sampling.rateOverride") private var rateOverride = ""
    @AppStorage("popover.curveWindow") private var curveWindow = 60
    @AppStorage("sampling.normal") private var normalInterval = 5
    @AppStorage("sampling.idleAC") private var idleAC = 15
    @AppStorage("sampling.idleBattery") private var idleBattery = 30
    @AppStorage("sampling.idleThreshold") private var idleThreshold = 300

    var body: some View {
        Form {
            Section {
                Picker("采样倍率", selection: $rateOverride) {
                    Text("自适应（常规 ×5 / 省电·电池 ×5 / 空闲 ×15/×30）").tag("")
                    Text("固定 ×1").tag("1")
                    Text("固定 ×5").tag("5")
                    Text("固定 ×10").tag("10")
                }
                Picker("默认曲线窗口", selection: $curveWindow) {
                    Text("60 秒").tag(60)
                    Text("5 分钟").tag(300)
                }
                Text("5 分钟窗口的曲线渲染在后续版本提供，当前仍按 60 秒绘制。")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                pageHeader("采样", "sampling.rateOverride / popover.curveWindow")
            }
            Section {
                intervalRow("常规档间隔", $normalInterval)
                intervalRow("空闲档间隔（插电）", $idleAC)
                intervalRow("空闲档间隔（电池）", $idleBattery)
                intervalRow("空闲判定阈值", $idleThreshold, unit: "秒无输入")
                Text("默认 5 / 15 / 30 秒、阈值 300 秒；空闲档区分插电与电池。面板打开期间固定快档 1s/10s 不受影响。")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                pageHeader("档位间隔", "sampling.normal / sampling.idleAC / sampling.idleBattery / sampling.idleThreshold")
            }
        }
    }

    private func intervalRow(_ label: String, _ value: Binding<Int>, unit: String = "秒") -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("", value: value, format: .number.grouping(.never))
                .frame(width: 60)
                .multilineTextAlignment(.trailing)
            Text(unit).foregroundStyle(.secondary)
        }
    }
}

// MARK: - 拨测页

struct ProbePage: View {
    var body: some View {
        Form {
            ProbeSettingsSection()
        }
    }
}

// 拨测目标增删改（地址、间隔、超时）：绑定 ProbeTargetBook.targets，编辑结束（失焦/回车）才落盘，
// 避免逐键写 UserDefaults 触发探测重排。
struct ProbeSettingsSection: View {
    @ObservedObject private var book = ProbeTargetBook.shared

    var body: some View {
        Section {
            ForEach($book.targets) { $target in
                HStack {
                    if target.proto != .http {
                        TextField("地址", text: $target.host, onEditingChanged: commitOnEnd)
                            .textFieldStyle(.roundedBorder)
                    }
                    Picker("", selection: $target.proto) {
                        ForEach(ProbeProtocol.allCases, id: \.self) { proto in
                            Text(proto.displayName).tag(proto)
                        }
                    }
                    .frame(width: 84)
                    .labelsHidden()
                    .onChange(of: target.proto) { _ in
                        target.port = nil
                        book.touch()
                    }
                    if target.proto != .icmp && target.proto != .http {
                        Text("端口").font(.caption)
                        TextField("", value: Binding(
                            get: { target.port ?? target.proto.defaultPort ?? 0 },
                            set: { target.port = $0 > 0 && $0 <= 65535 ? $0 : nil }
                        ), format: .number.grouping(.never))
                            .frame(width: 54)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: target.port) { _ in book.touch() }
                    }
                    if target.proto == .http {
                        TextField("URL", text: Binding(
                            get: { target.url ?? "" },
                            set: { target.url = $0.isEmpty ? nil : $0 }
                        ), onEditingChanged: commitOnEnd)
                            .textFieldStyle(.roundedBorder)
                        Picker("", selection: $target.useGet) {
                            Text("HEAD").tag(false)
                            Text("GET").tag(true)
                        }
                        .frame(width: 70)
                        .labelsHidden()
                        .onChange(of: target.useGet) { _ in book.touch() }
                    }
                    Text("间隔(s)").font(.caption)
                    TextField("", value: $target.intervalSeconds, format: .number.grouping(.never))
                        .frame(width: 44)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: target.intervalSeconds) { _ in book.touch() }
                    Text("超时(s)").font(.caption)
                    TextField("", value: $target.timeoutSeconds, format: .number.grouping(.never))
                        .frame(width: 44)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: target.timeoutSeconds) { _ in book.touch() }
                    Button {
                        book.remove(target.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .help("删除该目标")
                }
            }
            Button("添加目标") { book.add() }
        } header: {
            pageHeader("拨测目标", "增删改：地址、间隔、超时；改动即触发探测重排")
        }
    }

    private func commitOnEnd(editing: Bool) {
        if !editing { book.save() }
    }
}

// 单例设置窗口（LSUIElement app 无菜单栏 Settings 场景，用 NSWindow 承载 SwiftUI 视图）。
enum SettingsWindowOpener {
    private static var window: NSWindow?

    static func open() {
        if window == nil {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 700, height: 480),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            w.title = "istatus 设置"
            // hosting view 默认按 SwiftUI 理想宽度布局，Form 会撑到窗口外；
            // 四边钉住 contentView 才能让 SwiftUI 拿到真实窗口宽度。
            let host = NSHostingView(rootView: SettingsView())
            host.translatesAutoresizingMaskIntoConstraints = false
            w.contentView = host
            if let content = host.superview {
                NSLayoutConstraint.activate([
                    host.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                    host.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                    host.topAnchor.constraint(equalTo: content.topAnchor),
                    host.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                ])
            }
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
