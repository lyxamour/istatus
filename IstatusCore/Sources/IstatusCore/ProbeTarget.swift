import Foundation

/// 拨测目标配置；票一仅 icmp（协议/端口/URL 字段随 #29 扩展）。
public struct ProbeTarget: Codable, Identifiable, Equatable {
    public var id: UUID
    public var host: String
    /// 探测间隔（秒）。
    public var intervalSeconds: Int
    /// 单次探测超时（秒）。
    public var timeoutSeconds: Int

    public init(id: UUID = UUID(), host: String, intervalSeconds: Int = 30, timeoutSeconds: Int = 5) {
        self.id = id
        self.host = host
        self.intervalSeconds = intervalSeconds
        self.timeoutSeconds = timeoutSeconds
    }

    /// 首次启动预置：icmp 119.29.29.29 / 30 秒 / 超时 5 秒。
    public static let defaultTargets = [ProbeTarget(host: "119.29.29.29")]
}

/// 单次探测原始结果。
public enum ProbeOutcome: Equatable {
    case reply(latencyMs: Double)
    case timedOut
    case error(reason: String)
}

/// 面板状态三档：正常绿 / 超时黄 / 失败红（带原因）。
public enum ProbeStatus: Equatable {
    case normal(latencyMs: Double)
    case timeout
    case failure(reason: String)
}

/// 结果 → 状态映射：回复=正常、无响应=超时、错误=失败带原因。
public func probeStatus(_ outcome: ProbeOutcome) -> ProbeStatus {
    switch outcome {
    case .reply(let ms): return .normal(latencyMs: ms)
    case .timedOut: return .timeout
    case .error(let reason): return .failure(reason: reason)
    }
}
