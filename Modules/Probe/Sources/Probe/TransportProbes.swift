import Darwin
import Foundation
import IstatusCore

// tcp / udp / ssh / http 探测：状态分类（XxxOutcome）是纯逻辑，真实传输走默认 seam 参数，
// 测试注入替身即可覆盖每种协议的结果 → 状态映射（issue #29）。

/// tcp/ssh 连接结果；banner 为 ssh 可选读到的服务端横幅（读不到不影响连接成功）。
public enum TCPResult: Equatable {
    case connected(latencyMs: Double, banner: String?)
    case refused
    case timedOut
    case failed(reason: String)
}

public enum UDPResult: Equatable {
    case replied(latencyMs: Double)
    case portUnreachable
    case timedOut
    case failed(reason: String)
}

public enum HTTPResult: Equatable {
    case status(Int, latencyMs: Double)
    case timedOut
    case failed(reason: String)
}

// ---- 分类：结果 → ProbeOutcome ----

public func tcpOutcome(_ result: TCPResult) -> ProbeOutcome {
    switch result {
    case .connected(let ms, _): return .reply(latencyMs: ms)
    case .refused: return .error(reason: "连接被拒绝")
    case .timedOut: return .timedOut
    case .failed(let reason): return .error(reason: reason)
    }
}

public func udpOutcome(_ result: UDPResult) -> ProbeOutcome {
    switch result {
    case .replied(let ms): return .reply(latencyMs: ms)
    case .portUnreachable: return .error(reason: "端口未开")
    case .timedOut: return .timedOut
    case .failed(let reason): return .error(reason: reason)
    }
}

public func httpOutcome(_ result: HTTPResult) -> ProbeOutcome {
    switch result {
    case .status(let code, let ms):
        return (200..<400).contains(code) ? .reply(latencyMs: ms) : .error(reason: "HTTP \(code)")
    case .timedOut: return .timedOut
    case .failed(let reason): return .error(reason: reason)
    }
}

// ---- 探测入口（connector/sender/requester 为传输 seam）----

public enum TCPProbe {
    /// 连接建立即成功并记录耗时。
    public static func probe(host: String, port: UInt16, timeout: TimeInterval,
                             connector: (String, UInt16, TimeInterval) -> TCPResult = SocketProbes.tcpConnect) -> ProbeOutcome {
        tcpOutcome(connector(host, port, timeout))
    }
}

public enum SSHProbe {
    /// tcp 连端口（默认 22）后可选读 banner，读到即成功；连接成功即成功，banner 读不到不判失败。
    public static func probe(host: String, port: UInt16 = 22, timeout: TimeInterval,
                             connector: (String, UInt16, TimeInterval) -> TCPResult = SocketProbes.tcpConnect) -> ProbeOutcome {
        tcpOutcome(connector(host, port, timeout))
    }
}

public enum UDPProbe {
    /// 收到回复=成功；端口不可达=失败·端口未开；无响应=超时。
    public static func probe(host: String, port: UInt16, timeout: TimeInterval,
                             sender: (String, UInt16, TimeInterval) -> UDPResult = SocketProbes.udpDatagram) -> ProbeOutcome {
        udpOutcome(sender(host, port, timeout))
    }
}

public enum HTTPProbe {
    /// URLSession 请求，2xx/3xx 算成功；优先 HEAD，useGet 可配置改 GET。
    public static func probe(url: String, useGet: Bool = false, timeout: TimeInterval,
                             requester: (String, Bool, TimeInterval) -> HTTPResult = URLProbes.request) -> ProbeOutcome {
        httpOutcome(requester(url, useGet, timeout))
    }
}

/// 按目标协议路由（ProbeStore 每目标后台队列调用）。
public enum ProbeEngine {
    public static func run(target: ProbeTarget) -> ProbeOutcome {
        guard target.timeoutSeconds > 0 else { return .error(reason: "超时必须大于零") }
        if let port = target.effectivePort, !(1...65535).contains(port) {
            return .error(reason: "端口无效")
        }
        let timeout = TimeInterval(target.timeoutSeconds)
        switch target.proto {
        case .icmp:
            return ICMPPinger.ping(host: target.host, timeout: timeout)
        case .tcp:
            guard let port = target.effectivePort else { return .error(reason: "未配置端口") }
            return TCPProbe.probe(host: target.host, port: UInt16(port), timeout: timeout)
        case .udp:
            guard let port = target.effectivePort else { return .error(reason: "未配置端口") }
            return UDPProbe.probe(host: target.host, port: UInt16(port), timeout: timeout)
        case .ssh:
            guard let port = target.effectivePort else { return .error(reason: "未配置端口") }
            return SSHProbe.probe(host: target.host, port: UInt16(port), timeout: timeout)
        case .http:
            guard let url = target.url, !url.isEmpty else { return .error(reason: "未配置 URL") }
            return HTTPProbe.probe(url: url, useGet: target.useGet, timeout: timeout)
        }
    }
}

// ---- 真实传输实现 ----

public enum SocketProbes {
    /// 非阻塞 connect + poll 超时；连接建立后立即返回。
    public static func tcpConnect(host: String, port: UInt16, timeout: TimeInterval) -> TCPResult {
        var addr = sockaddr_in()
        guard ICMPPinger.resolve(host, into: &addr) else { return .failed(reason: "无法解析地址") }
        addr.sin_port = port.bigEndian
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return .failed(reason: "socket 创建失败（errno \(errno)）") }
        defer { close(fd) }

        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        let start = DispatchTime.now()
        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                connect(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if connectResult != 0, errno != EINPROGRESS {
            return errno == ECONNREFUSED ? .refused : .failed(reason: "连接失败（errno \(errno)）")
        }

        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let ready = poll(&pfd, 1, Int32(timeout * 1000))
        guard ready > 0 else { return ready == 0 ? .timedOut : .failed(reason: "poll 失败（errno \(errno)）") }
        var err: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len)
        guard err == 0 else {
            return err == ECONNREFUSED ? .refused : .failed(reason: "连接失败（errno \(err)）")
        }
        let ms = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6

        return .connected(latencyMs: ms, banner: nil)
    }

    /// UDP 数据报：connect 到目标使 ICMP 端口不可达映射为 recv 返回 ECONNREFUSED。
    public static func udpDatagram(host: String, port: UInt16, timeout: TimeInterval) -> UDPResult {
        var addr = sockaddr_in()
        guard ICMPPinger.resolve(host, into: &addr) else { return .failed(reason: "无法解析地址") }
        addr.sin_port = port.bigEndian
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return .failed(reason: "socket 创建失败（errno \(errno)）") }
        defer { close(fd) }

        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var sa = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { $0.pointee }
        }
        guard connect(fd, &sa, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 else {
            return .failed(reason: "连接失败（errno \(errno)）")
        }

        // 载荷用极简 DNS 查询（ID+RD+QDCOUNT=1, QNAME="a" A IN）：DNS 服务器丢弃非协议载荷必超时，
        // 有回复才说明端口真实可达；UDP 默认端口即 53，非 DNS 服务对任意载荷都多半无响应。
        let payload: [UInt8] = [0x00, 0x00, 0x01, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0,
                                0x01, 0x61, 0x00, 0x00, 0x01, 0x00, 0x01]
        let start = DispatchTime.now()
        let sent = payload.withUnsafeBufferPointer { buf in
            send(fd, buf.baseAddress, buf.count, 0)
        }
        guard sent == payload.count else { return .failed(reason: "发送失败（errno \(errno)）") }

        var buffer = [UInt8](repeating: 0, count: 1500)
        let n = recv(fd, &buffer, buffer.count, 0)
        if n >= 0 {
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6
            return .replied(latencyMs: ms)
        }
        if errno == ECONNREFUSED { return .portUnreachable }
        return errno == EAGAIN || errno == EWOULDBLOCK ? .timedOut : .failed(reason: "接收失败（errno \(errno)）")
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public enum URLProbes {
    public static func request(urlString: String, useGet: Bool, timeout: TimeInterval) -> HTTPResult {
        guard let url = URL(string: urlString), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return .failed(reason: "URL 无效") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = useGet ? "GET" : "HEAD"
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let start = DispatchTime.now()
        let semaphore = DispatchSemaphore(value: 0)
        var result: HTTPResult?
        session.dataTask(with: request) { _, response, error in
            defer { semaphore.signal() }
            if let error = error as NSError? {
                result = error.code == NSURLErrorTimedOut
                    ? .timedOut
                    : .failed(reason: error.localizedDescription)
            } else if let http = response as? HTTPURLResponse {
                let ms = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6
                result = .status(http.statusCode, latencyMs: ms)
            } else {
                result = .failed(reason: "非 HTTP 响应")
            }
        }.resume()
        _ = semaphore.wait(timeout: .now() + timeout + 1)
        return result ?? .timedOut
    }
}
