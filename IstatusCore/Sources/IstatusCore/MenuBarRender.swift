import Foundation

/// 菜单栏按配置渲染的纯逻辑：每个菜单栏项一个状态项，展示块按配置顺序横向排开。
public enum MenuBarRender {
    /// 展示块在状态项内的横坐标与宽度。
    public struct BlockFrame: Equatable {
        public let blockID: UUID
        public let x: CGFloat
        public let width: CGFloat
    }

    /// 块内左右边距：只在状态项两端留（左 4、右 10，同单块托盘稿），块与块相接一侧为 0。
    public static func padding(index: Int, count: Int) -> (leading: CGFloat, trailing: CGFloat) {
        (index == 0 ? 4 : 0, index == count - 1 ? 10 : 0)
    }

    /// 一个状态项的计划：块按配置顺序，length 为各块宽度与块间距之和。
    public struct ItemPlan: Equatable {
        public let itemID: UUID
        public let blocks: [BlockFrame]
        public var length: CGFloat { blocks.last.map { $0.x + $0.width } ?? 0 }
    }

    /// 块宽：配置宽度 > 0 用配置值，否则用 autoWidths（UI 层按内容量得的宽度）；相邻块间隔 blockGap。
    public static func plan(_ config: MenuBarConfig, autoWidths: [UUID: CGFloat]) -> [ItemPlan] {
        config.items.map { item in
            var x: CGFloat = 0
            let blocks = item.blocks.map { block in
                let width = block.width > 0 ? CGFloat(block.width) : autoWidths[block.id] ?? 0
                defer { x += width + config.blockGap }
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
        // nil 文案 = 跟随默认（时间块为旗帜 + 国名 / 城市名），随语言实时变化；空串 = 不显示
        let label = block.metric == .clockTime
            ? ClockSettings.displayLabel(block.label, clock: block.clock)
            : block.label ?? block.metric.defaultLabel
        let snapshot = reading.map { raw in
            var reading = raw
            // 自动宽度的左对齐双行不预留数字位，避免补位变成块间空白。
            let compact = block.width == 0 && block.lines == .two && block.alignment == .leading
                && (block.metric == .netBoth || (!label.isEmpty && block.form != .icon))
            if !compact, let digits = templateDigits(block.metric) {
                reading.parts = reading.parts.map { part in
                    part.isUnit || part.role == .dim ? part
                        : TraySnapshot.TextPart(fixedWidth(part.text, digits: digits), role: part.role, level: part.level)
                }
            }
            if block.metric == .netBoth, block.lines == .two {
                return TraySnapshot(top: reading.parts.filter { $0.role == .up },
                                    bottom: reading.parts.filter { $0.role == .down }, spark: spark(block, reading))
            }
            // Icon form: the glyph replaces the label
            return TraySnapshot(top: label.isEmpty || block.form == .icon ? [] : [TraySnapshot.TextPart(label, role: .dim)],
                                bottom: reading.parts, spark: spark(block, reading))
        } ?? .placeholder(label)
        let aligned: TraySnapshot
        if block.lines == .two && block.alignment == .leading && !snapshot.top.isEmpty && !snapshot.bottom.isEmpty {
            func movePadding(_ parts: [TraySnapshot.TextPart]) -> [TraySnapshot.TextPart] {
                guard let first = parts.first else { return parts }
                let padding = first.text.prefix { $0 == "\u{2007}" }
                guard !padding.isEmpty else { return parts }
                let value = TraySnapshot.TextPart(String(first.text.dropFirst(padding.count)), role: first.role, unit: first.isUnit, level: first.level)
                let trailing = TraySnapshot.TextPart(String(padding), role: first.role, unit: first.isUnit, level: first.level)
                return [value] + parts.dropFirst() + [trailing]
            }
            aligned = TraySnapshot(top: movePadding(snapshot.top), bottom: movePadding(snapshot.bottom), spark: snapshot.spark)
        } else {
            aligned = snapshot
        }
        return BlockModel(snapshot: aligned, colorHex: block.colorHex, fontSize: CGFloat(block.fontSize),
                          lines: block.lines, alignment: block.alignment)
    }

    private static func spark(_ block: DisplayBlock, _ reading: MetricReading) -> TraySnapshot.Spark {
        switch block.form {
        case .text:
            guard let status = reading.probeStatus else { return .hidden }
            return .probe(status: status, text: reading.parts.map(\.text).joined())
        case .sparkline, .column, .area:
            // Series are handed to the drawing layer as 0…1 fractions of the metric's scale (see `scaled`).
            let style: TraySnapshot.SeriesStyle = block.form == .column ? .columns : block.form == .area ? .area : .line
            let series = scaled(reading.series, ceiling: reading.ceiling)
            if let status = reading.probeStatus {
                return .probeLine(series, status: status, text: reading.parts.map(\.text).joined(), style: style)
            }
            if let down = reading.downSeries {
                // Up and down share one scale: the larger window peak plus headroom
                let top = ((reading.series + down).max() ?? 0) * headroom
                return .dual(up: scaled(reading.series, ceiling: top), down: scaled(down, ceiling: top), style: style)
            }
            return .line(series, style: style)
        case .bar, .ring:
            // 上下行：两向各自的最新值按共同刻度折成占比
            if let down = reading.downSeries {
                let (up, dn) = mirrored(up: reading.series, down: down, count: .max)
                let fractions = (up: up.last ?? 0, down: dn.last ?? 0)
                return block.form == .bar ? .dualBar(up: fractions.up, down: fractions.down) : .dualRing(up: fractions.up, down: fractions.down)
            }
            return block.form == .bar ? .bar(fraction: reading.fraction) : .ring(fraction: reading.fraction)
        case .icon: return .icon(symbol: block.metric.symbol)
        case .stacked: return .hidden // 堆积柱只给网络下拉条目，展示块不会出现
        }
    }

    /// Headroom over the window peak for metrics without a fixed scale (rates, latency), so a flat signal is not drawn full height.
    public static let headroom = 1.15

    /// 菜单栏曲线取 60s 窗口末 13 点（图宽 36px ÷ 3px/点，同旧托盘快照）；各模块读数与拨测延迟历史共用。
    public static let sparkPointCount = 13

    /// Series as 0…1 fractions: `ceiling` is a fixed scale top (100 for percentages, core count for load);
    /// nil scales to the window peak × `headroom`. Negative values count as 0; an all-zero window stays 0.
    public static func scaled(_ values: [Double], ceiling: Double?) -> [Double] {
        let top = ceiling ?? (values.max() ?? 0) * headroom
        return values.map { top > 0 ? min(max($0, 0) / top, 1) : 0 }
    }

    /// Number of digits a metric's reading is padded to, so a block's width does not jump with the value
    /// (`100` for percentages, `999` for latency, `99.9` / `120` for compact rates). nil = no padding.
    public static func templateDigits(_ metric: Metric) -> Int? {
        switch metric {
        case .cpuUsage, .gpuUsage, .memUsage, .diskUsage, .netDown, .netUp, .netBoth, .probeRTT: return 3
        default: return nil
        }
    }

    /// Left-pads a reading with figure spaces (U+2007, one digit wide in monospaced-digit fonts) up to `digits` digits.
    /// Text without digits (`失败`, `—`) is unchanged.
    /// shortcut: pads by digit count only, so `2.4` and `120` differ by one decimal point's width; measure a template string if that shows.
    public static func fixedWidth(_ text: String, digits: Int) -> String {
        let count = text.filter(\.isNumber).count
        guard count > 0, count < digits else { return text }
        return String(repeating: "\u{2007}", count: digits - count) + text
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

    /// 堆积柱网卡色板（色相互异的固定 8 色，One Dark 系）；App 层自行映射到 SwiftUI Color。
    public static let stackedPalette: [UInt32] = [0x61afef, 0x98c379, 0xe5c07b, 0xc678dd, 0x56b6c2, 0xe06c75, 0xd19a66, 0x61d345]

    /// 网卡配色：按接口名的稳定哈希（DJB）取色板，进程重启不变。
    public static func interfaceColor(_ name: String) -> UInt32 {
        var hash: UInt64 = 5381
        for byte in name.utf8 { hash = hash &* 33 &+ UInt64(byte) }
        return stackedPalette[Int(hash % UInt64(stackedPalette.count))]
    }

    /// 堆积柱槽桶化（网络下拉）：把各网卡上下行时间序列按时间桶进 slots 个槽（槽内取最后一个样本），
    /// 超窗样本钳进最旧槽不丢弃（min 钳位），未来时间戳（时钟偏差）按最新槽算；上下行共用一个刻度
    /// （窗内槽合计较大者），保证两半可比。返回每槽各网卡的值（nil = 该槽无样本）与刻度。
    /// 需要 `window > 0`。
    public static func stackedColumns(interfaces: [(name: String, up: [(Date, Double)], down: [(Date, Double)])],
                                      window: TimeInterval, now: Date, slots: Int)
        -> (slotValues: (up: [[Double?]], down: [[Double?]]), scale: Double) {
        // 按时间槽桶化；样本按时间升序，后写覆盖 = 槽内最新
        func bucket(_ points: [(Date, Double)]) -> [Double?] {
            var buckets: [Double?] = .init(repeating: nil, count: slots)
            let slotDuration = window / TimeInterval(slots)
            for (date, value) in points {
                let age = max(0, now.timeIntervalSince(date))
                let index = slots - 1 - min(Int(age / slotDuration), slots - 1)
                buckets[index] = value
            }
            return buckets
        }
        let ups = interfaces.map { bucket($0.up) }
        let downs = interfaces.map { bucket($0.down) }
        let totals = (0..<slots).map { s in max(ups.compactMap { $0[s] }.reduce(0, +), downs.compactMap { $0[s] }.reduce(0, +)) }
        return ((ups, downs), totals.max() ?? 0)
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

    /// 预览条示例读数（设置页不接实时数据）。
    public var sampleValue: String {
        switch self {
        case .cpuUsage: return "23%"
        case .gpuUsage: return "8%"
        case .memUsage: return "61%"
        case .memPressure: return L10n.str("正常")
        case .diskUsage: return "48%"
        case .diskIO: return "1.2M"
        case .netDown: return "↓2.4M"
        case .netUp: return "↑120K"
        case .netBoth: return "↓2.4M ↑120K"
        case .loadOne: return "2.15"
        case .probeRTT: return "18ms"
        case .clockTime: return "12:00"
        }
    }

    /// 示例读数的用量（0…100；拨测为毫秒），只用于预览判档（同原型 METRICS.val）。
    public var sampleUsage: Int {
        switch self {
        case .cpuUsage: return 23
        case .gpuUsage: return 8
        case .memUsage: return 61
        case .memPressure: return 30
        case .diskUsage: return 48
        case .diskIO: return 20
        case .netDown, .netBoth: return 40
        case .netUp: return 10
        case .loadOne: return 45
        case .probeRTT: return 18
        case .clockTime: return 0
        }
    }

    /// 示例读数分段：上下行拆成下行 / 上行两段，供 MenuBarRender.model 分行；
    /// 各段带负载档，判档用与运行时读数同一套阈值函数（预览配色 = 菜单栏配色）。
    public func sampleParts(_ t: LevelThresholds) -> [TraySnapshot.TextPart] {
        let down = TraySnapshot.TextPart("↓2.4M", role: .down, level: t.download(2_400_000))
        let up = TraySnapshot.TextPart("↑120K", role: .up, level: t.upload(120_000))
        switch self {
        case .netDown: return [down]
        case .netUp: return [up]
        case .netBoth: return [down, TraySnapshot.TextPart(" "), up]
        case .memPressure: return [TraySnapshot.TextPart(sampleValue, level: .memoryPressure(1))]
        case .diskIO, .clockTime: return [TraySnapshot.TextPart(sampleValue)]
        case .probeRTT: return [TraySnapshot.TextPart(sampleValue, level: t.probe(statusCode: 1, latencyMs: Double(sampleUsage)))]
        case .cpuUsage, .gpuUsage, .memUsage, .diskUsage, .loadOne:
            return [TraySnapshot.TextPart(sampleValue, level: t.usage(Double(sampleUsage)))]
        }
    }

    /// 预览条示例读数（含序列、占比、拨测状态），经 MenuBarRender.model 得到与菜单栏同构的快照。
    public func sampleReading(_ t: LevelThresholds) -> MetricReading {
        let wave: [Double] = [0.3, 0.55, 0.4, 0.7, 0.2, 0.5, 0.65, 0.45, 0.8, 0.35, 0.6, 0.4, 0.5]
        let scale = Double(sampleUsage)
        return MetricReading(parts: sampleParts(t), fraction: Double(sampleUsage) / 100,
                             series: hasHistory ? wave.map { $0 * scale } : [],
                             downSeries: self == .netBoth ? wave.reversed().map { $0 * scale } : nil,
                             probeStatus: self == .probeRTT ? 1 : nil)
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
    /// Fixed scale top for the series (100 for percentages, max(cores, peak) for load); nil = window peak × headroom.
    public var ceiling: Double?

    public init(parts: [TraySnapshot.TextPart], fraction: Double = 0, series: [Double] = [],
                downSeries: [Double]? = nil, probeStatus: Int? = nil, ceiling: Double? = nil) {
        self.parts = parts
        self.fraction = fraction
        self.series = series
        self.downSeries = downSeries
        self.probeStatus = probeStatus
        self.ceiling = ceiling
    }
}

/// 展示块读数的窄接口（候选 1）：各模块在 Store 旁实现「按块取自己的读数」，App 只装配提供者、
/// 按块取读数，不再持有逐指标的巨型 switch。
public protocol BlockReadingProviding {
    /// 返回本模块指标的展示块读数；非本模块指标返回 nil（App 依次询问各提供者，第一个非 nil 即用）。
    func blockReading(_ block: DisplayBlock, thresholds: LevelThresholds) -> MetricReading?
}
