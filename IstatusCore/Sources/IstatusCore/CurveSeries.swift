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
}
