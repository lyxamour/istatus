import Foundation

/// 单个接口的累计字节计数（getifaddrs 的 if_data64）。
public struct InterfaceCounters: Equatable {
    public let name: String
    public let ibytes: UInt64
    public let obytes: UInt64

    public init(name: String, ibytes: UInt64, obytes: UInt64) {
        self.name = name
        self.ibytes = ibytes
        self.obytes = obytes
    }
}

public struct NetCounters: Equatable {
    public let ibytes: UInt64
    public let obytes: UInt64

    public init(ibytes: UInt64, obytes: UInt64) {
        self.ibytes = ibytes
        self.obytes = obytes
    }

    /// 差分速率；计数器回绕或重置（任一方向变小）时返回 nil 丢弃该次差值。
    public func rate(since previous: NetCounters, elapsed: TimeInterval) -> NetRate? {
        guard elapsed > 0, ibytes >= previous.ibytes, obytes >= previous.obytes else { return nil }
        return NetRate(
            downBytesPerSecond: Double(ibytes - previous.ibytes) / elapsed,
            upBytesPerSecond: Double(obytes - previous.obytes) / elapsed
        )
    }
}

public struct NetRate: Equatable {
    public let downBytesPerSecond: Double
    public let upBytesPerSecond: Double

    public init(downBytesPerSecond: Double, upBytesPerSecond: Double) {
        self.downBytesPerSecond = downBytesPerSecond
        self.upBytesPerSecond = upBytesPerSecond
    }
}

public enum NetAggregator {
    /// loopback（lo0）不计入；utun 计入。
    static func isCounted(_ name: String) -> Bool { !name.hasPrefix("lo") }

    /// 聚合计数：排除 loopback；IPv4/IPv6 双栈按接口名去重（同名条目计数相同）。
    public static func aggregate(_ interfaces: [InterfaceCounters]) -> NetCounters {
        var byName: [String: InterfaceCounters] = [:]
        for entry in interfaces where isCounted(entry.name) {
            byName[entry.name] = entry
        }
        var total = NetCounters(ibytes: 0, obytes: 0)
        for entry in byName.values {
            total = NetCounters(ibytes: total.ibytes + entry.ibytes, obytes: total.obytes + entry.obytes)
        }
        return total
    }
}
