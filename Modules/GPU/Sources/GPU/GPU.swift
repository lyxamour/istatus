import Combine
import Darwin
import Foundation
import IstatusCore

public enum GPUReaderError: Error { case ioKit(kern_return_t) }

// IOAccelerator 的属性字典；键名见 research/gpu-api（eul/Stats 一手验证）。
private let acceleratorClass = "IOAccelerator"
private let performanceStatisticsKey = "PerformanceStatistics"

/// 枚举 IORegistry kIOAcceleratorClassName 加速器，读各卡 PerformanceStatistics。
public enum GPUReader {
    public static func deviceMetrics() throws -> [GPUMetrics] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(acceleratorClass), &iterator) == KERN_SUCCESS else {
            throw GPUReaderError.ioKit(KERN_FAILURE)
        }
        defer { IOObjectRelease(iterator) }
        var result: [GPUMetrics] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let stats = IORegistryEntryCreateCFProperty(service, performanceStatisticsKey as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any] else { continue }
            result.append(GPUMetrics.parse(statistics: stats))
        }
        return result
    }
}

public final class GPUStore: ObservableObject {
    @Published public private(set) var metrics: GPUMetrics?
    @Published public private(set) var history: [(date: Date, utilization: Double)] = []
    private var ring = HistoryRing<Double>()

    public init() {}

    public func update() {
        guard let primary = GPUMetrics.primary((try? GPUReader.deviceMetrics()) ?? []) else { return }
        record(primary, at: Date())
    }

    /// 追加采样点并裁剪到 300s 窗口（测试注入同走此路）。
    public func record(_ metrics: GPUMetrics, at date: Date) {
        self.metrics = metrics
        guard let utilization = metrics.utilizationPercent else { return }
        ring.append(utilization, at: date)
        history = ring.points.map { ($0.date, $0.value) }
    }

    /// 曲线数据：60s 视图返回原始点，5m 视图返回 5s 桶均值降采样。
    public func series(window: TimeInterval) -> [(date: Date, utilization: Double)] {
        ring.series(window: window) { $0 }
            .map { (date: $0.0, utilization: $0.1) }
    }
}

extension GPUStore: BlockReadingProviding {
    public func blockReading(_ block: DisplayBlock, thresholds: LevelThresholds) -> MetricReading? {
        guard block.metric == .gpuUsage, let utilization = metrics?.utilizationPercent else { return nil }
        let series = Array(ring.series(window: 60) { $0 }.map(\.1).suffix(MenuBarRender.sparkPointCount))
        return .percent(utilization, series: series, thresholds: thresholds)
    }
}
