import Foundation
import IstatusCore
import Probe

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

    // 拨测块：任一失败(红3)/任一超时(黄2)/全部正常显示最大延迟(绿1)/无读数(灰0)，数据源同主面板 probeTitle
    private static func probe() -> TraySnapshot {
        let statuses = ProbeTargetBook.shared.targets.compactMap { Shared.probeStore.results[$0.id] }
        let text: String
        let statusCode: Int
        if statuses.contains(where: { if case .failure = $0 { return true }; return false }) {
            text = "失败"; statusCode = 3
        } else if statuses.contains(where: { if case .timeout = $0 { return true }; return false }) {
            text = "超时"; statusCode = 2
        } else if let maxLatency = statuses.compactMap({ if case .normal(let ms) = $0 { return ms }; return nil }).max() {
            text = String(format: "%.0fms", maxLatency); statusCode = 1
        } else {
            text = "—"; statusCode = 0
        }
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
        guard let sample = Shared.ramStore.sample else { return .placeholder("RAM") }
        return TraySnapshot(
            top: [TraySnapshot.TextPart("RAM", role: .dim)],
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
        guard let sample = Shared.loadStore.sample else { return .placeholder("LOAD") }
        return TraySnapshot(
            top: [TraySnapshot.TextPart("LOAD", role: .dim)],
            bottom: [TraySnapshot.TextPart(String(format: "%.2f", sample.averages.load1))],
            spark: spark(.load) { .line(tail(Shared.loadStore.series(window: 60).map(\.load1)), filled: false) }
        )
    }

    private static func disk() -> TraySnapshot {
        guard let capacity = Shared.diskStore.capacity else { return .placeholder("DISK") }
        let pins: TraySnapshot.Spark
        if let rate = Shared.diskStore.rate {
            pins = spark(.disk) { .pins(write: rate.writeBytesPerSecond, read: rate.readBytesPerSecond) }
        } else {
            pins = .hidden
        }
        return TraySnapshot(
            top: [TraySnapshot.TextPart("DISK", role: .dim)],
            bottom: [TraySnapshot.TextPart(String(format: "%.0f", capacity.usagePercent)), TraySnapshot.TextPart("%", unit: true)],
            spark: pins
        )
    }

    private static func net() -> TraySnapshot {
        guard let rate = Shared.netStore.sample else { return .placeholder("NET") }
        let series = Shared.netStore.series(window: 60)
        return TraySnapshot(
            top: [
                TraySnapshot.TextPart("NET", role: .dim),
                TraySnapshot.TextPart(String(format: "↑%.1f", rate.upBytesPerSecond / 1_000_000), role: .up),
            ],
            bottom: [
                TraySnapshot.TextPart(String(format: "↓%.1f", rate.downBytesPerSecond / 1_000_000), role: .down),
                TraySnapshot.TextPart("MB/s", unit: true),
            ],
            spark: spark(.net) { .dual(up: tail(series.map(\.up)), down: tail(series.map(\.down))) }
        )
    }
}
