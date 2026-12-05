import Darwin
import Foundation
import IstatusCore

public struct RAMSample {
    public let usage: MemoryUsage
    public let totalBytes: UInt64

    public init(usage: MemoryUsage, totalBytes: UInt64) {
        self.usage = usage
        self.totalBytes = totalBytes
    }
}

extension RAMSample {
    /// 使用率 = 已使用（GLOSSARY「已使用内存」口径：application + wired + compressed）/ 总内存 ×100；总内存为 0 记 0。
    public var usagePercent: Double {
        totalBytes > 0 ? Double(usage.used) / Double(totalBytes) * 100 : 0
    }
}

public enum RAMReaderError: Error {
    case systemCall(kern_return_t)
    case sysctl(Int32)
}

public struct RAMReader {
    public init() {}

    public func read() throws -> RAMSample {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { throw RAMReaderError.systemCall(result) }

        var pageSize: vm_size_t = 0
        let pageResult = host_page_size(mach_host_self(), &pageSize)
        guard pageResult == KERN_SUCCESS else { throw RAMReaderError.systemCall(pageResult) }

        var memsize: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        guard sysctlbyname("hw.memsize", &memsize, &size, nil, 0) == 0 else { throw RAMReaderError.sysctl(errno) }

        return RAMSample(
            usage: MemoryUsage(
                internalPages: UInt64(stats.internal_page_count),
                purgeablePages: UInt64(stats.purgeable_count),
                wiredPages: UInt64(stats.wire_count),
                compressedPages: UInt64(stats.compressor_page_count),
                pageSize: UInt64(pageSize)
            ),
            totalBytes: memsize
        )
    }
}

import Combine

public final class RAMStore: ObservableObject {
    @Published public private(set) var sample: RAMSample?
    @Published public private(set) var history: [(date: Date, usedBytes: UInt64)] = []
    private var ring = HistoryRing<UInt64>()
    private let reader = RAMReader()

    public init() {}

    public func update() {
        do {
            let sample = try reader.read()
            self.sample = sample
            let now = Date()
            ring.append(sample.usage.used, at: now)
            history = ring.points.map { ($0.date, $0.value) }
        } catch {
            NSLog("RAM sampling failed: %@", String(describing: error))
        }
    }

    /// 曲线数据：60s 视图返回原始点，5m 视图返回 5s 桶均值降采样（字节取整均值）。
    public func series(window: TimeInterval) -> [(date: Date, usedBytes: UInt64)] {
        ring.series(window: window) { Double($0) }
            .map { (date: $0.0, usedBytes: UInt64($0.1.rounded())) }
    }
}

extension RAMStore: BlockReadingProviding {
    public func blockReading(_ block: DisplayBlock, thresholds: LevelThresholds) -> MetricReading? {
        switch block.metric {
        case .memUsage:
            guard let sample = sample, sample.totalBytes > 0 else { return nil }
            let total = Double(sample.totalBytes)
            return .percent(sample.usagePercent,
                            series: Array(ring.series(window: 60) { Double($0) }.map { $0.1 / total * 100 }
                                .suffix(MenuBarRender.sparkPointCount)),
                            thresholds: thresholds)
        case .memPressure:
            guard let level = Self.memoryPressureLevel() else { return nil }
            let (text, fraction) = level >= 4 ? (L10n.str("严重"), 1.0) : level >= 2 ? (L10n.str("警告"), 0.66) : (L10n.str("正常"), 0.33)
            return MetricReading(parts: [TraySnapshot.TextPart(text, level: .memoryPressure(level))], fraction: fraction)
        default:
            return nil
        }
    }

    // 系统内存压力档（kern.memorystatus_vm_pressure_level：1 正常 / 2 警告 / 4 严重）
    private static func memoryPressureLevel() -> Int32? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 ? level : nil
    }
}
