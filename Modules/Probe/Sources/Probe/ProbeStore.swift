import Combine
import Foundation
import IstatusCore

/// 拨测调度与结果：每目标独立单发计时器（探测完成 → 延 interval 重排，不并入模块采样桶）。
/// 探测跑在目标专属后台队列；计时器、结果、generation 只在主线程动，不阻塞主线程。
public final class ProbeStore: ObservableObject {
    @Published public private(set) var results: [UUID: ProbeStatus] = [:]
    /// 结果变化后主线程回调（菜单栏刷新用）。
    public var onChange: (() -> Void)?

    private var targetsByID: [UUID: ProbeTarget] = [:]
    private var timers: [UUID: DispatchSourceTimer] = [:]
    // reload 递增：旧探测链回主线程时 generation 不匹配即丢弃，不会重排
    private var generation = 0

    public init() {}

    /// 目标集变更（设置增删改 / 首启预置）：旧链作废、重建计时器，未变目标的结果保留。
    public func reload(targets: [ProbeTarget]) {
        generation += 1
        timers.values.forEach { $0.cancel() }
        timers.removeAll()
        let next = Dictionary(uniqueKeysWithValues: targets.map { ($0.id, $0) })
        results = results.filter { next[$0.key] == targetsByID[$0.key] }
        targetsByID = next
        for target in targets where !target.host.isEmpty {
            probeNow(target)
        }
    }

    private func probeNow(_ target: ProbeTarget) {
        let generation = self.generation
        DispatchQueue(label: "istatus.probe.\(target.id.uuidString)").async { [weak self] in
            let outcome = ICMPPinger.ping(host: target.host, timeout: TimeInterval(target.timeoutSeconds))
            DispatchQueue.main.async { [weak self] in
                self?.finish(target: target, outcome: outcome, generation: generation)
            }
        }
    }

    private func finish(target: ProbeTarget, outcome: ProbeOutcome, generation: Int) {
        guard generation == self.generation, targetsByID[target.id] == target else { return }
        results[target.id] = probeStatus(outcome)
        onChange?()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + TimeInterval(target.intervalSeconds))
        timer.setEventHandler { [weak self] in self?.probeNow(target) }
        timers[target.id] = timer
        timer.resume()
    }

    deinit {
        timers.values.forEach { $0.cancel() }
    }
}
