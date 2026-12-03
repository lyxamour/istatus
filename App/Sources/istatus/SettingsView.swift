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
        .accessibilityAddTraits(.isHeader)
}

private func groupLabel(_ title: String, hint: String? = nil) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(title).font(Fonts.group)
        if let hint { Text(hint).font(Fonts.control).foregroundStyle(Palette.sub) }
    }
    .accessibilityAddTraits(.isHeader)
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
    @AppStorage("appearance.netDown.warning") private var downWarning = 10
    @AppStorage("appearance.netDown.critical") private var downCritical = 50
    @AppStorage("appearance.netUp.warning") private var upWarning = 2
    @AppStorage("appearance.netUp.critical") private var upCritical = 10
    @AppStorage("appearance.latency.warning") private var latencyWarning = 100
    @AppStorage("appearance.latency.critical") private var latencyCritical = 300
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                pageTitle("通用").padding(.bottom, Spacing.betweenGroups)
                groupLabel("托盘与面板主题", hint: "点卡片选择").padding(.bottom, 12)
                themeCards
                note("每张卡下方是该主题的样例：菜单栏（文案、低 / 中 / 高三档读数、下行 / 上行网速、曲线、柱、图标、拨测状态点）与下拉面板（底色、正文、次要文字、曲线）。「跟随系统」随系统深浅：深色 One Dark；浅色时面板用系统浅色、托盘用高对比亮色线。", onMid: true)
                    .padding(.top, Spacing.inGroup)
                    .padding(.bottom, Spacing.betweenGroups)
                thresholdBars
            }
            .padding(EdgeInsets(top: 26, leading: 28, bottom: 28, trailing: 28))
        }
        .background(Palette.fullBackground)
    }

    private var themeCards: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(AppSettings.ThemeChoice.allCases, id: \.self) { choice in
                themeCard(choice, selected: choice.rawValue == theme)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.2), value: theme)
    }

    private func themeCard(_ choice: AppSettings.ThemeChoice, selected: Bool) -> some View {
        let dark = colorScheme == .dark
        let id = "settings.theme.\(choice.rawValue)"
        return VStack(alignment: .leading, spacing: 8) {
            Button { theme = choice.rawValue } label: {
                HStack {
                    Text(choice.displayName).font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Palette.text : Palette.sub)
                    Spacer()
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.blue) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(choice.displayName)
            .accessibilityIdentifier(id)
            .accessibilityAddTraits(selected ? .isSelected : [])
            ThemeSample(tray: choice.trayPalette(darkAppearance: dark), panel: choice.panelPalette(darkAppearance: dark),
                        dark: dark, thresholds: AppSettings.shared.levelThresholds, id: id)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.bar))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Palette.blue : Palette.barBorder, lineWidth: selected ? 2 : 0.5))
        .contentShape(Rectangle())
        .onTapGesture { theme = choice.rawValue }
    }

    private var thresholdBars: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: Spacing.inGroup) {
            GridRow {
                NumberBar(label: "托盘重绘节流", value: $trayInterval, unit: "秒", range: 1...3600)
                note("缩短更实时、更耗电；默认 15 秒。", onMid: true)
            }
            thresholdRow("", $warning, $critical, unit: "%", max: 100)
            thresholdRow("下行", $downWarning, $downCritical, unit: "MB/s", max: 10_000)
            thresholdRow("上行", $upWarning, $upCritical, unit: "MB/s", max: 10_000)
            thresholdRow("延迟", $latencyWarning, $latencyCritical, unit: "ms", max: 10_000)
            GridRow {
                note("""
                    负载三档（低绿、中黄、高红，取主题色板）作用于菜单栏读数与曲线 / 柱 / 图标、面板大数字、网速、拨测与进度条；\
                    展示块设了颜色时低档用块色，中、高档仍为黄、红。用量默认 50% · 80%（超过红色起点才红）；\
                    网速按方向分设，默认下行 10 · 50 MB/s、上行 2 · 10 MB/s（十进制）；延迟默认 100 · 300 ms，拨测失败恒红、超时恒黄。
                    """, onMid: true)
                    .gridCellColumns(2)
            }
        }
    }

    // 一对黄 / 红起点：改黄色起点时把红色起点推到黄 + 1 以上（同 AppSettings 读端夹取）
    private func thresholdRow(_ name: String, _ low: Binding<Int>, _ high: Binding<Int>, unit: String, max: Int) -> some View {
        GridRow {
            NumberBar(label: "\(name)黄色起点", value: Binding(get: { low.wrappedValue }, set: {
                low.wrappedValue = $0
                if high.wrappedValue < $0 + 1 { high.wrappedValue = $0 + 1 }
            }), unit: unit, range: 1...(max - 1))
            NumberBar(label: "\(name)红色起点", value: high, unit: unit, range: min(low.wrappedValue + 1, max)...max)
        }
    }
}

/// 主题样例（每张主题卡下方）：菜单栏部分用托盘色板，按 TrayTint 规则判档取色并过菜单栏可读性校正（同 TrayItemView）；
/// 下拉面板部分用面板色板（跟随系统 + 浅色时两套色板不同）。
private struct ThemeSample: View {
    let tray: ThemePalette
    let panel: ThemePalette
    let dark: Bool
    let thresholds: LevelThresholds
    let id: String

    private var menuBar: UInt32 { ModuleColor.trayBackground(dark: dark, combined: false) }

    private func shown(_ hex: UInt32, minimum: Double = ModuleColor.trayTextMinimum) -> Color {
        Color(hexValue: ModuleColor.readable(hex, on: menuBar, minimum: minimum))
    }

    // 系统标签色近似：深色白、浅色黑，85% 不透明（NSColor.labelColor），再乘 alpha 合成到菜单栏底
    private func label(_ alpha: Double) -> Color {
        shown(ModuleColor.composite(dark ? 0xffffff : 0x000000, alpha: alpha * 0.85, over: menuBar))
    }

    private func reading(_ part: TraySnapshot.TextPart) -> Color {
        TrayTint.text(part, block: nil, palette: tray).map { shown($0) } ?? label(1)
    }

    private func graphic(_ level: UsageLevel?, fallback: KeyPath<ThemePalette, UInt32> = \.accent, minimum: Double = 3) -> Color {
        shown(TrayTint.graphic(level, block: nil, palette: tray, fallback: fallback), minimum: minimum)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            menuBarSample
            panelSample
        }
    }

    // 低 / 中 / 高三档读数各配一种图形（曲线 / 柱 / 图标），图形与读数同档同色
    private var menuBarSample: some View {
        let low = MetricReading.percent(10, series: [], thresholds: thresholds)
        let medium = MetricReading.percent(thresholds.usageWarning, series: [], thresholds: thresholds)
        let high = MetricReading.percent(100, series: [], thresholds: thresholds)
        let net = MetricReading.netRate(.netBoth, down: 24_000_000, up: 120_000, downSeries: [], upSeries: [], thresholds: thresholds)
        let probe = TraySnapshot.TextPart("18ms", level: thresholds.probe(statusCode: 1, latencyMs: 18))
        return HStack(spacing: 10) {
            Text("CPU").font(.system(size: 9, weight: .bold)).kerning(0.7).foregroundStyle(label(0.62))
                .accessibilityIdentifier("\(id).sample.label")
            HStack(spacing: 4) {
                SampleCurve(color: graphic(low.parts[0].level)).frame(width: 30, height: 14)
                    .accessibilityElement().accessibilityLabel("曲线").accessibilityIdentifier("\(id).sample.sparkline")
                percent(low).accessibilityIdentifier("\(id).sample.low")
            }
            HStack(spacing: 4) {
                Capsule().fill(graphic(medium.parts[0].level, fallback: \.foreground, minimum: ModuleColor.trayTextMinimum))
                    .frame(width: 18, height: 2)
                    .accessibilityElement().accessibilityLabel("柱").accessibilityIdentifier("\(id).sample.bar")
                percent(medium).accessibilityIdentifier("\(id).sample.medium")
            }
            HStack(spacing: 4) {
                Image(systemName: "cpu").font(.system(size: 13, weight: .semibold)).foregroundStyle(graphic(high.parts[0].level))
                    .accessibilityLabel("图标").accessibilityIdentifier("\(id).sample.icon")
                percent(high).accessibilityIdentifier("\(id).sample.high")
            }
            // parts: ↓ / number / unit, spacer, ↑ / number / unit (MetricReading.netRate)
            Text(net.parts[0...2].map(\.text).joined()).foregroundStyle(reading(net.parts[1])).accessibilityIdentifier("\(id).sample.netDown")
            Text(net.parts[4...6].map(\.text).joined()).foregroundStyle(reading(net.parts[5])).accessibilityIdentifier("\(id).sample.netUp")
            HStack(spacing: 3) {
                Circle().fill(graphic(probe.level, fallback: \.gray)).frame(width: 5, height: 5)
                Text(probe.text).foregroundStyle(reading(probe))
            }
            .accessibilityElement(children: .combine).accessibilityIdentifier("\(id).sample.probe")
        }
        .font(.system(size: 11, weight: .bold).monospacedDigit())
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color(hexValue: menuBar)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(id).sample.menubar")
    }

    // 读数数值按档着色，单位保持标签色（同 TrayItemView）
    private func percent(_ reading: MetricReading) -> Text {
        Text(reading.parts[0].text).foregroundColor(self.reading(reading.parts[0]))
            + Text(reading.parts[1].text).font(.system(size: 10, weight: .bold)).foregroundColor(label(0.7))
    }

    private var panelSample: some View {
        let line = Color(hexValue: panel.line).opacity(Double(panel.line >> 24) / 255)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("正文 23%").foregroundStyle(Color(hexValue: panel.text)).accessibilityIdentifier("\(id).sample.panel.text")
                Text("次要文字").font(.system(size: 10)).foregroundStyle(Color(hexValue: panel.secondary))
                    .accessibilityIdentifier("\(id).sample.panel.secondary")
            }
            SampleCurve(color: Color(hexValue: panel.accent)).frame(width: 80, height: 22)
                .accessibilityElement().accessibilityLabel("面板曲线").accessibilityIdentifier("\(id).sample.panel.curve")
            Spacer(minLength: 0)
        }
        .font(.system(size: 11))
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(hexValue: panel.block)))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(line, lineWidth: 0.5))
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(hexValue: panel.background)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(id).sample.panel")
    }
}

/// 样例曲线：固定形状折线 + 16% 面积填充（同菜单栏迷你曲线画法）。
private struct SampleCurve: View {
    let color: Color
    private static let points: [Double] = [0.3, 0.5, 0.35, 0.6, 0.45, 0.8, 0.55, 0.7]

    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(Self.points.count - 1)
            let pts = Self.points.enumerated().map { CGPoint(x: CGFloat($0) * step, y: size.height * (1 - $1)) }
            var line = Path()
            line.addLines(pts)
            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: 0, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .color(color.opacity(0.16)))
            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
        }
    }
}

// MARK: - 调度页

struct SchedulePage: View {
    @AppStorage("sampling.rateOverride") private var rateOverride = ""
    @AppStorage("popover.curveWindow") private var curveWindow = 60
    @AppStorage("sampling.normal") private var normalInterval = 5
    @AppStorage("sampling.network") private var networkInterval = 3
    @AppStorage("sampling.idleAC") private var idleAC = 15
    @AppStorage("sampling.idleBattery") private var idleBattery = 30
    @AppStorage("sampling.idleThreshold") private var idleThreshold = 300

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.betweenGroups) {
                pageTitle("调度")
                VStack(alignment: .leading, spacing: Spacing.inGroup) {
                    groupLabel("采样策略")
                    InspectorBar {
                        Text("采样倍率:")
                        Spacer(minLength: 4)
                        token(["自适应", "固定 ×1", "固定 ×5", "固定 ×10"], values: ["", "1", "5", "10"], selection: $rateOverride)
                            .accessibilityLabel("采样倍率")
                    }
                    NumberBar(label: "常规采样间隔", value: $normalInterval, unit: "秒", range: 1...600)
                    NumberBar(label: "网速采样间隔", value: $networkInterval, unit: "秒", range: 1...600)
                    note("网速独立按设定间隔采样，默认 3 秒。其他模块自适应时常规、省电或电池使用常规间隔；面板打开期间固定快档 1s/10s。", onMid: true)
                }
                VStack(alignment: .leading, spacing: Spacing.inGroup) {
                    groupLabel("空闲采样")
                    NumberBar(label: "无输入进入空闲", value: $idleThreshold, unit: "秒", range: 10...86400)
                    HStack(spacing: 16) {
                        NumberBar(label: "插电采样间隔", value: $idleAC, unit: "秒", range: 1...3600)
                        NumberBar(label: "电池采样间隔", value: $idleBattery, unit: "秒", range: 1...3600)
                    }
                    note("空闲档优先于固定倍率。默认常规 5 秒、插电空闲 15 秒、电池空闲 30 秒，空闲阈值 300 秒。", onMid: true)
                }
                VStack(alignment: .leading, spacing: Spacing.inGroup) {
                    groupLabel("面板曲线")
                    InspectorBar {
                        Text("显示窗口:")
                        Spacer(minLength: 4)
                        token(["60 秒", "5 分钟"], values: [60, 300], selection: $curveWindow)
                            .accessibilityLabel("面板曲线显示窗口")
                    }
                    note("5 分钟窗口的曲线渲染在后续版本提供，当前仍按 60 秒绘制。", onMid: true)
                }
            }
            .padding(EdgeInsets(top: 26, leading: 28, bottom: 28, trailing: 28))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Palette.fullBackground)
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
