import Combine
import Foundation
import IstatusCore

/// 拨测调度与结果：每目标独立单发计时器（探测完成 → 延 interval 重排，不并入模块采样桶）。
/// 探测跑在目标专属后台队列；计时器、结果、generation 只在主线程动，不阻塞主线程。
public final class ProbeStore: ObservableObject {
    @Published public private(set) var results: [UUID: ProbeStatus] = [:]
    /// 结果变化后主线程回调（菜单栏刷新用）。
    public var onChange: (() -> Void)?

    /// 24h 样本存储（票三成功率）；nil 则不记录（测试用）。
    public let samples: ProbeSampleStore?
    private var targetsByID: [UUID: ProbeTarget] = [:]
    private var timers: [UUID: DispatchSourceTimer] = [:]
    // reload 递增：旧探测链回主线程时 generation 不匹配即丢弃，不会重排
    private var generation = 0

    public init(samples: ProbeSampleStore? = nil) {
        self.samples = samples
    }

    /// 目标集变更（设置增删改 / 首启预置）：旧链作废、重建计时器，未变目标的结果保留。
    public func reload(targets: [ProbeTarget]) {
        generation += 1
        timers.values.forEach { $0.cancel() }
        timers.removeAll()
        let next = Dictionary(uniqueKeysWithValues: targets.map { ($0.id, $0) })
        results = results.filter { next[$0.key] == targetsByID[$0.key] }
        targetsByID = next
        for target in targets where target.proto == .http ? !(target.url ?? "").isEmpty : !target.host.isEmpty {
            probeNow(target)
        }
    }

    private func probeNow(_ target: ProbeTarget) {
        let generation = self.generation
        DispatchQueue(label: "istatus.probe.\(target.id.uuidString)").async { [weak self] in
            let outcome = ProbeEngine.run(target: target)
            DispatchQueue.main.async { [weak self] in
                self?.finish(target: target, outcome: outcome, generation: generation)
            }
        }
    }

    private func finish(target: ProbeTarget, outcome: ProbeOutcome, generation: Int) {
        guard generation == self.generation, targetsByID[target.id] == target else { return }
        results[target.id] = probeStatus(outcome)
        if case .reply = outcome {
            samples?.record(targetID: target.id, success: true)
        } else {
            samples?.record(targetID: target.id, success: false)
        }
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
