import Darwin
import Foundation
import IstatusCore

/// 非特权 ICMP echo：SOCK_DGRAM + IPPROTO_ICMP datagram socket（无需 root）。
/// 系统不允许非特权 ICMP 时 socket 创建/收发报错，映射为 .error（面板「失败＋原因」）。
public enum ICMPPinger {
    public static func ping(host: String, timeout: TimeInterval) -> ProbeOutcome {
        var dest = sockaddr_in()
        guard resolve(host, into: &dest) else { return .error(reason: "无法解析地址") }
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        guard fd >= 0 else {
            return .error(reason: "socket 创建失败（errno \(errno)，系统可能不允许非特权 ICMP）")
        }
        defer { close(fd) }

        // 收发都限超时：recvfrom 超时返回 EAGAIN → 超时档，不永久阻塞探测队列
        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        let identifier = UInt16.random(in: 1...UInt16.max)
        let sequence: UInt16 = 1
        let packet = echoRequest(identifier: identifier, sequence: sequence)
        let start = DispatchTime.now()

        let sent = packet.withUnsafeBufferPointer { buf -> Int in
            withUnsafePointer(to: &dest) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    sendto(fd, buf.baseAddress, buf.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent == packet.count else { return .error(reason: "发送失败（errno \(errno)）") }

        var buffer = [UInt8](repeating: 0, count: 1500)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            var from = sockaddr()
            var fromLen = socklen_t(MemoryLayout<sockaddr>.size)
            let n = recvfrom(fd, &buffer, buffer.count, 0, &from, &fromLen)
            if n <= 0 {
                return errno == EAGAIN || errno == EWOULDBLOCK
                    ? .timedOut
                    : .error(reason: "接收失败（errno \(errno)）")
            }
            // datagram ICMP socket 收到的报文不带 IP 头；若带（首半字节 = 4）跳过 20 字节 IPv4 头
            var offset = 0
            if buffer[0] >> 4 == 4 { offset = 20 }
            guard n >= offset + 8 else { continue }
            let type = buffer[offset]
            let bodyID = UInt16(buffer[offset + 4]) << 8 | UInt16(buffer[offset + 5])
            let bodySeq = UInt16(buffer[offset + 6]) << 8 | UInt16(buffer[offset + 7])
            if type == 0, bodyID == identifier, bodySeq == sequence {
                let ms = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6
                return .reply(latencyMs: ms)
            }
            if type == 3 { return .error(reason: "目标不可达") }
            // 其余报文（他人 id / 非 echo 回复）忽略，继续收直到超时
        }
        return .timedOut
    }

    static func resolve(_ host: String, into addr: inout sockaddr_in) -> Bool {
        // 数值地址快路径：不经 DNS（getaddrinfo 对字面 IP 也可能查解析器）
        if let ip = host.withCString({ cstr -> in_addr? in
            var v = in_addr()
            return inet_pton(AF_INET, cstr, &v) == 1 ? v : nil
        }) {
            addr = sockaddr_in(sin_len: UInt8(MemoryLayout<sockaddr_in>.size), sin_family: sa_family_t(AF_INET), sin_port: 0, sin_addr: ip, sin_zero: (0, 0, 0, 0, 0, 0, 0, 0))
            return true
        }
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        // ai_protocol 留 0：Darwin 27 对 IPPROTO_ICMP hints 直接回 EAI_BADHINTS，域名全解析失败
        hints.ai_protocol = 0
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0, let list else { return false }
        defer { freeaddrinfo(list) }
        var cursor: UnsafeMutablePointer<addrinfo>? = list
        while let node = cursor {
            if node.pointee.ai_family == AF_INET, let sa = node.pointee.ai_addr {
                sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { addr = $0.pointee }
                return true
            }
            cursor = node.pointee.ai_next
        }
        return false
    }

    static func echoRequest(identifier: UInt16, sequence: UInt16) -> [UInt8] {
        var packet: [UInt8] = [8, 0, 0, 0] // echo request；校验和后填
        packet.append(contentsOf: withUnsafeBytes(of: identifier.bigEndian, Array.init))
        packet.append(contentsOf: withUnsafeBytes(of: sequence.bigEndian, Array.init))
        packet.append(contentsOf: [0x69, 0x73, 0x74, 0x75, 0x73, 0x00, 0x00, 0x00]) // payload "istus\0"
        let sum = checksum(packet)
        packet.replaceSubrange(2..<4, with: withUnsafeBytes(of: sum.bigEndian, Array.init))
        return packet
    }

    /// RFC 1071 互联网校验和（大端 16 位字求和取反码）。
    static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var sum = 0
        var i = 0
        while i + 1 < bytes.count {
            sum += Int(bytes[i]) << 8 | Int(bytes[i + 1])
            i += 2
        }
        if i < bytes.count { sum += Int(bytes[i]) << 8 }
        while sum > 0xffff { sum = (sum & 0xffff) + (sum >> 16) }
        return UInt16(~sum & 0xffff)
    }
}
