import Foundation
import IstatusCore
import Probe

// 展示块读数（#47）：按指标从 Store 取数并格式化；绘制形式、文案、颜色由 MenuBarRender 按块配置决定。
// 读数带负载档（设置页阈值），菜单栏按档着色（TrayTint）。
// 曲线取 60s 窗口末 13 点（图宽 36px ÷ 3px/点），同旧托盘快照。
enum MetricReadings {
    private static func tail(_ series: [Double]) -> [Double] { Array(series.suffix(13)) }

    // 系统内存压力档（kern.memorystatus_vm_pressure_level：1 正常 / 2 警告 / 4 严重）
    private static func memoryPressureLevel() -> Int32? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 ? level : nil
    }

    static func reading(for block: DisplayBlock) -> MetricReading? {
        let metric = block.metric
        let thresholds = AppSettings.shared.levelThresholds
        switch metric {
        case .cpuUsage:
            guard let sample = Shared.cpuStore.sample else { return nil }
            return .percent(sample.total, series: tail(Shared.cpuStore.series(window: 60).map(\.percent)), thresholds: thresholds)
        case .gpuUsage:
            guard let utilization = Shared.gpuStore.metrics?.utilizationPercent else { return nil }
            return .percent(utilization, series: tail(Shared.gpuStore.series(window: 60).map(\.utilization)), thresholds: thresholds)
        case .memUsage:
            guard let sample = Shared.ramStore.sample, sample.totalBytes > 0 else { return nil }
            let total = Double(sample.totalBytes)
            return .percent(Double(sample.usage.used) / total * 100,
                            series: tail(Shared.ramStore.series(window: 60).map { Double($0.usedBytes) / total * 100 }),
                            thresholds: thresholds)
        case .memPressure:
            guard let level = memoryPressureLevel() else { return nil }
            let (text, fraction) = level >= 4 ? (L10n.str("严重"), 1.0) : level >= 2 ? (L10n.str("警告"), 0.66) : (L10n.str("正常"), 0.33)
            return MetricReading(parts: [TraySnapshot.TextPart(text, level: .memoryPressure(level))], fraction: fraction)
        case .diskUsage:
            guard let capacity = Shared.diskStore.capacity else { return nil }
            return .percent(capacity.usagePercent, series: [], thresholds: thresholds)
        case .diskIO:
            guard let rate = Shared.diskStore.rate else { return nil }
            let series = Shared.diskStore.series(window: 60)
            return MetricReading(parts: [TraySnapshot.TextPart(networkRate(rate.readBytesPerSecond + rate.writeBytesPerSecond))],
                                 series: tail(series.map { $0.read + $0.write }))
        case .netDown, .netUp, .netBoth:
            guard let rate = Shared.netStore.sample else { return nil }
            let series = Shared.netStore.series(window: 60)
            return .netRate(metric, down: rate.downBytesPerSecond, up: rate.upBytesPerSecond,
                            downSeries: tail(series.map(\.down)), upSeries: tail(series.map(\.up)), thresholds: thresholds)
        case .loadOne:
            guard let sample = Shared.loadStore.sample else { return nil }
            let series = tail(Shared.loadStore.series(window: 60).map(\.load1))
            return MetricReading(parts: [TraySnapshot.TextPart(String(format: "%.2f", sample.averages.load1),
                                                               level: thresholds.usage(sample.usagePercent))],
                                 series: series, ceiling: max(Double(sample.cores), series.max() ?? 0)) // load scale: 0…max(cores, peak)
        case .probeRTT:
            // 块读自己的目标（#49）；同址同参的块共享 ProbeStore 里同一份结果
            let summary = TraySnapshots.probeSummary([block.probe.flatMap(Shared.probeStore.status(for:))].compactMap { $0 })
            let level = thresholds.probe(statusCode: summary.statusCode, latencyMs: summary.latency)
            return MetricReading(parts: [TraySnapshot.TextPart(summary.text, level: level)],
                                 series: block.probe.map(Shared.probeStore.latencies(for:)) ?? [], probeStatus: summary.statusCode)
        case .clockTime:
            return (block.clock ?? ClockSettings()).reading(at: Date())
        }
    }
}

enum TraySnapshots {
    // 拨测汇总：任一失败(红3)/任一超时(黄2)/全部正常显示最大延迟(1，按延迟阈值判档)/无读数(灰0)
    static func probeSummary(_ statuses: [ProbeStatus]) -> (text: String, statusCode: Int, latency: Double?) {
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

/// 下拉面板与设置页的拨测判档：ProbeStatus → 负载档（失败红、超时黄、正常按延迟），无读数为 nil（灰）。
func probeLevel(_ status: ProbeStatus?) -> UsageLevel? {
    let thresholds = AppSettings.shared.levelThresholds
    switch status {
    case .normal(let ms): return thresholds.probe(statusCode: 1, latencyMs: ms)
    case .timeout: return thresholds.probe(statusCode: 2, latencyMs: nil)
    case .failure: return thresholds.probe(statusCode: 3, latencyMs: nil)
    case nil: return nil
    }
}
