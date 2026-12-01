import CoreGraphics
import Foundation

/// 合并卡片（v3.1 稿 `.pop.combo` / `.crow` / `placeFlyout`）：行选择、子卡片展开 / 收起、键盘映射与子卡片定位。
public struct CombinedCard: Equatable {
    // 版式：卡片内边距 8 + 行区块内边距 4（稿 `.combo-blk`），行高 36，行间 0.5px 分隔线不占高度
    public static let blockPadding = 4.0
    public static let rowHeight = 36.0
    public static let labelWidth = 40.0
    // 子卡片与合并卡片的水平间距（稿 `.combo-wrap` gap 8）
    public static let flyoutGap = 8.0

    public enum Key: Equatable {
        case up, down, right, escape

        /// macOS 虚拟键码：↑ 126、↓ 125、→ 124、Esc 53；其余键不处理。
        public init?(keyCode: UInt16) {
            switch keyCode {
            case 126: self = .up
            case 125: self = .down
            case 124: self = .right
            case 53: self = .escape
            default: return nil
            }
        }
    }

    public private(set) var rows: [AppSettings.Module]
    /// 高亮行（悬停 / 点击 / ↑↓）
    public private(set) var selected: Int?
    /// 展开子卡片的模块；nil = 收起
    public private(set) var expanded: AppSettings.Module?

    public init(rows: [AppSettings.Module] = []) {
        self.rows = rows
        selected = rows.isEmpty ? nil : 0
    }

    /// 启用模块增减：行跟随；展开的模块被关掉则收起，高亮行夹到范围内。
    public mutating func setRows(_ newRows: [AppSettings.Module]) {
        rows = newRows
        if let module = expanded, !newRows.contains(module) { expanded = nil }
        if let module = expanded { selected = newRows.firstIndex(of: module) }
        else if newRows.isEmpty { selected = nil }
        else { selected = Swift.min(selected ?? 0, newRows.count - 1) }
    }

    /// 悬停或点击一行（D3）：高亮该行并展开其子卡片。
    public mutating func open(_ index: Int) {
        guard rows.indices.contains(index) else { return }
        selected = index
        expanded = rows[index]
    }

    /// 键盘（D3）：↑↓ 移动高亮行（首尾不越界，子卡片收起）、→ 展开高亮行、Esc 收起子卡片。
    /// 返回 false 表示本状态不消费该键（如子卡片已收起时的 Esc，交给弹窗自己关闭）。
    public mutating func handle(_ key: Key) -> Bool {
        guard !rows.isEmpty else { return false }
        switch key {
        case .up, .down:
            let current = selected ?? 0
            selected = key == .up ? Swift.max(0, current - 1) : Swift.min(rows.count - 1, current + 1)
            expanded = nil
            return true
        case .right:
            open(selected ?? 0)
            return true
        case .escape:
            guard expanded != nil else { return false }
            expanded = nil
            return true
        }
    }

    /// 第 index 行顶边距卡片顶边的距离（卡片内边距 + 行区块内边距 + 前面各行高）。
    public static func rowTop(_ index: Int) -> Double {
        PanelMetrics.cardPadding + blockPadding + Double(index) * rowHeight
    }

    /// 子卡片窗口位置（屏幕坐标、左下原点）：顶边与第 index 行顶边对齐，默认放卡片右侧；
    /// 右侧放不下改放左侧，底边超出可见区时整体上移。
    public static func flyoutFrame(card: CGRect, rowIndex: Int, size: CGSize, screen: CGRect?) -> CGRect {
        let top = card.maxY - rowTop(rowIndex)
        var frame = CGRect(x: card.maxX + flyoutGap, y: top - size.height, width: size.width, height: size.height)
        guard let screen else { return frame }
        if frame.maxX > screen.maxX { frame.origin.x = card.minX - flyoutGap - size.width }
        if frame.minY < screen.minY { frame.origin.y = screen.minY }
        return frame
    }
}
