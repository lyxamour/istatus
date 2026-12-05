import Combine
import Foundation

@MainActor
public final class BrightnessStore: ObservableObject {
    @Published public private(set) var displays: [BrightnessDisplay] = []
    @Published public private(set) var autoBrightnessDisabledByUs: Set<UUID> = []
    @Published public private(set) var isProbing = false

    struct Endpoint: @unchecked Sendable {
        let display: BrightnessDisplay
        let write: (Double) -> Double?
        var setAutomatic: ((Bool) -> Bool)?
        /// 软件调光系数（0–1，仅 DDC 屏）：压到硬件最低档以下用 gamma 表，见 GammaBridge。
        var setGamma: ((Double) -> Bool)?
    }

    private struct PendingWrite {
        var latest: Double?
        var inFlight = false
        var writing: Double?
        var nextWrite = DispatchTime.now()
        var failures = 0
    }

    /// 外接屏写入的软件渐变：记录动画目标，连按从目标值累积而不是中间值。
    private struct Fade {
        var target: Double
    }

    private let defaults: UserDefaults
    private let discover: () -> [Endpoint]
    private let discoveryQueue = DispatchQueue(label: "brightness.discovery")
    private var endpoints: [UUID: Endpoint] = [:]
    private var queues: [UUID: DispatchQueue] = [:]
    private var writes: [UUID: PendingWrite] = [:]
    private var fades: [UUID: Fade] = [:]
    private var fadeTasks: [UUID: Task<Void, Never>] = [:]
    private var probeRequested = false
    private var stepsDuringProbe: [(displayID: UInt32, delta: Double)] = []
    /// 已生效的软件调光系数，用于去重与应用退出时恢复。
    private var gammaApplied: [UUID: Double] = [:]

    /// 硬件最低档以下的调光区间下界（该比例以下叠加 gamma 压暗）。
    static let softwareDimFloor = 0.1

    public convenience init() {
        self.init(defaults: .standard, discover: BrightnessDiscovery.endpoints)
    }

    init(defaults: UserDefaults, discover: @escaping () -> [Endpoint]) {
        self.defaults = defaults
        self.discover = discover
    }

    /// 探测只读。外接屏首次连接时读一次，之后显示最近一次成功写入的值。
    public func probe(retryIfBusy: Bool = false) async {
        guard !isProbing, !writes.values.contains(where: { $0.inFlight }) else {
            if retryIfBusy { probeRequested = true }
            return
        }
        probeRequested = false
        isProbing = true
        defer {
            isProbing = false
            let steps = stepsDuringProbe
            stepsDuringProbe.removeAll()
            for step in steps { adjustBrightness(displayID: step.displayID, by: step.delta) }
            runRequestedProbe()
        }
        let discover = self.discover
        let found = await withCheckedContinuation { continuation in
            discoveryQueue.async { continuation.resume(returning: discover()) }
        }
        endpoints.removeAll()
        writes.removeAll()
        for task in fadeTasks.values { task.cancel() }
        fadeTasks.removeAll()
        fades.removeAll()
        var fresh: [BrightnessDisplay] = []
        for endpoint in found where endpoints[endpoint.display.uuid] == nil {
            var display = endpoint.display
            if display.route == .ddc,
               let cached = defaults.object(forKey: cacheKey(display.uuid)) as? Double,
               (0...1).contains(cached) {
                display.fraction = cached
            }
            if display.autoBrightnessEnabled == true {
                autoBrightnessDisabledByUs.remove(display.uuid)
            }
            endpoints[display.uuid] = endpoint
            fresh.append(display)
        }
        displays = fresh
        // 应用重启后按缓存值恢复调光状态（DDC 屏 fraction < floor 时画面应为压暗态）。
        // fraction 读 displays：endpoints 存的是发现时原值，缓存覆盖只落在 displays 上。
        for display in displays {
            guard let endpoint = endpoints[display.uuid] else { continue }
            applyGamma(display.uuid, endpoint, fraction: display.fraction)
        }
    }

    /// 内建屏可连续写入。外接屏滑块应在松手时调用。
    public func setBrightness(_ display: BrightnessDisplay, _ fraction: Double) {
        guard !isProbing, fraction.isFinite else { return }
        enqueueBrightness(display, fraction)
    }

    public func adjustBrightness(displayID: UInt32, by delta: Double) {
        guard delta.isFinite else { return }
        if isProbing {
            stepsDuringProbe.append((displayID, delta))
            return
        }
        guard let display = displays.first(where: { $0.displayID == displayID }) else { return }
        let pending = writes[display.uuid]
        // 渐变进行中从动画目标累积，避免中途按键重复落在同一档（对齐 Crisp pendingTarget 语义）。
        let fraction = fades[display.uuid]?.target ?? pending?.latest ?? pending?.writing ?? display.fraction
        let target = min(max(fraction + delta, 0), 1)
        guard target != fraction else { return }
        enqueueBrightness(display, target)
    }

    private func enqueueBrightness(_ display: BrightnessDisplay, _ fraction: Double) {
        guard let endpoint = endpoints[display.uuid], endpoint.display.displayID == display.displayID else { return }
        let target = min(max(fraction, 0), 1)
        // 外接屏 DDC 写入有硬件延迟，把一次跳变拆成约 200 毫秒的渐变（对齐 Crisp setBrightnessSmooth）。
        if display.route == .ddc, target != display.fraction {
            fadeTo(display, target)
        } else {
            fades[display.uuid] = nil
            fadeTasks[display.uuid]?.cancel()
            fadeTasks[display.uuid] = nil
            setPending(display.uuid, target)
        }
    }

    private func fadeTo(_ display: BrightnessDisplay, _ target: Double) {
        let id = display.uuid
        fadeTasks[id]?.cancel()
        fades[id] = Fade(target: target)
        let from = display.fraction
        let start = DispatchTime.now()
        let duration = 0.2
        fadeTasks[id] = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.endpoints[id] != nil else { return }
                if self.isProbing {
                    self.fades[id] = nil
                    self.fadeTasks[id] = nil
                    return
                }
                let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000_000
                let progress = min(max(elapsed / duration, 0), 1)
                let eased = 1 - (1 - progress) * (1 - progress)
                if progress >= 1 {
                    self.fades[id] = nil
                    self.fadeTasks[id] = nil
                    self.setPending(id, target)
                    return
                }
                self.setPending(id, from + (target - from) * eased)
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
        }
    }

    private func setPending(_ id: UUID, _ fraction: Double) {
        writes[id, default: PendingWrite()].latest = fraction
        schedule(id)
    }

    public func refreshNativeBrightness(displayID: UInt32) {
        guard !isProbing, let index = displays.firstIndex(where: { $0.displayID == displayID }),
              displays[index].route == .displayServices,
              writes[displays[index].uuid]?.inFlight != true,
              let fraction = DisplayServicesBridge.readLinearBrightness(displayID: displayID)
                ?? DisplayServicesBridge.readBrightness(displayID: displayID),
              displays[index].fraction != fraction else { return }
        displays[index].fraction = fraction
    }

    public func combinedPercentage() -> Double? {
        let reference = displays.first { $0.maxNits > 0 } ?? displays.first
        return reference.map { $0.fraction * 100 }
    }

    /// 手势开始时捕获基线，以便拖过上下限后回拉仍保留各屏比例。
    public func setCombined(combinedPercentage: Double, baseline: [BrightnessDisplay], includeDDC: Bool) {
        let targets = Self.combinedTargets(combinedPercentage: combinedPercentage, baseline: baseline)
        for display in baseline where includeDDC || display.route != .ddc {
            if let target = targets[display.uuid] { setBrightness(display, target) }
        }
    }

    public static func combinedTargets(combinedPercentage: Double, baseline: [BrightnessDisplay]) -> [UUID: Double] {
        guard combinedPercentage.isFinite,
              let reference = baseline.first(where: { $0.maxNits > 0 }) ?? baseline.first else { return [:] }
        let newReference = min(max(combinedPercentage / 100, 0), 1)
        let nits = CombinedBrightnessMath.targetNits(combined: combinedPercentage, referenceMaxNits: reference.maxNits)
        var targets: [UUID: Double] = [:]
        for display in baseline {
            let target = reference.maxNits > 0 ? CombinedBrightnessMath.targetFraction(
                targetNits: nits, displayMaxNits: display.maxNits
            ) : nil
            targets[display.uuid] = target ?? CombinedBrightnessMath.fallbackFraction(
                displayCurrentFraction: display.fraction,
                oldRefFraction: reference.fraction,
                newRefFraction: newReference
            )
        }
        return targets
    }

    /// 按 fraction 计算并去重应用软件调光。gamma 写入快，直接在主线程执行。
    private func applyGamma(_ id: UUID, _ endpoint: Endpoint, fraction: Double) {
        guard endpoint.display.route == .ddc, let setGamma = endpoint.setGamma else { return }
        let factor = CombinedBrightnessMath.softwareDimFactor(fraction: fraction, floor: Self.softwareDimFloor)
        guard gammaApplied[id] != factor else { return }
        if setGamma(factor) {
            gammaApplied[id] = factor
        }
    }

    /// 应用退出时恢复压暗过的屏的默认 gamma（DDC 亮度值保留，重启后按缓存恢复调光）。
    public func restoreSoftwareDim() {
        for (uuid, endpoint) in endpoints where gammaApplied[uuid] != nil {
            _ = endpoint.setGamma?(1)
            gammaApplied[uuid] = nil
        }
    }

    /// 只恢复本应用关掉的自动亮度。写入失败时保留恢复入口。
    public func reenableAutoBrightness() {
        guard !isProbing else { return }
        for id in autoBrightnessDisabledByUs {
            guard writes[id]?.inFlight != true, endpoints[id]?.setAutomatic?(true) == true else { continue }
            autoBrightnessDisabledByUs.remove(id)
            if let index = displays.firstIndex(where: { $0.uuid == id }) {
                displays[index].autoBrightnessEnabled = true
            }
        }
    }

    private func schedule(_ id: UUID) {
        guard var pending = writes[id], !pending.inFlight, pending.latest != nil,
              let endpoint = endpoints[id] else { return }
        pending.inFlight = true
        writes[id] = pending
        DispatchQueue.main.asyncAfter(deadline: pending.nextWrite) { [weak self] in
            self?.beginWrite(id, endpoint: endpoint)
        }
    }

    private func beginWrite(_ id: UUID, endpoint: Endpoint) {
        guard let target = writes[id]?.latest, let index = displays.firstIndex(where: { $0.uuid == id }) else { return }
        writes[id]?.latest = nil
        writes[id]?.writing = target
        writes[id]?.nextWrite = .now() + .milliseconds(50)
        if displays[index].autoBrightnessEnabled == true, endpoint.setAutomatic?(false) == true {
            autoBrightnessDisabledByUs.insert(id)
            displays[index].autoBrightnessEnabled = false
        }
        let queue = queues[id] ?? DispatchQueue(label: "brightness.display.\(id)")
        queues[id] = queue
        queue.async { [weak self] in
            let confirmed = endpoint.write(target)
            DispatchQueue.main.async { [weak self] in
                self?.finishWrite(id, route: endpoint.display.route, confirmed: confirmed)
            }
        }
        // 调光系数跟随每次实际写入（含渐变中间值），与 DDC 写入同序。
        applyGamma(id, endpoint, fraction: target)
    }

    private func finishWrite(_ id: UUID, route: BrightnessDisplay.Route, confirmed: Double?) {
        writes[id]?.inFlight = false
        writes[id]?.writing = nil
        if let confirmed, let index = displays.firstIndex(where: { $0.uuid == id }) {
            writes[id]?.failures = 0
            displays[index].fraction = confirmed
            if route == .ddc { defaults.set(confirmed, forKey: cacheKey(id)) }
        } else if let failures = writes[id]?.failures {
            writes[id]?.failures = failures + 1
            if failures + 1 >= 3 {
                if route == .ddc {
                    defaults.removeObject(forKey: cacheKey(id))
                    // 显示器缺席时恢复默认 gamma，避免残留全黑画面。
                    if let endpoint = endpoints[id], gammaApplied[id] != nil {
                        _ = endpoint.setGamma?(1)
                        gammaApplied[id] = nil
                    }
                }
                writes.removeValue(forKey: id)
                endpoints.removeValue(forKey: id)
                displays.removeAll { $0.uuid == id }
            }
        }
        schedule(id)
        runRequestedProbe()
    }

    private func runRequestedProbe() {
        guard probeRequested, !writes.values.contains(where: { $0.inFlight }) else { return }
        probeRequested = false
        Task { await probe(retryIfBusy: true) }
    }

    private func cacheKey(_ id: UUID) -> String { "brightness.cached.\(id.uuidString)" }
}
