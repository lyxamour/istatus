import XCTest
@testable import Brightness

final class MediaKeyDecodeTests: XCTestCase {
    // SDK 头文件字面值（IOLLEvent.h / ev_keymap.h）
    private let shift = UInt(0x0002_0002)
    private let option = UInt(0x0008_0020)
    private let control = UInt(0x0004_0004)

    private func media(keyCode: Int, state: Int, subtype: Int = 8, flags: UInt = 0) -> MediaKeyEvent? {
        BrightnessKeyDecode.decode(isMediaEvent: true, mediaSubtype: subtype, mediaKeyCode: keyCode, mediaState: state,
                                   virtualKeycode: -1, keyUp: false, modifierFlags: flags)
    }

    private func virtual(keycode: Int, keyUp: Bool, flags: UInt = 0) -> MediaKeyEvent? {
        BrightnessKeyDecode.decode(isMediaEvent: false, mediaSubtype: -1, mediaKeyCode: -1, mediaState: -1,
                                   virtualKeycode: keycode, keyUp: keyUp, modifierFlags: flags)
    }

    func testMediaBrightnessKeys() {
        XCTAssertEqual(media(keyCode: 2, state: 10), MediaKeyEvent(direction: 1, pressed: true, fine: false))
        XCTAssertEqual(media(keyCode: 3, state: 11), MediaKeyEvent(direction: -1, pressed: false, fine: false))
    }

    func testMediaNonBrightnessOrInvalid() {
        XCTAssertNil(media(keyCode: 0, state: 10))        // 音量键等非亮度键码
        XCTAssertNil(media(keyCode: 2, state: 99))        // 状态字节非法
        XCTAssertNil(media(keyCode: 2, state: 10, subtype: 0)) // 非 AUX_CONTROL 子类型
    }

    func testVirtualBrightnessKeys() {
        XCTAssertEqual(virtual(keycode: 144, keyUp: false), MediaKeyEvent(direction: 1, pressed: true, fine: false))
        XCTAssertEqual(virtual(keycode: 145, keyUp: true), MediaKeyEvent(direction: -1, pressed: false, fine: false))
        XCTAssertNil(virtual(keycode: 36, keyUp: false))  // 回车等非亮度虚拟键
    }

    func testModifierGatingAndFineStep() {
        XCTAssertEqual(media(keyCode: 2, state: 10, flags: shift | option)?.fine, true)      // Shift+Option = 细步
        XCTAssertNil(media(keyCode: 2, state: 10, flags: shift))                             // 仅 Shift 不支持
        XCTAssertNil(media(keyCode: 2, state: 10, flags: control))                           // Control 不支持
        XCTAssertNil(media(keyCode: 2, state: 10, flags: shift | control))                   // 混合不支持
        let fine = media(keyCode: 3, state: 10, flags: shift | option)
        XCTAssertEqual(fine?.stepLength, 64)
        XCTAssertEqual(media(keyCode: 3, state: 10)?.stepLength, 16)
    }
}
