import AppKit
import SwiftUI
import UniformTypeIdentifiers
import IstatusCore
import Probe

extension Color {
    init(hexValue hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xff) / 255,
            green: Double((hex >> 8) & 0xff) / 255,
            blue: Double(hex & 0xff) / 255
        )
    }
}

// 设置窗口（方向二「命令台」版式）：近黑双栏，左分类右表单，数值右对齐。
// @AppStorage 与 AppSettings 写同一批 UserDefaults key，改即生效（AppDelegate 观察默认库变化）。

struct SettingsView: View {
    private enum Tab: String, CaseIterable, Identifiable {
        case trayModules = "托盘模块", appearance = "主题", scheduler = "调度", probe = "拨测"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .trayModules: return "menubar.dock.rectangle"
            case .appearance: return "paintpalette"
            case .scheduler: return "timer"
            case .probe: return "dot.radiowaves.left.and.right"
            }
        }
    }

    @State private var tab: Tab = .trayModules

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            Group {
                switch tab {
                case .trayModules: TrayModulesPage()
                case .appearance: AppearancePage()
                case .scheduler: SchedulerPage()
                case .probe: ProbePage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(20)
        }
        .frame(minWidth: 700, maxWidth: .infinity, minHeight: 400, maxHeight: .infinity)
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

// MARK: - 托盘模块页（每模块一行：启用 + 排序 + 显示格式 + 主色；页底托盘刷新间隔）

func pageHeader(_ title: String, _ key: String? = nil) -> some View {
    VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        if let key, !key.contains(".") {
            Text(key).font(.caption2).foregroundStyle(.secondary)
        }
    }
    .padding(.bottom, 2)
}

// hex == nil：「跟随主题」用空心灰环
func colorSwatch(_ hex: UInt32?) -> NSImage {
    let image = NSImage(size: NSSize(width: 10, height: 10), flipped: false) { rect in
        guard let hex else {
            NSColor.secondaryLabelColor.setStroke()
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            ring.lineWidth = 1.5
            ring.stroke()
            return true
        }
        NSColor(srgbRed: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255,
                blue: Double(hex & 0xff) / 255, alpha: 1).setFill()
        NSBezierPath(ovalIn: rect).fill()
        return true
    }
    image.isTemplate = false
    return image
}

// 预置主色板（One Dark 谱系）；「跟随主题」= color 为 nil
let moduleColorPresets: [(UInt32, String)] = [
    (0x61afef, "蓝"), (0x56b6c2, "青"), (0x1a7a34, "绿"), (0xe5c07b, "黄"),
    (0xd19a66, "橙"), (0xe06c75, "红"), (0xc678dd, "紫"), (0xef8fa3, "粉"),
]

// SwiftUI Menu 在 macOS 上点开时才临时生成 NSMenu，菜单项图标实机不显示；
// 直接用 NSPopUpButton，NSMenuItem.image 按原色绘制非模板位图
struct ColorPopUp: NSViewRepresentable {
    @Binding var color: UInt32?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.controlSize = .small
        button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        for (hex, name) in [(UInt32?.none, "跟随主题")] + moduleColorPresets.map({ (Optional($0.0), $0.1) }) {
            let item = NSMenuItem(title: name, action: nil, keyEquivalent: "")
            item.image = colorSwatch(hex)
            button.menu?.addItem(item)
        }
        button.target = context.coordinator
        button.action = #selector(Coordinator.changed(_:))
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        // 0 =「跟随主题」；不在预置里的颜色同样落到 0，与旧标签显示一致
        button.selectItem(at: color.flatMap { c in moduleColorPresets.firstIndex { $0.0 == c }.map { $0 + 1 } } ?? 0)
    }

    final class Coordinator: NSObject {
        var parent: ColorPopUp
        init(_ parent: ColorPopUp) { self.parent = parent }
        @objc func changed(_ sender: NSPopUpButton) {
            let index = sender.indexOfSelectedItem
            parent.color = index <= 0 ? nil : moduleColorPresets[index - 1].0
        }
    }
}

// 顺序编辑模型：up/down 排列 + 行内启用开关（写 module.enabled.*，语义不变）+ 格式与主色
final class ModuleOrderModel: ObservableObject {
    struct Entry: Identifiable {
        let module: AppSettings.Module
        var visible: Bool
        var format: AppSettings.DisplayFormat
        var color: UInt32?
        var id: String { module.rawValue }
        var name: String {
            switch module {
            case .cpu: return "CPU"
            case .ram: return "内存"
            case .net: return "网络"
            case .load: return "负载"
            case .disk: return "磁盘"
            case .gpu: return "GPU"
            case .probe: return "拨测"
            }
        }
    }

    @Published var entries: [Entry] {
        didSet { persist(previous: oldValue) }
    }

    init() {
        let settings = AppSettings.shared
        entries = settings.moduleOrder.map {
            Entry(module: $0, visible: settings.isEnabled($0), format: settings.format($0), color: settings.colorHex(for: $0))
        }
    }

    private func persist(previous: [Entry]) {
        let settings = AppSettings.shared
        if entries.map(\.id) != previous.map(\.id) {
            settings.moduleOrder = entries.map(\.module)
        }
        for entry in entries {
            guard let old = previous.first(where: { $0.id == entry.id }) else { continue }
            if entry.visible != old.visible { settings.setEnabled(entry.module, entry.visible) }
            if entry.format != old.format { settings.setFormat(entry.module, entry.format) }
            if entry.color != old.color { settings.setColorHex(entry.color, for: entry.module) }
        }
    }

    func move(_ entry: Entry, up: Bool) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        let target = up ? index - 1 : index + 1
        guard entries.indices.contains(target) else { return }
        entries.swapAt(index, target)
    }
}

private struct ModuleDropDelegate: DropDelegate {
    let target: String
    let order: ModuleOrderModel
    @Binding var draggedModule: String?

    func dropEntered(info: DropInfo) {
        guard let draggedModule, draggedModule != target,
              let from = order.entries.firstIndex(where: { $0.id == draggedModule }),
              let to = order.entries.firstIndex(where: { $0.id == target }) else { return }
        order.entries.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        draggedModule = nil
        return true
    }
}

struct TrayModulesPage: View {
    @StateObject private var order = ModuleOrderModel()
    @State private var draggedModule: String?
    @AppStorage("tray.interval") private var trayInterval = 15
    @AppStorage("tray.barMode") private var barMode = MenuBarLayout.Mode.single.rawValue

    var body: some View {
        Form {
            Section {
                Picker("菜单栏模式", selection: $barMode) {
                    Text("单独显示").tag(MenuBarLayout.Mode.single.rawValue)
                    Text("合并为一项").tag(MenuBarLayout.Mode.combined.rawValue)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                orderPreview
            } header: {
                pageHeader("菜单栏", "tray.barMode")
            }
            Section {
                // 单行容器 + 固定 30pt 行高：grouped Form 每行自带上下内边距，逐行放会撑到 41pt
                VStack(spacing: 0) {
                    ForEach($order.entries) { $entry in
                        moduleRow($entry)
                            .frame(height: 30)
                            .contentShape(Rectangle())
                            .onDrop(of: [.text], delegate: ModuleDropDelegate(target: entry.id, order: order, draggedModule: $draggedModule))
                        if entry.id != order.entries.last?.id { Divider() }
                    }
                }
            } header: {
                pageHeader("托盘模块", "tray.order / module.enabled.* / module.format.* / module.color.*")
            }
            .controlSize(.small)
            .environment(\.defaultMinListRowHeight, 28)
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

    // 顺序预览：单独 = 一模块一枚胶囊；合并 = 连体胶囊、模块间 0.5px 竖线（稿 v3 `.ostrip.combo`）
    private var orderPreview: some View {
        let combined = barMode == MenuBarLayout.Mode.combined.rawValue
        let shown = order.entries.filter(\.visible)
        let fill = Color(white: 0.5).opacity(0.12)
        return HStack(spacing: combined ? 0 : 6) {
            ForEach(shown) { entry in
                Text(entry.name)
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(combined ? Color.clear : fill, in: RoundedRectangle(cornerRadius: 5))
                    .overlay(alignment: .leading) {
                        if combined && entry.id != shown.first?.id {
                            Rectangle().fill(Color(white: 0.5).opacity(0.4)).frame(width: 0.5, height: 12)
                        }
                    }
            }
        }
        .background(combined ? fill : Color.clear, in: RoundedRectangle(cornerRadius: 5))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("菜单栏顺序预览")
    }

    // 每模块一行 = 启用 + 上下移 + 文字/图形 + 主色；拨测行只有启用 + 排序（无格式与主色）
    private func moduleRow(_ entry: Binding<ModuleOrderModel.Entry>) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondary)
                .help("拖动调整顺序")
                .accessibilityLabel("拖动调整\(entry.wrappedValue.name)顺序")
                .onDrag {
                    draggedModule = entry.wrappedValue.id
                    return NSItemProvider(object: entry.wrappedValue.id as NSString)
                }
            Toggle(entry.wrappedValue.name, isOn: entry.visible)
            Spacer()
            if entry.wrappedValue.module != .probe && entry.wrappedValue.module != .disk {
                Picker("显示", selection: entry.format) {
                    Text("文字").tag(AppSettings.DisplayFormat.text)
                    Text("图形").tag(AppSettings.DisplayFormat.graphic)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 90)
            } else {
                Color.clear.frame(width: 90, height: 1)
            }
            colorMenu(entry)
            Button {
                order.move(entry.wrappedValue, up: true)
            } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.plain)
                .disabled(order.entries.first?.id == entry.wrappedValue.id)
            Button {
                order.move(entry.wrappedValue, up: false)
            } label: { Image(systemName: "chevron.down") }
                .buttonStyle(.plain)
                .disabled(order.entries.last?.id == entry.wrappedValue.id)
        }
    }

    private func colorMenu(_ entry: Binding<ModuleOrderModel.Entry>) -> some View {
        ColorPopUp(color: entry.color)
        .frame(width: 130)
        .accessibilityLabel("\(entry.wrappedValue.name)主色：\(entry.wrappedValue.color.flatMap { color in moduleColorPresets.first { $0.0 == color }?.1 } ?? "跟随主题")")
        .help("选择主色")
    }
}

// MARK: - 主题页（主题配色 / 用量三档阈值）

struct AppearancePage: View {
    @AppStorage("appearance.theme") private var theme = AppSettings.ThemeChoice.system.rawValue
    @AppStorage("appearance.warning") private var warning = 50
    @AppStorage("appearance.critical") private var critical = 80
    @ObservedObject private var themeMgr = ThemeManager.shared

    var body: some View {
        Form {
            Section {
                Picker("托盘与面板主题", selection: $theme) {
                    ForEach(AppSettings.ThemeChoice.allCases, id: \.self) { choice in
                        Text(choice.displayName).tag(choice.rawValue)
                    }
                }
                // 当前主题实际面板色：跟随系统时随外观变化
                swatches(themeMgr.palette)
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
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            w.title = "istatus 设置"
            w.contentMinSize = NSSize(width: 700, height: 400)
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
