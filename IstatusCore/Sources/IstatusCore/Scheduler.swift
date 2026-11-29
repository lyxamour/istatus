import Foundation

public extension Notification.Name {
    static let istatusTierChanged = Notification.Name("istatus.tierChanged")
}

public final class Scheduler {
    public enum Bucket: CaseIterable {
        case throughput, capacity
        var baseInterval: TimeInterval { self == .throughput ? 1 : 10 }
    }
    public enum Power { case ac, battery }

    private var handlers: [Bucket: [() -> Void]] = [:]
    // 具名注册：模块开关注销用（同 key 可占多个 bucket，如 disk）
    private var keyed: [Bucket: [String: () -> Void]] = [:]
    private var lastFire: [Bucket: TimeInterval] = [:]
    private var power: Power = .ac
    private var fast = false
    // nil = 自适应（电源 ×5 / 电池 ×10），否则固定倍率覆盖
    private var rateOverride: Int?

    public init() {}
    public func register(_ bucket: Bucket, handler: @escaping () -> Void) {
        handlers[bucket, default: []].append(handler)
    }
    public func register(_ bucket: Bucket, key: String, handler: @escaping () -> Void) {
        keyed[bucket, default: [:]][key] = handler
    }
    public func unregister(key: String) {
        for bucket in Bucket.allCases { keyed[bucket]?.removeValue(forKey: key) }
    }
    public func interval(for bucket: Bucket) -> TimeInterval {
        bucket.baseInterval * (fast ? 1 : TimeInterval(rateOverride ?? (power == .ac ? 5 : 10)))
    }
    /// 档位提示文案：快档 1s/10s 或慢档 ×倍率。
    public var tierHint: String {
        fast ? "快档 1s/10s" : "慢档 ×\(rateOverride ?? (power == .ac ? 5 : 10))"
    }
    public func setPower(_ power: Power) {
        guard power != self.power else { return }
        self.power = power
        NotificationCenter.default.post(name: .istatusTierChanged, object: nil)
    }
    public func setPopoverOpen(_ open: Bool) {
        guard open != fast else { return }
        fast = open
        NotificationCenter.default.post(name: .istatusTierChanged, object: nil)
    }
    public func setRateOverride(_ multiplier: Int?) {
        guard multiplier != rateOverride else { return }
        rateOverride = multiplier
        NotificationCenter.default.post(name: .istatusTierChanged, object: nil)
    }

    /// 适配调度：下一次应唤醒的延迟 = 各活动桶 (lastFire + interval) 距 now 的最近值。
    /// 桶未初始化时返回极小值建立基线；无活动 handler 时无需唤醒。
    public func nextDelay(after now: TimeInterval) -> TimeInterval? {
        var next: TimeInterval?
        for bucket in Bucket.allCases where handlers[bucket]?.isEmpty == false || keyed[bucket]?.isEmpty == false {
            guard let last = lastFire[bucket] else { return 0.05 }
            let due = max(0.05, last + interval(for: bucket) - now)
            next = min(next ?? due, due)
        }
        return next
    }

    /// Call from the app's single timer with a monotonic timestamp.
    public func tick(at now: TimeInterval) {
        for bucket in Bucket.allCases where handlers[bucket] != nil || keyed[bucket] != nil {
            guard let last = lastFire[bucket] else {
                lastFire[bucket] = now
                continue
            }
            if now - last >= interval(for: bucket) {
                lastFire[bucket] = now
                handlers[bucket]?.forEach { $0() }
                keyed[bucket]?.values.forEach { $0() }
            }
        }
    }
}
