import Combine
import Foundation
import IOKit.pwr_mgt

@MainActor
public final class KeepAwakeStore: ObservableObject {
    public enum Mode: String, CaseIterable, Codable {
        case off, display, displayAndSystem
    }

    private struct Session: Codable {
        let mode: Mode
        let duration: TimeInterval?
        let deadline: Date?
    }

    final class Assertions {
        private let release: () -> Void

        init(release: @escaping () -> Void) { self.release = release }

        deinit { release() }
    }

    @Published private var session: Session?
    @Published public private(set) var duration: TimeInterval?
    @Published public private(set) var didFail = false
    public var mode: Mode { session?.mode ?? .off }
    public var deadline: Date? { session?.deadline }

    private static let key = "keepAwake.session"
    private let defaults: UserDefaults
    private let now: () -> Date
    private let acquire: (Mode, TimeInterval?) -> Assertions?
    private var assertions: Assertions?
    private var expiryTimer: Timer?

    public convenience init() {
        self.init(defaults: .standard, now: Date.init, acquire: Self.acquireAssertions)
    }

    init(defaults: UserDefaults, now: @escaping () -> Date, acquire: @escaping (Mode, TimeInterval?) -> Assertions?) {
        self.defaults = defaults
        self.now = now
        self.acquire = acquire
    }

    public func restore() {
        guard session == nil, let data = defaults.data(forKey: Self.key) else { return }
        guard let saved = try? PropertyListDecoder().decode(Session.self, from: data), saved.mode != .off,
              saved.deadline.map({ $0 > now() }) ?? true else {
            defaults.removeObject(forKey: Self.key)
            return
        }
        apply(saved)
    }

    public func setMode(_ mode: Mode) {
        expireIfNeeded()
        if mode == .off {
            apply(nil)
        } else if mode != self.mode || didFail {
            let deadline = session == nil ? duration.map { now().addingTimeInterval($0) } : session?.deadline
            apply(Session(mode: mode, duration: duration, deadline: deadline))
        }
    }

    public static func isValidDuration(_ duration: TimeInterval) -> Bool {
        (1...Double(Int32.max)).contains(duration)
    }

    public func setDuration(_ duration: TimeInterval?) {
        guard duration.map(Self.isValidDuration) ?? true else { return }
        expireIfNeeded()
        if let session {
            apply(Session(mode: session.mode, duration: duration, deadline: duration.map { now().addingTimeInterval($0) }))
        } else {
            self.duration = duration
        }
    }

    public func expireIfNeeded() {
        if let deadline, deadline <= now() { apply(nil) }
    }

    public func releaseForTermination() {
        expiryTimer?.invalidate()
        assertions = nil
    }

    private func apply(_ session: Session?) {
        if let session {
            let remaining = session.deadline.map { $0.timeIntervalSince(now()) }
            guard remaining.map({ $0 > 0 }) ?? true else {
                apply(nil)
                return
            }
            // Acquire the replacement first so a failed request leaves the existing session intact.
            guard let replacement = acquire(session.mode, remaining) else {
                didFail = true
                return
            }
            assertions = replacement
            duration = session.duration
            defaults.set(try? PropertyListEncoder().encode(session), forKey: Self.key)
        } else {
            assertions = nil
            defaults.removeObject(forKey: Self.key)
        }
        didFail = false
        self.session = session
        expiryTimer?.invalidate()
        expiryTimer = nil
        if let deadline = session?.deadline {
            // The system enforces expiry. This one-shot timer updates the app state and releases the handles.
            let timer = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.expireIfNeeded() }
            }
            RunLoop.main.add(timer, forMode: .common)
            expiryTimer = timer
        }
    }

    private static func acquireAssertions(for mode: Mode, timeout: TimeInterval?) -> Assertions? {
        var types = ["PreventUserIdleDisplaySleep"]
        if mode == .displayAndSystem { types.append("PreventUserIdleSystemSleep") }

        var ids: [IOPMAssertionID] = []
        for type in types {
            // These SDK property macros expand to CFSTR and are unavailable to Swift.
            var properties: [String: Any] = [
                "AssertType": type,
                "AssertName": "istatus Keep Awake",
                "AssertLevel": kIOPMAssertionLevelOn,
            ]
            if let timeout { properties["TimeoutSeconds"] = timeout }
            var id: IOPMAssertionID = 0
            guard IOPMAssertionCreateWithProperties(properties as CFDictionary, &id) == kIOReturnSuccess else {
                for id in ids { IOPMAssertionRelease(id) }
                return nil
            }
            ids.append(id)
        }
        return Assertions { for id in ids { IOPMAssertionRelease(id) } }
    }
}
