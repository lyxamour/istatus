import CoreGraphics
import Foundation

/// 合并下拉（R39c，iStat 式单列分区）：按合并下拉设置排的分区、点分区标题展开的子卡片，以及子卡片定位。
public struct CombinedCard: Equatable {
    // 子卡片与合并卡片的水平间距（稿 `.combo-wrap` gap 8）
    public static let flyoutGap = 8.0

    public private(set) var sections: [AppSettings.Module]
    /// 展开子卡片的模块；nil = 收起
    public private(set) var expanded: AppSettings.Module?

    public init(sections: [AppSettings.Module] = []) {
        self.sections = sections
    }

    /// 合并下拉分区增减：展开的模块被隐藏则收起子卡片。
    public mutating func setSections(_ newSections: [AppSettings.Module]) {
        sections = newSections
        if let module = expanded, !newSections.contains(module) { expanded = nil }
    }

    /// 点分区标题：展开该模块完整卡片；再点同一标题收起。
    public mutating func toggle(_ module: AppSettings.Module) {
        guard sections.contains(module) else { return }
        expanded = expanded == module ? nil : module
    }

    /// 子卡片窗口位置（屏幕坐标、左下原点）：顶边与分区顶边对齐（top = 分区顶距卡片顶，负值夹到 0），默认放卡片右侧；
    /// 右侧放不下改放左侧，底边超出可见区时整体上移。
    public static func flyoutFrame(card: CGRect, top: Double, size: CGSize, screen: CGRect?) -> CGRect {
        let maxY = card.maxY - Swift.min(Swift.max(top, 0), card.height)
        var frame = CGRect(x: card.maxX + flyoutGap, y: maxY - size.height, width: size.width, height: size.height)
        guard let screen else { return frame }
        if frame.maxX > screen.maxX { frame.origin.x = card.minX - flyoutGap - size.width }
        if frame.minY < screen.minY { frame.origin.y = screen.minY }
        return frame
    }

    /// 弹窗最大高度 = 屏幕可见区高度减去箭头与边距；内容超出时分区区域改为滚动。
    public static func maxHeight(visibleScreenHeight: Double) -> Double {
        visibleScreenHeight - 32
    }
}
