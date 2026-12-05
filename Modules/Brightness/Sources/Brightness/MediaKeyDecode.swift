import Foundation

/// 亮度键事件解码规则（纯函数，包测覆盖）：判断一次按键是不是亮度键、方向、按下/松开、细步粗步。
/// App 侧只做 CGEvent/NSEvent 取字段，规则集中在这里。
/// 常量为 SDK 头文件的字面值（包不 import IOKit/AppKit）：
/// IOLLEvent.h `NX_SUBTYPE_AUX_CONTROL_BUTTONS 8`、`NX_KEYDOWN 10`、`NX_KEYUP 11`、
/// `NX_SHIFTMASK 0x00020000` + `NX_DEVICELSHIFTKEYMASK 0x00000002`、`NX_ALTERNATEMASK 0x00080020`、
/// `NX_CONTROLMASK 0x00040000`、`NX_COMMANDMASK 0x00100000`；
/// ev_keymap.h `NX_KEYTYPE_BRIGHTNESS_UP 2`、`NX_KEYTYPE_BRIGHTNESS_DOWN 3`。
public enum BrightnessKeyDecode {
    /// 解码一次按键；非亮度键、状态字节非法或修饰键组合不支持时返回 nil。
    /// - Parameters:
    ///   - isMediaEvent: 事件是否 NX_SYSDEFINED 辅助控制事件（否则按虚拟键路径走 `virtualKeycode`）
    ///   - mediaSubtype / mediaKeyCode / mediaState: NSEvent 的 subtype、`data1 >> 16 & 0xFFFF`、`data1 >> 8 & 0xFF`
    ///   - virtualKeycode: 虚拟键路径的 `keyboardEventKeycode`；虚拟键 144 = 加、145 = 减
    ///   - keyUp: 虚拟键路径是否 keyUp
    ///   - modifierFlags: `CGEvent.flags.rawValue`（NSEvent.modifierFlags.rawValue 同值）
    public static func decode(isMediaEvent: Bool, mediaSubtype: Int, mediaKeyCode: Int, mediaState: Int,
                              virtualKeycode: Int, keyUp: Bool, modifierFlags: UInt) -> MediaKeyEvent? {
        let direction: Double
        let pressed: Bool
        if isMediaEvent {
            guard mediaSubtype == 8 else { return nil }
            switch mediaKeyCode {
            case 2: direction = 1
            case 3: direction = -1
            default: return nil
            }
            guard mediaState == 10 || mediaState == 11 else { return nil }
            pressed = mediaState == 10
        } else {
            switch virtualKeycode {
            case 144: direction = 1
            case 145: direction = -1
            default: return nil
            }
            pressed = !keyUp
        }

        let shift = UInt(0x0002_0002), option = UInt(0x0008_0020)
        let control = UInt(0x0004_0004), command = UInt(0x0010_0008)
        let modifiers = modifierFlags & (shift | option | control | command)
        let fine = modifiers == shift | option
        guard modifiers == 0 || fine else { return nil }
        return MediaKeyEvent(direction: direction, pressed: pressed, fine: fine)
    }
}

/// 解码后的亮度键：方向、按下/松开、细步（Shift/Option）。
public struct MediaKeyEvent: Equatable, Sendable {
    public var direction: Double // +1 加 / -1 减
    public var pressed: Bool
    public var fine: Bool

    /// 步长：细步 64 分之一、粗步 16 分之一满量程。
    public var stepLength: Double { fine ? 64 : 16 }

    public init(direction: Double, pressed: Bool, fine: Bool) {
        self.direction = direction
        self.pressed = pressed
        self.fine = fine
    }
}
