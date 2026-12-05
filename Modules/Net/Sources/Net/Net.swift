import Darwin
import Foundation
import Combine
import IstatusCore

public enum NetReaderError: Error { case systemCall(Int32) }

public final class NetReader {
    private var previous: (counters: [String: NetCounters], at: TimeInterval)?
    /// 上次 read() 的各接口速率（排除 loopback；该接口计数回退或新出现时缺席）。
    public private(set) var interfaceRates: [String: NetRate] = [:]

    public init() {}

    /// 使用路由 sysctl 返回的 64 位接口计数。
    public static func currentInterfaceCounters() throws -> [InterfaceCounters] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, u_int(mib.count), nil, &length, nil, 0) == 0 else {
            throw NetReaderError.systemCall(errno)
        }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, u_int(mib.count), &buffer, &length, nil, 0) == 0 else {
            throw NetReaderError.systemCall(errno)
        }
        return parseInterfaceCounters(Array(buffer.prefix(length)))
    }

    static func parseInterfaceCounters(_ buffer: [UInt8]) -> [InterfaceCounters] {
        var result: [InterfaceCounters] = []
        buffer.withUnsafeBytes { bytes in
            var offset = 0
            while offset + 4 <= bytes.count {
                let length = Int(bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                guard length >= 4, length <= bytes.count - offset else { break }
                defer { offset += length }
                // net/if.h: if_msghdr2 precedes the RTA_IFP sockaddr_dl.
                guard bytes[offset + 3] == RTM_IFINFO2,
                      length >= MemoryLayout<if_msghdr2>.size + 8 else { continue }
                let header = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                guard header.ifm_addrs & RTA_IFP != 0 else { continue }
                let address = offset + MemoryLayout<if_msghdr2>.size
                let addressLength = Int(bytes[address])
                let nameLength = Int(bytes[address + 5])
                let index = bytes.loadUnaligned(fromByteOffset: address + 2, as: UInt16.self)
                guard bytes[address + 1] == AF_LINK, index == header.ifm_index,
                      addressLength >= 8, addressLength <= length - MemoryLayout<if_msghdr2>.size,
                      nameLength > 0, nameLength <= addressLength - 8 else { continue }
                let name = String(decoding: bytes[(address + 8)..<(address + 8 + nameLength)], as: UTF8.self)
                result.append(InterfaceCounters(name: name, ibytes: header.ifm_data.ifi_ibytes,
                                                obytes: header.ifm_data.ifi_obytes))
            }
        }
        return result
    }

    /// 两次采样差分得速率；首次采样建立基线返回 nil，计数器重置时丢弃该次差值返回 nil。
    public func read() throws -> NetRate? {
        let counters = NetAggregator.byName(try Self.currentInterfaceCounters())
        let now = Double(DispatchTime.now().uptimeNanoseconds) / 1e9
        defer { previous = (counters, now) }
        guard let previous else { return nil }
        let elapsed = now - previous.at
        interfaceRates = [:]
        for (name, current) in counters {
            if let old = previous.counters[name], let rate = current.rate(since: old, elapsed: elapsed) { interfaceRates[name] = rate }
        }
        return NetAggregator.total(counters).rate(since: NetAggregator.total(previous.counters), elapsed: elapsed)
    }
}

public final class NetStore: ObservableObject {
    @Published public private(set) var sample: NetRate?
    @Published public private(set) var history: [(date: Date, up: Double, down: Double)] = []
    /// 各接口最近速率与曲线历史（下拉网络条目选了接口时用）
    @Published public private(set) var interfaceSamples: [String: NetRate] = [:]
    @Published public private(set) var interfaceHistory: [String: [(date: Date, up: Double, down: Double)]] = [:]
    private var ring = HistoryRing<(up: Double, down: Double)>()
    private var interfaceRings: [String: HistoryRing<(up: Double, down: Double)>] = [:]
    private let reader = NetReader()

    public init() {}

    public func update() {
        do {
            guard let rate = try reader.read() else { return }
            self.sample = rate
            let now = Date()
            record(up: rate.upBytesPerSecond, down: rate.downBytesPerSecond, at: now)
            interfaceSamples = reader.interfaceRates
            for (name, rate) in reader.interfaceRates {
                record(up: rate.upBytesPerSecond, down: rate.downBytesPerSecond, at: now, interface: name)
            }
        } catch {
            NSLog("Net sampling failed: %@", String(describing: error))
        }
    }

    /// 追加采样点并裁剪到 300s 窗口（测试注入同走此路）；interface 非 nil 记到该接口的历史。
    public func record(up: Double, down: Double, at date: Date, interface: String? = nil) {
        guard let interface else {
            ring.append((up, down), at: date)
            history = ring.points.map { ($0.date, $0.value.up, $0.value.down) }
            return
        }
        var points = interfaceRings[interface] ?? HistoryRing()
        points.append((up, down), at: date)
        interfaceRings[interface] = points
        interfaceHistory[interface] = points.points.map { ($0.date, $0.value.up, $0.value.down) }
    }

    /// 曲线数据：60s 视图返回原始点，5m 视图返回 5s 桶均值降采样（上下行各自聚合，桶边界一致）；interface 非 nil 取该接口。
    public func series(window: TimeInterval, interface: String? = nil) -> [(date: Date, up: Double, down: Double)] {
        let points = interface.map { interfaceRings[$0] ?? HistoryRing() } ?? ring
        let ups = points.series(window: window) { $0.up }
        let downs = points.series(window: window) { $0.down }
        return ups.indices.map { (date: ups[$0].0, up: ups[$0].1, down: downs[$0].1) }
    }

    /// 堆积柱数据：窗口内每网卡的上行 / 下行序列；指定接口只取该接口，汇总条目取全部有历史的接口（名字排序保证颜色稳定）。
    public func stackedSeries(window: TimeInterval, selected: String?)
        -> [(name: String, up: [(Date, Double)], down: [(Date, Double)])] {
        let cutoff = Date().addingTimeInterval(-window)
        let names = selected.map { [$0] } ?? interfaceRings.keys.sorted()
        return names.compactMap { name in
            let points = (interfaceRings[name] ?? HistoryRing()).points.filter { $0.date >= cutoff }
            guard !points.isEmpty else { return nil }
            return (name, points.map { ($0.date, $0.value.up) }, points.map { ($0.date, $0.value.down) })
        }
    }
}

extension NetStore: BlockReadingProviding {
    public func blockReading(_ block: DisplayBlock, thresholds: LevelThresholds) -> MetricReading? {
        guard [.netDown, .netUp, .netBoth].contains(block.metric), let rate = sample else { return nil }
        return .netRate(block.metric, down: rate.downBytesPerSecond, up: rate.upBytesPerSecond,
                        downSeries: Array(ring.series(window: 60) { $0.down }.map(\.1).suffix(MenuBarRender.sparkPointCount)),
                        upSeries: Array(ring.series(window: 60) { $0.up }.map(\.1).suffix(MenuBarRender.sparkPointCount)),
                        thresholds: thresholds)
    }
}
