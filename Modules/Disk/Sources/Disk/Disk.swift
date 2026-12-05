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
    // 驱动枚举迭代器常驻（IOIteratorReset 复位重走），省每次采样重建匹配器与迭代器；结果为空（迭代器失效/盘全拔）时释放重建
    private var iterator: io_iterator_t = 0

    public init() {}
    deinit { if iterator != 0 { IOObjectRelease(iterator) } }

    /// 根卷容量（口径见 DiskCapacity.of(volume:)）。
    public static func rootCapacity() -> DiskCapacity? {
        DiskCapacity.of(volume: "/")
    }

    /// 枚举 IOBlockStorageDriver 驱动，读取累计读写字节；驱动去重聚合在 DiskAggregator。
    public func driveCounters() throws -> [DriveCounters] {
        if iterator == 0 {
            var fresh: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(blockStorageDriverClass), &fresh) == KERN_SUCCESS else {
                throw DiskReaderError.ioKit(KERN_FAILURE)
            }
            iterator = fresh
        } else {
            IOIteratorReset(iterator)
        }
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
        if result.isEmpty, iterator != 0 {
            IOObjectRelease(iterator)
            iterator = 0
        }
        return result
    }

    /// 两次采样差分得速率；首次采样建立基线返回 nil，计数器回退（盘更换/回绕）丢弃返回 nil。
    public func read() throws -> DiskRate? {
        let counters = DiskAggregator.aggregate(try driveCounters())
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
    private var ring = HistoryRing<(read: Double, write: Double)>()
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
            ring.append((rate.readBytesPerSecond, rate.writeBytesPerSecond), at: now)
            history = ring.points.map { ($0.date, $0.value.read, $0.value.write) }
        } catch {
            NSLog("Disk sampling failed: %@", String(describing: error))
        }
    }

    /// 曲线数据：60s 视图返回原始点，5m 视图返回 5s 桶均值降采样（读/写各自聚合，桶边界一致）。
    public func series(window: TimeInterval) -> [(date: Date, read: Double, write: Double)] {
        let reads = ring.series(window: window) { $0.read }
        let writes = ring.series(window: window) { $0.write }
        return reads.indices.map { (date: reads[$0].0, read: reads[$0].1, write: writes[$0].1) }
    }
}

extension DiskStore: BlockReadingProviding {
    public func blockReading(_ block: DisplayBlock, thresholds: LevelThresholds) -> MetricReading? {
        switch block.metric {
        case .diskUsage:
            guard let capacity = capacity else { return nil }
            return .percent(capacity.usagePercent, series: [], thresholds: thresholds)
        case .diskIO:
            guard let rate = rate else { return nil }
            return MetricReading(parts: [TraySnapshot.TextPart(networkRate(rate.readBytesPerSecond + rate.writeBytesPerSecond))],
                                 series: Array(ring.series(window: 60) { $0.read + $0.write }.map(\.1)
                                     .suffix(MenuBarRender.sparkPointCount)))
        default:
            return nil
        }
    }
}
