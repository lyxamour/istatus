import XCTest
@testable import Brightness

/// 本机只读：验证发现流程能列出全部可调显示器（不写任何状态）。
final class DiscoveryIntegrationTests: XCTestCase {
    func testEndpointDiscoveryRuns() {
        let endpoints = BrightnessDiscovery.endpoints()
        print("[brightness-integration] 可调显示器: \(endpoints.count) 台 " +
            endpoints.map { "[\($0.display.name) route=\($0.display.route) maxNits=\(Int($0.display.maxNits))]" }
                .joined(separator: " "))
    }
}
