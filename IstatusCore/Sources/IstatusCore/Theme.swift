import Foundation

/// One Dark 官方色板（atom/one-dark-syntax、one-dark-ui）；Foundation-only hex 常量，
/// UI 层自行映射到 NSColor / SwiftUI Color。浅色固定项见 ThemePalette.oneLight（R60）。
public enum OneDark {
    public static let background = UInt32(0x282c34)  // 面板底色
    public static let foreground = UInt32(0xabb2bf)  // 前景
    public static let blue = UInt32(0x61afef)        // accent / 上行 / 读取
    public static let green = UInt32(0x98c379)       // 低档 / 写入
    public static let yellow = UInt32(0xe5c07b)      // 中档
    public static let red = UInt32(0xe06c75)         // 高档
    public static let purple = UInt32(0xc678dd)
    public static let cyan = UInt32(0x56b6c2)        // 下行
    public static let gray = UInt32(0x5c6370)        // 分组标题
    public static let trackGray = UInt32(0x3e4451)   // 进度条轨道（one-dark-ui 深灰）
}

/// 成套配色：托盘与面板共用字段；hex 常量，UI 层自行映射 NSColor / SwiftUI Color。
public struct ThemePalette: Hashable {
    public let background, foreground, accent, cyan, green, yellow, red, gray, track: UInt32
    /// 面色（v3.1 稿 THEMES）：区块底、描边、正文、次要文字。line 为 0xAARRGGBB（稿里是 rgba 半透明），其余 0xRRGGBB。
    public let block, line, text, secondary: UInt32
    public init(background: UInt32, foreground: UInt32, accent: UInt32, cyan: UInt32,
                green: UInt32, yellow: UInt32, red: UInt32, gray: UInt32, track: UInt32,
                block: UInt32, line: UInt32, text: UInt32, secondary: UInt32) {
        self.background = background; self.foreground = foreground; self.accent = accent
        self.cyan = cyan; self.green = green; self.yellow = yellow
        self.red = red; self.gray = gray; self.track = track
        self.block = block; self.line = line; self.text = text; self.secondary = secondary
    }
}

extension ThemePalette {
    // One Dark（现状默认深色）
    public static let oneDark = ThemePalette(
        background: OneDark.background, foreground: OneDark.foreground, accent: OneDark.blue,
        cyan: OneDark.cyan, green: OneDark.green, yellow: OneDark.yellow,
        red: OneDark.red, gray: OneDark.gray, track: OneDark.trackGray,
        block: 0x2f343e, line: 0x12ffffff, text: 0xdfe3ea, secondary: 0xa0a8b7
    )
    // 高对比亮色（现状浅色模式下托盘线的取值，背景取近白）
    public static let light = ThemePalette(
        background: 0xf6f7f8, foreground: 0x8c8878, accent: 0x4c7ed9,
        cyan: 0x0b7285, green: 0x1a7f37, yellow: 0x9a6700,
        red: 0xc23b22, gray: 0x9aa0a6, track: 0xdedede,
        block: 0xffffff, line: 0x17000000, text: 0x1f2328, secondary: 0x57606a
    )
    // 系统浅色（v3.1 稿 THEMES.syslight，仅「跟随系统」+ 浅色外观时的面板用）；
    // gray / track 稿里没有，沿用高对比亮色
    public static let systemLight = ThemePalette(
        background: 0xefeff1, foreground: 0x3c3c43, accent: 0x3478f6,
        cyan: 0x00788a, green: 0x1d7a33, yellow: 0xa95f00,
        red: 0xc7000f, gray: 0x9aa0a6, track: 0xdedede,
        block: 0xffffff, line: 0x14000000, text: 0x1d1d1f, secondary: 0x636366
    )
    // Nord（One Dark 之外的成套深色）
    public static let nord = ThemePalette(
        background: 0x2e3440, foreground: 0xeceff4, accent: 0x88c0d0,
        cyan: 0x8fbcbb, green: 0xa3be8c, yellow: 0xebcb8b,
        red: 0xbf616a, gray: 0x4c566a, track: 0x3b4252,
        block: 0x3b4252, line: 0x12ffffff, text: 0xeceff4, secondary: 0xb9c1cf
    )

    // MARK: - R60/R61 新增主题族

    // 系统深色（系统浅色的对位；accent/绿/黄/红/青取 Apple HIG 系统色深色变体，
    // developer.apple.com/design/human-interface-guidelines/color）
    public static let systemDark = ThemePalette(
        background: 0x282828, foreground: 0xeaeaea, accent: 0x0a84ff,
        cyan: 0x64d2ff, green: 0x32d74b, yellow: 0xffd60a,
        red: 0xff453a, gray: 0x6c6c70, track: 0x323232,
        block: 0x323232, line: 0x12ffffff, text: 0xeaeaea, secondary: 0x9f9fa3
    )
    // 高对比深色（现状「高对比亮色」的对位：同一族暖灰前景 + 提亮的用量色）
    public static let highContrastDark = ThemePalette(
        background: 0x1a1f25, foreground: 0xc9c3b3, accent: 0x6ba3f0,
        cyan: 0x31c3d6, green: 0x32a854, yellow: 0xd9a02a,
        red: 0xe5534b, gray: 0x768390, track: 0x272d34,
        block: 0x272d34, line: 0x12ffffff, text: 0xdde1e6, secondary: 0xa6adb6
    )
    // One Light（atom/one-light-syntax styles/colors.less：bg hsl(230,1%,98%)=#fafafa、
    // mono-1 #383a42、hue-2 蓝 #4078f2、hue-1 青 #0184bc、hue-4 绿 #50a14f、hue-6-2 黄 #c18401、hue-5 红 #e45649、mono-3 #a0a1a7）
    public static let oneLight = ThemePalette(
        background: 0xfafafa, foreground: 0x383a42, accent: 0x4078f2,
        cyan: 0x0184bc, green: 0x407e3f, yellow: 0x9a6901,
        red: 0xe45649, gray: 0xa0a1a7, track: 0xdedede,
        block: 0xffffff, line: 0x17000000, text: 0x383a42, secondary: 0x686d78
    )
    // Nord Snow Storm（Nord 官方色板 nordtheme.com/docs/colors-and-palettes：bg nord6 #eceff4、
    // 文字 nord0 #2e3440、accent nord10 #5e81ac、secondary nord3 #4c566a、track nord4 #d8dee9；
    // 青/绿/黄官方浅色调（nord7/14/13）对浅底对比不足，保色相调暗）
    public static let nordSnow = ThemePalette(
        background: 0xeceff4, foreground: 0x2e3440, accent: 0x5e81ac,
        cyan: 0x558e8d, green: 0x55703f, yellow: 0x996f1b,
        red: 0xbf616a, gray: 0x9aa5b1, track: 0xd8dee9,
        block: 0xffffff, line: 0x17000000, text: 0x2e3440, secondary: 0x4c566a
    )
    // Solarized Dark（altercation/solarized：base03 #002b36 底、base02 #073642 区块、base0 #839496、base1 #93a1a1、
    // base01 #586e75；黄 #b58900 / 红 #dc322f 按对比微提亮，青 #2aa198、绿 #859900 提亮至达标）
    public static let solarizedDark = ThemePalette(
        background: 0x002b36, foreground: 0x839496, accent: 0x268bd2,
        cyan: 0x2aa198, green: 0x90a600, yellow: 0xc29300,
        red: 0xe04845, gray: 0x586e75, track: 0x073642,
        block: 0x073642, line: 0x12ffffff, text: 0x93a1a1, secondary: 0x91a0a2
    )
    // Solarized Light（同上：base3 #fdf6e3 底、base2 #eee8d5 区块、base00 #657b83）
    public static let solarizedLight = ThemePalette(
        background: 0xfdf6e3, foreground: 0x657b83, accent: 0x268bd2,
        cyan: 0x248d84, green: 0x596500, yellow: 0x816100,
        red: 0xdc322f, gray: 0x93a1a1, track: 0xeee8d5,
        block: 0xeee8d5, line: 0x17000000, text: 0x53666e, secondary: 0x53666e
    )
    // Gruvbox Dark（morhetz/gruvbox：bg #282828、bg1 #3c3836、fg #ebdbb2、fg2 #bdae93、gray #928374、
    // blue #83a598、aqua #8ec07c、green #b8bb26、yellow #fabd2f、red #fb4934）
    public static let gruvboxDark = ThemePalette(
        background: 0x282828, foreground: 0xebdbb2, accent: 0x83a598,
        cyan: 0x8ec07c, green: 0xb8bb26, yellow: 0xfabd2f,
        red: 0xfb4934, gray: 0x928374, track: 0x3c3836,
        block: 0x3c3836, line: 0x12ffffff, text: 0xebdbb2, secondary: 0xbdae93
    )
    // Gruvbox Light（同上：bg0 #fbf1c7、fg #3c3836、gray #7c6f64、blue #076678、aqua #427b58；
    // 绿 #98971a / 黄 #b57614 对浅底不足，保色相调暗）
    public static let gruvboxLight = ThemePalette(
        background: 0xfbf1c7, foreground: 0x3c3836, accent: 0x076678,
        cyan: 0x427b58, green: 0x6c6b12, yellow: 0x9f6812,
        red: 0x9d0006, gray: 0x9d8b72, track: 0xebdbb2,
        block: 0xffffff, line: 0x17000000, text: 0x3c3836, secondary: 0x75695e
    )
    // GitHub Dark（primer/primitives github-dark color roles：canvas #0d1117、block canvas.inset #161b22、
    // fg.default #e6edf3、fg.muted #8b949e、accent #58a6ff、success #3fb950、attention #d29922、danger #f85149）
    public static let githubDark = ThemePalette(
        background: 0x0d1117, foreground: 0xe6edf3, accent: 0x58a6ff,
        cyan: 0x39c5cf, green: 0x3fb950, yellow: 0xd29922,
        red: 0xf85149, gray: 0x6e7681, track: 0x161b22,
        block: 0x161b22, line: 0x12ffffff, text: 0xe6edf3, secondary: 0x8b949e
    )
    // GitHub Light（primer/primitives light：canvas.subtle #f6f8fa、fg.default #1f2328、fg.muted #59636e、
    // accent #0969da、success #1a7f37、attention #9a6700、danger #cf222e）
    public static let githubLight = ThemePalette(
        background: 0xf6f8fa, foreground: 0x1f2328, accent: 0x0969da,
        cyan: 0x1b7c83, green: 0x1a7f37, yellow: 0x9a6700,
        red: 0xcf222e, gray: 0x8c959f, track: 0xd0d7de,
        block: 0xffffff, line: 0x17000000, text: 0x1f2328, secondary: 0x59636e
    )
    // Catppuccin Mocha（catppuccin/palette palette.json：base #1e1e2e、surface0 #313244、text #cdd6f4、
    // subtext0 #a6adc8、overlay1 #7f849c、blue #89b4fa、teal #94e2d5、green #a6e3a1、yellow #f9e2af、red #f38ba8）
    public static let catppuccinMocha = ThemePalette(
        background: 0x1e1e2e, foreground: 0xcdd6f4, accent: 0x89b4fa,
        cyan: 0x94e2d5, green: 0xa6e3a1, yellow: 0xf9e2af,
        red: 0xf38ba8, gray: 0x7f849c, track: 0x313244,
        block: 0x313244, line: 0x12ffffff, text: 0xcdd6f4, secondary: 0xa6adc8
    )
    // Catppuccin Latte（同上：base #eff1f5、surface0 #ccd0da、text #4c4f69、subtext0 #6c6f85、
    // blue #1e66f5、teal #179299；绿 #40a02b / 黄 #df8e1d 对白底不足，保色相调暗）
    public static let catppuccinLatte = ThemePalette(
        background: 0xeff1f5, foreground: 0x4c4f69, accent: 0x1e66f5,
        cyan: 0x179299, green: 0x30781f, yellow: 0x9d6415,
        red: 0xd20f39, gray: 0x9ca0b0, track: 0xccd0da,
        block: 0xffffff, line: 0x17000000, text: 0x4c4f69, secondary: 0x66697e
    )
    // Tokyo Night（folke/tokyonight.nvim extras tokyonight_night：bg #1a1b26、fg #c0caf5、bg_highlight #292e42、
    // blue #7aa2f7、cyan #7dcfff、green #9ece6a、yellow #e0af68、red #f7768e、comment #565f89 提亮为 secondary）
    public static let tokyoNight = ThemePalette(
        background: 0x1a1b26, foreground: 0xc0caf5, accent: 0x7aa2f7,
        cyan: 0x7dcfff, green: 0x9ece6a, yellow: 0xe0af68,
        red: 0xf7768e, gray: 0x565f89, track: 0x292e42,
        block: 0x292e42, line: 0x12ffffff, text: 0xc0caf5, secondary: 0x969abd
    )
    // Tokyo Night Day（extras tokyonight_day：bg #e1e2e7、bg_highlight #c4c8da、fg #3760bf、blue #2e7de9、
    // teal #118c74、green #587539、yellow #8c6c3e、red #f7768e→day red #f52a65）
    public static let tokyoNightDay = ThemePalette(
        background: 0xe1e2e7, foreground: 0x3760bf, accent: 0x2e7de9,
        cyan: 0x118c74, green: 0x526c35, yellow: 0x8c6c3e,
        red: 0xf52a65, gray: 0x8f9bb8, track: 0xc4c8da,
        block: 0xffffff, line: 0x17000000, text: 0x3760bf, secondary: 0x54608b
    )
    // Rosé Pine Main（rose-pine/palette palette.json：base #191724、surface #1f1d2e、text #e0def4、
    // muted #6e6a86、subtle #908caa、iris #c4a7e7 作 accent、foam #9ccfd8 青、gold #f6c177 黄、love #eb6f92 红；
    // pine #31748f 提亮作绿档）
    public static let rosePine = ThemePalette(
        background: 0x191724, foreground: 0xe0def4, accent: 0xc4a7e7,
        cyan: 0x9ccfd8, green: 0x3d94b6, yellow: 0xf6c177,
        red: 0xeb6f92, gray: 0x6e6a86, track: 0x1f1d2e,
        block: 0x1f1d2e, line: 0x12ffffff, text: 0xe0def4, secondary: 0x908caa
    )
    // Rosé Pine Dawn（同上：base #faf4ed、overlay #f2e9e1、text #575279、subtle #797593、iris #907aa9 accent、
    // pine #286983 绿、foam #56949f 青、gold 调暗 #a56712、love #b4637a）
    public static let rosePineDawn = ThemePalette(
        background: 0xfaf4ed, foreground: 0x575279, accent: 0x907aa9,
        cyan: 0x56949f, green: 0x286983, yellow: 0xa56712,
        red: 0xb4637a, gray: 0x9893a5, track: 0xf2e9e1,
        block: 0xffffff, line: 0x17000000, text: 0x575279, secondary: 0x6c6886
    )
    // Everforest Dark（sainnhe/everforest autoload palette，medium：bg0 #2d353b、bg1 #343f44、fg #d3c6aa、
    // grey2 #9da9a0、grey0 #7a8478、blue #7fbbb3、aqua #83c092、green #a7c080、yellow #dbbc7f、red #e67e80）
    public static let everforestDark = ThemePalette(
        background: 0x2d353b, foreground: 0xd3c6aa, accent: 0x7fbbb3,
        cyan: 0x83c092, green: 0xa7c080, yellow: 0xdbbc7f,
        red: 0xe67e80, gray: 0x7a8478, track: 0x343f44,
        block: 0x343f44, line: 0x12ffffff, text: 0xd3c6aa, secondary: 0xa4afa7
    )
    // Everforest Light（同上 light：bg0 #fdf6e3、bg_dim #efebd4、fg #5c6a72、grey0 #a6b0a0、blue #3a94c5、
    // aqua #35a77c 提亮、green #8da101 / yellow #dfa000 调暗、red #f85552）
    public static let everforestLight = ThemePalette(
        background: 0xfdf6e3, foreground: 0x5c6a72, accent: 0x3a94c5,
        cyan: 0x329d75, green: 0x616d01, yellow: 0x916a00,
        red: 0xf85552, gray: 0xa6b0a0, track: 0xefebd4,
        block: 0xffffff, line: 0x17000000, text: 0x5c6a72, secondary: 0x5c6a72
    )
    // Kanagawa Wave（rebelot/kanagawa.nvim colors.lua：sumiInk3 #1f1f28 底、sumiInk4 #2a2a37、fg #dcd7ba、
    // dragonGray #a6a69c、fujiGray #727169、crystalBlue #7e9cd8、springBlue #7fb4ca、springGreen #98bb6c、
    // autumnYellow #dca561、waveRed #e46876）
    public static let kanagawaWave = ThemePalette(
        background: 0x1f1f28, foreground: 0xdcd7ba, accent: 0x7e9cd8,
        cyan: 0x7fb4ca, green: 0x98bb6c, yellow: 0xdca561,
        red: 0xe46876, gray: 0x727169, track: 0x2a2a37,
        block: 0x2a2a37, line: 0x12ffffff, text: 0xdcd7ba, secondary: 0xa6a69c
    )
    // Kanagawa Lotus（同上：lotusWhite3 #f2ecbc 底、lotusGray #dcd7ba、lotusInk1 #545464、lotusGray2 #716e61、
    // lotusBlue4 #4d699b、lotusGreen #6f894e 调暗、lotusYellow #77713f、lotusRed #c84053、青取派生蓝青）
    public static let kanagawaLotus = ThemePalette(
        background: 0xf2ecbc, foreground: 0x545464, accent: 0x4d699b,
        cyan: 0x1a7f9d, green: 0x5a713f, yellow: 0x77713f,
        red: 0xc84053, gray: 0x8a8980, track: 0xdcd7ba,
        block: 0xffffff, line: 0x17000000, text: 0x545464, secondary: 0x6a675b
    )
    // Dracula（draculatheme.com/specifications：bg #282a36、fg #f8f8f2、purple #bd93f9、cyan #8be9fd、
    // green #50fa7b、yellow #f1fa8c、red #ff5555、comment #6272a4 提亮为 secondary）
    public static let dracula = ThemePalette(
        background: 0x282a36, foreground: 0xf8f8f2, accent: 0xbd93f9,
        cyan: 0x8be9fd, green: 0x50fa7b, yellow: 0xf1fa8c,
        red: 0xff5555, gray: 0x6272a4, track: 0x343642,
        block: 0x343642, line: 0x12ffffff, text: 0xf8f8f2, secondary: 0x9aa3c7
    )
    // Dracula Alucard（Dracula Pro 浅色变体的社区端口 jaljoue/dracula-alucard.nvim palette.lua：
    // bg #fffbef、fg #1f1f1f、purple #644ac9、cyan #036a96、green #14710a、yellow #846e15、red #cb3a2a、
    // comment #6c664b、menu #f5f1e3；官方 Dracula Pro 色值未公开）
    public static let alucard = ThemePalette(
        background: 0xfffbeb, foreground: 0x1f1f1f, accent: 0x644ac9,
        cyan: 0x036a96, green: 0x14710a, yellow: 0x846e15,
        red: 0xcb3a2a, gray: 0x9b9278, track: 0xf5f1e3,
        block: 0xffffff, line: 0x17000000, text: 0x1f1f1f, secondary: 0x6c664b
    )
    // Monokai（经典 Monokai 色板：bg #272822、fg #f8f8f2、green #a6e22e、yellow #e6db74、red #f92672、
    // purple #ae81ff、blue/cyan #66d9ef、comment #75715e 提亮为 secondary；仅深色，官方无浅色版）
    public static let monokai = ThemePalette(
        background: 0x272822, foreground: 0xf8f8f2, accent: 0xae81ff,
        cyan: 0x66d9ef, green: 0xa6e22e, yellow: 0xe6db74,
        red: 0xf92672, gray: 0x75715e, track: 0x33332d,
        block: 0x33332d, line: 0x12ffffff, text: 0xf8f8f2, secondary: 0xa29e8c
    )
    // Ayu Dark（dempfi/ayu ayu-dark.sublime-color-scheme：bg #10141c、line_highlight #161a24、fg #bfbdb6、
    // accent #e6b450、tag/cyan #39bae6、string 绿 #aad94c、func 黄 #ffb454、error 红 #f07178、gutter #5a6378）
    public static let ayuDark = ThemePalette(
        background: 0x10141c, foreground: 0xbfbdb6, accent: 0xe6b450,
        cyan: 0x39bae6, green: 0xaad94c, yellow: 0xffb454,
        red: 0xf07178, gray: 0x5a6378, track: 0x161a24,
        block: 0x161a24, line: 0x12ffffff, text: 0xbfbdb6, secondary: 0x7d899e
    )
    // Ayu Light（dempfi/ayu ayu-light.sublime-color-scheme：bg #fcfcfc、fg #5c6166、accent #f29718、cyan #22a4e6、
    // diff 绿 #6cbf43、黄 #f29718、红 #f07171、灰 #adaeb1；绿/黄/红/accent/青对浅底保色相调暗）
    public static let ayuLight = ThemePalette(
        background: 0xfcfcfc, foreground: 0x5c6166, accent: 0xcc7c0a,
        cyan: 0x1996d7, green: 0x487f2c, yellow: 0xa16308,
        red: 0xef6565, gray: 0xadaeb1, track: 0xe4e5ea,
        block: 0xffffff, line: 0x17000000, text: 0x5c6166, secondary: 0x5c6166
    )

    /// 全部固定色板（29 项，与 AppSettings.ThemeChoice.fixedPalette 一一对应，R60/R61 测试与遍历用）。
    public static let allPalettes: [ThemePalette] = [
        .oneDark, .oneLight, .systemLight, .systemDark, .light, .highContrastDark,
        .nord, .nordSnow, .solarizedDark, .solarizedLight,
        .gruvboxDark, .gruvboxLight, .githubDark, .githubLight,
        .catppuccinMocha, .catppuccinLatte, .tokyoNight, .tokyoNightDay,
        .rosePine, .rosePineDawn, .everforestDark, .everforestLight,
        .kanagawaWave, .kanagawaLotus, .dracula, .alucard, .monokai, .ayuDark, .ayuLight,
    ]
}

/// 主题选择：跟随系统（托盘深色 One Dark / 浅色高对比亮色线；面板深色 One Dark / 浅色系统浅色），
/// 或固定一套成套配色（不随系统，决策 D2；R60/R61 扩到 15 族 29 项）。
extension AppSettings.ThemeChoice {
    public var displayName: String {
        switch self {
        case .system: return L10n.str("跟随系统")
        case .dark: return "One Dark"
        case .oneLight: return "One Light"
        case .systemLight: return L10n.str("系统浅色")
        case .systemDark: return L10n.str("系统深色")
        case .light: return L10n.str("高对比亮色")
        case .highContrastDark: return L10n.str("高对比深色")
        case .nord: return "Nord Polar Night"
        case .nordSnow: return "Nord Snow Storm"
        case .solarizedDark: return L10n.str("Solarized 深色")
        case .solarizedLight: return L10n.str("Solarized 浅色")
        case .gruvboxDark: return L10n.str("Gruvbox 深色")
        case .gruvboxLight: return L10n.str("Gruvbox 浅色")
        case .githubDark: return L10n.str("GitHub 深色")
        case .githubLight: return L10n.str("GitHub 浅色")
        case .catppuccinMocha: return "Catppuccin Mocha"
        case .catppuccinLatte: return "Catppuccin Latte"
        case .tokyoNight: return "Tokyo Night"
        case .tokyoNightDay: return "Tokyo Night Day"
        case .rosePine: return "Rosé Pine"
        case .rosePineDawn: return "Rosé Pine Dawn"
        case .everforestDark: return L10n.str("Everforest 深色")
        case .everforestLight: return L10n.str("Everforest 浅色")
        case .kanagawaWave: return "Kanagawa Wave"
        case .kanagawaLotus: return "Kanagawa Lotus"
        case .dracula: return "Dracula"
        case .alucard: return "Dracula Alucard"
        case .monokai: return "Monokai"
        case .ayuDark: return "Ayu Dark"
        case .ayuLight: return "Ayu Light"
        }
    }

    /// 固定主题对应色板；跟随系统为 nil（按外观取现状值）。显式主题托盘与面板同色，不随系统。
    public var fixedPalette: ThemePalette? {
        switch self {
        case .system: return nil
        case .dark: return .oneDark
        case .oneLight: return .oneLight
        case .systemLight: return .systemLight
        case .systemDark: return .systemDark
        case .light: return .light
        case .highContrastDark: return .highContrastDark
        case .nord: return .nord
        case .nordSnow: return .nordSnow
        case .solarizedDark: return .solarizedDark
        case .solarizedLight: return .solarizedLight
        case .gruvboxDark: return .gruvboxDark
        case .gruvboxLight: return .gruvboxLight
        case .githubDark: return .githubDark
        case .githubLight: return .githubLight
        case .catppuccinMocha: return .catppuccinMocha
        case .catppuccinLatte: return .catppuccinLatte
        case .tokyoNight: return .tokyoNight
        case .tokyoNightDay: return .tokyoNightDay
        case .rosePine: return .rosePine
        case .rosePineDawn: return .rosePineDawn
        case .everforestDark: return .everforestDark
        case .everforestLight: return .everforestLight
        case .kanagawaWave: return .kanagawaWave
        case .kanagawaLotus: return .kanagawaLotus
        case .dracula: return .dracula
        case .alucard: return .alucard
        case .monokai: return .monokai
        case .ayuDark: return .ayuDark
        case .ayuLight: return .ayuLight
        }
    }

    /// 面板配色；跟随系统按外观取 One Dark / 系统浅色，显式主题固定。
    public func panelPalette(darkAppearance: Bool) -> ThemePalette {
        if let palette = fixedPalette { return palette }
        return darkAppearance ? .oneDark : .systemLight
    }

    /// 托盘配色；跟随系统按当前外观取现状值。
    public func trayPalette(darkAppearance: Bool) -> ThemePalette {
        if let palette = fixedPalette { return palette }
        return darkAppearance ? .oneDark : .light
    }
}
