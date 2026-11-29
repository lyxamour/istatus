import XCTest
@testable import RAM

final class RAMReaderIntegrationTests: XCTestCase {
    func testReadsMemoryRepeatedly() throws {
        let reader = RAMReader()
        for _ in 0..<3 {
            let sample = try reader.read()
            XCTAssertGreaterThan(sample.usage.used, 0)
            XCTAssertLessThanOrEqual(sample.usage.used, sample.totalBytes)
            XCTAssertEqual(sample.usage.used, sample.usage.application + sample.usage.wired + sample.usage.compressed)
        }
    }
}
