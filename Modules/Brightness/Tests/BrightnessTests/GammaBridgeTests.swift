import XCTest
@testable import Brightness

final class GammaBridgeTests: XCTestCase {
    // 隔离环境无真实显示器句柄：非法 displayID 读默认表必须失败返回 false，而不是崩溃或误报成功
    func testApplyOnInvalidDisplayFailsAndResetIsSafe() {
        XCTAssertFalse(GammaBridge.apply(displayID: UInt32.max, factor: 0.5))
        XCTAssertFalse(GammaBridge.apply(displayID: UInt32.max, factor: .nan))
        GammaBridge.reset()
        // reset 后缓存已清，再次失败路径同样安全
        XCTAssertFalse(GammaBridge.apply(displayID: UInt32.max, factor: 1))
    }
}
