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

/// 比例（0–100）→ 色档：绿 <50%，黄 50–80%，红 >80%。
public func usagePalette(_ percent: Double) -> UsagePalette {
    if percent > 80 { return .high }
    if percent >= 50 { return .medium }
    return .low
}
