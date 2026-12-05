import AppKit
import ApplicationServices
import Brightness
import Combine
import IOKit.hidsystem
import IstatusCore

@MainActor
final class BrightnessKeys: ObservableObject {
    enum Status {
        case accessibility, inputMonitoring, unavailable, active

        var authorizationTitle: String? {
            switch self {
            case .accessibility: return L10n.str("允许辅助功能…")
            case .inputMonitoring: return L10n.str("允许输入监控…")
            case .unavailable, .active: return nil
            }
        }
    }

    @Published private(set) var status: Status = .unavailable
    var isActive: Bool { status == .active }
    private let store: BrightnessStore
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var authorizationRetry: Task<Void, Never>?
    private var nativeReadback: Task<Void, Never>?
    private var nativePresses: [Double: CGDirectDisplayID] = [:]

    init(store: BrightnessStore) { self.store = store }

    func requestAuthorization() {
        start()
        let pane: String
        switch status {
        case .accessibility:
            let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
            pane = "Privacy_Accessibility"
        case .inputMonitoring:
            _ = CGRequestListenEventAccess()
            pane = "Privacy_ListenEvent"
        case .unavailable, .active:
            return
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }

        authorizationRetry?.cancel()
        authorizationRetry = Task { [weak self] in
            // System Settings may leave the menu-bar app inactive after a grant.
            for _ in 0..<120 {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                self.start()
                if self.isActive { return }
            }
        }
    }

    func start() {
        if let port {
            if CFMachPortIsValid(port), CGEvent.tapIsEnabled(tap: port) { return }
            removeTap()
        }

        // Preflight results can differ from the access granted to an active tap.
        // Only consult them when macOS refuses to install the listener.
        let mediaKeys: CGEventMask = 1 << NX_SYSDEFINED
        let virtualKeys: CGEventMask = (1 << NX_KEYDOWN) | (1 << NX_KEYUP)
        // Try the dedicated media events alone if macOS rejects the wider keyboard mask.
        guard let port = makeTap(mask: mediaKeys | virtualKeys) ?? makeTap(mask: mediaKeys) else {
            if !AXIsProcessTrusted() {
                updateStatus(.accessibility)
            } else if !CGPreflightListenEventAccess() {
                updateStatus(.inputMonitoring)
            } else {
                updateStatus(.unavailable)
            }
            return
        }
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            CFMachPortInvalidate(port)
            updateStatus(.unavailable)
            return
        }
        self.port = port
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        guard CGEvent.tapIsEnabled(tap: port) else {
            removeTap()
            updateStatus(.unavailable)
            return
        }
        updateStatus(.active)
        refreshDisplays()
    }

    private func makeTap(mask: CGEventMask) -> CFMachPort? {
        CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let keys = Unmanaged<BrightnessKeys>.fromOpaque(context).takeUnretainedValue()
                // The event source is installed on the main run loop.
                let consumed = MainActor.assumeIsolated { keys.handle(type, event: event) }
                return consumed ? nil : Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
    }

    func refreshDisplays() {
        guard isActive else { return }
        Task { await store.probe(retryIfBusy: true) }
    }

    func stop() {
        authorizationRetry?.cancel()
        nativeReadback?.cancel()
        nativePresses.removeAll()
        removeTap()
        updateStatus(.unavailable)
    }

    private func removeTap() {
        if let source { CFRunLoopSourceInvalidate(source) }
        if let port { CFMachPortInvalidate(port) }
        source = nil
        port = nil
    }

    private func updateStatus(_ status: Status) {
        if self.status != status { self.status = status }
    }

    private func handle(_ type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return false
        }

        let direction: Double
        let pressed: Bool
        if type.rawValue == UInt32(NX_SYSDEFINED) {
            guard let media = NSEvent(cgEvent: event), media.subtype.rawValue == NX_SUBTYPE_AUX_CONTROL_BUTTONS else { return false }
            switch Int32((media.data1 >> 16) & 0xFFFF) {
            case NX_KEYTYPE_BRIGHTNESS_UP: direction = 1
            case NX_KEYTYPE_BRIGHTNESS_DOWN: direction = -1
            default: return false
            }
            let state = (media.data1 >> 8) & 0xFF
            guard state == NX_KEYDOWN || state == NX_KEYUP else { return false }
            pressed = state == NX_KEYDOWN
        } else if type == .keyDown || type == .keyUp {
            // Some keyboards send brightness as virtual keys instead of auxiliary control events.
            switch event.getIntegerValueField(.keyboardEventKeycode) {
            case 144: direction = 1
            case 145: direction = -1
            default: return false
            }
            pressed = type == .keyDown
        } else {
            return false
        }

        let modifiers = event.flags.intersection([.maskShift, .maskAlternate, .maskControl, .maskCommand])
        let fine: CGEventFlags = [.maskShift, .maskAlternate]
        guard modifiers.isEmpty || modifiers == fine else { return false }
        if !pressed {
            guard let id = nativePresses.removeValue(forKey: direction) else { return true }
            nativeReadback?.cancel()
            nativeReadback = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                self?.store.refreshNativeBrightness(displayID: id)
            }
            return false
        }

        let screens = NSScreen.screens
        let pointer = NSEvent.mouseLocation
        guard let screen = screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }),
              let id = displayID(of: screen) else { return true }
        if type.rawValue == UInt32(NX_SYSDEFINED), CGDisplayIsBuiltin(id) != 0,
           !screens.contains(where: { screen in
               guard let other = displayID(of: screen), other != id else { return false }
               return CGDisplayVendorNumber(other) == 0x610
           }) {
            nativePresses[direction] = id
            return false
        }
        store.adjustBrightness(displayID: id, by: direction / (modifiers == fine ? 64 : 16))
        return true
    }

    private func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}
