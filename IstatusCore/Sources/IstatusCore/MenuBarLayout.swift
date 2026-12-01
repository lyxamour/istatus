import Foundation

/// 状态项增删纯逻辑：按状态项自动保存名（MenuBarRender.autosaveName）比较当前与目标。
public enum MenuBarLayout {
    /// 可见项相对顺序是否变了：只比两次都存在的状态项，增删和其余项挪位都不算（#47：每个菜单栏项一个状态项）。
    public static func visibleOrderChanged(from old: [String], to new: [String]) -> Bool {
        old.filter(new.contains) != new.filter(old.contains)
    }

    /// 状态项增删：remove 先移除；create 按创建先后排（系统把新项插在最左，故倒序创建才能左→右 = 计划顺序）。
    public struct ItemSync: Equatable {
        public let remove: [String]
        public let create: [String]
        public let resetPositions: Bool
    }

    /// 设置里的顺序变了（设置窗口是顺序的唯一来源）→ 全部重建并清掉 ⌘ 拖动记住的位置；
    /// 否则只增删差集（增删菜单栏项走这里）。
    public static func sync(current: [String], target: [String], orderChanged: Bool) -> ItemSync {
        if orderChanged {
            return ItemSync(remove: current, create: target.reversed(), resetPositions: true)
        }
        return ItemSync(remove: current.filter { !target.contains($0) },
                        create: target.filter { !current.contains($0) }.reversed(),
                        resetPositions: false)
    }
}
