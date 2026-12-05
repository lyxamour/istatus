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

// 设置窗口（consumer 设计稿）：顶部「菜单栏 / 用量提示与调度 / 主题」分段标签 + 行卡片页，默认打开菜单栏页。
// 整窗纳入主题：结构色从 ThemeManager 面板色板派生，主题或系统深浅切换即时换色；
// @AppStorage 与 AppSettings 写同一批 UserDefaults key，改即生效（AppDelegate 观察默认库变化）。

/// 设计稿色板：结构色随当前主题（ThemeManager 面板色板）派生，设置窗口与下拉内容一致换色；
/// adaptive(_:_:) 仍是「深 / 浅固定值跟随系统」，供与主题无关的字面色使用。
enum Palette {
    private static var pal: ThemePalette { ThemeManager.shared.palette }
    static func adaptive(_ dark: NSColor, _ light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }
    static func adaptive(_ dark: UInt32, _ light: UInt32) -> Color { adaptive(NSColor(hex: dark), NSColor(hex: light)) }

    static var text: Color { Color(hexValue: pal.text) }
    static var sub: Color { Color(hexValue: pal.secondary) }
    // line 高字节是 alpha（稿 rgba 描边），取色后补透明度
    static var line: Color { Color(hexValue: pal.line).opacity(Double(pal.line >> 24) / 255) }
    static var card: Color { Color(hexValue: pal.block) }
    // 页签条与悬停底从卡片色向正文色混合，保持「条底比卡片浅一档」的层级关系
    static var wash: Color { Color(hexValue: mix(pal.block, pal.text, 0.08)) }
    static var hover: Color { Color(hexValue: mix(pal.block, pal.text, 0.12)) }
    static var accent: Color { Color(hexValue: pal.accent) }
    static var background: Color { Color(hexValue: pal.background) }

    /// RGB 各通道向 other 线性插值 t（0–1）。
    private static func mix(_ base: UInt32, _ other: UInt32, _ t: Double) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let a = Double((base >> shift) & 0xff), b = Double((other >> shift) & 0xff)
            return UInt32((a + (b - a) * t).rounded())
        }
        return channel(16) << 16 | channel(8) << 8 | channel(0)
    }
}

/// 设计稿字号：页标题 20、分组标题 14 semibold、行文字 13、注释 12。
enum Fonts {
    static let title = Font.system(size: 20)
    static let group = Font.system(size: 14, weight: .semibold)
    static let sentence = Font.system(size: 13)
    static let note = Font.system(size: 12)
}

/// 设计稿间距：组内行距 7、组间 20。
enum Spacing {
    static let inGroup: CGFloat = 7
    static let betweenGroups: CGFloat = 20
}

struct SettingsView: View {
    @State private var page: SettingsPage = .menuBar
    @ObservedObject private var themeMgr = ThemeManager.shared
    @AppStorage("general.language") private var languageRaw = AppLanguage.system.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // .id 随主题色板换值：整棵子树按新色板重建（Palette 静态取色需要重建才生效）
        VStack(spacing: 0) {
            tabs
            Group {
                switch page {
                case .menuBar: MenuBarPage()
                case .usage: UsageSchedulePage()
                case .theme: ThemePage()
                case .general: GeneralPage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // 页签切换：150ms 交叉淡入（降低动态时直切）
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: page)
        }
        // .id 随语言设置换值：整棵子树按新语言重建（文案在 body 里查 L10n 表）
        .id(languageRaw)
        .frame(minWidth: 700, maxWidth: .infinity, minHeight: 432, maxHeight: .infinity)
        .font(Fonts.sentence)
        .foregroundStyle(Palette.text)
        .background(Palette.background)
    }

    /// 设计稿 .tabs：整条放在 wash 圆角条（radius 12、内边距 4）里，选中白底抬升、未选中透明。
    private var tabs: some View {
        HStack(spacing: 5) {
            ForEach(SettingsPage.allCases, id: \.self) { tab($0) }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.wash))
        .padding(.horizontal, 28)
        .padding(.top, 20)
        .padding(.bottom, 6)
    }

    private func tab(_ item: SettingsPage) -> some View {
        SettingsTab(item: item, selected: page == item) { page = item }
    }
}

/// 页签：选中卡片底抬升，未选中悬停淡入 hover 底（底色叠在文字下，稿 #2C3950 / #F3F6FC）。
private struct SettingsTab: View {
    let item: SettingsPage
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Text(item.title)
                .fontWeight(selected ? .semibold : .regular)
                .foregroundStyle(selected ? Palette.accent : Palette.text)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Palette.card : Color.clear))
                .background(RoundedRectangle(cornerRadius: 8).fill(Palette.hover.opacity(hovering && !selected ? 0.55 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        // 悬停底 100ms 微淡入（高频动作只做近不可察的过渡）；选中底由容器的 page 动画带动
        .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: hovering)
        .focusable(false)  // 初始焦点落首签会画系统焦点圈（macOS 13 无 focusRingDisabled），与选中卡片底重复；选中态由卡片底 + 强调色表达
        .help(item.title)
        .accessibilityLabel(item.title)
        .accessibilityIdentifier("settings.page.\(item.identifier)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension SettingsPage {
    var identifier: String {
        switch self {
        case .menuBar: return "menubar"
        case .usage: return "usage"
        case .theme: return "theme"
        case .general: return "general"
        }
    }
}

// MARK: - 共用容器与行卡片（MenuBarPage 接同一套 token）

func pageTitle(_ title: String) -> some View {
    Text(title).font(Fonts.title).tracking(-0.5).frame(minHeight: 28)
        .accessibilityAddTraits(.isHeader)
}

func groupLabel(_ title: String, hint: String? = nil) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(title).font(Fonts.group)
        if let hint { Text(hint).font(Fonts.note).foregroundStyle(Palette.sub) }
    }
    .accessibilityAddTraits(.isHeader)
}

func note(_ text: String) -> some View {
    Text(text).font(Fonts.note).lineSpacing(4)
        .foregroundStyle(Palette.sub)
        .fixedSize(horizontal: false, vertical: true)
}

/// 设计稿行卡片：label 左、控件右，行高 ≥44pt，圆角 8，纸色卡放在 wash 圆角容器（groupCard）内。
func settingRow<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
    HStack(spacing: 12) {
        Text(label).font(Fonts.sentence)
        Spacer(minLength: 12)
        control()
    }
    .padding(.horizontal, 14)
    .frame(maxWidth: .infinity, minHeight: 44)
    .background(RoundedRectangle(cornerRadius: 8).fill(Palette.card))
}

/// wash 底圆角容器（radius 14）包一组行卡片；分组标题在容器外，标题 14pt semibold。
func groupCard<Content: View>(_ title: String, hint: String? = nil, rowSpacing: CGFloat = Spacing.inGroup,
                              @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 8) {
        groupLabel(title, hint: hint)
        VStack(alignment: .leading, spacing: rowSpacing) { content() }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(Palette.wash))
    }
}

/// 悬停时给卡片描一层次要色描边（不拦截点击、不进辅助功能树）；enabled=false 时（如选中态）不生效。
private struct CardHoverTint: ViewModifier {
    let cornerRadius: CGFloat
    var enabled = true
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .overlay(RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(Palette.sub.opacity(hovering && enabled ? 0.55 : 0), lineWidth: 1))
            .onHover { hovering = $0 }
    }
}

/// 数字输入小框：圆角 8、线描边、monospacedDigit（稿 input[type=number]）。越界按 range 夹住；聚焦换强调描边。
struct NumberBox: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    var width: CGFloat = 64
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", value: Binding(get: { value }, set: { value = min(max($0, range.lowerBound), range.upperBound) }),
                  format: .number.grouping(.never))
            .textFieldStyle(.plain)
            .focused($focused)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .foregroundStyle(Palette.text)
            .padding(.horizontal, 8)
            .frame(width: width, height: 28)
            .background(RoundedRectangle(cornerRadius: 8).fill(Palette.hover))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? Palette.accent : Palette.line, lineWidth: focused ? 1.5 : 1))
    }
}

func numberRow(_ label: String, value: Binding<Int>, unit: String, range: ClosedRange<Int>) -> some View {
    settingRow(label) {
        HStack(spacing: 6) {
            NumberBox(value: value, range: range).accessibilityLabel(label)
            Text(unit).font(Fonts.note).foregroundStyle(Palette.sub)
        }
    }
}

// 预置主色板（One Dark 谱系）；「跟随主题」= color 为 nil
let moduleColorPresets: [(UInt32, String)] = [
    (0x61afef, "蓝"), (0x56b6c2, "青"), (0x1a7a34, "绿"), (0xe5c07b, "黄"),
    (0xd19a66, "橙"), (0xe06c75, "红"), (0xc678dd, "紫"), (0xef8fa3, "粉"),
]

// SwiftUI Menu 在 macOS 上点开时才临时生成 NSMenu，菜单项图标实机不显示，自定义 label 也会被压成纯文字；
// 检查器下拉条统一用无边框 NSPopUpButton，嵌在行卡片里，菜单项图标按原色绘制。
struct PopUp: NSViewRepresentable {
    let items: [(title: String, image: NSImage?)]
    @Binding var selection: Int

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.isBordered = false
        button.controlSize = .regular
        button.font = .systemFont(ofSize: 13, weight: .medium)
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

// MARK: - 主题页（封面流选择：中间卡片即当前生效主题的整幅样例，两侧露出上一张 / 下一张，手滑翻卡）

struct ThemePage: View {
    @AppStorage("appearance.theme") private var theme = AppSettings.ThemeChoice.system.rawValue
    @ObservedObject private var themeMgr = ThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var current = 0
    @State private var dragWidth: CGFloat = 0
    @State private var entered = false

    private var choices: [AppSettings.ThemeChoice] { Array(AppSettings.ThemeChoice.allCases) }
    private var snap: Animation? { reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.92) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            pageTitle(L10n.str("主题"))
            coverflow
            footer
            note(L10n.str("左右滑动翻看主题，中间卡片即当前生效主题，整个设置窗口跟随换色。每张卡片是该主题的样例：菜单栏（文案、低 / 中 / 高三档读数、下行 / 上行网速、曲线、柱、图标、拨测状态点）与下拉面板（底色、正文、次要文字、曲线）。「跟随系统」随系统深浅：深色 One Dark；浅色时面板用系统浅色、托盘用高对比亮色线。"))
        }
        .padding(EdgeInsets(top: 8, leading: 28, bottom: 24, trailing: 28))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.background)
        .onAppear {
            current = choices.firstIndex(where: { $0.rawValue == theme }) ?? 0
            DispatchQueue.main.async {
                withAnimation(snap) { entered = true }
            }
        }
        .onChange(of: theme) { newValue in
            if let i = choices.firstIndex(where: { $0.rawValue == newValue }), i != current {
                withAnimation(snap) { current = i }
            }
        }
    }

    // 翻到哪张即选中哪张（写 @AppStorage，ThemeManager 观察默认库变化即时换色）
    private func apply(_ i: Int) {
        guard choices.indices.contains(i) else { return }
        withAnimation(snap) {
            current = i
            dragWidth = 0
            theme = choices[i].rawValue
        }
    }

    /// 渲染位置：当前索引减去拖动折算张数；入场前先停在右侧远处，appear 后滑入
    private func pos(stageWidth w: CGFloat) -> Double {
        let base = entered ? Double(current) : Double(current) + 2.2
        return base - Double(dragWidth / max(w * 0.38, 1))
    }

    private var coverflow: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            ZStack {
                ForEach(Array(choices.enumerated()), id: \.element) { i, choice in
                    card(choice, index: i, stageWidth: w)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { dragWidth = $0.translation.width }
                    .onEnded { v in
                        // 松手带惯性：把预测位移的 40% 投射进来，吸附随收势而不是戛然而止
                        let flick = Double(v.predictedEndTranslation.width - v.translation.width) * 0.4
                        let shift = -(Double(v.translation.width) + flick) / max(w * 0.38, 1)
                        apply(min(max(Int((Double(current) + shift).rounded()), 0), choices.count - 1))
                    }
            )
            // 手指按住拖动时逐帧跟手不动画；松手 apply 里 dragWidth 归零，动画恢复
            .transaction { if dragWidth != 0 { $0.animation = nil } }
            .overlay(alignment: .leading) { chevron("chevron.left") { apply(current - 1) }.padding(.leading, 6) }
            .overlay(alignment: .trailing) { chevron("chevron.right") { apply(current + 1) }.padding(.trailing, 6) }
        }
        .clipped()
        .frame(minHeight: 290)
    }

    private func card(_ choice: AppSettings.ThemeChoice, index i: Int, stageWidth w: CGFloat) -> some View {
        let dark = colorScheme == .dark
        let off = Double(i) - pos(stageWidth: w)
        let absOff = Swift.abs(off)
        let selected = i == current
        let palette = choice.panelPalette(darkAppearance: dark)
        let line = Color(hexValue: palette.line).opacity(Double(palette.line >> 24) / 255)
        let id = "settings.theme.\(choice.rawValue)"
        return ThemeSample(tray: choice.trayPalette(darkAppearance: dark), panel: palette,
                           dark: dark, thresholds: AppSettings.shared.levelThresholds, id: id)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .padding(12)
            .frame(width: w * 0.62)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(hexValue: palette.background)))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? Palette.accent : line, lineWidth: selected ? 2 : 1))
            .overlay(alignment: .topLeading) {
                if selected {
                    Text(L10n.str("生效中"))
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Capsule().fill(Palette.accent))
                        .padding(10)
                        .transition(.scale(scale: 0.5, anchor: .topLeading).combined(with: .opacity))
                }
            }
            .scaleEffect(1 - min(absOff * 0.06, 0.3))
            .opacity(absOff > 2.6 ? 0 : max(1 - absOff * 0.42, 0))
            .rotation3DEffect(.degrees(off * -24), axis: (x: 0, y: 1, z: 0), perspective: 0.8)
            .offset(x: off * w * 0.56)
            .zIndex(Double(100 - Int(absOff * 10)))
            .allowsHitTesting(absOff < 2.6)
            // 远卡淡出后从辅助功能树移除（透明度 0 会被系统隐藏，这里显式声明语义）
            .accessibilityHidden(absOff > 2.6)
            .contentShape(Rectangle())
            .onTapGesture { if !selected { apply(i) } }
            .accessibilityLabel(choice.displayName)
            .accessibilityIdentifier(id)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func chevron(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.text)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Palette.card.opacity(0.82)))
                .overlay(Circle().strokeBorder(Palette.line))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                let choice = choices[current]
                Text(choice.displayName).font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .id(choice.rawValue)
                    .transition(.opacity)
                Text(family(of: choice)).font(.system(size: 11)).foregroundStyle(Palette.sub)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Capsule().strokeBorder(Palette.line))
                Spacer()
                Text("\(current + 1) / \(choices.count)")
                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(Palette.sub)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: current)
            dots
        }
    }

    private var dots: some View {
        HStack(spacing: 5) {
            ForEach(Array(choices.enumerated()), id: \.element) { i, choice in
                Capsule()
                    .fill(i == current ? Palette.accent : Palette.sub.opacity(0.28))
                    .frame(width: i == current ? 20 : 7, height: 7)
                    .padding(.leading, i > 0 && family(of: choices[i - 1]) != family(of: choice) ? 9 : 0)
                    .contentShape(Rectangle().size(width: 14, height: 14))
                    .onTapGesture { apply(i) }
                    .accessibilityLabel(choice.displayName)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8), value: current)
    }

    /// 圆点按族分组的间隔用；族归属是展示层概念，不进 IstatusCore
    private func family(of choice: AppSettings.ThemeChoice) -> String {
        switch choice {
        case .system, .systemLight, .systemDark, .light, .highContrastDark: return L10n.str("系统")
        case .dark, .oneLight: return "One"
        case .nord, .nordSnow: return "Nord"
        case .solarizedDark, .solarizedLight: return "Solarized"
        case .gruvboxDark, .gruvboxLight: return "Gruvbox"
        case .githubDark, .githubLight: return "GitHub"
        case .catppuccinMocha, .catppuccinLatte: return "Catppuccin"
        case .tokyoNight, .tokyoNightDay: return "Tokyo Night"
        case .rosePine, .rosePineDawn: return "Rosé Pine"
        case .everforestDark, .everforestLight: return "Everforest"
        case .kanagawaWave, .kanagawaLotus: return "Kanagawa"
        case .dracula, .alucard: return "Dracula"
        case .monokai: return "Monokai"
        case .ayuDark, .ayuLight: return "Ayu"
        }
    }

}

// MARK: - 用量提示与调度页（合并页）

struct UsageSchedulePage: View {
    @AppStorage("tray.interval") private var trayInterval = 15
    @AppStorage("appearance.warning") private var warning = 50
    @AppStorage("appearance.critical") private var critical = 80
    @AppStorage("appearance.netDown.warning") private var downWarning = 10
    @AppStorage("appearance.netDown.critical") private var downCritical = 50
    @AppStorage("appearance.netUp.warning") private var upWarning = 2
    @AppStorage("appearance.netUp.critical") private var upCritical = 10
    @AppStorage("appearance.latency.warning") private var latencyWarning = 100
    @AppStorage("appearance.latency.critical") private var latencyCritical = 300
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
                pageTitle(L10n.str("用量提示与调度"))
                groupCard(L10n.str("用量提示")) {
                    numberRow(L10n.str("托盘重绘节流"), value: $trayInterval, unit: L10n.str("秒"), range: 1...3600)
                    thresholdRow("", $warning, $critical, unit: "%", max: 100)
                    thresholdRow(L10n.str("下行"), $downWarning, $downCritical, unit: "MB/s", max: 10_000)
                    thresholdRow(L10n.str("上行"), $upWarning, $upCritical, unit: "MB/s", max: 10_000)
                    thresholdRow(L10n.str("延迟"), $latencyWarning, $latencyCritical, unit: "ms", max: 10_000)
                }
                note(L10n.str("""
                    负载三档（低绿、中黄、高红，取主题色板）作用于菜单栏读数与曲线 / 柱 / 图标、面板大数字、网速、拨测与进度条；\
                    展示块设了颜色时低档用块色，中、高档仍为黄、红。用量默认 50% · 80%（超过红色起点才红）；\
                    网速按方向分设，默认下行 10 · 50 MB/s、上行 2 · 10 MB/s（十进制）；延迟默认 100 · 300 ms，拨测失败恒红、超时恒黄。
                    """))
                groupCard(L10n.str("采样策略")) {
                    settingRow(L10n.str("采样倍率")) {
                        token([L10n.str("自适应"), L10n.str("固定 ×1"), L10n.str("固定 ×5"), L10n.str("固定 ×10")], values: ["", "1", "5", "10"], selection: $rateOverride)
                            .accessibilityLabel(L10n.str("采样倍率"))
                    }
                    numberRow(L10n.str("常规采样间隔"), value: $normalInterval, unit: L10n.str("秒"), range: 1...600)
                    numberRow(L10n.str("网速采样间隔"), value: $networkInterval, unit: L10n.str("秒"), range: 1...600)
                }
                note(L10n.str("网速独立按设定间隔采样，默认 3 秒。其他模块自适应时常规、省电或电池使用常规间隔；面板打开期间固定快档 1s/10s。"))
                groupCard(L10n.str("空闲采样")) {
                    numberRow(L10n.str("无输入进入空闲"), value: $idleThreshold, unit: L10n.str("秒"), range: 10...86400)
                    numberRow(L10n.str("插电采样间隔"), value: $idleAC, unit: L10n.str("秒"), range: 1...3600)
                    numberRow(L10n.str("电池采样间隔"), value: $idleBattery, unit: L10n.str("秒"), range: 1...3600)
                }
                note(L10n.str("空闲档优先于固定倍率。默认常规 5 秒、插电空闲 15 秒、电池空闲 30 秒，空闲阈值 300 秒。"))
                groupCard(L10n.str("面板曲线")) {
                    settingRow(L10n.str("显示窗口")) {
                        token([L10n.str("60 秒"), L10n.str("5 分钟")], values: [60, 300], selection: $curveWindow)
                            .accessibilityLabel(L10n.str("面板曲线显示窗口"))
                    }
                }
                note(L10n.str("5 分钟窗口的曲线渲染在后续版本提供，当前仍按 60 秒绘制。"))
            }
            .padding(EdgeInsets(top: 8, leading: 28, bottom: 28, trailing: 28))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Palette.background)
    }

    // 一对黄 / 红起点：改黄色起点时把红色起点推到黄 + 1 以上（同 AppSettings 读端夹取）
    private func thresholdRow(_ name: String, _ low: Binding<Int>, _ high: Binding<Int>, unit: String, max: Int) -> some View {
        settingRow(name.isEmpty ? L10n.str("负载阈值（黄 / 红）") : L10n.str("%1$@阈值（黄 / 红）", name)) {
            HStack(spacing: 6) {
                NumberBox(value: Binding(get: { low.wrappedValue }, set: {
                    low.wrappedValue = $0
                    if high.wrappedValue < $0 + 1 { high.wrappedValue = $0 + 1 }
                }), range: 1...(max - 1))
                .accessibilityLabel(L10n.str("%1$@黄色起点", name))
                Text("/").foregroundStyle(Palette.sub)
                NumberBox(value: high, range: min(low.wrappedValue + 1, max)...max)
                    .accessibilityLabel(L10n.str("%1$@红色起点", name))
                Text(unit).font(Fonts.note).foregroundStyle(Palette.sub)
            }
        }
    }

    private func token<Value: Equatable>(_ titles: [String], values: [Value], selection: Binding<Value>) -> some View {
        PopUp(items: titles.map { ($0, nil) }, selection: Binding(
            get: { values.firstIndex(of: selection.wrappedValue) ?? 0 },
            set: { selection.wrappedValue = values[$0] }
        ))
        .fixedSize()
    }
}

// MARK: - 通用页（界面语言）

struct GeneralPage: View {
    @AppStorage("general.language") private var language = AppLanguage.system.rawValue

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.betweenGroups) {
                pageTitle(L10n.str("通用"))
                groupCard(L10n.str("语言")) {
                    settingRow(L10n.str("界面语言")) {
                        languagePicker
                            .accessibilityLabel(L10n.str("界面语言"))
                    }
                }
                note(L10n.str("「跟随系统」按 macOS 首选语言显示。切换后菜单栏、下拉面板与设置窗口立即生效，无需重启。"))
            }
            .padding(EdgeInsets(top: 8, leading: 28, bottom: 28, trailing: 28))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Palette.background)
    }

    private var languagePicker: some View {
        PopUp(
            items: AppLanguage.allCases.map { (L10n.str($0.nativeName), nil) },
            selection: Binding(
                get: { AppLanguage.allCases.firstIndex(where: { $0.rawValue == language }) ?? 0 },
                set: { language = AppLanguage.allCases[$0].rawValue }
            )
        )
        .fixedSize()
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
                    .accessibilityElement().accessibilityLabel(L10n.str("曲线")).accessibilityIdentifier("\(id).sample.sparkline")
                percent(low).accessibilityIdentifier("\(id).sample.low")
            }
            HStack(spacing: 4) {
                Capsule().fill(graphic(medium.parts[0].level, fallback: \.foreground, minimum: ModuleColor.trayTextMinimum))
                    .frame(width: 18, height: 2)
                    .accessibilityElement().accessibilityLabel(L10n.str("柱")).accessibilityIdentifier("\(id).sample.bar")
                percent(medium).accessibilityIdentifier("\(id).sample.medium")
            }
            HStack(spacing: 4) {
                Image(systemName: "cpu").font(.system(size: 13, weight: .semibold)).foregroundStyle(graphic(high.parts[0].level))
                    .accessibilityLabel(L10n.str("图标")).accessibilityIdentifier("\(id).sample.icon")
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
                Text(L10n.str("正文 23%")).foregroundStyle(Color(hexValue: panel.text)).accessibilityIdentifier("\(id).sample.panel.text")
                Text(L10n.str("次要文字")).font(.system(size: 10)).foregroundStyle(Color(hexValue: panel.secondary))
                    .accessibilityIdentifier("\(id).sample.panel.secondary")
            }
            SampleCurve(color: Color(hexValue: panel.accent)).frame(width: 80, height: 22)
                .accessibilityElement().accessibilityLabel(L10n.str("面板曲线")).accessibilityIdentifier("\(id).sample.panel.curve")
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
            w.title = L10n.str("istatus 设置")
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.contentMinSize = NSSize(width: 700, height: 432)
            // 关闭即释放 SwiftUI 树（设置窗是全应用最大的界面树，启动即弹、常驻会一直占内存），下次 open 重建
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { note in
                (note.object as? NSWindow)?.contentView = nil
            }
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        if window?.contentView == nil {
            // hosting view 默认按 SwiftUI 理想宽度布局，Form 会撑到窗口外；
            // 四边钉住 contentView 才能让 SwiftUI 拿到真实窗口宽度。
            let host = NSHostingView(rootView: SettingsView())
            host.translatesAutoresizingMaskIntoConstraints = false
            window?.contentView = host
            if let content = host.superview {
                NSLayoutConstraint.activate([
                    host.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                    host.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                    host.topAnchor.constraint(equalTo: content.topAnchor),
                    host.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                ])
            }
        }
        syncAppearance()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// 窗口外观随主题深浅：滑块、次级文字、菜单等系统语义色跟着主题走（跟随系统主题时即随系统）。
    /// ThemeManager.refresh 在主题或系统深浅变化时调用。
    static func syncAppearance() {
        window?.appearance = NSAppearance(named: ThemeManager.shared.palette.isLight ? .aqua : .darkAqua)
    }
}
