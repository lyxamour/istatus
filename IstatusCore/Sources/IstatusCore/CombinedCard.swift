import CoreGraphics
import Foundation

/// 菜单栏项下拉（#48，iStat 式单列分区）：分区 = 该菜单栏项 dropdown 的分区按存储顺序、点分区标题展开的子卡片，以及子卡片定位。
public struct CombinedCard: Equatable {
    // 子卡片与合并卡片的水平间距（稿 `.combo-wrap` gap 8）
    public static let flyoutGap = 8.0

    public private(set) var sections: [DropdownSection]
    /// 展开子卡片的分区（子卡片 = 该分区所属模块的完整卡片）；nil = 收起
    public private(set) var expanded: DropdownSection?

    public init(sections: [DropdownSection] = []) {
        self.sections = Self.unique(sections)
    }

    /// 分区增减 / 换序：展开的分区被移除则收起子卡片。
    public mutating func setSections(_ newSections: [DropdownSection]) {
        sections = Self.unique(newSections)
        if let section = expanded, !sections.contains(section) { expanded = nil }
    }

    /// 点分区标题：展开该分区所属模块的完整卡片；再点同一标题收起。
    public mutating func toggle(_ section: DropdownSection) {
        guard sections.contains(section) else { return }
        expanded = expanded == section ? nil : section
    }

    // 手写 / 旧版 JSON 可能含重复分区：保留首次出现，顺序不变（视图按分区做 id，须唯一）
    private static func unique(_ sections: [DropdownSection]) -> [DropdownSection] {
        var seen = Set<DropdownSection>()
        return sections.filter { seen.insert($0).inserted }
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
