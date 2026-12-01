import Foundation

/// One Dark 官方色板（atom/one-dark-syntax、one-dark-ui）；Foundation-only hex 常量，
/// UI 层自行映射到 NSColor / SwiftUI Color。面板底色以深色为主（One Dark 本身是深色主题，
/// 浅色模式适配留 v2，当前浅色模式沿用同一深色面板）。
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
public struct ThemePalette: Equatable {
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
}

/// 主题选择：跟随系统（托盘深色 One Dark / 浅色高对比亮色线；面板深色 One Dark / 浅色系统浅色），
/// 或固定一套成套配色（不随系统，决策 D2）。
extension AppSettings.ThemeChoice {
    public var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .dark: return "One Dark"
        case .light: return "高对比亮色"
        case .nord: return "Nord"
        }
    }

    /// 面板配色；跟随系统按外观取 One Dark / 系统浅色，显式主题固定。
    public func panelPalette(darkAppearance: Bool) -> ThemePalette {
        switch self {
        case .system: return darkAppearance ? .oneDark : .systemLight
        case .dark: return .oneDark
        case .light: return .light
        case .nord: return .nord
        }
    }

    /// 托盘配色；跟随系统按当前外观取现状值。
    public func trayPalette(darkAppearance: Bool) -> ThemePalette {
        switch self {
        case .system: return darkAppearance ? .oneDark : .light
        case .dark: return .oneDark
        case .light: return .light
        case .nord: return .nord
        }
    }
}
