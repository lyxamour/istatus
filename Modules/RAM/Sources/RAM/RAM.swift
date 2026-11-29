import Darwin
import Foundation
import IstatusCore

public struct RAMSample {
    public let usage: MemoryUsage
    public let totalBytes: UInt64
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
    private let reader = RAMReader()

    public init() {}

    public func update() {
        do {
            let sample = try reader.read()
            self.sample = sample
            let now = Date()
            history.append((now, sample.usage.used))
            history.removeAll { now.timeIntervalSince($0.date) > 300 }
        } catch {
            NSLog("RAM sampling failed: %@", String(describing: error))
        }
    }

    /// 曲线数据：60s 视图返回原始点，5m 视图返回 5s 桶均值降采样（字节取整均值）。
    public func series(window: TimeInterval) -> [(date: Date, usedBytes: UInt64)] {
        CurveSeries.reduce(history.map { ($0.date, Double($0.usedBytes)) }, window: window)
            .map { (date: $0.0, usedBytes: UInt64($0.1.rounded())) }
    }
}
