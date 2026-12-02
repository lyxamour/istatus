import Foundation

/// 托盘两行视图的视图模型快照：菜单栏刷新按「快照相等性」去重（数值不变但曲线推进 → 快照不等 → 重绘）。
/// 纯值类型、Foundation-only，供 IstatusCoreTests 直接测相等性；UI 层（App）负责把快照画成 NSView。
public struct TraySnapshot: Equatable {
    /// 颜色角色：ink 正文 / dim 弱化（模块名、单位）/ up 琥珀上行 / down 绿色下行；UI 层映射到具体色值。
    public enum Role: Equatable {
        case ink, dim, up, down
    }

    public struct TextPart: Equatable {
        public let text: String
        public let role: Role
        /// true = 单位小字（比数值小一号、弱化）
        public let isUnit: Bool

        public init(_ text: String, role: Role = .ink, unit: Bool = false) {
            self.text = text
            self.role = role
            self.isUnit = unit
        }
    }

    /// 迷你图变体（tray-B-final.html）：line 面积/纯折线、dual 上下行双波同格交叠、
    /// blocks RAM 记忆块阵、bar GPU 细条、pins 磁盘读写双针、hidden 不画图。
    public enum Spark: Equatable {
        case line([Double], filled: Bool)
        case dual(up: [Double], down: [Double])
        case blocks(usedFraction: Double)
        case bar(fraction: Double)
        case pins(write: Double, read: Double)
        case probe(status: Int, text: String)
        /// 拨测块「曲线」形式：左侧延迟曲线，读数旁仍带状态点
        case probeLine([Double], status: Int, text: String)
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

    /// 无读数占位快照：模块名 + 「—」，不画图。
    public static func placeholder(_ label: String) -> TraySnapshot {
        TraySnapshot(top: [TextPart(label, role: .dim)], bottom: [TextPart("—")], spark: .hidden)
    }
}

extension TraySnapshot.Spark {
    /// 读数旁的拨测状态点与读数文字（.probe / .probeLine）；其它形式为 nil。
    public var probeDot: (status: Int, text: String)? {
        switch self {
        case .probe(let status, let text), .probeLine(_, let status, let text): return (status, text)
        default: return nil
        }
    }
}
