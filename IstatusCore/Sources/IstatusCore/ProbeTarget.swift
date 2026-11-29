import Foundation

/// 拨测协议五选一；端口仅 tcp/udp/ssh 用，URL 仅 http 用。
public enum ProbeProtocol: String, Codable, CaseIterable {
    case icmp
    case tcp
    case udp
    case ssh
    case http

    /// 协议默认端口；icmp/http 无端口概念返回 nil。
    public var defaultPort: Int? {
        switch self {
        case .icmp, .http: return nil
        case .tcp: return 80
        case .udp: return 53
        case .ssh: return 22
        }
    }

    public var displayName: String {
        switch self {
        case .icmp: return "ICMP"
        case .tcp: return "TCP"
        case .udp: return "UDP"
        case .ssh: return "SSH"
        case .http: return "HTTP"
        }
    }
}

/// 拨测目标配置；票一仅 icmp，#29 扩展协议/端口/URL 字段（旧 JSON 缺字段按默认值解码）。
public struct ProbeTarget: Codable, Identifiable, Equatable {
    public var id: UUID
    public var host: String
    /// 探测协议。
    public var proto: ProbeProtocol
    /// 端口（tcp/udp/ssh 用）；nil 时用协议默认端口。
    public var port: Int?
    /// URL（http 用）；nil 时该目标报「未配置 URL」。
    public var url: String?
    /// http 请求方法：false = HEAD（默认），true = GET。
    public var useGet: Bool
    /// 探测间隔（秒）。
    public var intervalSeconds: Int
    /// 单次探测超时（秒）。
    public var timeoutSeconds: Int

    public init(id: UUID = UUID(), host: String, proto: ProbeProtocol = .icmp, port: Int? = nil,
                url: String? = nil, useGet: Bool = false, intervalSeconds: Int = 30, timeoutSeconds: Int = 5) {
        self.id = id
        self.host = host
        self.proto = proto
        self.port = port
        self.url = url
        self.useGet = useGet
        self.intervalSeconds = intervalSeconds
        self.timeoutSeconds = timeoutSeconds
    }

    enum CodingKeys: String, CodingKey {
        case id, host, proto, port, url, useGet, intervalSeconds, timeoutSeconds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        host = try c.decode(String.self, forKey: .host)
        proto = try c.decodeIfPresent(ProbeProtocol.self, forKey: .proto) ?? .icmp
        port = try c.decodeIfPresent(Int.self, forKey: .port)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        useGet = try c.decodeIfPresent(Bool.self, forKey: .useGet) ?? false
        intervalSeconds = try c.decodeIfPresent(Int.self, forKey: .intervalSeconds) ?? 30
        timeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .timeoutSeconds) ?? 5
    }

    /// 实际使用的端口：显式配置优先，否则协议默认。
    public var effectivePort: Int? {
        port ?? proto.defaultPort
    }

    /// 面板/菜单栏显示地址：http 显示 URL，其余显示 host[:port]。
    public var displayAddress: String {
        if proto == .http { return url ?? host }
        if let port = effectivePort { return "\(host):\(port)" }
        return host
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
