import Darwin
import Foundation
import Combine
import IstatusCore

public enum NetReaderError: Error { case systemCall(Int32) }

public final class NetReader {
    private var previous: (counters: NetCounters, at: TimeInterval)?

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
        let counters = NetAggregator.aggregate(try Self.currentInterfaceCounters())
        let now = Double(DispatchTime.now().uptimeNanoseconds) / 1e9
        defer { previous = (counters, now) }
        guard let previous else { return nil }
        return counters.rate(since: previous.counters, elapsed: now - previous.at)
    }
}

public final class NetStore: ObservableObject {
    @Published public private(set) var sample: NetRate?
    @Published public private(set) var history: [(date: Date, up: Double, down: Double)] = []
    private let reader = NetReader()

    public init() {}

    public func update() {
        do {
            guard let rate = try reader.read() else { return }
            self.sample = rate
            record(up: rate.upBytesPerSecond, down: rate.downBytesPerSecond, at: Date())
        } catch {
            NSLog("Net sampling failed: %@", String(describing: error))
        }
    }

    /// 追加采样点并裁剪到 300s 窗口（测试注入同走此路）。
    public func record(up: Double, down: Double, at date: Date) {
        history.append((date, up, down))
        history.removeAll { date.timeIntervalSince($0.date) > 300 }
    }

    /// 曲线数据：60s 视图返回原始点，5m 视图返回 5s 桶均值降采样（上下行各自聚合，桶边界一致）。
    public func series(window: TimeInterval) -> [(date: Date, up: Double, down: Double)] {
        let ups = CurveSeries.reduce(history.map { ($0.date, $0.up) }, window: window)
        let downs = CurveSeries.reduce(history.map { ($0.date, $0.down) }, window: window)
        return ups.indices.map { (date: ups[$0].0, up: ups[$0].1, down: downs[$0].1) }
    }
}
