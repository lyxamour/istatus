import Foundation

/// 比例着色三档，供菜单栏与 popover 共用；Foundation-only，UI 层自行映射到颜色类型。
public struct UsagePalette: Equatable {
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xff) / 255,
            green: Double((hex >> 8) & 0xff) / 255,
            blue: Double(hex & 0xff) / 255
        )
    }

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    // One Dark 三档（Theme.swift 色板）：绿 #98c379 / 黄 #e5c07b / 红 #e06c75
    public static let low = UsagePalette(hex: OneDark.green)
    public static let medium = UsagePalette(hex: OneDark.yellow)
    public static let high = UsagePalette(hex: OneDark.red)
}

/// 比例（0–100）→ 色档：绿 <中阈值，黄之间，红 >高阈值；默认 50/80（设置页可配）。
/// 三档颜色取传入主题色板的 green / yellow / red，默认 One Dark。
public func usagePalette(
    _ percent: Double, medium: Double = 50, high: Double = 80, palette: ThemePalette = .oneDark
) -> UsagePalette {
    if percent > high { return UsagePalette(hex: palette.red) }
    if percent >= medium { return UsagePalette(hex: palette.yellow) }
    return UsagePalette(hex: palette.green)
}
