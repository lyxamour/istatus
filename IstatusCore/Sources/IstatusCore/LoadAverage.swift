import Foundation

/// 1/5/15 分钟负载均值；纯解析，不触系统调用。
public struct LoadAverages: Equatable {
    public let load1: Double
    public let load5: Double
    public let load15: Double

    public init(load1: Double, load5: Double, load15: Double) {
        self.load1 = load1
        self.load5 = load5
        self.load15 = load15
    }

    /// `struct loadavg` 的 ldavg 定点整数槽位（1/5/15 分钟）按 fscale 换算 → 浮点均值。
    /// fscale 由内核给出（宏 LOADAVG_SCALE 时代为 1024，新内核为 2048），不可硬编码。
    public init(rawFixedPoint: [Int32], scale: Int32) {
        precondition(rawFixedPoint.count >= 3, "ldavg 需至少 3 个槽位")
        precondition(scale > 0, "fscale 须为正")
        let scale_ = Double(scale)
        self.init(
            load1: Double(rawFixedPoint[0]) / scale_,
            load5: Double(rawFixedPoint[1]) / scale_,
            load15: Double(rawFixedPoint[2]) / scale_
        )
    }
}

/// 负载着色比例：load1 按核数归一（load1/ncpu）为 0–100 百分比，衔接 usagePalette 档位。
public func loadUsagePercent(_ load1: Double, cores: Int) -> Double {
    guard cores > 0 else { return 0 }
    return load1 / Double(cores) * 100
}
