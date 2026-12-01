import Darwin
import Foundation
import Combine
import IstatusCore

public enum CoreKind { case performance, efficiency, unknown }
public struct CoreUsage {
    public let kind: CoreKind
    public let percent: Double
}
public struct CPUSample {
    public let total: Double
    public let cores: [CoreUsage]
}

public enum CPUReaderError: Error { case systemCall(kern_return_t) }

public final class CPUReader: Reader {
    private var previousTotal: CPUTicks?
    private var previousCores: [CPUTicks]?
    private let kinds: [CoreKind]

    public init() {
        func count(_ name: String) -> Int? {
            var value: Int32 = 0
            var size = MemoryLayout<Int32>.size
            return sysctlbyname(name, &value, &size, nil, 0) == 0 && value > 0 ? Int(value) : nil
        }
        if let total = count("hw.ncpu"), let p = count("hw.perflevel0.logicalcpu"),
           let e = count("hw.perflevel1.logicalcpu"), p + e == total {
            kinds = Array(repeating: .performance, count: p) + Array(repeating: .efficiency, count: e)
        } else {
            kinds = []
        }
    }

    public func read() throws -> CPUSample? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { throw CPUReaderError.systemCall(result) }
        let total = CPUTicks(user: info.cpu_ticks.0, system: info.cpu_ticks.1, idle: info.cpu_ticks.2, nice: info.cpu_ticks.3)
        let cores = try coreTicks()
        defer { previousTotal = total; previousCores = cores }
        guard let previousTotal, let previousCores, previousCores.count == cores.count,
              let usage = total.usage(since: previousTotal) else { return nil }
        return CPUSample(total: usage, cores: cores.enumerated().map { index, ticks in
            CoreUsage(kind: index < kinds.count ? kinds[index] : .unknown, percent: ticks.usage(since: previousCores[index]) ?? 0)
        })
    }

    /// Raw cumulative per-core ticks; internal so tests can check the counters advance.
    func coreTicks() throws -> [CPUTicks] {
        var processorCount: natural_t = 0
        var buffer: processor_info_array_t?
        var bufferCount: mach_msg_type_number_t = 0
        let processorResult = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &processorCount, &buffer, &bufferCount)
        guard processorResult == KERN_SUCCESS, let buffer else { throw CPUReaderError.systemCall(processorResult) }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: buffer), vm_size_t(bufferCount) * vm_size_t(MemoryLayout<integer_t>.stride)) }
        return (0..<Int(processorCount)).map { index in
            let offset = index * Int(CPU_STATE_MAX)
            return CPUTicks(user: UInt32(bitPattern: buffer[offset + Int(CPU_STATE_USER)]), system: UInt32(bitPattern: buffer[offset + Int(CPU_STATE_SYSTEM)]), idle: UInt32(bitPattern: buffer[offset + Int(CPU_STATE_IDLE)]), nice: UInt32(bitPattern: buffer[offset + Int(CPU_STATE_NICE)]))
        }
    }
}

public final class CPUStore: ObservableObject {
    @Published public private(set) var sample: CPUSample?
    @Published public private(set) var history: [(date: Date, percent: Double)] = []
    private let reader = CPUReader()
    public init() {}
    public func update() {
        do {
            guard let sample = try reader.read() else { return }
            self.sample = sample
            record(sample.total, at: Date())
        } catch {
            NSLog("CPU sampling failed: %@", String(describing: error))
        }
    }

    /// 追加采样点并裁剪到 300s 窗口（测试注入同走此路）。
    public func record(_ percent: Double, at date: Date) {
        history.append((date, percent))
        history.removeAll { date.timeIntervalSince($0.date) > 300 }
    }

    /// 曲线数据：60s 视图返回原始点，5m 视图返回 5s 桶均值降采样。
    public func series(window: TimeInterval) -> [(date: Date, percent: Double)] {
        CurveSeries.reduce(history.map { ($0.date, $0.percent) }, window: window)
            .map { (date: $0.0, percent: $0.1) }
    }
}
