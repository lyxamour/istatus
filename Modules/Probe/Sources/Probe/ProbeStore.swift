import Combine
import Foundation
import IstatusCore

/// 拨测调度与结果：每目标独立单发计时器（探测完成 → 延 interval 重排，不并入模块采样桶）。
/// 探测跑在目标专属后台队列；计时器、结果、generation 只在主线程动，不阻塞主线程。
/// 目标来自拨测展示块（MenuBarConfig.probeTargets）：除 id 外全部字段相同的目标只探一次，
/// 各块按自己的目标经 status(for:) 取同一份结果。
public final class ProbeStore: ObservableObject {
    @Published private var results: [ProbeTarget: ProbeStatus] = [:]
    /// 每目标最近成功延迟（ms，旧 → 新，最多 latencyHistoryLimit 点；超时 / 失败不记），菜单栏曲线用。
    @Published private var latencyHistory: [ProbeTarget: [Double]] = [:]
    /// 菜单栏曲线宽度上限（同各模块读数的 sparkPointCount）。
    public static let latencyHistoryLimit = MenuBarRender.sparkPointCount
    /// 结果变化后主线程回调（菜单栏刷新用）。
    public var onChange: (() -> Void)?

    /// 24h 样本存储（票三成功率）；nil 则不记录（测试用）。样本记在去重后保留的目标 id 下。
    public let samples: ProbeSampleStore?
    /// 当前调度中的目标（去重后，保留首次出现的那个，按传入顺序）。
    public private(set) var targets: [ProbeTarget] = []
    private var timers: [ProbeTarget: DispatchSourceTimer] = [:]
    private var inFlight = Set<ProbeTarget>()
    private var pending = Set<ProbeTarget>()
    // reload 递增：旧探测链回主线程时 generation 不匹配即丢弃，不会重排
    private var generation = 0
    private let run: (ProbeTarget) -> ProbeOutcome

    public init(samples: ProbeSampleStore? = nil, run: @escaping (ProbeTarget) -> ProbeOutcome = ProbeEngine.run) {
        self.samples = samples
        self.run = run
    }

    /// 某展示块目标的最新结果（与其同址同参的块共享）；未调度或未出结果为 nil。
    public func status(for target: ProbeTarget) -> ProbeStatus? {
        results[target.endpoint]
    }

    /// 某目标（展示块或下拉条目的目标，按地址等同参数匹配）的最近成功延迟，旧 → 新。
    public func latencies(for target: ProbeTarget) -> [Double] {
        latencyHistory[target.endpoint] ?? []
    }

    /// 目标集变更（展示块增删改）：集合未变不动；否则旧链作废、重建计时器，仍在的目标保留结果，移除的停止探测。
    public func reload(targets: [ProbeTarget]) {
        var seen = Set<ProbeTarget>()
        let next = targets.filter { seen.insert($0.endpoint).inserted }
        guard next.map(\.endpoint) != self.targets.map(\.endpoint) else { return }
        generation += 1
        timers.values.forEach { $0.cancel() }
        timers.removeAll()
        inFlight.removeAll()
        pending.removeAll()
        results = results.filter { seen.contains($0.key) }
        latencyHistory = latencyHistory.filter { seen.contains($0.key) }
        self.targets = next
        for target in next where target.proto == .http ? !(target.url ?? "").isEmpty : !target.host.isEmpty {
            probeNow(target)
        }
    }

    /// 仅重测指定的已调度目标；正在运行的目标在本次结束后重测一次。
    public func probeImmediately(targets requested: [ProbeTarget]) {
        let endpoints = Set(requested.map(\.endpoint))
        for target in targets where endpoints.contains(target.endpoint) {
            guard target.proto == .http ? !(target.url ?? "").isEmpty : !target.host.isEmpty else { continue }
            if inFlight.contains(target.endpoint) {
                pending.insert(target.endpoint)
            } else {
                timers.removeValue(forKey: target.endpoint)?.cancel()
                probeNow(target)
            }
        }
    }

    private func probeNow(_ target: ProbeTarget) {
        inFlight.insert(target.endpoint)
        let generation = self.generation
        let run = self.run
        DispatchQueue(label: "istatus.probe.\(target.id.uuidString)").async { [weak self] in
            let outcome = run(target)
            DispatchQueue.main.async { [weak self] in
                self?.finish(target: target, outcome: outcome, generation: generation)
            }
        }
    }

    private func finish(target: ProbeTarget, outcome: ProbeOutcome, generation: Int) {
        guard generation == self.generation else { return }
        results[target.endpoint] = probeStatus(outcome)
        if case .reply(let ms) = outcome {
            latencyHistory[target.endpoint] = Array(((latencyHistory[target.endpoint] ?? []) + [ms]).suffix(Self.latencyHistoryLimit))
            samples?.record(targetID: target.id, success: true)
        } else {
            samples?.record(targetID: target.id, success: false)
        }
        onChange?()
        guard generation == self.generation else { return }
        inFlight.remove(target.endpoint)
        if pending.remove(target.endpoint) != nil {
            probeNow(target)
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + TimeInterval(target.intervalSeconds))
        timer.setEventHandler { [weak self] in self?.probeNow(target) }
        timers[target.endpoint] = timer
        timer.resume()
    }

    deinit {
        timers.values.forEach { $0.cancel() }
    }
}

extension ProbeStore: BlockReadingProviding {
    public func blockReading(_ block: DisplayBlock, thresholds: LevelThresholds) -> MetricReading? {
        guard block.metric == .probeRTT else { return nil }
        // 块读自己的目标（#49）；同址同参的块共享 ProbeStore 里同一份结果
        let summary = Self.probeSummary([block.probe.flatMap(status(for:))].compactMap { $0 })
        let level = thresholds.probe(statusCode: summary.statusCode, latencyMs: summary.latency)
        return MetricReading(parts: [TraySnapshot.TextPart(summary.text, level: level)],
                             series: block.probe.map(latencies(for:)) ?? [], probeStatus: summary.statusCode)
    }

    /// 拨测汇总：任一失败(红3)/任一超时(黄2)/全部正常显示最大延迟(1，按延迟阈值判档)/无读数(灰0)
    public static func probeSummary(_ statuses: [ProbeStatus]) -> (text: String, statusCode: Int, latency: Double?) {
        if statuses.contains(where: { if case .failure = $0 { return true }; return false }) {
            return (L10n.str("失败"), 3, nil)
        } else if statuses.contains(where: { if case .timeout = $0 { return true }; return false }) {
            return (L10n.str("超时"), 2, nil)
        } else if let maxLatency = statuses.compactMap({ if case .normal(let ms) = $0 { return ms }; return nil }).max() {
            return (String(format: "%.0fms", maxLatency), 1, maxLatency)
        }
        return ("—", 0, nil)
    }
}

private extension ProbeTarget {
    /// 去重键：id 置零，其余字段（协议、地址、端口、URL、方法、间隔、超时）相同即同一探测。
    var endpoint: ProbeTarget {
        var key = self
        key.id = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
        return key
    }
}
