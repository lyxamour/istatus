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
        total(byName(interfaces))
    }

    /// 各接口计数（排除 loopback，同名去重）。
    public static func byName(_ interfaces: [InterfaceCounters]) -> [String: NetCounters] {
        var result: [String: NetCounters] = [:]
        for entry in interfaces where isCounted(entry.name) {
            result[entry.name] = NetCounters(ibytes: entry.ibytes, obytes: entry.obytes)
        }
        return result
    }

    public static func total(_ byName: [String: NetCounters]) -> NetCounters {
        byName.values.reduce(NetCounters(ibytes: 0, obytes: 0)) {
            NetCounters(ibytes: $0.ibytes + $1.ibytes, obytes: $0.obytes + $1.obytes)
        }
    }

    /// 本机接口名（排除 loopback），供下拉网络条目选择接口。
    public static func interfaceNames() -> [String] {
        guard let list = if_nameindex() else { return [] }
        defer { if_freenameindex(list) }
        var names: [String] = []
        var entry = list
        while entry.pointee.if_index != 0, let name = entry.pointee.if_name {
            names.append(String(cString: name))
            entry += 1
        }
        return names.filter(isCounted)
    }
}
