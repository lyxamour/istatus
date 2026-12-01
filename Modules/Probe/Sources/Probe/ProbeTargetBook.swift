import Combine
import Foundation
import IstatusCore

/// 拨测目标配置存储：UserDefaults JSON 数组（key probe.targets）。
/// 首次启动 register(defaults:) 预置 icmp 119.29.29.29 / 30 秒 / 超时 5 秒；删空后写入空数组，预置不复活。
/// #49 起不再是拨测来源（调度、菜单栏、下拉、拨测面板都读拨测展示块的目标），只剩旧设置拨测页读写；#51 随旧页一起移除。
public final class ProbeTargetBook: ObservableObject {
    static let storageKey = "probe.targets"
    public static let shared = ProbeTargetBook()

    @Published public var targets: [ProbeTarget]

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(
            defaults: [Self.storageKey: (try? JSONEncoder().encode(ProbeTarget.defaultTargets)) ?? Data()]
        )
        targets = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode([ProbeTarget].self, from: $0) } ?? []
    }

    /// 落盘当前 targets（设置界面编辑结束时调用，避免逐键写 UserDefaults 触发探测重排）。
    public func save() {
        pendingSave?.cancel()
        if let data = try? JSONEncoder().encode(targets) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    /// 防抖落盘（0.5 秒）：数字字段逐键 onChange 用，停顿/结束才写 UserDefaults。
    public func touch() {
        pendingSave?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.save() }
        pendingSave = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: item)
    }

    private var pendingSave: DispatchWorkItem?

    public func add() {
        targets.append(ProbeTarget(host: ""))
        save()
    }

    public func remove(_ id: UUID) {
        targets.removeAll { $0.id == id }
        save()
    }
}
