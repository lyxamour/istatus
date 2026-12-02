import Foundation

/// 弹出面板版式常量（v3.1 稿 `.pop` / `.blk` / `.bh` / `.pop.lt`），App 层视图按此取值。
public enum PanelMetrics {
    // 卡片：宽 300、内边距 8（稿 `.pop`）
    public static let cardWidth = 300.0
    public static let cardPadding = 8.0
    public static let cardCornerRadius = 14.0
    // 区块：圆角 10（R62 D2 稿，无描边）、内边距 8 / 12、区块间距 8（稿 `.blk`）
    public static let blockCornerRadius = 10.0
    public static let blockStroke = 0.5
    public static let blockPaddingVertical = 8.0
    public static let blockPaddingHorizontal = 12.0
    public static let blockSpacing = 8.0
    // 区块头：12px、字距 .04em（稿 `.bh`）
    public static let headerFontSize = 12.0
    public static let headerTracking = headerFontSize * 0.04
    // 大数字：24px 细体、字距 -.02em（稿 `.bh b`）
    public static let bigNumberFontSize = 24.0
    public static let bigNumberTracking = bigNumberFontSize * -0.02
    // 两列速率数字 22px 细体（稿 `.two .num`）
    public static let rateNumberFontSize = 22.0
    // 正文行 13px（稿 `.r`）
    public static let rowFontSize = 13.0
    // 浅色面板外圈 0.5px 18% 黑（稿 `.pop.lt`）；投影由 NSPopover 系统窗口自带，不另画
    public static let lightOutlineOpacity = 0.18
}

extension ThemePalette {
    /// 面板底色为浅色（相对亮度 ≥ 0.5）时加 18% 外圈。
    public var isLight: Bool { ModuleColor.luminance(background) >= 0.5 }
}
