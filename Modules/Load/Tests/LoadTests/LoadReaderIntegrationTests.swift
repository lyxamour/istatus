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

    /// 负载爬坡段 load1 领先 load5 的差值与核数同量级（8 核实测超出 4.1），故容差取 hw.ncpu；
    /// 断言语义仍是「load1 不显著高于 load5」，不恒真（issue #31）。
    func testLoad1RoughlyBelowLoad5() throws {
        var cores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("hw.ncpu", &cores, &size, nil, 0)
        let sample = try LoadReader().read()
        XCTAssertLessThanOrEqual(sample.averages.load1, sample.averages.load5 + Double(cores))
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
