import Foundation

public extension Notification.Name {
    static let istatusTierChanged = Notification.Name("istatus.tierChanged")
}

public final class Scheduler {
    public enum Bucket: CaseIterable {
        case throughput, capacity, network
        var baseInterval: TimeInterval { self == .capacity ? 10 : 1 }
    }
    public enum Power { case ac, battery }

    private var handlers: [Bucket: [() -> Void]] = [:]
    // 具名注册：模块开关注销用（同 key 可占多个 bucket，如 disk）
    private var keyed: [Bucket: [String: () -> Void]] = [:]
    private var lastFire: [Bucket: TimeInterval] = [:]
    private var power: Power = .ac
    private var fast = false
    private var idle = false
    private var lowPower = false
    // nil = 自适应三态，否则固定倍率覆盖
    private var rateOverride: Int?
    /// 系统空闲秒数探测（无键鼠输入时长），tick 时注入求值；nil 视为不空闲。测试注入时钟。
    public var idleDetector: (() -> TimeInterval)?
    /// 超过此时长无用户输入 → 后台空闲档。
    public var idleThreshold: TimeInterval = 300
    public var normalInterval = 5
    public var networkInterval = 3
    public var idleACInterval = 15
    public var idleBatteryInterval = 30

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
    // 面板打开为 1s/10s；其余两桶统一：常规 5s（省电/电池同值）、后台空闲地板 15s/30s。
    // 空闲地板强制优先于固定倍率（含 ×1）；其余场景固定倍率优先于自适应档位。
    private var multiplier: Int {
        if fast { return 1 }
        if idle { return power == .ac ? idleACInterval : idleBatteryInterval }
        if let rateOverride { return rateOverride }
        return normalInterval
    }
    public func interval(for bucket: Bucket) -> TimeInterval {
        if bucket == .network { return TimeInterval(max(1, networkInterval)) }
        return fast ? bucket.baseInterval : TimeInterval(multiplier)
    }
    /// 档位提示文案：快档 / 空闲档 / 省电档 / 常规档；固定倍率覆盖时显示 ×N。
    public var tierHint: String {
        if fast { return L10n.str("快档 1s/10s") }
        if idle { return L10n.str("空闲档 ×%lld", power == .ac ? idleACInterval : idleBatteryInterval) }
        if let rateOverride { return L10n.str("慢档 ×%lld", rateOverride) }
        if lowPower || power == .battery { return L10n.str("省电档 ×%lld", normalInterval) }
        return L10n.str("常规档 ×%lld", normalInterval)
    }
    public func setPower(_ power: Power) {
        guard power != self.power else { return }
        self.power = power
        NotificationCenter.default.post(name: .istatusTierChanged, object: nil)
    }
    /// 省电模式开关（macOS 低电量模式）。
    public func setLowPower(_ low: Bool) {
        guard low != lowPower else { return }
        lowPower = low
        NotificationCenter.default.post(name: .istatusTierChanged, object: nil)
    }
    private func setIdle(_ idle: Bool) {
        guard idle != self.idle else { return }
        self.idle = idle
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
    /// 设置页可配的采样档位（常规/空闲插电/空闲电池/空闲判定阈值），改后重排时钟。
    public func setSamplingIntervals(normal: Int, idleAC: Int, idleBattery: Int, idleThreshold: TimeInterval) {
        normalInterval = max(1, normal)
        idleACInterval = max(1, idleAC)
        idleBatteryInterval = max(1, idleBattery)
        self.idleThreshold = idleThreshold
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

    /// 启动/模块重排后的首采：立即触发全部已注册 handler，并给尚无基线的桶建立 lastFire，
    /// 让常规 tick 按原节奏接力（不双触发）。差分型读数（CPU%、网速）首轮只建基线，
    /// 第二次采样才有读数——由调用方短延后再采一轮。
    public func sampleAll(at now: TimeInterval) {
        for bucket in Bucket.allCases {
            if lastFire[bucket] == nil { lastFire[bucket] = now }
            handlers[bucket]?.forEach { $0() }
            keyed[bucket]?.values.forEach { $0() }
        }
    }

    /// Call from the app's single timer with a monotonic timestamp.
    public func tick(at now: TimeInterval) {
        // 空闲档切换随 tick 求值：无额外唤醒，用户回来后最迟一个空闲档周期回到常规档
        if let detector = idleDetector { setIdle((detector() > idleThreshold)) }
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
