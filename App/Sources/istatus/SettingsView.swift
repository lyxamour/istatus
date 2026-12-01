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

extension NSColor {
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(srgbRed: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255, alpha: alpha)
    }
}

// 设置窗口（v3.1 稿）：68pt 图标侧栏 10 页（通用、调度、7 个模块页、合并），模块页右侧 300pt 检查器。
// 跟随系统深浅；@AppStorage 与 AppSettings 写同一批 UserDefaults key，改即生效（AppDelegate 观察默认库变化）。

/// 稿 .app 色板（深 / 浅两套），用动态 NSColor 随窗口外观切换。
private enum Palette {
    static func adaptive(_ dark: NSColor, _ light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }
    static func adaptive(_ dark: UInt32, _ light: UInt32) -> Color { adaptive(NSColor(hex: dark), NSColor(hex: light)) }

    static let side = adaptive(0x2f313c, 0xdcdde3)
    static let sideIcon = adaptive(0xe9e9ee, 0x3a3b42)
    static let insp = adaptive(0x282828, 0xececee)
    static let text = adaptive(0xf2f2f4, 0x1d1d1f)
    static let sub = adaptive(0xa4a4ab, 0x5e5e66)
    static let midNote = adaptive(0xc3c8d6, 0x4d5260)
    // 浮层与下拉条底色不透明（稿 dragtest「浮层底色不透明」）
    static let bar = adaptive(0x3a3a3d, 0xffffff)
    static let barBorder = adaptive(NSColor(hex: 0, alpha: 0.35), NSColor(hex: 0, alpha: 0.16))
    static let box = adaptive(0x1f1f20, 0xffffff)
    static let field = adaptive(NSColor(hex: 0, alpha: 0.28), NSColor(hex: 0xffffff))
    static let fullBackground = adaptive(0x0f0f10, 0xeceef2)
    static let blue = adaptive(0x0a84ff, 0x007aff)
    static let moduleTop = adaptive(0x121a2e, 0xeef1f7)
    static let moduleBottom = adaptive(0x0d1f52, 0xdde6f7)
}

/// 稿字号四级：标题 24/700、分组 13/600、控件 12、整句 14。
private enum Fonts {
    static let title = Font.system(size: 24, weight: .bold)
    static let group = Font.system(size: 13, weight: .semibold)
    static let control = Font.system(size: 12)
    static let sentence = Font.system(size: 14)
}

/// 稿间距：组内 8、组间 24。
private enum Spacing {
    static let inGroup: CGFloat = 8
    static let betweenGroups: CGFloat = 24
}

struct SettingsView: View {
    @StateObject private var order = ModuleOrderModel()
    @State private var page: SettingsPage = .general
    @AppStorage("tray.barMode") private var barMode = MenuBarLayout.Mode.single.rawValue

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Group {
                switch page {
                case .menuBar: MenuBarPage()
                case .general: GeneralPage(order: order)
                case .schedule: SchedulePage()
                case .module(let module): ModulePage(order: order, module: module)
                case .combined: CombinedPage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 700, maxWidth: .infinity, minHeight: 432, maxHeight: .infinity)
        .font(Fonts.control)
        .foregroundStyle(Palette.text)
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in
            order.reloadIfChanged()
        }
    }

    private var sidebar: some View {
        let pages = SettingsPage.sidebar(order: order.entries.map(\.module))
        return VStack(spacing: 4) {
            ForEach(pages.prefix(3), id: \.self) { sideButton($0) }
            Rectangle().fill(Color.gray.opacity(0.3)).frame(width: 30, height: 1).padding(.vertical, 4)
            ForEach(pages.dropFirst(3).dropLast(), id: \.self) { sideButton($0) }
            Rectangle().fill(Color.gray.opacity(0.3)).frame(width: 30, height: 1).padding(.vertical, 4)
            ForEach(pages.suffix(1), id: \.self) { sideButton($0) }
            Spacer()
        }
        .padding(.top, 34)
        .frame(width: 68)
        .frame(maxHeight: .infinity)
        .background(Palette.side)
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: pages)
    }

    private func sideButton(_ item: SettingsPage) -> some View {
        let selected = page == item
        var enabled: Bool?
        if case .module(let module) = item { enabled = order.entry(module)?.visible }
        if item == .combined { enabled = barMode == MenuBarLayout.Mode.combined.rawValue }
        return Button {
            // ⌥-点模块图标：切换启用，不换页（稿 renderSide altKey）
            if case .module(let module) = item, NSEvent.modifierFlags.contains(.option) {
                order.toggleEnabled(module)
            } else {
                page = item
            }
        } label: {
            Image(systemName: item.symbol)
                .font(.system(size: 20))
                .frame(width: 44, height: 44)
                .foregroundStyle(selected ? Color.white : Palette.sideIcon)
                .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Palette.blue : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .leading) {
            if enabled == true {
                Circle().fill(Palette.sideIcon).frame(width: 6, height: 6).offset(x: -12)
            }
        }
        .help(item == .combined ? "合并（\(enabled == true ? "已开启" : "未开启")）"
              : enabled.map { "\(item.title)（\($0 ? "已启用，⌥-点关闭" : "已关闭，⌥-点启用")）" } ?? item.title)
        .accessibilityLabel(item.title)
        .accessibilityIdentifier("settings.page.\(item.identifier)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension SettingsPage {
    var symbol: String {
        switch self {
        case .menuBar: return "menubar.rectangle"
        case .general: return "gearshape"
        case .schedule: return "timer"
        case .module(let module):
            switch module {
            case .cpu: return "cpu"
            case .ram: return "memorychip"
            case .gpu: return "rectangle.inset.filled"
            case .load: return "gauge.with.dots.needle.33percent"
            case .disk: return "cylinder"
            case .net: return "arrow.up.arrow.down"
            case .probe: return "dot.radiowaves.left.and.right"
            }
        case .combined: return "rectangle.stack"
        }
    }

    var identifier: String {
        switch self {
        case .menuBar: return "menubar"
        case .general: return "general"
        case .schedule: return "schedule"
        case .module(let module): return module.rawValue
        case .combined: return "combined"
        }
    }
}

// MARK: - 共用控件

private func pageTitle(_ title: String) -> some View {
    Text(title).font(Fonts.title).tracking(-0.36).frame(minHeight: 28)
}

private func groupLabel(_ title: String, hint: String? = nil) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(title).font(Fonts.group)
        if let hint { Text(hint).font(Fonts.control).foregroundStyle(Palette.sub) }
    }
}

private func note(_ text: String, onMid: Bool = false) -> some View {
    Text(text).font(Fonts.control).lineSpacing(4)
        .foregroundStyle(onMid ? Palette.midNote : Palette.sub)
        .fixedSize(horizontal: false, vertical: true)
}

/// 检查器条：高 22、圆角 5、不透明底 + 0.5pt 描边（稿 .bar）。
private struct InspectorBar<Content: View>: View {
    var trailingPadding: CGFloat = 6
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 4) { content }
            .font(Fonts.control)
            .foregroundStyle(Palette.sub)
            .padding(.leading, 8)
            .padding(.trailing, trailingPadding)
            .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 5).fill(Palette.bar))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Palette.barBorder, lineWidth: 0.5))
            .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}

/// 数字输入内凹小框：48×18、圆角 4、内阴影描边（稿 .bar input）。越界按 range 夹住。
private struct NumberBox: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    var width: CGFloat = 48

    var body: some View {
        TextField("", value: Binding(get: { value }, set: { value = min(max($0, range.lowerBound), range.upperBound) }),
                  format: .number.grouping(.never))
            .textFieldStyle(.plain)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .foregroundStyle(Palette.text)
            .padding(.horizontal, 5)
            .frame(width: width, height: 18)
            .background(RoundedRectangle(cornerRadius: 4).fill(Palette.field))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.barBorder, lineWidth: 0.5))
    }
}

private struct NumberBar: View {
    let label: String
    @Binding var value: Int
    let unit: String
    let range: ClosedRange<Int>

    var body: some View {
        InspectorBar {
            Text("\(label):")
            Spacer(minLength: 4)
            NumberBox(value: $value, range: range).accessibilityLabel(label)
            if !unit.isEmpty { Text(unit) }
        }
    }
}

/// 开关 38×22（稿 .pill）。不画标题，故读屏名由调用方传入（与 Toggle 标题一致）。
private struct PillToggleStyle: ToggleStyle {
    let accessibilityName: String

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().fill(configuration.isOn ? Palette.blue : Color(hexValue: 0x5d5e66))
                Circle().fill(Color.white)
                    .shadow(color: .black.opacity(0.3), radius: 0.75, y: 1)
                    .frame(width: 18, height: 18)
                    .padding(2)
            }
            .frame(width: 38, height: 22)
            .animation(.easeOut(duration: 0.2), value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityName))
        .accessibilityValue(Text(configuration.isOn ? "开" : "关"))
    }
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
        NSColor(hex: hex).setFill()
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

// SwiftUI Menu 在 macOS 上点开时才临时生成 NSMenu，菜单项图标实机不显示，自定义 label 也会被压成纯文字；
// 检查器下拉条统一用无边框 NSPopUpButton，嵌在 InspectorBar 里，菜单项图标按原色绘制。
struct PopUp: NSViewRepresentable {
    let items: [(title: String, image: NSImage?)]
    @Binding var selection: Int

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.isBordered = false
        button.controlSize = .small
        button.font = .systemFont(ofSize: 12, weight: .medium)
        button.target = context.coordinator
        button.action = #selector(Coordinator.changed(_:))
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        if button.itemTitles != items.map(\.title) {
            button.removeAllItems()
            for item in items {
                let menuItem = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
                menuItem.image = item.image
                button.menu?.addItem(menuItem)
            }
        }
        button.selectItem(at: selection)
    }

    final class Coordinator: NSObject {
        var parent: PopUp
        init(_ parent: PopUp) { self.parent = parent }
        @objc func changed(_ sender: NSPopUpButton) {
            parent.selection = max(0, sender.indexOfSelectedItem)
        }
    }
}

/// 下拉条（稿 selBar）：「标签: 值 ⌃⌄」。
private struct SelectBar: View {
    let label: String
    let items: [String]
    @Binding var selection: Int

    var body: some View {
        InspectorBar(trailingPadding: 2) {
            Text("\(label):")
            PopUp(items: items.map { ($0, nil) }, selection: $selection)
                .accessibilityLabel(label)
        }
    }
}

// 颜色下拉条（稿 colorBar）：右侧 32pt 色块，跟随主题为斜纹
struct ColorPopUp: View {
    let label: String
    @Binding var color: UInt32?

    private var index: Binding<Int> {
        Binding(
            // 0 =「跟随主题」；不在预置里的颜色同样落到 0
            get: { color.flatMap { c in moduleColorPresets.firstIndex { $0.0 == c }.map { $0 + 1 } } ?? 0 },
            set: { color = $0 <= 0 ? nil : moduleColorPresets[$0 - 1].0 }
        )
    }

    var body: some View {
        InspectorBar(trailingPadding: 0) {
            Text(label)
            PopUp(items: [("跟随主题", colorSwatch(nil))] + moduleColorPresets.map { (String(format: "%@  #%06x", $0.1, $0.0), colorSwatch($0.0)) },
                  selection: index)
            chip
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(label)：\(color.flatMap { c in moduleColorPresets.first { $0.0 == c }?.1 } ?? "跟随主题")")
    }

    @ViewBuilder private var chip: some View {
        Group {
            if let color {
                Rectangle().fill(Color(hexValue: color))
            } else {
                Canvas { ctx, size in
                    var x: CGFloat = -size.height
                    while x < size.width {
                        var path = Path()
                        path.move(to: CGPoint(x: x, y: size.height))
                        path.addLine(to: CGPoint(x: x + size.height, y: 0))
                        ctx.stroke(path, with: .color(.gray.opacity(0.35)), lineWidth: 1)
                        x += 5
                    }
                }
            }
        }
        .frame(width: 32)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .leading) { Rectangle().fill(Palette.barBorder).frame(width: 1) }
    }
}

// MARK: - 模块状态模型（顺序 / 启用 / 格式 / 主色）

// 侧栏、通用页顺序条、模块页检查器共用；写 tray.order / module.enabled.* / module.format.* / module.color.*
final class ModuleOrderModel: ObservableObject {
    struct Entry: Identifiable, Equatable {
        let module: AppSettings.Module
        var visible: Bool
        var format: AppSettings.DisplayFormat
        var color: UInt32?
        var id: String { module.rawValue }
        var name: String { module.displayName }
    }

    @Published var entries: [Entry] {
        didSet { persist(previous: oldValue) }
    }

    init() {
        entries = Self.load()
    }

    private static func load() -> [Entry] {
        let settings = AppSettings.shared
        return settings.moduleOrder.map {
            Entry(module: $0, visible: settings.isEnabled($0), format: settings.format($0), color: settings.colorHex(for: $0))
        }
    }

    /// 默认库被别处改动（菜单栏 ⌘ 拖动以外的写入、其它窗口）时同步；值相同不重发，避免循环。
    func reloadIfChanged() {
        let fresh = Self.load()
        if fresh != entries { entries = fresh }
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

    func entry(_ module: AppSettings.Module) -> Entry? { entries.first { $0.module == module } }

    func binding(_ module: AppSettings.Module) -> Binding<Entry>? {
        guard let index = entries.firstIndex(where: { $0.module == module }) else { return nil }
        return Binding(get: { self.entries[index] }, set: { self.entries[index] = $0 })
    }

    func move(_ module: AppSettings.Module, to index: Int) {
        AppSettings.shared.move(module, to: index)
        reloadIfChanged()
    }

    /// 顺序条松手时一次写 tray.order；拖动途中只改预览，避免菜单栏逐格整组重建。
    func commitOrder(_ modules: [AppSettings.Module]) {
        guard modules != entries.map(\.module) else { return }
        AppSettings.shared.moduleOrder = modules
        reloadIfChanged()
    }

    func toggleEnabled(_ module: AppSettings.Module) {
        AppSettings.shared.toggleEnabled(module)
        reloadIfChanged()
    }
}

// 拖动排序（通用页菜单栏顺序条、合并页菜单栏条 / 下拉列表共用）：拖动途中只改预览，松手才 commit 落盘
private struct ModuleDropDelegate: DropDelegate {
    let target: AppSettings.Module
    let base: [AppSettings.Module]
    let commit: ([AppSettings.Module]) -> Void
    @Binding var draggedModule: AppSettings.Module?
    @Binding var preview: [AppSettings.Module]?

    func dropEntered(info: DropInfo) {
        guard let draggedModule else { return }
        withAnimation(.spring(response: 0.22, dampingFraction: 0.9)) {
            preview = AppSettings.Module.reorder(preview ?? base, moving: draggedModule, onto: target)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        if let preview { commit(preview) }
        preview = nil
        draggedModule = nil
        return true
    }
}

extension View {
    /// 拖动源 + 落点：被拖模块交给 ModuleDropDelegate 排序。
    fileprivate func reorderable(_ module: AppSettings.Module, base: [AppSettings.Module], commit: @escaping ([AppSettings.Module]) -> Void,
                                 dragged: Binding<AppSettings.Module?>, preview: Binding<[AppSettings.Module]?>) -> some View {
        onDrag {
            preview.wrappedValue = nil
            dragged.wrappedValue = module
            return NSItemProvider(object: module.rawValue as NSString)
        }
        .onDrop(of: [.text], delegate: ModuleDropDelegate(target: module, base: base, commit: commit,
                                                          draggedModule: dragged, preview: preview))
    }

    /// 松手在落点外（条外 / 窗口外）不会调 performDrop：鼠标抬起后仍处拖动态即视为取消，丢弃预览（已存顺序未写过）
    fileprivate func cancelsDragOnMouseUp(dragged: Binding<AppSettings.Module?>, preview: Binding<[AppSettings.Module]?>) -> some View {
        task(id: dragged.wrappedValue) {
            guard dragged.wrappedValue != nil else { return }
            while !Task.isCancelled, NSEvent.pressedMouseButtons & 1 != 0 {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            try? await Task.sleep(nanoseconds: 300_000_000) // 给 performDrop 先走完
            guard !Task.isCancelled else { return }
            preview.wrappedValue = nil
            dragged.wrappedValue = nil
        }
    }
}

// MARK: - 通用页（菜单栏顺序 / 主题 / 托盘节流与阈值）

struct GeneralPage: View {
    @ObservedObject var order: ModuleOrderModel
    @State private var draggedModule: AppSettings.Module?
    // 拖动中的预览顺序；nil = 显示已存顺序
    @State private var dragPreview: [AppSettings.Module]?
    @AppStorage("tray.interval") private var trayInterval = 15
    @AppStorage("appearance.theme") private var theme = AppSettings.ThemeChoice.system.rawValue
    @AppStorage("appearance.warning") private var warning = 50
    @AppStorage("appearance.critical") private var critical = 80
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                pageTitle("通用").padding(.bottom, Spacing.betweenGroups)
                groupLabel("菜单栏", hint: "单独显示：每个模块一项、各自一张卡片；拖动调整位置；虚线框为已关闭的模块。合并显示在「合并」页设置")
                    .padding(.bottom, 12)
                orderStrip.padding(.bottom, Spacing.betweenGroups)
                groupLabel("托盘与面板主题", hint: "点卡片选择").padding(.bottom, 12)
                themeCards
                note("色块：强调、低、中、高、下行、底色。「跟随系统」随系统深浅：深色 One Dark；浅色时面板用系统浅色、托盘用高对比亮色线。", onMid: true)
                    .padding(.top, Spacing.inGroup)
                    .padding(.bottom, Spacing.betweenGroups)
                thresholdBars
            }
            .padding(EdgeInsets(top: 26, leading: 28, bottom: 28, trailing: 28))
        }
        .background(Palette.fullBackground)
    }

    private var stripEntries: [ModuleOrderModel.Entry] {
        dragPreview?.compactMap { order.entry($0) } ?? order.entries
    }

    private var orderStrip: some View {
        HStack(spacing: 6) {
            ForEach(stripEntries) { entry in
                chip(entry)
                    .reorderable(entry.module, base: order.entries.map(\.module), commit: order.commitOrder,
                                 dragged: $draggedModule, preview: $dragPreview)
            }
        }
        .cancelsDragOnMouseUp(dragged: $draggedModule, preview: $dragPreview)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.box))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.barBorder, lineWidth: 0.5))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("菜单栏顺序")
        .accessibilityIdentifier("settings.orderStrip")
    }

    private func chip(_ entry: ModuleOrderModel.Entry) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "line.3.horizontal").font(.system(size: 9)).foregroundStyle(Palette.sub)
            Text(entry.name).font(.system(size: 12, weight: .semibold))
            if !entry.visible { Text("已关闭").font(.system(size: 10)).foregroundStyle(Palette.sub) }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 6).fill(entry.visible ? Palette.bar : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 6)
            .strokeBorder(Palette.sub.opacity(entry.visible ? 0 : 0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
        .opacity(draggedModule == entry.module ? 0.6 : 1)
        .contentShape(Rectangle())
        .help("拖动调整\(entry.name)位置")
        .accessibilityLabel("\(entry.name)\(entry.visible ? "" : "，已关闭")")
    }

    private var themeCards: some View {
        HStack(spacing: 12) {
            ForEach(AppSettings.ThemeChoice.allCases, id: \.self) { choice in
                let selected = choice.rawValue == theme
                Button { theme = choice.rawValue } label: { themeCard(choice, selected: selected) }
                    .buttonStyle(.plain)
                    .scaleEffect(selected ? 1 : 0.9)
                    .brightness(selected ? 0 : -0.08)
                    .accessibilityLabel(choice.displayName)
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.2), value: theme)
    }

    private func themeCard(_ choice: AppSettings.ThemeChoice, selected: Bool) -> some View {
        let p = choice.panelPalette(darkAppearance: colorScheme == .dark)
        return VStack(spacing: 6) {
            Text(choice.displayName).font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Palette.text : Palette.sub)
            VStack(alignment: .leading, spacing: 8) {
                // 非当前的侧卡隐藏数字行（#38 票面），只留色块
                if selected {
                    HStack {
                        Text("CPU")
                        Spacer()
                        Text("23%").foregroundStyle(Color(hexValue: p.text))
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Color(hexValue: p.secondary))
                }
                HStack(spacing: 3) {
                    ForEach([p.accent, p.green, p.yellow, p.red, p.cyan, p.background], id: \.self) { hex in
                        RoundedRectangle(cornerRadius: 3).fill(Color(hexValue: hex)).frame(height: 12)
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white.opacity(0.15), lineWidth: 0.5))
                    }
                }
            }
            .padding(10)
            .frame(width: 128)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(hexValue: p.background)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Palette.blue : Color.white.opacity(0.08), lineWidth: selected ? 2 : 0.5))
        }
    }

    private var thresholdBars: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: Spacing.inGroup) {
            GridRow {
                NumberBar(label: "托盘重绘节流", value: $trayInterval, unit: "秒", range: 1...3600)
                note("缩短更实时、更耗电；默认 15 秒。", onMid: true)
            }
            GridRow {
                NumberBar(label: "黄色起点", value: Binding(get: { warning }, set: {
                    warning = $0
                    if critical < $0 + 1 { critical = $0 + 1 }
                }), unit: "%", range: 1...99)
                NumberBar(label: "红色起点", value: $critical, unit: "%", range: min(warning + 1, 100)...100)
            }
            GridRow {
                note("用量三档阈值默认 50% · 80%；作用于托盘数字、面板大数字与进度条。", onMid: true)
                    .gridCellColumns(2)
            }
        }
    }
}

// MARK: - 合并页（与模块页平级，同 iStat Menus Combined）：总开关 + 合并菜单栏条 + 合并下拉分区

// 写 tray.barMode / combined.bar.modules / combined.menu.modules；两张列表与单独模式（tray.order、module.enabled.*）互不影响
struct CombinedPage: View {
    @AppStorage("tray.barMode") private var barMode = MenuBarLayout.Mode.single.rawValue
    @State private var bar = AppSettings.shared.combinedBarModules
    @State private var menu = AppSettings.shared.combinedMenuModules
    @State private var draggedModule: AppSettings.Module?
    @State private var dragPreview: [AppSettings.Module]?
    @State private var draggedSection: AppSettings.Module?
    @State private var sectionPreview: [AppSettings.Module]?

    private var combined: Binding<Bool> {
        Binding(get: { barMode == MenuBarLayout.Mode.combined.rawValue },
                set: { barMode = ($0 ? MenuBarLayout.Mode.combined : .single).rawValue })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Toggle("合并模式", isOn: combined)
                        .toggleStyle(PillToggleStyle(accessibilityName: "合并模式"))
                        .accessibilityIdentifier("settings.combined.enabled")
                    pageTitle("合并")
                }
                .padding(.bottom, Spacing.inGroup)
                note(combined.wrappedValue ? "已开启：菜单栏只有一项，点开是合并下拉；下面两组设置与单独显示互不影响。"
                                           : "未开启：每个模块单独一项（在「通用」和各模块页设置）。打开开关后按下面的设置合并为一项。", onMid: true)
                    .padding(.bottom, Spacing.betweenGroups)
                groupLabel("菜单栏", hint: "拖动调整顺序；点 × 移除，点 + 添加").padding(.bottom, 12)
                barStrip.padding(.bottom, Spacing.betweenGroups)
                groupLabel("下拉", hint: "开关显示分区；拖动调整顺序；点分区标题可展开完整卡片").padding(.bottom, 12)
                menuList
            }
            .padding(EdgeInsets(top: 26, leading: 28, bottom: 28, trailing: 28))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Palette.fullBackground)
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in
            let settings = AppSettings.shared
            if settings.combinedBarModules != bar { bar = settings.combinedBarModules }
            if settings.combinedMenuModules != menu { menu = settings.combinedMenuModules }
        }
    }

    private func saveBar(_ modules: [AppSettings.Module]) {
        AppSettings.shared.combinedBarModules = modules
        bar = modules
    }

    private func saveMenu(_ modules: [AppSettings.Module]) {
        AppSettings.shared.combinedMenuModules = modules
        menu = modules
    }

    // 连体胶囊、模块间 0.5pt 竖线（稿 .ostrip.combo），右侧 + 添加未在条里的模块
    private var barStrip: some View {
        let shown = dragPreview ?? bar
        let missing = AppSettings.Module.allCases.filter { !bar.contains($0) }
        return HStack(spacing: 8) {
            HStack(spacing: 0) {
                ForEach(shown, id: \.self) { module in
                    barChip(module, first: module == shown.first)
                        .reorderable(module, base: bar, commit: saveBar, dragged: $draggedModule, preview: $dragPreview)
                }
            }
            .cancelsDragOnMouseUp(dragged: $draggedModule, preview: $dragPreview)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.gray.opacity(0.12)))
            Menu {
                ForEach(missing, id: \.self) { module in
                    Button(module.displayName) { saveBar(bar + [module]) }
                }
            } label: {
                Image(systemName: "plus").font(.system(size: 14, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(missing.isEmpty)
            .help("添加模块")
            .accessibilityLabel("添加模块")
            .accessibilityIdentifier("settings.combined.barAdd")
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.box))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.barBorder, lineWidth: 0.5))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("合并菜单栏")
        .accessibilityIdentifier("settings.combined.bar")
    }

    private func barChip(_ module: AppSettings.Module, first: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "line.3.horizontal").font(.system(size: 9)).foregroundStyle(Palette.sub)
            Text(module.displayName).font(.system(size: 12, weight: .semibold))
            // 至少留一项：合并菜单栏为空时没有状态项可点
            if bar.count > 1 {
                Button { saveBar(bar.filter { $0 != module }) } label: { Image(systemName: "xmark").font(.system(size: 9)) }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.sub)
                    .help("从合并菜单栏移除\(module.displayName)")
                    .accessibilityLabel("移除\(module.displayName)")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .overlay(alignment: .leading) {
            if !first { Rectangle().fill(Color.gray.opacity(0.4)).frame(width: 0.5, height: 14) }
        }
        .opacity(draggedModule == module ? 0.6 : 1)
        .contentShape(Rectangle())
        .help("拖动调整\(module.displayName)位置")
    }

    // 显示的分区按下拉顺序在前，隐藏的在后；开关即增删，拖动只排显示中的分区
    private var menuList: some View {
        let shown = sectionPreview ?? menu
        let hidden = AppSettings.Module.allCases.filter { !menu.contains($0) }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(shown, id: \.self) { module in
                sectionRow(module, visible: true)
                    .reorderable(module, base: menu, commit: saveMenu, dragged: $draggedSection, preview: $sectionPreview)
            }
            ForEach(hidden, id: \.self) { sectionRow($0, visible: false) }
        }
        .cancelsDragOnMouseUp(dragged: $draggedSection, preview: $sectionPreview)
        .padding(4)
        .frame(maxWidth: 360, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Palette.box))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.barBorder, lineWidth: 0.5))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("合并下拉")
        .accessibilityIdentifier("settings.combined.menu")
    }

    private func sectionRow(_ module: AppSettings.Module, visible: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").font(.system(size: 9)).foregroundStyle(Palette.sub.opacity(visible ? 1 : 0))
            Text(module.displayName).font(.system(size: 12, weight: .semibold)).foregroundStyle(visible ? Palette.text : Palette.sub)
            Spacer()
            Toggle("显示\(module.displayName)分区", isOn: Binding(
                get: { visible },
                set: { saveMenu($0 ? menu + [module] : menu.filter { $0 != module }) }
            ))
            .toggleStyle(PillToggleStyle(accessibilityName: "显示\(module.displayName)分区"))
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 30)
        .opacity(draggedSection == module ? 0.6 : 1)
        .contentShape(Rectangle())
    }
}

// MARK: - 调度页（整句式：蓝字为可改值）

struct SchedulePage: View {
    @AppStorage("sampling.rateOverride") private var rateOverride = ""
    @AppStorage("popover.curveWindow") private var curveWindow = 60
    @AppStorage("sampling.normal") private var normalInterval = 5
    @AppStorage("sampling.idleAC") private var idleAC = 15
    @AppStorage("sampling.idleBattery") private var idleBattery = 30
    @AppStorage("sampling.idleThreshold") private var idleThreshold = 300

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                pageTitle("调度").padding(.bottom, Spacing.betweenGroups - 14)
                rule {
                    Text("按")
                    token(["自适应", "固定 ×1", "固定 ×5", "固定 ×10"], values: ["", "1", "5", "10"], selection: $rateOverride)
                    Text("倍率采样（自适应：常规 ×5、省电或电池 ×5、空闲 ×15 / ×30）")
                }
                rule { Text("常规档每"); NumberBox(value: $normalInterval, range: 1...600); Text("秒采样一次") }
                rule {
                    Text("插电空闲时每"); NumberBox(value: $idleAC, range: 1...3600)
                    Text("秒，用电池空闲时每"); NumberBox(value: $idleBattery, range: 1...3600); Text("秒采样一次")
                }
                rule { Text("无输入"); NumberBox(value: $idleThreshold, range: 10...86400, width: 60); Text("秒后进入空闲档") }
                rule {
                    Text("面板曲线默认显示最近")
                    token(["60 秒", "5 分钟"], values: [60, 300], selection: $curveWindow)
                }
                note("默认 5 / 15 / 30 秒、阈值 300 秒；空闲档区分插电与电池。面板打开期间固定快档 1s/10s 不受影响。\n5 分钟窗口的曲线渲染在后续版本提供，当前仍按 60 秒绘制。", onMid: true)
                    .padding(.top, Spacing.betweenGroups - 14)
            }
            .padding(EdgeInsets(top: 26, leading: 28, bottom: 28, trailing: 28))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Palette.fullBackground)
    }

    private func rule<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 6) { content() }.font(Fonts.sentence)
    }

    private func token<Value: Equatable>(_ titles: [String], values: [Value], selection: Binding<Value>) -> some View {
        PopUp(items: titles.map { ($0, nil) }, selection: Binding(
            get: { values.firstIndex(of: selection.wrappedValue) ?? 0 },
            set: { selection.wrappedValue = values[$0] }
        ))
        .fixedSize()
    }
}

// MARK: - 模块页（左：总开关 + 面板预览；右：检查器）

struct ModulePage: View {
    @ObservedObject var order: ModuleOrderModel
    let module: AppSettings.Module

    var body: some View {
        if let entry = order.binding(module) {
            HStack(spacing: 0) {
                mid(entry)
                inspector(entry)
            }
        }
    }

    private func mid(_ entry: Binding<ModuleOrderModel.Entry>) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Toggle("启用\(module.displayName)", isOn: entry.visible)
                        .toggleStyle(PillToggleStyle(accessibilityName: "启用\(module.displayName)"))
                        .accessibilityIdentifier("settings.module.enabled")
                    pageTitle(module.displayName)
                }
                .padding(.bottom, Spacing.betweenGroups)
                // 面板预览复用弹出面板本体，面板改版自动跟随
                PopoverRoot(module: module)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .shadow(color: .black.opacity(0.35), radius: 20, y: 12)
                    .opacity(entry.wrappedValue.visible ? 1 : 0.45)
                    .grayscale(entry.wrappedValue.visible ? 0 : 0.6)
                    .allowsHitTesting(false)
                    .frame(maxWidth: .infinity)
                if !entry.wrappedValue.visible {
                    note("\(module.displayName)已关闭：菜单栏不显示，也不弹出面板。点标题旁开关启用。", onMid: true)
                        .padding(.top, Spacing.inGroup)
                }
            }
            .padding(EdgeInsets(top: 26, leading: 28, bottom: 28, trailing: 28))
        }
        .frame(minWidth: 330)
        .background(LinearGradient(colors: [Palette.moduleTop, Palette.moduleBottom], startPoint: .top, endPoint: .bottom))
    }

    private func inspector(_ entry: Binding<ModuleOrderModel.Entry>) -> some View {
        let count = order.entries.count
        let position = order.entries.firstIndex { $0.module == module } ?? 0
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                inspectorGroup("菜单栏项") {
                    if module.hasFormatChoice {
                        SelectBar(label: "显示", items: ["图形", "文字"], selection: Binding(
                            get: { entry.wrappedValue.format == .graphic ? 0 : 1 },
                            set: { entry.wrappedValue.format = $0 == 0 ? .graphic : .text }
                        ))
                    } else {
                        note("该模块只有文字格式。")
                    }
                    SelectBar(label: "位置", items: (0..<count).map { i in
                        "第 \(i + 1) 项，共 \(count) 项" + (i == 0 ? "（最左）" : i == count - 1 ? "（最右）" : "")
                    }, selection: Binding(get: { position }, set: { order.move(module, to: $0) }))
                    note("也可在「通用」里拖动菜单栏顺序条。")
                }
                inspectorGroup("颜色") {
                    ColorPopUp(label: "主色", color: entry.color)
                    note("「跟随主题」随「通用」里的主题取色；绿色为 #1a7a34。")
                }
                if module == .probe { ProbeTargetsGroup() }
            }
            .padding(EdgeInsets(top: 32, leading: 28, bottom: 24, trailing: 28))
        }
        .frame(width: 300)
        .background(Palette.insp)
        .overlay(alignment: .leading) { Rectangle().fill(Color.black.opacity(0.25)).frame(width: 1) }
    }
}

private func inspectorGroup<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: Spacing.inGroup) {
        Text(title).font(Fonts.group).padding(.bottom, 12 - Spacing.inGroup)
        content()
    }
    .padding(.bottom, Spacing.betweenGroups)
}

// MARK: - 拨测目标（列表 + 编辑弹窗）

// 绑定 ProbeTargetBook.targets；弹窗内逐键改动走 touch() 防抖落盘，「完成」立即 save()。
private struct ProbeTargetsGroup: View {
    @ObservedObject private var book = ProbeTargetBook.shared
    @State private var editing: EditRequest?

    struct EditRequest: Identifiable {
        let id: UUID
        let isNew: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.inGroup) {
            HStack {
                Text("拨测目标").font(Fonts.group)
                Spacer()
                Button {
                    book.add()
                    if let id = book.targets.last?.id { editing = EditRequest(id: id, isNew: true) }
                } label: { Image(systemName: "plus").font(.system(size: 14, weight: .medium)).frame(width: 28, height: 28) }
                    .buttonStyle(.plain)
                    .help("添加目标")
                    .accessibilityLabel("添加目标")
            }
            .padding(.bottom, 12 - Spacing.inGroup)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(book.targets) { target in
                    row(target)
                }
                if book.targets.isEmpty { note("还没有目标。点右上角 + 添加。").padding(4) }
            }
            .padding(4)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 6).fill(Palette.box))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.barBorder, lineWidth: 0.5))
            note("点一行编辑地址、间隔、超时；改动即触发探测重排。")
        }
        .padding(.bottom, Spacing.betweenGroups)
        .sheet(item: $editing) { request in
            ProbeTargetSheet(id: request.id, isNew: request.isNew) { editing = nil }
        }
    }

    private func row(_ target: ProbeTarget) -> some View {
        HStack(spacing: 6) {
            Text(target.proto.displayName).fontWeight(.semibold)
            Text(target.displayAddress.isEmpty ? "（未填写）" : target.displayAddress).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Text("\(target.intervalSeconds) 秒").foregroundStyle(Palette.sub).monospacedDigit()
            Button { book.remove(target.id) } label: { Image(systemName: "xmark").font(.system(size: 10)) }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.sub)
                .help("删除")
                .accessibilityLabel("删除目标")
        }
        .font(Fonts.control)
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(minHeight: 24)
        .contentShape(Rectangle())
        .onTapGesture { editing = EditRequest(id: target.id, isNew: false) }
        .accessibilityAddTraits(.isButton)
    }
}

private struct ProbeTargetSheet: View {
    @ObservedObject private var book = ProbeTargetBook.shared
    let id: UUID
    let isNew: Bool
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.inGroup) {
            Text(isNew ? "添加拨测目标" : "编辑拨测目标").font(Fonts.group).padding(.bottom, 4)
            if let index = book.targets.firstIndex(where: { $0.id == id }) {
                fields($book.targets[index])
            }
            HStack {
                Button("删除目标", role: .destructive) {
                    book.remove(id)
                    dismiss()
                }
                Spacer()
                Button("完成") {
                    book.save()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 8)
        }
        .font(Fonts.control)
        .padding(20)
        .frame(width: 340)
    }

    @ViewBuilder private func fields(_ target: Binding<ProbeTarget>) -> some View {
        let t = target.wrappedValue
        SelectBar(label: "协议", items: ProbeProtocol.allCases.map(\.displayName), selection: Binding(
            get: { ProbeProtocol.allCases.firstIndex(of: t.proto) ?? 0 },
            set: {
                target.wrappedValue.proto = ProbeProtocol.allCases[$0]
                target.wrappedValue.port = nil // 切协议回落该协议默认端口（SSH 22）
                book.touch()
            }
        ))
        if t.proto == .http {
            textBar("URL", Binding(get: { t.url ?? "" }, set: { target.wrappedValue.url = $0.isEmpty ? nil : $0; book.touch() }), placeholder: "https://")
            SelectBar(label: "方法", items: ["HEAD", "GET"], selection: Binding(
                get: { t.useGet ? 1 : 0 }, set: { target.wrappedValue.useGet = $0 == 1; book.touch() }))
        } else {
            textBar("地址", Binding(get: { t.host }, set: { target.wrappedValue.host = $0; book.touch() }), placeholder: "主机名或 IP")
            if let defaultPort = t.proto.defaultPort {
                NumberBar(label: "端口", value: Binding(
                    get: { t.port ?? defaultPort },
                    set: { target.wrappedValue.port = $0 == defaultPort ? nil : $0; book.touch() }
                ), unit: "", range: 1...65535)
            }
        }
        HStack(spacing: 8) {
            NumberBar(label: "间隔", value: Binding(get: { t.intervalSeconds }, set: { target.wrappedValue.intervalSeconds = $0; book.touch() }), unit: "秒", range: 1...3600)
            NumberBar(label: "超时", value: Binding(get: { t.timeoutSeconds }, set: { target.wrappedValue.timeoutSeconds = $0; book.touch() }), unit: "秒", range: 1...60)
        }
        note("新目标默认：ICMP、间隔 30 秒、超时 5 秒。端口范围 1–65535，越界夹到边界。")
    }

    private func textBar(_ label: String, _ text: Binding<String>, placeholder: String) -> some View {
        InspectorBar {
            Text("\(label):")
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .foregroundStyle(Palette.text)
                .accessibilityLabel(label)
        }
    }
}

// 单例设置窗口（LSUIElement app 无菜单栏 Settings 场景，用 NSWindow 承载 SwiftUI 视图）。
enum SettingsWindowOpener {
    private static var window: NSWindow?

    static func open() {
        if window == nil {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 880, height: 600),
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            w.title = "istatus 设置"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.contentMinSize = NSSize(width: 700, height: 432)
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
