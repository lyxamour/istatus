import Darwin
import Foundation
import IOKit

/// 普通外接显示器 DDC/CI 通道（Apple Silicon）。
/// IOAVService 系列为 IOKit 内半私有符号（本机 IOKit.tbd 实测含 Read/WriteI2C），经 dlsym 弱链接。
/// 报文格式、双发节律、校验和种子逐行对齐 MonitorControl Arm64DDC.swift（owner/repo:path，2026-12-04 抓 main）：
/// - 发送地址 0x37，数据子地址 0x51；包头 [0x80|len+1, len]，校验和种子 (0x37<<1)^0x51。
/// - 每条消息发两遍、每遍前隔 10ms（PR #245：部分屏只认第二份）。
/// DDC 读回不可靠：读接口仅供探测/诊断，当前值一律用本地缓存（社区共识做法）。
public enum DDCBridge {
    /// 只在 Apple Silicon 上可用；Intel 走 IOKit i2c 的路径本模块不实现（本机为 arm64）。
    public static var isAvailable: Bool { symbols != nil }

    private struct Symbols {
        let createWithService: @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
        let writeI2C: @convention(c) (CFTypeRef?, UInt32, UInt32, UnsafePointer<UInt8>?, UInt32) -> kern_return_t
        let readI2C: @convention(c) (CFTypeRef?, UInt32, UInt32, UnsafeMutablePointer<UInt8>?, UInt32) -> kern_return_t
    }

    private static let symbols: Symbols? = enumerateSymbols()

    private static func enumerateSymbols() -> Symbols? {
        #if arch(arm64)
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) else { return nil }
        guard
            let create = dlsym(handle, "IOAVServiceCreateWithService"),
            let write = dlsym(handle, "IOAVServiceWriteI2C"),
            let read = dlsym(handle, "IOAVServiceReadI2C")
        else {
            dlclose(handle)
            return nil
        }
        return Symbols(
            createWithService: unsafeBitCast(create, to: (@convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?).self),
            writeI2C: unsafeBitCast(write, to: (@convention(c) (CFTypeRef?, UInt32, UInt32, UnsafePointer<UInt8>?, UInt32) -> kern_return_t).self),
            readI2C: unsafeBitCast(read, to: (@convention(c) (CFTypeRef?, UInt32, UInt32, UnsafeMutablePointer<UInt8>?, UInt32) -> kern_return_t).self)
        )
        #else
        return nil
        #endif
    }

    /// 一台外接屏的 DDC 通道。通道来自 DCPAVServiceProxy（Location == External），
    /// 身份取自同基座帧缓冲节点 AppleCLCD2 的 DisplayAttributes。
    /// 本机 macOS 27 实测：epic 节点不是基座的注册表后代，两者只靠命名前缀对应
    /// （`dispext0:dcpav-service-epic:0` ↔ 基座 `dispext0`，帧缓冲是 `dispext0` 的子节点）。
    public struct Proxy {
        let vendor: UInt32
        let product: UInt32
        let serial: UInt32
        let productName: String
        let maxNits: Double
        let service: CFTypeRef?
    }

    /// 枚举全部外接 DDC 通道。虚拟屏（AirPlay/Sidecar）无此节点，天然排除。
    public static func enumerateProxies() -> [Proxy] {
        guard let symbols else { return [] }
        var result: [Proxy] = []
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        guard root != IO_OBJECT_NULL else { return [] }
        defer { IOObjectRelease(root) }
        var iterator: io_iterator_t = IO_OBJECT_NULL
        guard IORegistryEntryCreateIterator(root, "IOService", IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }
        while true {
            let entry = IOIteratorNext(iterator)
            guard entry != IO_OBJECT_NULL else { break }
            defer { IOObjectRelease(entry) }
            var name = [CChar](repeating: 0, count: MemoryLayout<io_name_t>.size)
            guard IORegistryEntryGetName(entry, &name) == KERN_SUCCESS else { continue }
            guard String(cString: name).contains("DCPAVServiceProxy") else { continue }
            guard
                let locationCF = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, IOOptionBits(0))?
                    .takeRetainedValue() as? String,
                locationCF == "External"
            else { continue }
            guard let base = baseName(of: entry)?.prefix(before: ":") else { continue }
            guard let attrs = displayAttributes(ofBase: base),
                  let product = attrs["ProductAttributes"] as? [String: Any],
                  let vendor = product["LegacyManufacturerID"] as? NSNumber,
                  let model = product["ProductID"] as? NSNumber else { continue }
            guard let service = symbols.createWithService(kCFAllocatorDefault, entry)?.takeRetainedValue() else { continue }
            result.append(Proxy(
                vendor: vendor.uint32Value, product: model.uint32Value,
                serial: (product["SerialNumber"] as? NSNumber)?.uint32Value ?? 0,
                productName: product["ProductName"] as? String ?? "",
                maxNits: nits(fromLuminance: attrs["Luminance"] as? [String: Any]), service: service
            ))
        }
        return result
    }

    /// 节点在 IOService 平面的父节点注册表名。
    private static func baseName(of entry: io_registry_entry_t) -> String? {
        var parent: io_registry_entry_t = IO_OBJECT_NULL
        guard IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS, parent != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(parent) }
        var name = [CChar](repeating: 0, count: MemoryLayout<io_name_t>.size)
        guard IORegistryEntryGetName(parent, &name) == KERN_SUCCESS else { return nil }
        return String(cString: name)
    }

    /// 基座（如 dispext0）下帧缓冲 AppleCLCD2 的 DisplayAttributes。
    private static func displayAttributes(ofBase base: String) -> [String: Any]? {
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        guard root != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(root) }
        var iterator: io_iterator_t = IO_OBJECT_NULL
        guard IORegistryEntryCreateIterator(root, "IOService", IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while true {
            let entry = IOIteratorNext(iterator)
            guard entry != IO_OBJECT_NULL else { break }
            defer { IOObjectRelease(entry) }
            var name = [CChar](repeating: 0, count: MemoryLayout<io_name_t>.size)
            guard IORegistryEntryGetName(entry, &name) == KERN_SUCCESS else { continue }
            guard String(cString: name) == "AppleCLCD2", baseName(of: entry) == base else { continue }
            guard let attrs = IORegistryEntryCreateCFProperty(entry, "DisplayAttributes" as CFString, kCFAllocatorDefault, IOOptionBits(0))?
                .takeRetainedValue() as? [String: Any] else { continue }
            return attrs
        }
        return nil
    }

    /// 写亮度（fraction 0–1 → DDC VCP 0x10，按 0–100 取值）。双发 + 10ms 间隔，见类型注释。
    static func writeBrightness(_ proxy: Proxy, fraction: Double, maximum: UInt16) -> Bool {
        guard let symbols, let service = proxy.service, fraction.isFinite else { return false }
        let value = UInt16((min(max(fraction, 0), 1) * Double(maximum)).rounded())
        let send: [UInt8] = [0x10, UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
        var packet = [UInt8(0x80 | (send.count + 1)), UInt8(send.count)] + send + [UInt8(0)]
        packet[packet.count - 1] = checksum(seed: (0x37 << 1) ^ 0x51, bytes: packet, end: packet.count - 2)
        var success = false
        for _ in 0..<2 {
            usleep(10_000)
            success = symbols.writeI2C(service, UInt32(0x37), UInt32(0x51), packet, UInt32(packet.count)) == 0
        }
        return success
    }

    /// 读亮度（DDC 读回不可靠，只供探测与诊断；当前值走本地缓存）。
    static func probeBrightness(_ proxy: Proxy) -> (fraction: Double, maximum: UInt16)? {
        guard let symbols, let service = proxy.service else { return nil }
        let send: [UInt8] = [0x10]
        var packet = [UInt8(0x80 | (send.count + 1)), UInt8(send.count)] + send + [UInt8(0)]
        packet[packet.count - 1] = checksum(seed: 0x37 << 1, bytes: packet, end: packet.count - 2)
        var reply = [UInt8](repeating: 0, count: 11)
        for _ in 0..<2 {
            usleep(10_000)
            guard symbols.writeI2C(service, 0x37, 0x51, packet, UInt32(packet.count)) == 0 else { return nil }
        }
        usleep(50_000)
        guard symbols.readI2C(service, UInt32(0x37), 0, &reply, UInt32(reply.count)) == 0 else { return nil }
        guard reply[0] == 0x6e, reply[1] == 0x88, reply[2] == 0x02,
              reply[3] == 0, reply[4] == 0x10,
              checksum(seed: 0x50, bytes: reply, end: reply.count - 2) == reply.last else { return nil }
        let maxValue = UInt16(reply[6]) * 256 + UInt16(reply[7])
        let current = UInt16(reply[8]) * 256 + UInt16(reply[9])
        guard maxValue > 0, current <= maxValue else { return nil }
        return (Double(current) / Double(maxValue), maxValue)
    }

    private static func checksum(seed: UInt8, bytes: [UInt8], end: Int) -> UInt8 {
        var value = seed
        for i in 0...end { value ^= bytes[i] }
        return value
    }

    /// IORegistry CTA/EDID 名义峰值亮度：unsigned 16.16 定点（HDR 屏是 HDR 峰值，Crisp 同款解析）。
    /// 合理区间 40–10000 nit，区间外视为缺失（0）。
    static func nits(fromLuminance luminance: [String: Any]?) -> Double {
        guard let raw = number(luminance?["Max"]), raw > 0 else { return 0 }
        let nits = raw > 10_000 ? raw / 65_536.0 : raw
        return (40...10_000).contains(nits) ? nits : 0
    }

    private static func number(_ value: Any?) -> Double? {
        if let value = value as? NSNumber { return value.doubleValue }
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        return nil
    }
}

private extension String {
    /// 冒号前缀：`dispext0:dcpav-service-epic:0` → `dispext0`；无冒号时原样返回。
    func prefix(before separator: Character) -> String {
        guard let index = firstIndex(of: separator) else { return self }
        return String(self[..<index])
    }
}
