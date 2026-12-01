import Foundation

public protocol Reader {
    associatedtype Sample
    func read() throws -> Sample?
}

public struct CPUTicks: Equatable {
    public let user: UInt32
    public let system: UInt32
    public let idle: UInt32
    public let nice: UInt32

    public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }

    /// Wrapping sum, so diffs of sums equal sums of per-core diffs even when a counter wraps.
    public static func sum(_ ticks: [CPUTicks]) -> CPUTicks {
        ticks.reduce(CPUTicks(user: 0, system: 0, idle: 0, nice: 0)) {
            CPUTicks(user: $0.user &+ $1.user, system: $0.system &+ $1.system, idle: $0.idle &+ $1.idle, nice: $0.nice &+ $1.nice)
        }
    }

    public func usage(since previous: CPUTicks) -> Double? {
        let busy = UInt64(user &- previous.user) + UInt64(system &- previous.system) + UInt64(nice &- previous.nice)
        let total = busy + UInt64(idle &- previous.idle)
        guard total > 0 else { return nil }
        return Double(busy) * 100 / Double(total)
    }
}
