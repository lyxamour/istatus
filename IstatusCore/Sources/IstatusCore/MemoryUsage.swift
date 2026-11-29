public struct MemoryUsage {
    public let application: UInt64
    public let wired: UInt64
    public let compressed: UInt64
    public var used: UInt64 { application + wired + compressed }
    public static func gigabytes(_ bytes: UInt64) -> Double { Double(bytes) / 1_000_000_000 }

    public init(internalPages: UInt64, purgeablePages: UInt64, wiredPages: UInt64, compressedPages: UInt64, pageSize: UInt64) {
        application = (internalPages > purgeablePages ? internalPages - purgeablePages : 0) * pageSize
        wired = wiredPages * pageSize
        compressed = compressedPages * pageSize
    }
}
