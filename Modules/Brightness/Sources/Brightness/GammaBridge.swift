import CoreGraphics
import Foundation

/// 软件调光（gamma 传递表）：DDC 最低档仍有背光时，把整屏传递表乘系数压暗到近黑。
/// 公开 API（SDK 27.2 CGDirectDisplay.h:279/291）；HDR 内容的映射范围未验证（调研档 §6）。
/// 只在首次压暗时保存默认表；factor 1 仅在「本进程压暗过」时写回，避免无谓覆盖 Night Shift。
public enum GammaBridge {
    private static let lock = NSLock()
    // CGGammaValue 是 Float（64 位 macOS 上 CGFloat 是 Double），表缓冲按平台类型存放。
    private static var savedDefaults: [UInt32: (red: [CGGammaValue], green: [CGGammaValue], blue: [CGGammaValue])] = [:]

    /// 按系数压暗整屏：1 = 恢复默认表，0 = 全黑画面。
    public static func apply(displayID: UInt32, factor: Double) -> Bool {
        let clamped = min(max(factor.isFinite ? factor : 1, 0), 1)
        lock.lock()
        defer { lock.unlock() }
        let display = CGDirectDisplayID(displayID)
        if savedDefaults[displayID] == nil {
            guard let table = readDefaultTable(display) else { return false }
            savedDefaults[displayID] = table
        }
        guard let table = savedDefaults[displayID] else { return false }
        if clamped == 1 {
            return write(display, table)
        }
        let factor = CGGammaValue(clamped)
        return write(display, (
            table.red.map { min($0 * factor, 1) },
            table.green.map { min($0 * factor, 1) },
            table.blue.map { min($0 * factor, 1) }
        ))
    }

    /// 应用退出时清掉保存的默认表，显示器重连后重新采集（Night Shift 可能已改表）。
    public static func reset() {
        lock.lock()
        defer { lock.unlock() }
        savedDefaults.removeAll()
    }

    private static func readDefaultTable(_ display: CGDirectDisplayID) -> (red: [CGGammaValue], green: [CGGammaValue], blue: [CGGammaValue])? {
        // 实测 macOS 27：capacity 0 + nil 指针的「先问表长」查询返回失败；本机表长 1024，按上限直取。
        let capacity: UInt32 = 1024
        var red = [CGGammaValue](repeating: 0, count: Int(capacity))
        var green = [CGGammaValue](repeating: 0, count: Int(capacity))
        var blue = [CGGammaValue](repeating: 0, count: Int(capacity))
        var count = capacity
        guard CGGetDisplayTransferByTable(display, capacity, &red, &green, &blue, &count) == .success, count > 0 else { return nil }
        return (Array(red[..<Int(count)]), Array(green[..<Int(count)]), Array(blue[..<Int(count)]))
    }

    private static func write(_ display: CGDirectDisplayID, _ table: (red: [CGGammaValue], green: [CGGammaValue], blue: [CGGammaValue])) -> Bool {
        CGSetDisplayTransferByTable(display, UInt32(table.red.count), table.red, table.green, table.blue) == .success
    }
}
