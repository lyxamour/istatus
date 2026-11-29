import Darwin
import XCTest
import IstatusCore
@testable import Probe

// 票二：tcp / udp / ssh / http 结果 → 状态映射（注入传输替身）＋本机 socket / 本地 server 集成测试。

final class TransportProbeTests: XCTestCase {
    // ---- R1/R2/R3 单元测试：注入传输替身，覆盖每种协议各结果档 ----

    // tcp：连接建立即成功并记录耗时
    func testTCPClassification() {
        XCTAssertEqual(TCPProbe.probe(host: "x", port: 443, timeout: 1, connector: { _, _, _ in
            .connected(latencyMs: 12.5, banner: nil)
        }), .reply(latencyMs: 12.5))
        XCTAssertEqual(TCPProbe.probe(host: "x", port: 443, timeout: 1, connector: { _, _, _ in .refused }),
                       .error(reason: "连接被拒绝"))
        XCTAssertEqual(TCPProbe.probe(host: "x", port: 443, timeout: 1, connector: { _, _, _ in .timedOut }),
                       .timedOut)
        XCTAssertEqual(TCPProbe.probe(host: "x", port: 443, timeout: 1, connector: { _, _, _ in .failed(reason: "无法解析地址") }),
                       .error(reason: "无法解析地址"))
    }

    // ssh：tcp 连端口后读 banner，读到即成功；连接即成功，banner 为 nil 也成功
    func testSSHClassification() {
        XCTAssertEqual(SSHProbe.probe(host: "x", timeout: 1, connector: { _, port, _ in
            XCTAssertEqual(port, 22) // 默认端口 22
            return .connected(latencyMs: 5, banner: "SSH-2.0-OpenSSH\r\n")
        }), .reply(latencyMs: 5))
        XCTAssertEqual(SSHProbe.probe(host: "x", port: 2222, timeout: 1, connector: { _, port, _ in
            XCTAssertEqual(port, 2222)
            return .connected(latencyMs: 5, banner: nil)
        }), .reply(latencyMs: 5))
        XCTAssertEqual(SSHProbe.probe(host: "x", timeout: 1, connector: { _, _, _ in .refused }),
                       .error(reason: "连接被拒绝"))
    }

    // udp：回复=成功 / 端口不可达=失败·端口未开 / 无响应=超时
    func testUDPClassification() {
        XCTAssertEqual(UDPProbe.probe(host: "x", port: 53, timeout: 1, sender: { _, _, _ in .replied(latencyMs: 3) }),
                       .reply(latencyMs: 3))
        XCTAssertEqual(UDPProbe.probe(host: "x", port: 53, timeout: 1, sender: { _, _, _ in .portUnreachable }),
                       .error(reason: "端口未开"))
        XCTAssertEqual(UDPProbe.probe(host: "x", port: 53, timeout: 1, sender: { _, _, _ in .timedOut }),
                       .timedOut)
    }

    // http：2xx/3xx 成功，其他状态码失败；HEAD/GET 传递到传输层
    func testHTTPClassification() {
        for code in [200, 204, 301, 302, 399] {
            XCTAssertEqual(HTTPProbe.probe(url: "http://127.0.0.1:1/", timeout: 1, requester: { _, _, _ in
                .status(code, latencyMs: 8)
            }), .reply(latencyMs: 8), "code \(code)")
        }
        for code in [404, 500] {
            XCTAssertEqual(HTTPProbe.probe(url: "http://127.0.0.1:1/", timeout: 1, requester: { _, _, _ in
                .status(code, latencyMs: 8)
            }), .error(reason: "HTTP \(code)"), "code \(code)")
        }
        XCTAssertEqual(HTTPProbe.probe(url: "http://127.0.0.1:1/", timeout: 1, requester: { _, _, _ in .timedOut }),
                       .timedOut)
        var requestedGet = false
        _ = HTTPProbe.probe(url: "u", useGet: true, timeout: 1, requester: { _, useGet, _ in
            requestedGet = useGet
            return .timedOut
        })
        XCTAssertTrue(requestedGet)
    }

    // ProbeEngine 按协议路由（http 缺 URL / 缺端口的错误路径）
    func testEngineRouting() {
        XCTAssertEqual(ProbeEngine.run(target: ProbeTarget(host: "x", proto: .tcp)),
                       TCPProbe.probe(host: "x", port: 80, timeout: 5))
        XCTAssertEqual(ProbeEngine.run(target: ProbeTarget(host: "x", proto: .http, url: nil, timeoutSeconds: 1)),
                       .error(reason: "未配置 URL"))
    }

    // 旧版 JSON（票一，无协议字段）解码回 icmp 默认值，不丢已存目标
    func testLegacyTargetJSONDecodes() throws {
        let legacy = #"{"id":"\#(UUID().uuidString)","host":"119.29.29.29","intervalSeconds":30,"timeoutSeconds":5}"#
        let target = try JSONDecoder().decode(ProbeTarget.self, from: Data(legacy.utf8))
        XCTAssertEqual(target.proto, .icmp)
        XCTAssertNil(target.port)
        XCTAssertEqual(target.effectivePort, nil)
    }

    // displayAddress：tcp/udp/ssh 显示 host:port（默认端口也显示），http 显示 URL
    func testDisplayAddress() {
        XCTAssertEqual(ProbeTarget(host: "h", proto: .ssh).displayAddress, "h:22")
        XCTAssertEqual(ProbeTarget(host: "h", proto: .tcp, port: 8443).displayAddress, "h:8443")
        XCTAssertEqual(ProbeTarget(host: "h", proto: .http, url: "http://a/b").displayAddress, "http://a/b")
        XCTAssertEqual(ProbeTarget(host: "h").displayAddress, "h")
    }

    // 回归（误报修复）：getaddrinfo hints 曾带 IPPROTO_ICMP 被 Darwin 27 拒（EAI_BADHINTS），
    // 域名目标全报「无法解析地址」；现在域名也要能解析（localhost 走 /etc/hosts，不依赖外网）
    func testResolveHostname() {
        var addr = sockaddr_in()
        XCTAssertTrue(ICMPPinger.resolve("localhost", into: &addr))
        XCTAssertTrue(ICMPPinger.resolve("127.0.0.1", into: &addr))
        XCTAssertFalse(ICMPPinger.resolve("nonexistent.invalid", into: &addr))
    }

    // 回归（误报修复）：域名 host 的 tcp 探测走到真实 connect（此前域名解析失败即红）
    func testTCPIntegrationHostname() throws {
        let listener = try makeListener()
        defer { close(listener.fd) }
        serveOnce(listener.fd) { _ in }
        let outcome = TCPProbe.probe(host: "localhost", port: listener.port, timeout: 3)
        guard case .reply = outcome else { return XCTFail("期望 localhost tcp 成功，实际 \(outcome)") }
    }

    // ---- 集成测试：本机监听 socket / 本地 HTTP server ----

    /// 127.0.0.1 上的监听 socket，返回端口；accept 后回调由测试自行处理。
    private func makeListener() throws -> (port: UInt16, fd: Int32) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        precondition(fd >= 0)
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in(sin_len: UInt8(MemoryLayout<sockaddr_in>.size), sin_family: sa_family_t(AF_INET),
                               sin_port: 0, sin_addr: in_addr(s_addr: INADDR_ANY), sin_zero: (0, 0, 0, 0, 0, 0, 0, 0))
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        precondition(bindResult == 0)
        precondition(listen(fd, 1) == 0)
        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        precondition(getsockname(fd, withUnsafeMutablePointer(to: &bound) {
            UnsafeMutableRawPointer($0).assumingMemoryBound(to: sockaddr.self)
        }, &len) == 0)
        return (UInt16(bigEndian: bound.sin_port), fd)
    }

    /// 后台线程 accept 一次并跑 handler。
    private func serveOnce(_ fd: Int32, _ handler: @escaping (Int32) -> Void) {
        DispatchQueue.global().async {
            var clientAddr = sockaddr()
            var clientLen = socklen_t(MemoryLayout<sockaddr>.size)
            let client = accept(fd, &clientAddr, &clientLen)
            guard client >= 0 else { return }
            handler(client)
            close(client)
        }
    }

    // tcp 集成：本机监听端口，连接成功记录耗时
    func testTCPIntegrationConnects() throws {
        let listener = try makeListener()
        defer { close(listener.fd) }
        serveOnce(listener.fd) { _ in } // accept 即算连上
        let outcome = TCPProbe.probe(host: "127.0.0.1", port: listener.port, timeout: 3)
        guard case .reply(let ms) = outcome else { return XCTFail("期望连接成功，实际 \(outcome)") }
        XCTAssertLessThan(ms, 3000)
    }

    // tcp 集成：对无监听端口 connect 被拒
    func testTCPIntegrationRefused() throws {
        let listener = try makeListener()
        let port = listener.port
        close(listener.fd) // 关闭后该端口无监听 → ECONNREFUSED
        let outcome = TCPProbe.probe(host: "127.0.0.1", port: port, timeout: 3)
        XCTAssertEqual(outcome, .error(reason: "连接被拒绝"))
    }

    // ssh 集成：服务端监听并发送 banner，连接建立即成功
    func testSSHIntegrationConnects() throws {
        let listener = try makeListener()
        defer { close(listener.fd) }
        serveOnce(listener.fd) { client in
            _ = send(client, Array("SSH-2.0-TestBanner\r\n".utf8), 19, 0)
        }
        let outcome = SSHProbe.probe(host: "127.0.0.1", port: listener.port, timeout: 3)
        guard case .reply = outcome else { return XCTFail("期望 ssh 成功，实际 \(outcome)") }
    }

    // udp 集成：本机 UDP 回声服务，收到回复=成功
    func testUDPIntegrationReplies() throws {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        precondition(fd >= 0)
        defer { close(fd) }
        var addr = sockaddr_in(sin_len: UInt8(MemoryLayout<sockaddr_in>.size), sin_family: sa_family_t(AF_INET),
                               sin_port: 0, sin_addr: in_addr(s_addr: INADDR_ANY), sin_zero: (0, 0, 0, 0, 0, 0, 0, 0))
        precondition(withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        } == 0)
        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        precondition(getsockname(fd, withUnsafeMutablePointer(to: &bound) {
            UnsafeMutableRawPointer($0).assumingMemoryBound(to: sockaddr.self)
        }, &len) == 0)
        let port = UInt16(bigEndian: bound.sin_port)

        DispatchQueue.global().async {
            var buffer = [UInt8](repeating: 0, count: 1500)
            var from = sockaddr()
            var fromLen = socklen_t(MemoryLayout<sockaddr>.size)
            let n = recvfrom(fd, &buffer, buffer.count, 0, &from, &fromLen)
            guard n > 0 else { return }
            _ = sendto(fd, &buffer, n, 0, &from, fromLen) // 回声
        }
        let outcome = UDPProbe.probe(host: "127.0.0.1", port: port, timeout: 3)
        guard case .reply = outcome else { return XCTFail("期望 udp 回复，实际 \(outcome)") }
    }

    // udp 集成：无监听端口收到 ICMP 端口不可达 → 失败·端口未开
    func testUDPIntegrationPortUnreachable() throws {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        precondition(fd >= 0)
        var addr = sockaddr_in(sin_len: UInt8(MemoryLayout<sockaddr_in>.size), sin_family: sa_family_t(AF_INET),
                               sin_port: 0, sin_addr: in_addr(s_addr: INADDR_ANY), sin_zero: (0, 0, 0, 0, 0, 0, 0, 0))
        precondition(withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        } == 0)
        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        precondition(getsockname(fd, withUnsafeMutablePointer(to: &bound) {
            UnsafeMutableRawPointer($0).assumingMemoryBound(to: sockaddr.self)
        }, &len) == 0)
        let port = UInt16(bigEndian: bound.sin_port)
        close(fd) // 关闭后该 UDP 端口无监听

        let outcome = UDPProbe.probe(host: "127.0.0.1", port: port, timeout: 3)
        XCTAssertEqual(outcome, .error(reason: "端口未开"))
    }

    // http 集成：本地 server 对 HEAD 回 200 → 成功；对 GET 路径也收到请求
    func testHTTPIntegrationLocalServer() throws {
        let listener = try makeListener()
        defer { close(listener.fd) }
        var sawMethod = ""
        let methodLock = NSLock()
        serveOnce(listener.fd) { client in
            var buffer = [UInt8](repeating: 0, count: 4096)
            let n = recv(client, &buffer, buffer.count, 0)
            guard n > 0 else { return }
            let requestText = String(decoding: buffer[0..<n], as: UTF8.self)
            let method = requestText.split(separator: " ").first.map(String.init) ?? ""
            methodLock.lock()
            sawMethod = method
            methodLock.unlock()
            let body = "ok"
            let response = "HTTP/1.1 200 OK\r\nContent-Length: \(body.count)\r\n\r\n\(body)"
            _ = send(client, Array(response.utf8), response.utf8.count, 0)
        }
        let outcome = HTTPProbe.probe(url: "http://127.0.0.1:\(listener.port)/probe", useGet: false, timeout: 3)
        guard case .reply(let ms) = outcome else { return XCTFail("期望 http 200 成功，实际 \(outcome)") }
        XCTAssertLessThan(ms, 3000)
        methodLock.lock()
        XCTAssertEqual(sawMethod, "HEAD") // 默认 HEAD
        methodLock.unlock()
    }

    // http 集成：useGet = true 发 GET
    func testHTTPIntegrationUsesGET() throws {
        let listener = try makeListener()
        defer { close(listener.fd) }
        var sawMethod = ""
        let methodLock = NSLock()
        serveOnce(listener.fd) { client in
            var buffer = [UInt8](repeating: 0, count: 4096)
            let n = recv(client, &buffer, buffer.count, 0)
            guard n > 0 else { return }
            methodLock.lock()
            sawMethod = String(decoding: buffer[0..<n], as: UTF8.self).split(separator: " ").first.map(String.init) ?? ""
            methodLock.unlock()
            let response = "HTTP/1.1 301 Moved Permanently\r\nContent-Length: 0\r\n\r\n"
            _ = send(client, Array(response.utf8), response.utf8.count, 0)
        }
        let outcome = HTTPProbe.probe(url: "http://127.0.0.1:\(listener.port)/", useGet: true, timeout: 3)
        guard case .reply = outcome else { return XCTFail("期望 3xx 成功，实际 \(outcome)") }
        methodLock.lock()
        XCTAssertEqual(sawMethod, "GET")
        methodLock.unlock()
    }
}
