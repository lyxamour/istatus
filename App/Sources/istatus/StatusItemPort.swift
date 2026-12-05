import AppKit
import IstatusCore

/// 生产 adapter（StatusItemPort 的 NSStatusItem 执行端）：旧 refreshMenuBar 的执行段逐行搬入，
/// 行为零变化——trackingArea 生命周期（gotchas：每按钮终身持有，悬停计时由 AppDelegate 的
/// mouseExited 取消）、autosave 位置重建、宽度设置、itemID 记录全部保持原语义。
/// 测试 adapter 为 IstatusCore 测试里的内存 fake（MenuBarSyncPlanTests）。
final class StatusBarPort: MenuBarSyncPlan.StatusItemPort {
    // 悬浮 3 秒自动弹下拉：tracking area 标记（AppDelegate 据 key 读事件）
    static let hoverItemKey = "istatus.hoverItem"

    private(set) var items: [String: NSStatusItem] = [:]
    // 状态项 -> 菜单栏项 id（下拉内容按 id 从 menubar.config 取）
    private(set) var itemIDs: [String: UUID] = [:]
    // 各展示块的托盘视图（TrayItemView）；每次刷新前 beginRefresh 清旧
    private(set) var trayViews: [TrayItemView] = []
    // 本次刷新的块视图（apply 前由壳装入，updateItem 摆放）
    var pendingViews: [UUID: TrayItemView] = [:]
    // 悬停计时语义归 AppDelegate（计时器在那边）：removeItem 命中悬停项时取消
    var isHovering: (String) -> Bool = { _ in false }
    var cancelHover: () -> Void = {}
    // 新按钮接线（target/action）；trackingArea 的 owner 即 hoverOwner
    var wireButton: (NSButton) -> Void = { _ in }
    weak var hoverOwner: AnyObject?

    var currentNames: [String] { Array(items.keys) }

    /// 清掉上一轮托盘视图并准备本轮块视图（旧接线：trayViews.forEach removeFromSuperview + removeAll）。
    func beginRefresh() {
        trayViews.forEach { $0.removeFromSuperview() }
        trayViews.removeAll()
        pendingViews = [:]
    }

    func perform(_ op: MenuBarSyncPlan.Op) {
        switch op {
        case .removeItem(let name):
            if isHovering(name) { cancelHover() }
            if let item = items.removeValue(forKey: name) {
                if let button = item.button {
                    for area in button.trackingAreas where area.userInfo?[Self.hoverItemKey] != nil {
                        button.removeTrackingArea(area)
                    }
                }
                NSStatusBar.system.removeStatusItem(item)
            }
            itemIDs[name] = nil
        case .resetPositions(let names):
            // 设置窗口是顺序的唯一来源：清掉 ⌘ 拖动记住的位置，按设置顺序重建
            for name in names {
                UserDefaults.standard.removeObject(forKey: "NSStatusItem Preferred Position \(name)")
            }
        case .createItem(let name):
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = name
            item.isVisible = true
            if let button = item.button {
                wireButton(button)
                button.addTrackingArea(NSTrackingArea(
                    rect: .zero,
                    options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                    owner: hoverOwner ?? self,
                    userInfo: [Self.hoverItemKey: name]
                ))
            }
            items[name] = item
        case .updateItem(let name, let itemID, let length, let blocks):
            guard let item = items[name], let button = item.button else { return }
            let height = button.bounds.height
            for frame in blocks {
                guard let tray = pendingViews[frame.blockID] else { continue }
                tray.frame = NSRect(x: frame.x, y: 0, width: frame.width, height: height)
                button.addSubview(tray)
                trayViews.append(tray)
            }
            item.length = length
            itemIDs[name] = itemID
        }
    }
}
