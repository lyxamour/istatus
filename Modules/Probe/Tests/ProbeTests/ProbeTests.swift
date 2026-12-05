import XCTest
import IstatusCore
@testable import Probe

final class ProbeTests: XCTestCase {
    // 默认目标工厂：icmp 119.29.29.29 / 30 秒 / 超时 5 秒；每次调用独立实例（各自 id）
    func testDefaultTargetFactory() {
        let target = ProbeTarget.defaultTarget()
        XCTAssertEqual(target.host, "119.29.29.29")
        XCTAssertEqual(target.proto, .icmp)
        XCTAssertEqual(target.intervalSeconds, 30)
        XCTAssertEqual(target.timeoutSeconds, 5)
        XCTAssertNil(target.port)
        XCTAssertNotEqual(ProbeTarget.defaultTarget().id, target.id)
    }

    // R6：目标配置序列化往返
    func testTargetCodableRoundTrip() throws {
        let target = ProbeTarget(host: "119.29.29.29", intervalSeconds: 30, timeoutSeconds: 5)
        let data = try JSONEncoder().encode([target])
        XCTAssertEqual(try JSONDecoder().decode([ProbeTarget].self, from: data), [target])
    }

    // R6：结果 → 状态映射（回复=正常 / 无响应=超时 / 错误=失败带原因）
    func testOutcomeClassification() {
        XCTAssertEqual(probeStatus(.reply(latencyMs: 12)), .normal(latencyMs: 12))
        XCTAssertEqual(probeStatus(.timedOut), .timeout)
        XCTAssertEqual(probeStatus(.error(reason: "目标不可达")), .failure(reason: "目标不可达"))
    }

    // R6：icmp 127.0.0.1 回环集成
    func testLoopbackICMPReplies() {
        let outcome = ICMPPinger.ping(host: "127.0.0.1", timeout: 2)
        guard case .reply(let ms) = outcome else {
            return XCTFail("期望回环回复，实际 \(outcome)")
        }
        XCTAssertGreaterThanOrEqual(ms, 0)
        XCTAssertLessThan(ms, 2000)
    }

    // 无法解析的地址 → 失败带原因（非超时）
    func testUnresolvableHostFails() {
        let outcome = ICMPPinger.ping(host: "no-such-host.invalid", timeout: 1)
        guard case .error(let reason) = outcome else {
            return XCTFail("期望解析失败，实际 \(outcome)")
        }
        XCTAssertFalse(reason.isEmpty)
    }

    // 校验和：整包（含校验和字段）按 RFC 1071 再算应得 0
    func testChecksumRoundTrip() {
        let packet = ICMPPinger.echoRequest(identifier: 0x1234, sequence: 1)
        XCTAssertEqual(ICMPPinger.checksum(packet), 0)
    }
}
