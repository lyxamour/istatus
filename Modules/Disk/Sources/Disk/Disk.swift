import Combine
import Darwin
import Foundation
import IOKit
import IstatusCore

public enum DiskReaderError: Error { case ioKit(kern_return_t) }

// IOKit C 宏不进 Swift overlay，字面量取自 IOKit/storage/IOBlockStorageDriver.h
private let blockStorageDriverClass = "IOBlockStorageDriver"
private let statisticsKey = "Statistics"
private let bytesReadKey = "Bytes (Read)"
private let bytesWrittenKey = "Bytes (Write)"

public final class DiskReader {
    private var previous: (counters: DiskCounters, at: TimeInterval)?

    public init() {}

    /// 根卷容量：volumeAvailableCapacity 不含可回收空间；importantUsage 口径
    /// 会多出 purgeable 部分（本机实测差约 2GB，见 research/disk-io），改用须在 UI 注明。
    public static func rootCapacity() -> DiskCapacity? {
        let url = URL(fileURLWithPath: "/")
        guard let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]),
              let total = values.volumeTotalCapacity, let available = values.volumeAvailableCapacity else { return nil }
        return DiskCapacity(totalBytes: UInt64(total), availableBytes: UInt64(available))
    }

    /// 枚举 IOBlockStorageDriver 驱动，读取累计读写字节；驱动去重聚合在 DiskAggregator。
    public static func driveCounters() throws -> [DriveCounters] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(blockStorageDriverClass), &iterator) == KERN_SUCCESS else {
            throw DiskReaderError.ioKit(KERN_FAILURE)
        }
        defer { IOObjectRelease(iterator) }
        var result: [DriveCounters] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS else { continue }
            guard let stats = IORegistryEntryCreateCFProperty(service, statisticsKey as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any] else { continue }
            // 部分驱动缺字段或全零（research/disk-io 实测），合法为 0
            let read = (stats[bytesReadKey] as? NSNumber)?.uint64Value ?? 0
            let write = (stats[bytesWrittenKey] as? NSNumber)?.uint64Value ?? 0
            result.append(DriveCounters(id: id, readBytes: read, writeBytes: write))
        }
        return result
    }

    /// 两次采样差分得速率；首次采样建立基线返回 nil，计数器回退（盘更换/回绕）丢弃返回 nil。
    public func read() throws -> DiskRate? {
        let counters = DiskAggregator.aggregate(try Self.driveCounters())
        let now = Double(DispatchTime.now().uptimeNanoseconds) / 1e9
        defer { previous = (counters, now) }
        guard let previous else { return nil }
        return counters.rate(since: previous.counters, elapsed: now - previous.at)
    }
}

public final class DiskStore: ObservableObject {
    @Published public private(set) var capacity: DiskCapacity?
    @Published public private(set) var rate: DiskRate?
    @Published public private(set) var history: [(date: Date, read: Double, write: Double)] = []
    private let reader = DiskReader()

    public init() {}

    public func updateCapacity() {
        capacity = DiskReader.rootCapacity()
    }

    public func updateIO() {
        do {
            guard let rate = try reader.read() else { return }
            self.rate = rate
            let now = Date()
            history.append((now, rate.readBytesPerSecond, rate.writeBytesPerSecond))
            history.removeAll { now.timeIntervalSince($0.date) > 300 }
        } catch {
            NSLog("Disk sampling failed: %@", String(describing: error))
        }
    }

    /// 曲线数据：60s 视图返回原始点，5m 视图返回 5s 桶均值降采样（读/写各自聚合，桶边界一致）。
    public func series(window: TimeInterval) -> [(date: Date, read: Double, write: Double)] {
        let reads = CurveSeries.reduce(history.map { ($0.date, $0.read) }, window: window)
        let writes = CurveSeries.reduce(history.map { ($0.date, $0.write) }, window: window)
        return reads.indices.map { (date: reads[$0].0, read: reads[$0].1, write: writes[$0].1) }
    }
}
