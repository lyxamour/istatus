import Foundation

/// 负载档：低 / 中 / 高，对应主题色板 green / yellow / red。菜单栏读数、图形、设置页预览与下拉面板共用同一套判档与取色。
public enum UsageLevel: Int, Comparable {
    case low, medium, high

    public static func < (a: UsageLevel, b: UsageLevel) -> Bool { a.rawValue < b.rawValue }

    /// 用量百分比：> critical 为高，≥ warning 为中（usagePalette 现行边界）。
    public static func percent(_ value: Double, warning: Double, critical: Double) -> UsageLevel {
        value > critical ? .high : value >= warning ? .medium : .low
    }

    /// 速率、延迟等绝对量：≥ critical 为高，≥ warning 为中。
    public static func atLeast(_ value: Double, warning: Double, critical: Double) -> UsageLevel {
        value >= critical ? .high : value >= warning ? .medium : .low
    }

    /// 系统内存压力档（kern.memorystatus_vm_pressure_level：1 正常 / 2 警告 / 4 严重）。
    public static func memoryPressure(_ level: Int32) -> UsageLevel {
        level >= 4 ? .high : level >= 2 ? .medium : .low
    }

    /// 档位色：低档有块色用块色，否则主题绿；中、高档恒用主题黄、红（压过块色）。
    public func hex(in palette: ThemePalette, block: UInt32? = nil) -> UInt32 {
        switch self {
        case .low: return block ?? palette.green
        case .medium: return palette.yellow
        case .high: return palette.red
        }
    }
}

/// 判档阈值：用量 %、下行 / 上行字节每秒（十进制，同 networkRate 显示）、拨测延迟毫秒。设置页可配，AppSettings.levelThresholds 读出。
public struct LevelThresholds: Equatable {
    public var usageWarning, usageCritical: Double
    public var downWarning, downCritical: Double
    public var upWarning, upCritical: Double
    public var latencyWarning, latencyCritical: Double

    public init(usageWarning: Double, usageCritical: Double, downWarning: Double, downCritical: Double,
                upWarning: Double, upCritical: Double, latencyWarning: Double, latencyCritical: Double) {
        self.usageWarning = usageWarning; self.usageCritical = usageCritical
        self.downWarning = downWarning; self.downCritical = downCritical
        self.upWarning = upWarning; self.upCritical = upCritical
        self.latencyWarning = latencyWarning; self.latencyCritical = latencyCritical
    }

    /// 缺省：用量 50 / 80 %，下行 10 / 50 MB/s，上行 2 / 10 MB/s，延迟 100 / 300 ms。
    public static let standard = LevelThresholds(
        usageWarning: 50, usageCritical: 80, downWarning: 10_000_000, downCritical: 50_000_000,
        upWarning: 2_000_000, upCritical: 10_000_000, latencyWarning: 100, latencyCritical: 300)

    public func usage(_ percent: Double) -> UsageLevel {
        .percent(percent, warning: usageWarning, critical: usageCritical)
    }

    public func download(_ bytesPerSecond: Double) -> UsageLevel {
        .atLeast(bytesPerSecond, warning: downWarning, critical: downCritical)
    }

    public func upload(_ bytesPerSecond: Double) -> UsageLevel {
        .atLeast(bytesPerSecond, warning: upWarning, critical: upCritical)
    }

    /// 拨测：失败（3）恒高、超时（2）恒中、正常（1）按延迟判档；无读数（0）为 nil，显示主题灰。
    public func probe(statusCode: Int, latencyMs: Double?) -> UsageLevel? {
        switch statusCode {
        case 3: return .high
        case 2: return .medium
        case 1: return latencyMs.map { .atLeast($0, warning: latencyWarning, critical: latencyCritical) } ?? .low
        default: return nil
        }
    }
}

/// 菜单栏取色规则（TrayItemView 与设置页预览共用），返回 0xRRGGBB；UI 层再按菜单栏底色做可读性校正。
public enum TrayTint {
    /// 读数文字：带档读数按档取色；无档读数用块色，无块色为 nil（系统标签色）；文案行与单位恒为 nil。
    public static func text(_ part: TraySnapshot.TextPart, block: UInt32?, palette: ThemePalette) -> UInt32? {
        if part.role == .dim || part.isUnit { return nil }
        return part.level.map { $0.hex(in: palette, block: block) } ?? block
    }

    /// 图形（曲线、柱、图标、拨测状态点）：有档按档取色；无档用块色，再无用主题回退色（强调色 / 中性色 / 灰）。
    public static func graphic(_ level: UsageLevel?, block: UInt32?, palette: ThemePalette,
                               fallback: KeyPath<ThemePalette, UInt32>) -> UInt32 {
        level.map { $0.hex(in: palette, block: block) } ?? block ?? palette[keyPath: fallback]
    }
}

/// 速率文字：≥ 1 MB/s 用 MB/s，否则 KB/s（十进制，一位小数）。
public func networkRate(_ bytesPerSecond: Double) -> String {
    let megabytes = bytesPerSecond >= 1_000_000
    return String(format: "%.1f %@/s", bytesPerSecond / (megabytes ? 1_000_000 : 1_000), megabytes ? "MB" : "KB")
}

extension MetricReading {
    /// 百分比读数：数值（带用量档）+「%」单位，柱占比 = value / 100。
    public static func percent(_ value: Double, series: [Double], thresholds: LevelThresholds) -> MetricReading {
        MetricReading(parts: [TraySnapshot.TextPart(String(format: "%.0f", value), level: thresholds.usage(value)),
                              TraySnapshot.TextPart("%", unit: true)],
                      fraction: value / 100, series: series)
    }

    /// 网速读数：↓ / ↑ 各按下行 / 上行阈值判档；上下行（netBoth）下行在前，曲线 series = 上行、downSeries = 下行。
    public static func netRate(_ metric: Metric, down: Double, up: Double, downSeries: [Double], upSeries: [Double],
                               thresholds: LevelThresholds) -> MetricReading {
        let downPart = TraySnapshot.TextPart("↓ " + networkRate(down), role: .down, level: thresholds.download(down))
        let upPart = TraySnapshot.TextPart("↑ " + networkRate(up), role: .up, level: thresholds.upload(up))
        switch metric {
        case .netDown: return MetricReading(parts: [downPart], series: downSeries)
        case .netUp: return MetricReading(parts: [upPart], series: upSeries)
        default: return MetricReading(parts: [downPart, TraySnapshot.TextPart(" "), upPart], series: upSeries, downSeries: downSeries)
        }
    }
}
