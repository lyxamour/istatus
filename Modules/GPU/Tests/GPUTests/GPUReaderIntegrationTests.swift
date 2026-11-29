import XCTest
import IstatusCore
@testable import GPU

final class GPUReaderIntegrationTests: XCTestCase {
    /// 本机 IORegistry 应枚举到 ≥1 个 GPU accelerator（research/gpu-api 实测）。
    func testEnumeratesAtLeastOneAccelerator() throws {
        let devices = try GPUReader.deviceMetrics()
        XCTAssertFalse(devices.isEmpty, "IORegistry 未枚举到 IOAccelerator 设备")
    }

    /// 利用率 0–100（或字段缺失为 nil，缺字段不当 0）。
    func testPrimaryUtilizationWithinBounds() throws {
        let primary = try XCTUnwrap(GPUMetrics.primary(GPUReader.deviceMetrics()))
        if let utilization = primary.utilizationPercent {
            XCTAssertGreaterThanOrEqual(utilization, 0)
            XCTAssertLessThanOrEqual(utilization, 100)
        }
    }

    /// 显存字段存在即 >0；缺失时明确记录（research/gpu-api：Apple Silicon 本机存在）。
    func testMemoryFieldPresenceRecorded() throws {
        let primary = try XCTUnwrap(GPUMetrics.primary(GPUReader.deviceMetrics()))
        if let memory = primary.memoryBytes {
            XCTAssertGreaterThan(memory, 0)
        } else {
            // 显存字段缺失：明确记录，UI 显示不可用
            print("[gpu-integration] In use system memory 字段缺失")
        }
    }
}
