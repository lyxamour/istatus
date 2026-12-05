import ApplicationServices
import CoreGraphics
import Foundation

/// 显示器发现与能力探测。失败的显示器直接缺席，前端不必处理降级展示。
enum BrightnessDiscovery {
    static func endpoints() -> [BrightnessStore.Endpoint] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        let online = ids.prefix(Int(count))
        let proxies = DDCBridge.isAvailable ? DDCBridge.enumerateProxies() : []
        var endpoints: [BrightnessStore.Endpoint] = []
        for displayID in online {
            let isBuiltin = CGDisplayIsBuiltin(displayID) != 0
            let isApple = CGDisplayVendorNumber(displayID) == 0x610
            guard let uuid = stableUUID(displayID: displayID) else { continue }
            if isBuiltin || isApple {
                let linear = DisplayServicesBridge.readLinearBrightness(displayID: displayID)
                let standard = DisplayServicesBridge.canWriteStandardBrightness
                    ? DisplayServicesBridge.readBrightness(displayID: displayID) : nil
                guard let live = linear ?? standard else { continue }
                let automatic = DisplayServicesBridge.readAutoBrightness(displayID: displayID)
                let display = BrightnessDisplay(
                    uuid: uuid, displayID: displayID,
                    name: isBuiltin ? "内建显示器" : "Apple 显示器",
                    route: .displayServices,
                    maxNits: linear == nil ? 0 : LuminanceProbe.maximumSDRNits(displayID: displayID),
                    fraction: live,
                    autoBrightnessEnabled: automatic
                )
                endpoints.append(BrightnessStore.Endpoint(
                    display: display,
                    write: { fraction in
                        guard stableUUID(displayID: displayID) == uuid,
                              DisplayServicesBridge.writeBrightness(
                                displayID: displayID, fraction: fraction, linear: linear != nil
                              ) else { return nil }
                        return fraction
                    },
                    setAutomatic: automatic == nil ? nil : { enabled in
                        stableUUID(displayID: displayID) == uuid &&
                            DisplayServicesBridge.writeAutoBrightness(displayID: displayID, enabled: enabled)
                    }
                ))
            } else {
                let candidates = proxies.filter { matches(proxy: $0, displayID: displayID) }
                guard candidates.count == 1, let proxy = candidates.first,
                      online.filter({ matches(proxy: proxy, displayID: $0) }).count == 1 else { continue }
                guard let (live, maximum) = DDCBridge.probeBrightness(proxy) else { continue }
                let display = BrightnessDisplay(
                    uuid: uuid,
                    displayID: displayID,
                    name: proxy.productName.isEmpty ? "外接显示器" : proxy.productName,
                    route: .ddc,
                    maxNits: proxy.maxNits,
                    fraction: live,
                    autoBrightnessEnabled: nil
                )
                endpoints.append(BrightnessStore.Endpoint(
                    display: display,
                    write: { fraction in
                        guard stableUUID(displayID: displayID) == uuid,
                              DDCBridge.writeBrightness(proxy, fraction: fraction, maximum: maximum) else { return nil }
                        return (fraction * Double(maximum)).rounded() / Double(maximum)
                    },
                    setAutomatic: nil,
                    setGamma: { factor in
                        guard stableUUID(displayID: displayID) == uuid else { return false }
                        return GammaBridge.apply(displayID: displayID, factor: factor)
                    }
                ))
            }
        }
        return endpoints
    }

    private static func matches(proxy: DDCBridge.Proxy, displayID: CGDirectDisplayID) -> Bool {
        proxy.vendor != 0 || proxy.product != 0
            ? proxy.vendor == CGDisplayVendorNumber(displayID)
                && proxy.product == CGDisplayModelNumber(displayID)
                && proxy.serial == CGDisplaySerialNumber(displayID)
            : false
    }

    private static func stableUUID(displayID: CGDirectDisplayID) -> UUID? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return nil }
        return UUID(uuidString: CFUUIDCreateString(nil, uuid) as String)
    }
}
