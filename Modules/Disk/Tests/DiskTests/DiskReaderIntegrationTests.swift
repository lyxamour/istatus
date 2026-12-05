import IOKit
import XCTest
import IstatusCore
@testable import Disk

final class DiskReaderIntegrationTests: XCTestCase {
    func testRootCapacityNonZero() {
        guard let capacity = DiskReader.rootCapacity() else {
            return XCTFail("根卷容量读数失败")
        }
        XCTAssertGreaterThan(capacity.totalBytes, 0)
        XCTAssertLessThanOrEqual(capacity.availableBytes, capacity.totalBytes)
        XCTAssertGreaterThanOrEqual(capacity.usagePercent, 0)
        XCTAssertLessThanOrEqual(capacity.usagePercent, 100)
    }

    func testEnumeratesBlockStorageDrivers() throws {
        let counters = try DiskReader().driveCounters()
        XCTAssertFalse(counters.isEmpty)
        for entry in counters {
            XCTAssertNotEqual(entry.id, 0)
            // 部分驱动全零或缺字段合法（research/disk-io 实测）
        }
    }

    /// 去重生效（≤ 原始数）；有累计字节的驱动 ≤ NVMe 盘数（本机实测另有全零的
    /// 非 NVMe 块驱动，见 research/disk-io，故不能拿全量驱动数对 NVMe 数）。
    func testDedupedDriveCountWithinNVMeLimit() throws {
        let counters = try DiskReader().driveCounters()
        let dedupedIDs = Set(counters.map(\.id))
        XCTAssertLessThanOrEqual(dedupedIDs.count, counters.count)
        guard let nvmeCount = Self.nvmeDriveCount(), nvmeCount > 0 else { return }
        let active = dedupedIDs.filter { id in
            counters.first(where: { $0.id == id })!.readBytes + counters.first(where: { $0.id == id })!.writeBytes > 0
        }.filter { !Self.isDiskImage(id: $0) }
        XCTAssertLessThanOrEqual(active.count, nvmeCount,
                                 "有读数的驱动 \(active.count) 应 ≤ NVMe 盘数 \(nvmeCount)")
    }

    /// 实际磁盘负载无固定上限（NVMe 可超 1GB/s），只校验读写速率均为有限非负数。
    func testTwoSampleRatesAreFiniteAndNonNegative() throws {
        let reader = DiskReader()
        XCTAssertNil(try reader.read()) // 首次建立基线
        Thread.sleep(forTimeInterval: 1)
        if let rate = try reader.read() {
            // 计数回退（盘更换）时 nil 合法
            for value in [rate.readBytesPerSecond, rate.writeBytesPerSecond] {
                XCTAssertTrue(value.isFinite && value >= 0, "invalid disk rate \(value)")
            }
        }
    }

    /// 挂载的磁盘映像（.dmg）也有 IOBlockStorageDriver，不算 NVMe 盘；本机 ioreg 实测其设备的
    /// Protocol Characteristics 为 "Physical Interconnect Location" = "File"。
    private static func isDiskImage(id: UInt64) -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(id))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        let protocolInfo = IORegistryEntrySearchCFProperty(service, kIOServicePlane, "Protocol Characteristics" as CFString,
                                                           kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
        return (protocolInfo as? [String: Any])?["Physical Interconnect Location"] as? String == "File"
    }

    private static func nvmeDriveCount() -> Int? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPNVMeDataType", "-json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = object["SPNVMeDataType"] as? [[String: Any]] else { return nil }
        return items.count
    }
}
