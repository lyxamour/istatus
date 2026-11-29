import Foundation

/// 24h 拨测样本存储：每目标只留 24 小时内样本（滑动窗口，写入/读取时清理）。
/// 持久化到 Application Support/istatus/probe-samples.json；写入在后台队列、
/// 按 30 秒节流（首个样本立即写，窗口内合并），不阻塞主线程。
public final class ProbeSampleStore: ObservableObject {
    struct Sample: Codable {
        var t: Double // epoch 秒
        var ok: Bool
    }

    static let windowSeconds: TimeInterval = 24 * 3600
    static let saveInterval: TimeInterval = 30

    public static let shared = ProbeSampleStore()

    private var samples: [UUID: [Sample]] = [:]
    private let fileURL: URL
    private let writeQueue = DispatchQueue(label: "istatus.probe.samples.write")
    private var saveTimer: DispatchSourceTimer?
    private var lastSave = Date.distantPast

    /// 测试注入 directory；生产用 Application Support/istatus。
    public init(directory: URL? = nil) {
        let dir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("istatus", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("probe-samples.json")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([UUID: [Sample]].self, from: data) {
            samples = decoded
        }
        prune()
    }

    /// 记录一次探测结果并清理窗口外样本；at 供测试注入时间。
    public func record(targetID: UUID, success: Bool, at date: Date = Date()) {
        samples[targetID, default: []].append(Sample(t: date.timeIntervalSince1970, ok: success))
        prune()
        scheduleSave()
    }

    /// 24h 成功率（成功数/总数）；窗口内无样本返回 nil（面板显示「—」）。
    public func successRate(targetID: UUID, now: Date = Date()) -> Double? {
        let recent = (samples[targetID] ?? []).filter { now.timeIntervalSince1970 - $0.t <= Self.windowSeconds }
        guard !recent.isEmpty else { return nil }
        return Double(recent.filter(\.ok).count) / Double(recent.count)
    }

    /// 同步落盘（测试与退出前兜底用）。
    public func flushNow() {
        write(samples, sync: true)
    }

    private func prune() {
        let cutoff = Date().timeIntervalSince1970 - Self.windowSeconds
        for (id, list) in samples {
            let kept = list.filter { $0.t >= cutoff }
            if kept.isEmpty {
                samples.removeValue(forKey: id)
            } else if kept.count != list.count {
                samples[id] = kept
            }
        }
    }

    /// 节流：距上次落盘不足 saveInterval 时挂尾部定时器，到点在主线程取快照、后台写盘。
    private func scheduleSave() {
        guard saveTimer == nil else { return }
        let delay = max(0, lastSave.addingTimeInterval(Self.saveInterval).timeIntervalSinceNow)
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + delay)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.saveTimer = nil
            self.lastSave = Date()
            self.write(self.samples)
        }
        saveTimer = timer
        timer.resume()
    }

    private func write(_ snapshot: [UUID: [Sample]], sync: Bool = false) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        let io = { try? data.write(to: self.fileURL, options: .atomic) }
        if sync {
            io()
        } else {
            writeQueue.async { io() }
        }
    }
}
