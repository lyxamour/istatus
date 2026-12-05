import CoreGraphics
import Foundation

/// 菜单栏项下拉（#48；R62 起为 D2 两列网格，见 rows）：条目 = 该菜单栏项 dropdown 的条目按存储顺序、点条目标题展开的子卡片，以及子卡片定位。
public struct CombinedCard: Equatable {
    // 子卡片与合并卡片的水平间距（稿 `.combo-wrap` gap 8）
    public static let flyoutGap = 8.0

    public private(set) var entries: [DropdownEntry]
    /// 展开子卡片的条目 id（子卡片 = 该条目所属模块的完整卡片）；nil = 收起
    public private(set) var expanded: UUID?

    public init(entries: [DropdownEntry] = []) {
        self.entries = Self.unique(entries)
    }

    /// 展开中的条目。
    public var expandedEntry: DropdownEntry? {
        entries.first { $0.id == expanded }
    }

    /// 条目增减 / 换序 / 改参数：展开的条目被移除则收起子卡片。
    public mutating func setEntries(_ newEntries: [DropdownEntry]) {
        entries = Self.unique(newEntries)
        if expandedEntry == nil { expanded = nil }
    }

    /// 点条目标题：展开该条目所属模块的完整卡片；再点同一标题收起。
    public mutating func toggle(_ id: UUID) {
        guard entries.contains(where: { $0.id == id }) else { return }
        expanded = expanded == id ? nil : id
    }

    // 手写 JSON 可能含重复 id：保留首次出现，顺序不变（视图按条目 id 做标识，须唯一）
    private static func unique(_ entries: [DropdownEntry]) -> [DropdownEntry] {
        var seen = Set<UUID>()
        return entries.filter { seen.insert($0.id).inserted }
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

    /// 相邻单列条目并排；自动单列落单时撑满，显式单列落单时保留空位。
    public var rows: [[DropdownEntry]] {
        var rows: [[DropdownEntry]] = []
        for entry in entries {
            if entry.isHalfWidth, let last = rows.last, last.count == 1, last[0].isHalfWidth {
                rows[rows.count - 1].append(entry)
            } else {
                rows.append([entry])
            }
        }
        return rows
    }
}

/// 下拉窗口生命周期的纯决策（悬浮 3 秒自动弹、激活竞态、点子卡片不收）：
/// NSPopover / Timer / 窗口摆放等 AppKit 交互留在 App（AppDelegate 只转发回调），这里只回答「该不该弹、该不该收」。
public enum DropdownLifecycle {
    /// 悬浮自动弹的计时窗口（秒）。
    public static let hoverInterval: TimeInterval = 3
    /// 别的 App 被激活时监听关闭弹窗比本次 toggle 早约 65ms（UI 测试实测）：此窗口内同项再点视为「收起」，不再打开。
    public static let activationRaceWindow: TimeInterval = 0.3

    /// 悬停到某项：该项已弹（下拉正开在同名项上）不重复弹 / 不重复计时。
    public static func shouldPresent(item: String, openItem: String?, isShown: Bool) -> Bool {
        !(isShown && openItem == item)
    }

    /// 退出一项：只有退出的项与计时中的项一致才作废计时。
    public static func shouldCancelHover(exitItem: String, hoverItem: String?) -> Bool {
        exitItem == hoverItem
    }

    /// 点状态项的判定（toggleCombined）。
    public enum ToggleAction: Equatable {
        /// 激活竞态：弹窗刚被失焦监听关掉，这次点击就是「收起」，不再打开（否则先关后开）
        case ignore
        /// 同项再点 = 收起
        case close
        /// 点另一个菜单栏项 = 立即关掉旧的、在新项下打开
        case closeAndOpen
        /// 未开 = 打开
        case open
    }

    /// `now` 注入以便单测竞态窗口边界；`activationClosedAt` 无记录时调用方传 Date.distantPast。
    public static func toggleAction(item: String, openItem: String?, isShown: Bool,
                                    activationClosedAt: Date, now: Date) -> ToggleAction {
        if !isShown, openItem == item, now.timeIntervalSince(activationClosedAt) < activationRaceWindow { return .ignore }
        if isShown { return openItem == item ? .close : .closeAndOpen }
        return .open
    }

    /// popoverShouldClose：子卡片可见且点击落在子卡片窗口里不收（点子卡片不算点到弹窗外）。
    public static func shouldClose(flyoutVisible: Bool, clickInFlyout: Bool) -> Bool {
        !(flyoutVisible && clickInFlyout)
    }
}

extension DropdownEntry {
    public var isHalfWidth: Bool { columns.map { $0 == 1 } ?? section.isHalfWidth }
}

extension DropdownSection {
    /// Percentage overviews are half-width tiles in the D2 grid; everything else spans the full width.
    public var isHalfWidth: Bool {
        switch self {
        case .cpuOverview, .memOverview, .gpuOverview, .diskSpace: return true
        default: return false
        }
    }
}

extension NetRate {
    /// Interface detail rows for the dropdown network entry: busiest first (up + down), idle interfaces dropped, at most `limit`.
    public static func busiest(_ samples: [String: NetRate], limit: Int = 3) -> [(name: String, rate: NetRate)] {
        samples.map { (name: $0.key, rate: $0.value) }
            .filter { $0.rate.upBytesPerSecond + $0.rate.downBytesPerSecond > 0 }
            .sorted { a, b in
                let ta = a.rate.upBytesPerSecond + a.rate.downBytesPerSecond, tb = b.rate.upBytesPerSecond + b.rate.downBytesPerSecond
                return ta != tb ? ta > tb : a.name < b.name
            }
            .prefix(limit)
            .map { $0 }
    }
}
