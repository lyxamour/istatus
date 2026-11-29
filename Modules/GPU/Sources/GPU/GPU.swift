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

    public init() {}

    public func update() {
        guard let primary = GPUMetrics.primary((try? GPUReader.deviceMetrics()) ?? []) else { return }
        metrics = primary
        guard let utilization = primary.utilizationPercent else { return }
        let now = Date()
        history.append((now, utilization))
        history.removeAll { now.timeIntervalSince($0.date) > 300 }
    }

    /// 曲线数据：60s 视图返回原始点，5m 视图返回 5s 桶均值降采样。
    public func series(window: TimeInterval) -> [(date: Date, utilization: Double)] {
        CurveSeries.reduce(history.map { ($0.date, $0.utilization) }, window: window)
            .map { (date: $0.0, utilization: $0.1) }
    }
}
