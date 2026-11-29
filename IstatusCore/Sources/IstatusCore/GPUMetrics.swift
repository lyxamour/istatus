import Foundation

/// 单个 GPU accelerator 的 PerformanceStatistics 关键读数（research/gpu-api）。
public struct GPUMetrics: Equatable {
    /// 利用率百分比，钳制到 0–100；字段缺失为 nil（UI 显示不可用，不当 0）。
    public let utilizationPercent: Double?
    /// 显存近似值 = GPU 占用系统内存字节（Apple Silicon 口径，UI 标注「估算」）。
    public let memoryBytes: UInt64?

    public init(utilizationPercent: Double?, memoryBytes: UInt64?) {
        self.utilizationPercent = utilizationPercent.map { min(100, max(0, $0)) }
        self.memoryBytes = memoryBytes
    }

    /// PerformanceStatistics 字典 → 读数。利用率键 `Device Utilization %`，缺失回退
    /// `GPU Activity(%)`；显存键 `In use system memory`（research/gpu-api，eul/Stats 同键）。
    public static func parse(statistics: [String: Any]) -> GPUMetrics {
        let utilization = (statistics["Device Utilization %"] as? NSNumber)?.doubleValue
            ?? (statistics["GPU Activity(%)"] as? NSNumber)?.doubleValue
        let memory = (statistics["In use system memory"] as? NSNumber)?.uint64Value
        return GPUMetrics(utilizationPercent: utilization, memoryBytes: memory)
    }

    /// 多 GPU 聚合：取第一块报告利用率的设备为主 GPU。IORegistry 枚举序通常主卡在前；
    /// Apple Silicon 常见单卡，双 GPU v1 不做加权聚合（shortcut: 取首块有效卡，多卡加权待真实双卡机型再校准）。
    public static func primary(_ devices: [GPUMetrics]) -> GPUMetrics? {
        devices.first { $0.utilizationPercent != nil } ?? devices.first
    }
}
