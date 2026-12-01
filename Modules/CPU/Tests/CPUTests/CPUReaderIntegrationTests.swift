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

    func testValuesChangeBetweenSamples() throws {
        let reader = CPUReader()
        _ = try reader.read() // prime baseline
        var first = try nextSample(after: reader)
        for poll in 0..<10 {
            // An idle CI runner can report 0% on every poll; spin on alternate polls so real tick counters must move.
            if poll % 2 == 0 {
                let deadline = Date().addingTimeInterval(0.3)
                while Date() < deadline {}
            }
            let second = try nextSample(after: reader)
            if first.total != second.total || zip(first.cores, second.cores).contains { $0.percent != $1.percent } {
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
