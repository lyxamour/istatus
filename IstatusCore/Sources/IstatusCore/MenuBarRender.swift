import Foundation

/// 菜单栏按配置渲染的纯逻辑：每个菜单栏项一个状态项，展示块按配置顺序横向排开。
public enum MenuBarRender {
    /// 展示块在状态项内的横坐标与宽度。
    public struct BlockFrame: Equatable {
        public let blockID: UUID
        public let x: CGFloat
        public let width: CGFloat
    }

    /// 同一状态项内相邻两块内容之间的固定间距（块间不留内边距，只留这一段）。
    public static let blockGap: CGFloat = 5

    /// 块内左右边距：只在状态项两端留（左 4、右 10，同单块托盘稿），块与块相接一侧为 0。
    public static func padding(index: Int, count: Int) -> (leading: CGFloat, trailing: CGFloat) {
        (index == 0 ? 4 : 0, index == count - 1 ? 10 : 0)
    }

    /// 一个状态项的计划：块按配置顺序，length 为各块宽度与块间距之和。
    public struct ItemPlan: Equatable {
        public let itemID: UUID
        public let blocks: [BlockFrame]
        public var length: CGFloat { blocks.last.map { $0.x + $0.width } ?? 0 }
        /// 块间分隔线横坐标：块间距的中线。
        public var dividers: [CGFloat] { blocks.dropFirst().map { $0.x - MenuBarRender.blockGap / 2 } }
    }

    /// 块宽：配置宽度 > 0 用配置值，否则用 autoWidths（UI 层按内容量得的宽度）；相邻块间隔 blockGap。
    public static func plan(_ config: MenuBarConfig, autoWidths: [UUID: CGFloat]) -> [ItemPlan] {
        config.items.map { item in
            var x: CGFloat = 0
            let blocks = item.blocks.map { block in
                let width = block.width > 0 ? CGFloat(block.width) : autoWidths[block.id] ?? 0
                defer { x += width + blockGap }
                return BlockFrame(blockID: block.id, x: x, width: width)
            }
            return ItemPlan(itemID: item.id, blocks: blocks)
        }
    }

    /// 状态项固定自动保存名（⌘ 拖动后系统按此名记住位置）。
    public static func autosaveName(for itemID: UUID) -> String { "istatus.item.\(itemID.uuidString)" }

    /// 一个展示块的绘制模型：快照 + 块自己的颜色（nil = 跟随主题）、字号、行数与对齐。
    public struct BlockModel: Equatable {
        public let snapshot: TraySnapshot
        public let colorHex: UInt32?
        public let fontSize: CGFloat
        public let lines: BlockLines
        public let alignment: BlockAlignment
    }

    /// 无读数时显示文案 + 「—」。网络上下行两行：第一行上行、第二行下行，不显示文案。
    public static func model(for block: DisplayBlock, reading: MetricReading?) -> BlockModel {
        let snapshot = reading.map { reading in
            if block.metric == .netBoth, block.lines == .two {
                return TraySnapshot(top: reading.parts.filter { $0.role == .up },
                                    bottom: reading.parts.filter { $0.role == .down }, spark: spark(block, reading))
            }
            return TraySnapshot(top: block.label.isEmpty ? [] : [TraySnapshot.TextPart(block.label, role: .dim)],
                                bottom: reading.parts, spark: spark(block, reading))
        } ?? .placeholder(block.label)
        return BlockModel(snapshot: snapshot, colorHex: block.colorHex, fontSize: CGFloat(block.fontSize),
                          lines: block.lines, alignment: block.alignment)
    }

    private static func spark(_ block: DisplayBlock, _ reading: MetricReading) -> TraySnapshot.Spark {
        switch block.form {
        case .text:
            guard let status = reading.probeStatus else { return .hidden }
            return .probe(status: status, text: reading.parts.map(\.text).joined())
        case .sparkline, .column, .area:
            let style: TraySnapshot.SeriesStyle = block.form == .column ? .columns : block.form == .area ? .area : .line
            if let status = reading.probeStatus {
                return .probeLine(reading.series, status: status, text: reading.parts.map(\.text).joined(), style: style)
            }
            if let down = reading.downSeries { return .dual(up: reading.series, down: down, style: style) }
            return .line(reading.series, style: style)
        case .bar, .ring:
            // 上下行：两向各自的最新值按共同刻度折成占比
            if let down = reading.downSeries {
                let (up, dn) = mirrored(up: reading.series, down: down, count: .max)
                let fractions = (up: up.last ?? 0, down: dn.last ?? 0)
                return block.form == .bar ? .dualBar(up: fractions.up, down: fractions.down) : .dualRing(up: fractions.up, down: fractions.down)
            }
            return block.form == .bar ? .bar(fraction: reading.fraction) : .ring(fraction: reading.fraction)
        case .icon: return .icon(symbol: block.metric.symbol)
        }
    }

    /// 菜单栏折线 / 面积图的点：AppKit 非翻转坐标（y 向上），按 lo…hi 归一，上下各留 1.5 边距，数值越大点越高。
    public static func linePoints(_ data: [Double], in rect: CGRect, lo: Double, hi: Double) -> [CGPoint] {
        guard data.count > 1 else { return [] }
        let span = max(hi - lo, 0.001)
        let step = rect.width / CGFloat(data.count - 1)
        return data.enumerated().map { i, v in
            CGPoint(x: rect.minX + CGFloat(i) * step, y: rect.minY + 1.5 + CGFloat((v - lo) / span) * (rect.height - 3))
        }
    }

    /// 上下行镜像图几何（菜单栏、下拉、设置预览共用）：两序列取末尾 count 个样本（按末尾对齐），共用一个刻度
    /// （两者窗内的较大值），返回各自的高度占比（0…1，负值按 0）；上行画在中线上方、下行画在中线下方。
    public static func mirrored(up: [Double], down: [Double], count: Int) -> (up: [Double], down: [Double]) {
        let n = min(count, up.count, down.count)
        let u = up.suffix(n).map { max(0, $0) }, d = down.suffix(n).map { max(0, $0) }
        let scale = (u + d).max() ?? 0
        let norm = { (values: [Double]) in values.map { scale > 0 ? $0 / scale : 0 } }
        return (norm(u), norm(d))
    }

    /// 柱状图几何（菜单栏、下拉、设置预览共用）：各序列取末尾 count 个样本（按末尾对齐，新的在右），
    /// 同列多序列堆叠；按 ceiling（nil = 窗内最大列和）归一。返回每列各序列的高度占比，负值按 0，单段上限 1。
    public static func columns(_ series: [[Double]], count: Int, ceiling: Double? = nil) -> [[Double]] {
        guard let shortest = series.map(\.count).min(), count > 0 else { return [] }
        let n = min(count, shortest)
        let rows = (0..<n).map { i in series.map { max(0, $0[$0.count - n + i]) } }
        let scale = ceiling ?? rows.map { $0.reduce(0, +) }.max() ?? 0
        return rows.map { row in row.map { scale > 0 ? min($0 / scale, 1) : 0 } }
    }
}

extension Metric {
    /// 「图标」形式用的 SF Symbol。
    public var symbol: String {
        switch self {
        case .cpuUsage: return "cpu"
        case .gpuUsage: return "square.stack.3d.up"
        case .memUsage: return "memorychip"
        case .memPressure: return "gauge.with.dots.needle.50percent"
        case .diskUsage: return "internaldrive"
        case .diskIO: return "arrow.up.arrow.down"
        case .netDown: return "arrow.down"
        case .netUp: return "arrow.up"
        case .netBoth: return "network"
        case .loadOne: return "chart.bar"
        case .probeRTT: return "dot.radiowaves.left.and.right"
        case .clockTime: return "clock"
        }
    }
}

/// 一个指标的当前读数（UI 层从 Store 取数后格式化）：下行文字、柱占比（0…1）、曲线（双序列指标另带 downSeries）、拨测状态。
public struct MetricReading: Equatable {
    public var parts: [TraySnapshot.TextPart]
    public var fraction: Double
    public var series: [Double]
    public var downSeries: [Double]?
    /// 拨测状态点：0 无读数 / 1 正常 / 2 超时 / 3 失败；nil = 非拨测指标
    public var probeStatus: Int?

    public init(parts: [TraySnapshot.TextPart], fraction: Double = 0, series: [Double] = [],
                downSeries: [Double]? = nil, probeStatus: Int? = nil) {
        self.parts = parts
        self.fraction = fraction
        self.series = series
        self.downSeries = downSeries
        self.probeStatus = probeStatus
    }
}
