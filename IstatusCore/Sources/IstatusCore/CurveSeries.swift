import Foundation

/// 曲线降采样纯逻辑：窗口 ≤ 60s 返回原始点（只裁剪）；更大窗口按 window/60 秒桶做均值降采样（5m → 60 桶 × 5s）。
public enum CurveSeries {
    public static func reduce(_ points: [(Date, Double)], window: TimeInterval) -> [(Date, Double)] {
        guard let newest = points.last?.0 else { return [] }
        let kept = points.filter { newest.timeIntervalSince($0.0) <= window }
        guard window > 60 else { return kept }
        let bucket = window / 60
        var sums: [Int: (total: Double, count: Int)] = [:]
        for point in kept {
            let index = Int(floor(point.0.timeIntervalSinceReferenceDate / bucket))
            let entry = sums[index] ?? (0, 0)
            sums[index] = (entry.total + point.1, entry.count + 1)
        }
        return sums.keys.sorted().map { index in
            let entry = sums[index]!
            return (Date(timeIntervalSinceReferenceDate: Double(index) * bucket), entry.total / Double(entry.count))
        }
    }

    /// 合并卡片行内迷你柱的一根柱（72×20 画布、左上原点，柱宽 `miniBarWidth`）。
    public struct MiniBar: Equatable {
        public let x: Double
        public let y: Double
        public let height: Double
    }

    // 稿 v3.1 `cspark`：最近 24 个采样，柱宽 2、间距 1，共 72×20
    public static let miniBarCount = 24
    public static let miniBarWidth = 2.0
    public static let miniBarPitch = 3.0
    public static let miniBarsSize = (width: 72.0, height: 20.0)

    /// 单组：取最近 24 点，柱高 = v / max × 19（至少 1、至多 19），底对齐。
    public static func miniBars(_ values: [Double], max: Double) -> [MiniBar] {
        let scale = max > 0 ? max : 1
        return values.suffix(miniBarCount).enumerated().map { i, v in
            let h = Swift.min(19, Swift.max(1, v / scale * 19))
            return MiniBar(x: Double(i) * miniBarPitch, y: 20 - h, height: h)
        }
    }

    /// 两组上下镜像（网络、磁盘）：各取最近 24 点，共用最大值的平方根刻度；上组向上长到 y=10，下组从 y=10.5 向下长。
    public static func mirroredMiniBars(_ top: [Double], _ bottom: [Double]) -> (top: [MiniBar], bottom: [MiniBar]) {
        let a = top.suffix(miniBarCount), b = bottom.suffix(miniBarCount)
        let peak = Swift.max(1, a.max() ?? 0, b.max() ?? 0)
        func height(_ v: Double) -> Double { Swift.max(0.5, (Swift.max(0, v) / peak).squareRoot() * 9) }
        return (
            a.enumerated().map { i, v in MiniBar(x: Double(i) * miniBarPitch, y: 10 - height(v), height: height(v)) },
            b.enumerated().map { i, v in MiniBar(x: Double(i) * miniBarPitch, y: 10.5, height: height(v)) }
        )
    }
}
