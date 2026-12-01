import XCTest
import Darwin
@testable import CPU

final class CPUReaderIntegrationTests: XCTestCase {
    private func ncpu() -> Int {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("hw.ncpu", &value, &size, nil, 0)
        return Int(value)
    }

    func testSampleInRangeAndCoreCount() throws {
        let reader = CPUReader()
        XCTAssertNil(try reader.read()) // first read primes the diff baseline
        let sample = try nextSample(after: reader)
        XCTAssertTrue((0...100).contains(sample.total))
        XCTAssertEqual(sample.cores.count, ncpu())
    }

    private func nextSample(after reader: CPUReader, spinning: Bool = false) throws -> CPUSample {
        for _ in 0..<5 {
            if spinning {
                // host_statistics is rate-limited for non-platform callers and may return a cached total, making read() nil
                // while still advancing the core baseline; spin until a sample lands so it always covers busy time.
                let deadline = Date().addingTimeInterval(0.3)
                while Date() < deadline {}
            } else {
                Thread.sleep(forTimeInterval: 0.3)
            }
            let sample = try reader.read()
            diagnose(sample) // DIAGNOSTIC: remove once the CI sample-change failure is understood
            if let sample { return sample }
        }
        XCTFail("no sample after 5 polls")
        throw CancellationError()
    }

    // DIAGNOSTIC: prints raw cumulative ticks right after each read(); these extra host_statistics calls share the rate limit.
    private func diagnose(_ sample: CPUSample?) {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
        }
        let t = info.cpu_ticks
        var cpus: natural_t = 0
        var buffer: processor_info_array_t?
        var bufferCount: mach_msg_type_number_t = 0
        let pkr = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpus, &buffer, &bufferCount)
        var cores: [String] = []
        if pkr == KERN_SUCCESS, let buffer {
            let s = Int(CPU_STATE_MAX)
            cores = (0..<Int(cpus)).map { i in
                "c\(i)=\(buffer[i * s + Int(CPU_STATE_USER)])/\(buffer[i * s + Int(CPU_STATE_SYSTEM)])/\(buffer[i * s + Int(CPU_STATE_IDLE)])/\(buffer[i * s + Int(CPU_STATE_NICE)])"
            }
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: buffer), vm_size_t(bufferCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        let pct = sample.map { "total=\($0.total) cores=\($0.cores.map { String(format: "%.3f", $0.percent) }.joined(separator: ","))" } ?? "sample=nil"
        print("CPUDIAG t=\(String(format: "%.3f", Date().timeIntervalSince1970)) \(pct) hs_kr=\(kr) hs=\(t.0)/\(t.1)/\(t.2)/\(t.3) hpi_kr=\(pkr) ncpu=\(cpus) \(cores.joined(separator: " "))")
    }

    func testValuesChangeBetweenSamples() throws {
        let reader = CPUReader()
        diagnose(try reader.read()) // prime baseline
        var first = try nextSample(after: reader)
        for poll in 0..<10 {
            // An idle CI runner can report 0% on every poll; spin on alternate polls so real tick counters must move.
            let second = try nextSample(after: reader, spinning: poll % 2 == 0)
            if first.total != second.total || zip(first.cores, second.cores).contains(where: { $0.percent != $1.percent }) {
                return
            }
            first = second
        }
        XCTFail("no sample change after 10 polls")
    }

    func testECoreKindsOnAppleSilicon() throws {
        let reader = CPUReader()
        _ = try reader.read()
        let sample = try nextSample(after: reader)
        if sample.cores.contains(where: { $0.kind == .performance }) {
            XCTAssertTrue(sample.cores.contains(where: { $0.kind == .efficiency }))
        }
    }
}
