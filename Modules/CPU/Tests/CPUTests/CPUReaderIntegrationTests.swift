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

    private func nextSample(after reader: CPUReader) throws -> CPUSample {
        for _ in 0..<5 {
            Thread.sleep(forTimeInterval: 0.3)
            if let sample = try reader.read() { return sample }
        }
        XCTFail("no sample after 5 polls")
        throw CancellationError()
    }

    // Percentages can stay equal (e.g. 100% on a saturated runner), but raw per-core ticks always advance.
    func testValuesChangeBetweenSamples() throws {
        let reader = CPUReader()
        let first = try reader.coreTicks()
        Thread.sleep(forTimeInterval: 0.3)
        let second = try reader.coreTicks()
        XCTAssertEqual(first.count, second.count)
        let advanced = zip(first, second).contains { old, new in
            UInt64(new.user &- old.user) + UInt64(new.system &- old.system) + UInt64(new.idle &- old.idle) + UInt64(new.nice &- old.nice) > 0
        }
        XCTAssertTrue(advanced, "no core tick counter advanced in 0.3s")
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
