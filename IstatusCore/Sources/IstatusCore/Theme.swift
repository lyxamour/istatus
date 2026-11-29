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
