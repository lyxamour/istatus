import AppKit
import SwiftUI
import IstatusCore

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

// 设置窗口（v3.1 稿）：68pt 图标侧栏 3 页（菜单栏、通用、调度），默认打开菜单栏页。
// 跟随系统深浅；@AppStorage 与 AppSettings 写同一批 UserDefaults key，改即生效（AppDelegate 观察默认库变化）。

/// 稿 .app 色板（深 / 浅两套），用动态 NSColor 随窗口外观切换。
private enum Palette {
    static func adaptive(_ dark: NSColor, _ light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }
    static func adaptive(_ dark: UInt32, _ light: UInt32) -> Color { adaptive(NSColor(hex: dark), NSColor(hex: light)) }

    static let side = adaptive(0x2f313c, 0xdcdde3)
    static let sideIcon = adaptive(0xe9e9ee, 0x3a3b42)
    static let text = adaptive(0xf2f2f4, 0x1d1d1f)
    static let sub = adaptive(0xa4a4ab, 0x5e5e66)
    static let midNote = adaptive(0xc3c8d6, 0x4d5260)
    // 浮层与下拉条底色不透明（稿 dragtest「浮层底色不透明」）
    static let bar = adaptive(0x3a3a3d, 0xffffff)
    static let barBorder = adaptive(NSColor(hex: 0, alpha: 0.35), NSColor(hex: 0, alpha: 0.16))
    static let field = adaptive(NSColor(hex: 0, alpha: 0.28), NSColor(hex: 0xffffff))
    static let fullBackground = adaptive(0x0f0f10, 0xeceef2)
    static let blue = adaptive(0x0a84ff, 0x007aff)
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
    @State private var page: SettingsPage = .menuBar

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Group {
                switch page {
                case .menuBar: MenuBarPage()
                case .general: GeneralPage()
                case .schedule: SchedulePage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 700, maxWidth: .infinity, minHeight: 432, maxHeight: .infinity)
        .font(Fonts.control)
        .foregroundStyle(Palette.text)
    }

    private var sidebar: some View {
        VStack(spacing: 4) {
            ForEach(SettingsPage.allCases, id: \.self) { sideButton($0) }
            Spacer()
        }
        .padding(.top, 34)
        .frame(width: 68)
        .frame(maxHeight: .infinity)
        .background(Palette.side)
    }

    private func sideButton(_ item: SettingsPage) -> some View {
        let selected = page == item
        return Button { page = item } label: {
            Image(systemName: item.symbol)
                .font(.system(size: 20))
                .frame(width: 44, height: 44)
                .foregroundStyle(selected ? Color.white : Palette.sideIcon)
                .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Palette.blue : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.title)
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
        }
    }

    var identifier: String {
        switch self {
        case .menuBar: return "menubar"
        case .general: return "general"
        case .schedule: return "schedule"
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

// MARK: - 通用页（主题 / 托盘节流与阈值）

struct GeneralPage: View {
    @AppStorage("tray.interval") private var trayInterval = 15
    @AppStorage("appearance.theme") private var theme = AppSettings.ThemeChoice.system.rawValue
    @AppStorage("appearance.warning") private var warning = 50
    @AppStorage("appearance.critical") private var critical = 80
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                pageTitle("通用").padding(.bottom, Spacing.betweenGroups)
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
