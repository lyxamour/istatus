import Foundation

/// 托盘两行视图的视图模型快照：菜单栏刷新按「快照相等性」去重（数值不变但曲线推进 → 快照不等 → 重绘）。
/// 纯值类型、Foundation-only，供 IstatusCoreTests 直接测相等性；UI 层（App）负责把快照画成 NSView。
public struct TraySnapshot: Equatable {
    /// 文字角色：ink 读数 / dim 弱化（模块名）/ up 上行读数 / down 下行读数（两行网速按方向分行）；颜色见 TrayTint。
    public enum Role: Equatable {
        case ink, dim, up, down
    }

    public struct TextPart: Equatable {
        public let text: String
        public let role: Role
        /// true = 单位小字（比数值小一号、弱化）
        public let isUnit: Bool
        /// 负载档（nil = 不按负载着色）
        public let level: UsageLevel?

        public init(_ text: String, role: Role = .ink, unit: Bool = false, level: UsageLevel? = nil) {
            self.text = text
            self.role = role
            self.isUnit = unit
            self.level = level
        }
    }

    /// 序列画法：曲线（折线）、面积图（折线 + 下方填充）、柱状图（每个样本一根柱，新的在右）。
    public enum SeriesStyle: Equatable {
        case line, area, columns
    }

    /// 迷你图变体（tray-B-final.html）：line 单序列、dual 上下行双序列（柱状图 / 面积图以中线上下镜像，曲线同一坐标轴）、
    /// blocks RAM 记忆块阵、bar 进度细条、ring 环形、pins 磁盘读写双针、hidden 不画图。
    public enum Spark: Equatable {
        case line([Double], style: SeriesStyle)
        case dual(up: [Double], down: [Double], style: SeriesStyle = .line)
        case blocks(usedFraction: Double)
        case bar(fraction: Double)
        case ring(fraction: Double)
        /// 上下行进度条：两根半高细条，上行在上、下行在下（占比按共同刻度）
        case dualBar(up: Double, down: Double)
        /// 上下行环形：同心双环，外环下行、内环上行（占比按共同刻度）
        case dualRing(up: Double, down: Double)
        case pins(write: Double, read: Double)
        case probe(status: Int, text: String)
        /// 拨测块序列形式（曲线 / 面积图 / 柱状图）：左侧延迟序列，读数旁仍带状态点
        case probeLine([Double], status: Int, text: String, style: SeriesStyle = .line)
        /// 展示块「图标」形式：SF Symbol 名
        case icon(symbol: String)
        case hidden
    }

    /// 第一行：模块名（NET 行内追加琥珀上行值）
    public let top: [TextPart]
    /// 第二行：带单位数值（NET 为绿色下行 + MB/s）
    public let bottom: [TextPart]
    public let spark: Spark

    public init(top: [TextPart], bottom: [TextPart], spark: Spark) {
        self.top = top
        self.bottom = bottom
        self.spark = spark
    }

    /// 图形取色用的负载档：给定方向时取该方向读数的档，否则取全部读数中最高的档；无档为 nil。
    public func level(_ role: Role? = nil) -> UsageLevel? {
        (top + bottom).filter { role == nil || $0.role == role }.compactMap(\.level).max()
    }

    /// 无读数占位快照：模块名 + 「—」，不画图。
    public static func placeholder(_ label: String) -> TraySnapshot {
        TraySnapshot(top: [TextPart(label, role: .dim)], bottom: [TextPart("—")], spark: .hidden)
    }
}

extension TraySnapshot.Spark {
    /// 读数旁的拨测状态点与读数文字（.probe / .probeLine）；其它形式为 nil。
    public var probeDot: (status: Int, text: String)? {
        switch self {
        case .probe(let status, let text), .probeLine(_, let status, let text, _): return (status, text)
        default: return nil
        }
    }
}
