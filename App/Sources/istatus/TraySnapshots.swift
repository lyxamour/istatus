import Foundation
import IstatusCore
import Probe

func networkRate(_ bytesPerSecond: Double) -> String {
    let megabytes = bytesPerSecond >= 1_000_000
    return String(format: "%.1f %@/s", bytesPerSecond / (megabytes ? 1_000_000 : 1_000), megabytes ? "MB" : "KB")
}

// 展示块读数（#47）：按指标从 Store 取数并格式化；绘制形式、文案、颜色由 MenuBarRender 按块配置决定。
// 曲线取 60s 窗口末 13 点（图宽 36px ÷ 3px/点），同旧托盘快照。
enum MetricReadings {
    private static func tail(_ series: [Double]) -> [Double] { Array(series.suffix(13)) }

    private static func percent(_ value: Double, series: [Double]) -> MetricReading {
        MetricReading(parts: [TraySnapshot.TextPart(String(format: "%.0f", value)), TraySnapshot.TextPart("%", unit: true)],
                      fraction: value / 100, series: tail(series))
    }

    // 系统内存压力档（kern.memorystatus_vm_pressure_level：1 正常 / 2 警告 / 4 严重）
    private static func memoryPressureLevel() -> Int32? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 ? level : nil
    }

    static func reading(for block: DisplayBlock) -> MetricReading? {
        let metric = block.metric
        switch metric {
        case .cpuUsage:
            guard let sample = Shared.cpuStore.sample else { return nil }
            return percent(sample.total, series: Shared.cpuStore.series(window: 60).map(\.percent))
        case .gpuUsage:
            guard let utilization = Shared.gpuStore.metrics?.utilizationPercent else { return nil }
            return percent(utilization, series: Shared.gpuStore.series(window: 60).map(\.utilization))
        case .memUsage:
            guard let sample = Shared.ramStore.sample, sample.totalBytes > 0 else { return nil }
            let total = Double(sample.totalBytes)
            return percent(Double(sample.usage.used) / total * 100,
                           series: Shared.ramStore.series(window: 60).map { Double($0.usedBytes) / total * 100 })
        case .memPressure:
            guard let level = memoryPressureLevel() else { return nil }
            let (text, fraction) = level >= 4 ? ("严重", 1.0) : level >= 2 ? ("警告", 0.66) : ("正常", 0.33)
            return MetricReading(parts: [TraySnapshot.TextPart(text)], fraction: fraction)
        case .diskUsage:
            guard let capacity = Shared.diskStore.capacity else { return nil }
            return percent(capacity.usagePercent, series: [])
        case .diskIO:
            guard let rate = Shared.diskStore.rate else { return nil }
            let series = Shared.diskStore.series(window: 60)
            return MetricReading(parts: [TraySnapshot.TextPart(networkRate(rate.readBytesPerSecond + rate.writeBytesPerSecond))],
                                 series: tail(series.map { $0.read + $0.write }))
        case .netDown, .netUp, .netBoth:
            guard let rate = Shared.netStore.sample else { return nil }
            let series = Shared.netStore.series(window: 60)
            let down = TraySnapshot.TextPart("↓ " + networkRate(rate.downBytesPerSecond), role: .down)
            let up = TraySnapshot.TextPart("↑ " + networkRate(rate.upBytesPerSecond), role: .up)
            switch metric {
            case .netDown: return MetricReading(parts: [down], series: tail(series.map(\.down)))
            case .netUp: return MetricReading(parts: [up], series: tail(series.map(\.up)))
            default:
                return MetricReading(parts: [down, TraySnapshot.TextPart(" "), up],
                                     series: tail(series.map(\.up)), downSeries: tail(series.map(\.down)))
            }
        case .loadOne:
            guard let sample = Shared.loadStore.sample else { return nil }
            return MetricReading(parts: [TraySnapshot.TextPart(String(format: "%.2f", sample.averages.load1))],
                                 series: tail(Shared.loadStore.series(window: 60).map(\.load1)))
        case .probeRTT:
            // 块读自己的目标（#49）；同址同参的块共享 ProbeStore 里同一份结果
            let (text, status) = TraySnapshots.probeSummary([block.probe.flatMap(Shared.probeStore.status(for:))].compactMap { $0 })
            return MetricReading(parts: [TraySnapshot.TextPart(text)], probeStatus: status)
        }
    }
}

// 每模块托盘快照构建（tray-B-final.html 定稿两行布局）：上行模块名、下行带单位数值、迷你图数据。
// 曲线取 60s 窗口末 13 点（图宽 36px ÷ 3px/点）；显示格式 text = 不画迷你图（R4 开关照常生效）。
enum TraySnapshots {
    private static func tail(_ series: [Double]) -> [Double] {
        Array(series.suffix(13))
    }

    private static func spark(_ module: AppSettings.Module, _ make: () -> TraySnapshot.Spark) -> TraySnapshot.Spark {
        AppSettings.shared.format(module) == .graphic ? make() : .hidden
    }

    static func snapshot(for module: AppSettings.Module) -> TraySnapshot {
        switch module {
        case .cpu: return cpu()
        case .ram: return ram()
        case .net: return net()
        case .load: return load()
        case .disk: return disk()
        case .gpu: return gpu()
        case .probe: return probe()
        }
    }

    // 拨测汇总：任一失败(红3)/任一超时(黄2)/全部正常显示最大延迟(绿1)/无读数(灰0)
    static func probeSummary(_ statuses: [ProbeStatus]) -> (text: String, statusCode: Int) {
        if statuses.contains(where: { if case .failure = $0 { return true }; return false }) {
            return ("失败", 3)
        } else if statuses.contains(where: { if case .timeout = $0 { return true }; return false }) {
            return ("超时", 2)
        } else if let maxLatency = statuses.compactMap({ if case .normal(let ms) = $0 { return ms }; return nil }).max() {
            return (String(format: "%.0fms", maxLatency), 1)
        }
        return ("—", 0)
    }

    // 拨测模块快照：汇总全部拨测展示块的目标
    private static func probe() -> TraySnapshot {
        let (text, statusCode) = probeSummary(Shared.probeStore.targets.compactMap(Shared.probeStore.status(for:)))
        return TraySnapshot(
            top: [TraySnapshot.TextPart("拨测", role: .dim)],
            bottom: [TraySnapshot.TextPart(text)],
            spark: .probe(status: statusCode, text: text)
        )
    }

    private static func cpu() -> TraySnapshot {
        guard let sample = Shared.cpuStore.sample else { return .placeholder("CPU") }
        return TraySnapshot(
            top: [TraySnapshot.TextPart("CPU", role: .dim)],
            bottom: [TraySnapshot.TextPart(String(format: "%.0f", sample.total)), TraySnapshot.TextPart("%", unit: true)],
            spark: spark(.cpu) { .line(tail(Shared.cpuStore.series(window: 60).map(\.percent)), filled: true) }
        )
    }

    private static func ram() -> TraySnapshot {
        guard let sample = Shared.ramStore.sample else { return .placeholder("内存") }
        return TraySnapshot(
            top: [TraySnapshot.TextPart("内存", role: .dim)],
            bottom: [
                TraySnapshot.TextPart(String(format: "%.1f", MemoryUsage.gigabytes(sample.usage.used))),
                TraySnapshot.TextPart("GB", unit: true),
            ],
            spark: spark(.ram) { .blocks(usedFraction: Double(sample.usage.used) / Double(sample.totalBytes)) }
        )
    }

    private static func gpu() -> TraySnapshot {
        guard let utilization = Shared.gpuStore.metrics?.utilizationPercent else { return .placeholder("GPU") }
        return TraySnapshot(
            top: [TraySnapshot.TextPart("GPU", role: .dim)],
            bottom: [TraySnapshot.TextPart(String(format: "%.0f", utilization)), TraySnapshot.TextPart("%", unit: true)],
            spark: spark(.gpu) { .bar(fraction: utilization / 100) }
        )
    }

    private static func load() -> TraySnapshot {
        guard let sample = Shared.loadStore.sample else { return .placeholder("负载") }
        return TraySnapshot(
            top: [TraySnapshot.TextPart("负载", role: .dim)],
            bottom: [TraySnapshot.TextPart(String(format: "%.2f", sample.averages.load1))],
            spark: spark(.load) { .line(tail(Shared.loadStore.series(window: 60).map(\.load1)), filled: false) }
        )
    }

    private static func disk() -> TraySnapshot {
        guard let capacity = Shared.diskStore.capacity else { return .placeholder("磁盘") }
        return TraySnapshot(
            top: [TraySnapshot.TextPart("磁盘", role: .dim)],
            bottom: [TraySnapshot.TextPart(String(format: "%.0f", capacity.usagePercent)), TraySnapshot.TextPart("%", unit: true)],
            spark: .hidden
        )
    }

    private static func net() -> TraySnapshot {
        guard let rate = Shared.netStore.sample else { return .placeholder("网络") }
        let series = Shared.netStore.series(window: 60)
        return TraySnapshot(
            top: [TraySnapshot.TextPart("↑ " + networkRate(rate.upBytesPerSecond), role: .up)],
            bottom: [TraySnapshot.TextPart("↓ " + networkRate(rate.downBytesPerSecond), role: .down)],
            spark: spark(.net) { .dual(up: tail(series.map(\.up)), down: tail(series.map(\.down))) }
        )
    }
}
