import Foundation

/// 单个块存储驱动的累计字节计数（IOBlockStorageDriver 的 Statistics 表）。
public struct DriveCounters: Equatable {
    /// IORegistry entry ID：同一物理盘的多个卷映射到同一驱动，按此去重。
    public let id: UInt64
    public let readBytes: UInt64
    public let writeBytes: UInt64

    public init(id: UInt64, readBytes: UInt64, writeBytes: UInt64) {
        self.id = id
        self.readBytes = readBytes
        self.writeBytes = writeBytes
    }
}

public struct DiskCounters: Equatable {
    public let readBytes: UInt64
    public let writeBytes: UInt64

    public init(readBytes: UInt64, writeBytes: UInt64) {
        self.readBytes = readBytes
        self.writeBytes = writeBytes
    }

    /// 差分速率；计数器回绕或盘更换（任一方向变小）时返回 nil 丢弃该次差值。
    public func rate(since previous: DiskCounters, elapsed: TimeInterval) -> DiskRate? {
        guard elapsed > 0, readBytes >= previous.readBytes, writeBytes >= previous.writeBytes else { return nil }
        return DiskRate(
            readBytesPerSecond: Double(readBytes - previous.readBytes) / elapsed,
            writeBytesPerSecond: Double(writeBytes - previous.writeBytes) / elapsed
        )
    }
}

public struct DiskRate: Equatable {
    public let readBytesPerSecond: Double
    public let writeBytesPerSecond: Double

    public init(readBytesPerSecond: Double, writeBytesPerSecond: Double) {
        self.readBytesPerSecond = readBytesPerSecond
        self.writeBytesPerSecond = writeBytesPerSecond
    }
}

public enum DiskAggregator {
    /// 去重聚合计数：同一驱动 ID 只取一份，防多卷共享驱动重复计数。
    public static func aggregate(_ drives: [DriveCounters]) -> DiskCounters {
        var byID: [UInt64: DriveCounters] = [:]
        for drive in drives {
            byID[drive.id] = drive
        }
        var total = DiskCounters(readBytes: 0, writeBytes: 0)
        for drive in byID.values {
            total = DiskCounters(readBytes: total.readBytes + drive.readBytes,
                                 writeBytes: total.writeBytes + drive.writeBytes)
        }
        return total
    }
}

/// 根卷容量（十进制口径，GB = 10⁹ 字节）。
public struct DiskCapacity: Equatable {
    public let totalBytes: UInt64
    public let availableBytes: UInt64

    public init(totalBytes: UInt64, availableBytes: UInt64) {
        self.totalBytes = totalBytes
        self.availableBytes = availableBytes
    }

    public var usedBytes: UInt64 { totalBytes - availableBytes }

    /// 使用率 = (total - available) / total，百分比 0–100。
    public var usagePercent: Double {
        totalBytes == 0 ? 0 : Double(usedBytes) / Double(totalBytes) * 100
    }

    /// 卷容量：volumeAvailableCapacity 不含可回收空间；importantUsage 口径
    /// 会多出 purgeable 部分（本机实测差约 2GB，见 research/disk-io），改用须在 UI 注明。
    public static func of(volume path: String) -> DiskCapacity? {
        let url = URL(fileURLWithPath: path)
        guard let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]),
              let total = values.volumeTotalCapacity, let available = values.volumeAvailableCapacity else { return nil }
        return DiskCapacity(totalBytes: UInt64(total), availableBytes: UInt64(available))
    }

    /// 已挂载的可见卷（挂载路径、卷名），供下拉磁盘容量条目选择卷。
    public static func volumes() -> [(path: String, name: String)] {
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeNameKey], options: [.skipHiddenVolumes]) ?? []
        return urls.map { url in
            (url.path, (try? url.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? url.lastPathComponent)
        }
    }
}
