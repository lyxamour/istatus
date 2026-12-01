import XCTest
import Darwin
import IstatusCore
@testable import Load

final class LoadReaderIntegrationTests: XCTestCase {
    private func sysctlLoadavgOutput() throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/sysctl")
        process.arguments = ["-n", "vm.loadavg"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return String(decoding: data, as: UTF8.self)
    }

    func testReadsNonNegativeAveragesRepeatedly() throws {
        let reader = LoadReader()
        for _ in 0..<3 {
            let sample = try reader.read()
            XCTAssertGreaterThan(sample.cores, 0)
            XCTAssertGreaterThanOrEqual(sample.averages.load1, 0)
            XCTAssertGreaterThanOrEqual(sample.averages.load5, 0)
            XCTAssertGreaterThanOrEqual(sample.averages.load15, 0)
        }
    }

    /// load1 与 load5 无固定大小关系（CI 满载爬坡时 load1 可远超 load5），只校验三个值均为有限非负数（issue #31）。
    func testAveragesAreFiniteAndNonNegative() throws {
        let averages = try LoadReader().read().averages
        for value in [averages.load1, averages.load5, averages.load15] {
            XCTAssertTrue(value.isFinite && value >= 0, "invalid load average \(value)")
        }
    }

    private func sysctlLoadavg() throws -> [Double] {
        // sysctl -n vm.loadavg 输出形如 "{ 1.75 2.10 3.20 }"
        let output = try sysctlLoadavgOutput()
        let values = output.split(whereSeparator: { "{} \n".contains($0) })
        XCTAssertEqual(values.count, 3, "sysctl 输出应为三个均值：\(output)")
        return try values.map { try XCTUnwrap(Double($0)) }
    }

    func testMatchesSysctlOutputWithinTolerance() throws {
        // 内核每 5 秒刷新一次 loadavg，两次读取间可能跨刷新点；前后各读一次 sysctl 夹住 reader，容差只留两位小数舍入
        let before = try sysctlLoadavg()
        let sample = try LoadReader().read()
        let after = try sysctlLoadavg()
        let actual = [sample.averages.load1, sample.averages.load5, sample.averages.load15]
        for i in 0..<3 {
            XCTAssertGreaterThanOrEqual(actual[i], min(before[i], after[i]) - 0.01)
            XCTAssertLessThanOrEqual(actual[i], max(before[i], after[i]) + 0.01)
        }
    }
}
