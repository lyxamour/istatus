import Foundation

/// 历史窗口口径：采样历史保留 window 秒（默认 300，即 GLOSSARY「历史窗口」5m）。
public struct HistoryRing<Value> {
    public private(set) var points: [(date: Date, value: Value)] = []
    public let window: TimeInterval

    public init(window: TimeInterval = 300) {
        self.window = window
    }

    /// 追加采样点并按采样时间裁剪：严格早于窗口的点丢弃，恰好在窗口边界上的保留。
    public mutating func append(_ value: Value, at date: Date) {
        points.append((date, value))
        points.removeAll { date.timeIntervalSince($0.date) > window }
    }

    /// 曲线数据：60s 视图返回原始点，更大窗口按 CurveSeries 均值降采样。
    public func series(window: TimeInterval, value: (Value) -> Double) -> [(Date, Double)] {
        CurveSeries.reduce(points.map { ($0.date, value($0.value)) }, window: window)
    }
}
