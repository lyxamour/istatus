import Darwin
import Foundation
import IstatusCore

public struct LoadSample {
    public let averages: LoadAverages
    public let cores: Int
    /// load1 按总核数归一后的 0–100 百分比，供着色。
    public var usagePercent: Double { loadUsagePercent(averages.load1, cores: cores) }
}

public enum LoadReaderError: Error {
    case sysctl(Int32)
}

/// 镜像内核 `struct loadavg`（sysctl.h）：fixpt_t=Int32，long=Int64，中段 4 字节对齐填充。
private struct KernelLoadAvg {
    var ldavg: (Int32, Int32, Int32) = (0, 0, 0)
    var padding: Int32 = 0
    var fscale: Int64 = 0
}

public struct LoadReader {
    public init() {}

    public func read() throws -> LoadSample {
        // struct loadavg = { fixpt_t ldavg[3]; long fscale; }，对齐后共 24 字节
        var stats = KernelLoadAvg()
        var size = MemoryLayout<KernelLoadAvg>.size
        let rc = withUnsafeMutableBytes(of: &stats) {
            sysctlbyname("vm.loadavg", $0.baseAddress, &size, nil, 0)
        }
        guard rc == 0 else { throw LoadReaderError.sysctl(errno) }

        var ncpu: Int32 = 0
        var ncpuSize = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.ncpu", &ncpu, &ncpuSize, nil, 0) == 0 else {
            throw LoadReaderError.sysctl(errno)
        }

        return LoadSample(
            averages: LoadAverages(
                rawFixedPoint: [stats.ldavg.0, stats.ldavg.1, stats.ldavg.2],
                scale: Int32(truncatingIfNeeded: stats.fscale)
            ),
            cores: Int(ncpu)
        )
    }
}

import Combine

public final class LoadStore: ObservableObject {
    @Published public private(set) var sample: LoadSample?
    @Published public private(set) var history: [(date: Date, load1: Double)] = []
    private let reader = LoadReader()

    public init() {}

    public func update() {
        do {
            let sample = try reader.read()
            self.sample = sample
            let now = Date()
            history.append((now, sample.averages.load1))
            history.removeAll { now.timeIntervalSince($0.date) > 300 }
        } catch {
            NSLog("Load sampling failed: %@", String(describing: error))
        }
    }

    /// 曲线数据：60s 视图返回原始点，5m 视图返回 5s 桶均值降采样。
    public func series(window: TimeInterval) -> [(date: Date, load1: Double)] {
        CurveSeries.reduce(history.map { ($0.date, $0.load1) }, window: window)
            .map { (date: $0.0, load1: $0.1) }
    }
}
