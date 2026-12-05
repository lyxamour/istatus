import AppKit
import Combine
import IstatusCore
import CPU
import RAM
import Net
import Load
import Disk
import GPU
import Probe
import Brightness
import KeepAwake

// 波次 1（内存 hard-push）：合并下拉面板的 AppKit 实现（无 SwiftUI 树，NSHosting 占常驻内存大头）。
// 规格 = DropdownPanel.swift 的 SwiftUI 版（波 3 才迁设置页预览，该文件原样保留）；语义件（PanelMetrics /
// CombinedCard / UsageLevel / MenuBarRender 判档与几何）照用，不重造。
// 数据刷新：Combine 订阅各 Store（objectWillChange → 下一 runloop 合并一次重排）；弹窗关闭时不再排重绘。

// 版式常量（SwiftUI 版 CombinedPanel.width / entryWidth 的 AppKit 对位）。
enum DropdownPanelUI {
    static let width: CGFloat = 380
    static func entryWidth(_ row: [DropdownEntry]) -> CGFloat {
        let content = width - 2 * PanelMetrics.cardPadding
        return row.count == 2 || row.first?.columns == 1 ? (content - PanelMetrics.blockSpacing) / 2 : content
    }
}

// MARK: - 取色 / 字体（ThemePalette → NSColor，同 main.swift Theme 的映射）

private func akHex(_ value: UInt32, alpha: Double = 1) -> NSColor {
    NSColor(hex: value & 0xffffff, alpha: alpha)
}

private var akPalette: ThemePalette { ThemeManager.shared.palette }

// line 高字节是 alpha（稿 rgba 描边）
private var akLine: NSColor { akHex(akPalette.line, alpha: Double(akPalette.line >> 24) / 255) }
private var akBlock: NSColor { akHex(akPalette.block, alpha: 0.76) }
private var akAccent: NSColor { akHex(akPalette.accent) }
private var akTrack: NSColor { akHex(akPalette.track) }
private var akText: NSColor { akHex(akPalette.text) }
private var akSecondary: NSColor { akHex(akPalette.secondary) }

private func akFont(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
    .systemFont(ofSize: size, weight: weight)
}

private func akMono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
    .monospacedDigitSystemFont(ofSize: size, weight: weight)
}

private func akLabel(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular,
                     color: NSColor, mono: Bool = false, tracking: CGFloat = 0) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = mono ? akMono(size, weight) : akFont(size, weight)
    field.textColor = color
    field.lineBreakMode = .byTruncatingTail
    field.usesSingleLineMode = true
    if tracking != 0 { field.attributedStringValue = NSAttributedString(string: text, attributes: [.kern: tracking, .font: field.font!, .foregroundColor: color]) }
    return field
}

// MARK: - 档位取色（规则同 usageTint / netTint / probeColor：判档在 IstatusCore）

private func akLevelTint(_ level: UsageLevel?) -> NSColor {
    let palette = akPalette
    return akHex(level?.hex(in: palette) ?? palette.gray)
}

private func akUsageTint(_ percent: Double) -> NSColor {
    akLevelTint(UsageLevel.percent(percent,
                                   warning: Double(AppSettings.shared.warningThreshold),
                                   critical: Double(AppSettings.shared.criticalThreshold)))
}

private func akNetTint(_ rate: NetRate, up: Bool) -> NSColor {
    let thresholds = AppSettings.shared.levelThresholds
    return akLevelTint(up ? thresholds.upload(rate.upBytesPerSecond) : thresholds.download(rate.downBytesPerSecond))
}

private func akProbeTint(_ status: ProbeStatus?) -> NSColor {
    akLevelTint(AppSettings.shared.levelThresholds.probeLevel(status))
}

private func akCurveWindow() -> Int {
    UserDefaults.standard.object(forKey: "popover.curveWindow") as? Int ?? 60
}

// MARK: - 小组件

class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// 1pt 主题描边线（SwiftUI Divider().overlay(Theme.line)）
private final class DividerView: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 1) }
    override func draw(_ dirtyRect: NSRect) {
        akLine.setFill()
        NSRect(x: 0, y: bounds.midY - 0.5, width: bounds.width, height: 1).fill(using: .sourceOver)
    }
}

// 圆点（拨测状态、速率图例）
private final class DotView: NSView {
    var color: NSColor
    init(color: NSColor) {
        self.color = color
        super.init(frame: .zero)
        let side: CGFloat = 8
        widthAnchor.constraint(equalToConstant: side).isActive = true
        heightAnchor.constraint(equalToConstant: side).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5)).fill()
    }
}

// 展开箭头（右向，展开时旋 180 = 左向；同 SwiftUI rotationEffect 无动画）
private final class ChevronView: NSView {
    var angle: Double = 0 { didSet { needsDisplay = true } }
    private var color: NSColor
    init(color: NSColor) {
        self.color = color
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 8).isActive = true
        heightAnchor.constraint(equalToConstant: 12).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: bounds.midX - 1.5, y: bounds.minY + 2))
        path.line(to: NSPoint(x: bounds.midX + 1.5, y: bounds.midY))
        path.line(to: NSPoint(x: bounds.midX - 1.5, y: bounds.maxY - 2))
        // NSBezierPath 几何为 y 向上；本视图绘制旋 180 即展开态
        var flip = AffineTransform.identity
        flip.translate(x: bounds.midX, y: bounds.midY)
        flip.rotate(byRadians: CGFloat(-angle) * .pi / 180)
        flip.translate(x: -bounds.midX, y: -bounds.midY)
        path.transform(using: flip)
        path.lineWidth = 1.6
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
    }
}

// 竖排三点（⋮ kebab；SwiftUI 是 ellipsis 旋 90°）
private func verticalEllipsisImage(_ color: NSColor) -> NSImage {
    let image = NSImage(size: NSSize(width: 4, height: 12), flipped: false) { rect in
        color.setFill()
        for y in [CGFloat(2), 6, 10] {
            NSBezierPath(ovalIn: NSRect(x: rect.midX - 1.5, y: y - 1.5, width: 3, height: 3)).fill()
        }
        return true
    }
    image.isTemplate = false
    return image
}

// kebab 菜单每次展开时重取条目（曲线窗口单选态、跟随全局标签随配置变化）
private final class KebabMenuProvider: NSObject, NSMenuDelegate {
    let items: () -> [NSMenuItem]
    let menu = NSMenu()

    init(items: @escaping () -> [NSMenuItem]) {
        self.items = items
        super.init()
        menu.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        items().forEach { menu.addItem($0) }
    }
}

// kebab 按钮（自持 provider，保菜单活）
final class KebabButton: NSButton {
    private let provider: KebabMenuProvider

    init(items: @escaping () -> [NSMenuItem]) {
        provider = KebabMenuProvider(items: items)
        super.init(image: verticalEllipsisImage(akSecondary), target: nil, action: nil)
        isBordered = false
        menu = provider.menu
        widthAnchor.constraint(equalToConstant: 18).isActive = true
        heightAnchor.constraint(equalToConstant: 20).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
}

// 打开设置的按钮目标（SettingsWindowOpener 是 enum，不能直接当 NSButton target）
private final class OpenSettingsTarget: NSObject {
    static let shared = OpenSettingsTarget()
    @objc func open() { SettingsWindowOpener.open() }
}

// 胶囊小按钮（空态「打开设置」等）：无框 + 半透明胶囊底
private func capsuleButton(_ title: String, size: CGFloat, weight: NSFont.Weight, target: AnyObject?, action: Selector) -> NSButton {
    let button = NSButton(title: title, target: target, action: action)
    button.isBordered = false
    button.font = akFont(size, weight)
    button.wantsLayer = true
    button.layer?.backgroundColor = akSecondary.withAlphaComponent(0.12).cgColor
    button.layer?.cornerRadius = 11
    button.contentTintColor = akText
    let height = size + 8
    button.heightAnchor.constraint(equalToConstant: height).isActive = true
    return button
}

// 正文行（稿 `.r`）：13px 标签 … 右对齐值，等宽数字
private func akRow(_ label: String, _ value: String, valueColor: NSColor? = nil) -> NSView {
    let labelField = akLabel(label, size: PanelMetrics.rowFontSize, color: akText, mono: true)
    labelField.toolTip = label
    let valueField = akLabel(value, size: PanelMetrics.rowFontSize, color: valueColor ?? akText, mono: true)
    valueField.toolTip = value
    let spacer = NSView()
    spacer.setContentHuggingPriority(.init(1), for: .horizontal)
    let stack = NSStackView(views: [labelField, spacer, valueField])
    stack.orientation = .horizontal
    stack.distribution = .fill
    stack.spacing = 2
    return stack
}

// 24 细体数值 + 12 次色单位（bigValue）
private func bigValueLabel(_ number: String, _ unit: String?, _ color: NSColor?) -> NSTextField {
    let numberAttrs: [NSAttributedString.Key: Any] = [
        .font: akMono(PanelMetrics.bigNumberFontSize, .light),
        .foregroundColor: color ?? akText,
        .kern: PanelMetrics.bigNumberTracking,
    ]
    let out = NSMutableAttributedString(string: number, attributes: numberAttrs)
    if let unit, !unit.isEmpty {
        out.append(NSAttributedString(string: unit, attributes: [
            .font: akFont(PanelMetrics.headerFontSize),
            .foregroundColor: akSecondary,
        ]))
    }
    let field = NSTextField(labelWithAttributedString: out)
    field.lineBreakMode = .byTruncatingTail
    field.usesSingleLineMode = true
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return field
}

private func samplingLabel() -> NSTextField {
    akLabel(L10n.str("采样中…"), size: PanelMetrics.rowFontSize, color: akSecondary)
}

private func panelEmptyState(_ title: String, detail: String) -> NSView {
    let stack = NSStackView(views: [
        akLabel(title, size: PanelMetrics.rowFontSize, weight: .medium, color: akText),
        akLabel(detail, size: PanelMetrics.headerFontSize, color: akSecondary),
        capsuleButton(L10n.str("打开设置"), size: PanelMetrics.headerFontSize, weight: .medium,
                      target: OpenSettingsTarget.shared, action: #selector(OpenSettingsTarget.open)),
    ])
    stack.orientation = .vertical
    stack.spacing = 6
    stack.alignment = .centerX
    let wrap = FlippedView()
    wrap.addSubview(stack)
    stack.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
        stack.centerXAnchor.constraint(equalTo: wrap.centerXAnchor),
        stack.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 8),
        stack.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -8),
        stack.leadingAnchor.constraint(greaterThanOrEqualTo: wrap.leadingAnchor),
        stack.trailingAnchor.constraint(lessThanOrEqualTo: wrap.trailingAnchor),
    ])
    return wrap
}

private final class LegendLineView: NSView {
    let dashed: Bool
    let color: NSColor
    init(dashed: Bool, color: NSColor) {
        self.dashed = dashed
        self.color = color
        super.init(frame: .zero)
        widthAnchor.constraint(equalToConstant: 12).isActive = true
        heightAnchor.constraint(equalToConstant: 2).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 0, y: bounds.midY))
        path.line(to: NSPoint(x: 12, y: bounds.midY))
        path.lineWidth = 1.5
        if dashed { path.setLineDash([3, 2], count: 2, phase: 0) }
        color.setStroke()
        path.stroke()
    }
}

private func rateColumn(_ value: String, _ color: NSColor, _ label: String,
                        valueColor: NSColor? = nil, legend: RateLegend = .dot) -> NSView {
    let valueField = akLabel(value, size: PanelMetrics.rateNumberFontSize, weight: .light,
                             color: valueColor ?? akText, mono: true)
    valueField.alignment = .center
    let legendRow = NSStackView(views: [])
    legendRow.orientation = .horizontal
    legendRow.spacing = 5
    switch legend {
    case .dot: legendRow.addArrangedSubview(DotView(color: color))
    case .solid: legendRow.addArrangedSubview(LegendLineView(dashed: false, color: color))
    case .dashed: legendRow.addArrangedSubview(LegendLineView(dashed: true, color: color))
    }
    legendRow.addArrangedSubview(akLabel(label, size: PanelMetrics.headerFontSize, color: akSecondary))
    let column = NSStackView(views: [valueField, legendRow])
    column.orientation = .vertical
    column.spacing = 2
    column.alignment = .centerX
    let wrap = FlippedView()
    wrap.wantsLayer = true
    wrap.layer?.backgroundColor = akAccent.withAlphaComponent(0.08).cgColor
    wrap.layer?.cornerRadius = 7
    wrap.addSubview(column)
    column.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
        column.centerXAnchor.constraint(equalTo: wrap.centerXAnchor),
        column.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 6),
        column.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -6),
        column.leadingAnchor.constraint(greaterThanOrEqualTo: wrap.leadingAnchor, constant: 2),
        column.trailingAnchor.constraint(lessThanOrEqualTo: wrap.trailingAnchor, constant: -2),
    ])
    return wrap
}

// MARK: - 图形（Canvas → NSView draw，坐标同 SwiftUI Canvas 顶左原点，全部翻转视图）

private class GraphicView: FlippedView {
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: graphicHeight)
    }
    let graphicHeight: CGFloat
    init(height: CGFloat) {
        graphicHeight = height
        super.init(frame: .zero)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setAccessibilityElement(true)
    }
    required init?(coder: NSCoder) { fatalError() }
}

// 轻量曲线：折线 + 首序列填充（同 main.swift CurveCanvas），domain 缺省从 0 到窗内最大值
private final class CurveGraphView: GraphicView {
    var series: [[(Date, Double)]] = []
    var colors: [NSColor] = []
    var fillFirst = false
    var dashedFirst = false
    var domain: ClosedRange<Double>?
    override func draw(_ dirtyRect: NSRect) {
        let lines = series.filter { $0.count > 1 }
        guard !lines.isEmpty else { return }
        let dates = lines.flatMap { [$0[0].0, $0[$0.count - 1].0] }
        guard let minDate = dates.min(), let maxDate = dates.max(), maxDate > minDate else { return }
        let lo: Double
        let hi: Double
        if let domain {
            lo = domain.lowerBound
            hi = domain.upperBound
        } else {
            let values = lines.flatMap { $0.map(\.1) }
            let vmax = values.max() ?? 1
            lo = 0
            hi = vmax > 0 ? vmax : 1
        }
        func position(_ point: (Date, Double)) -> CGPoint {
            CGPoint(x: bounds.width * point.0.timeIntervalSince(minDate) / maxDate.timeIntervalSince(minDate),
                    y: bounds.height * (1 - (point.1 - lo) / (hi - lo)))
        }
        for (i, line) in lines.enumerated() {
            let color = colors[min(i, colors.count - 1)]
            let points = line.map(position)
            let path = NSBezierPath()
            path.move(to: points[0])
            points.dropFirst().forEach { path.line(to: $0) }
            if fillFirst && i == 0 {
                let area = path.copy() as! NSBezierPath
                area.line(to: CGPoint(x: points[points.count - 1].x, y: bounds.height))
                area.line(to: CGPoint(x: points[0].x, y: bounds.height))
                area.close()
                color.withAlphaComponent(0.15).setFill()
                area.fill()
            }
            path.lineWidth = 1.5
            if dashedFirst && i == 0 { path.setLineDash([3, 2], count: 2, phase: 0) }
            color.setStroke()
            path.stroke()
        }
    }
}

// 上下行镜像图：中线上上行、中线下下行，占比已按共同刻度归一（MenuBarRender.mirrored）
private final class MirroredGraphView: GraphicView {
    var up: [Double] = []
    var down: [Double] = []
    var upColor: NSColor = .clear
    var downColor: NSColor = .clear
    var columns = false
    override func draw(_ dirtyRect: NSRect) {
        let mid = bounds.height / 2
        if columns {
            let slots = 60
            let slot = bounds.width / CGFloat(slots)
            let n = min(slots, up.count)
            for i in 0..<n {
                let x = bounds.width - CGFloat(n - i) * slot
                let (u, d) = (up[up.count - n + i], down[down.count - n + i])
                let w = max(1, slot - 1.5)
                let hu = max(0.5, CGFloat(u) * mid)
                let hd = max(0.5, CGFloat(d) * mid)
                upColor.setFill()
                NSRect(x: x, y: mid - hu, width: w, height: hu).fill(using: .sourceOver)
                downColor.setFill()
                NSRect(x: x, y: mid, width: w, height: hd).fill(using: .sourceOver)
            }
            return
        }
        guard up.count > 1 else { return }
        let step = bounds.width / CGFloat(up.count - 1)
        for (values, color, sign) in [(up, upColor, CGFloat(-1)), (down, downColor, CGFloat(1))] {
            let points = values.enumerated().map { CGPoint(x: CGFloat($0.offset) * step, y: mid + sign * CGFloat($0.element) * mid) }
            let area = NSBezierPath()
            area.move(to: points[0])
            points.forEach { area.line(to: $0) }
            area.line(to: CGPoint(x: points[points.count - 1].x, y: mid))
            area.line(to: CGPoint(x: points[0].x, y: mid))
            area.close()
            color.withAlphaComponent(0.15).setFill()
            area.fill()
            let line = NSBezierPath()
            line.move(to: points[0])
            points.dropFirst().forEach { line.line(to: $0) }
            line.lineWidth = 1.5
            line.lineJoinStyle = .round
            color.setStroke()
            line.stroke()
        }
    }
}

// 柱状图：每样本一柱（最多 60，新的在右），多序列同列堆叠；几何同 MenuBarRender.columns
private final class ColumnGraphView: GraphicView {
    var series: [[Double]] = []
    var colors: [NSColor] = []
    var ceiling: Double?
    override func draw(_ dirtyRect: NSRect) {
        let slots = 60
        let slot = bounds.width / CGFloat(slots)
        let columns = MenuBarRender.columns(series, count: slots, ceiling: ceiling)
        for (i, column) in columns.enumerated() {
            let x = bounds.width - CGFloat(columns.count - i) * slot
            var yTop = bounds.height
            for (j, fraction) in column.enumerated() {
                let h = max(1, CGFloat(fraction) * bounds.height)
                yTop -= h
                colors[min(j, colors.count - 1)].setFill()
                NSRect(x: x, y: yTop, width: max(1, slot - 1.5), height: h).fill(using: .sourceOver)
            }
        }
    }
}

// 堆积柱（网络下拉）：中线分割上下行，段 = 网卡（上行实色、下行半透明），网卡色 MenuBarRender.interfaceColor
private final class StackedGraphView: GraphicView {
    var interfaces: [(name: String, up: [(Date, Double)], down: [(Date, Double)])] = []
    var timeWindow: TimeInterval = 60
    override func draw(_ dirtyRect: NSRect) {
        let mid = bounds.height / 2
        akSecondary.setFill()
        NSRect(x: 0, y: mid - 0.5, width: bounds.width, height: 1).fill(using: .sourceOver)
        guard !interfaces.isEmpty, timeWindow > 0 else { return }
        let slots = 60
        let (slotValues, scale) = MenuBarRender.stackedColumns(interfaces: interfaces, window: timeWindow, now: Date(), slots: slots)
        guard scale > 0 else { return }
        let (ups, downs) = (slotValues.up, slotValues.down)
        let slot = bounds.width / CGFloat(slots)
        for s in 0..<slots {
            let x = bounds.width - CGFloat(slots - s) * slot
            let w = max(1, slot - 1.5)
            var upY = mid
            var downY = mid
            for i in 0..<interfaces.count {
                let color = akHex(MenuBarRender.interfaceColor(interfaces[i].name))
                if let v = ups[i][s] {
                    let h = max(0.5, CGFloat(v / scale) * mid)
                    upY -= h
                    color.setFill()
                    NSRect(x: x, y: upY, width: w, height: h).fill(using: .sourceOver)
                }
                if let v = downs[i][s] {
                    let h = max(0.5, CGFloat(v / scale) * mid)
                    color.withAlphaComponent(0.5).setFill()
                    NSRect(x: x, y: downY, width: w, height: h).fill(using: .sourceOver)
                    downY += h
                }
            }
        }
    }
}

// 环形：自顶部顺时针按占比填充，中间百分比读数（UsageRing）；弧线几何 y 向上，视图保持非翻转
private final class RingGraphView: GraphicView {
    var percent: Double = 0
    override var isFlipped: Bool { false }
    init() {
        super.init(height: 44)
        widthAnchor.constraint(equalToConstant: 44).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let clamped = min(max(percent, 0), 100)
        drawRingArc(fraction: clamped / 100, radius: 19, width: 6, color: akUsageTint(percent))
        let text = NSAttributedString(string: "\(Int(percent.rounded()))%", attributes: [
            .font: akMono(11, .medium),
            .foregroundColor: akText,
        ])
        let size = text.size()
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }
}

// 上下行同心双环：外环下行、内环上行（DualRing）
private final class DualRingGraphView: GraphicView {
    var up: Double = 0
    var down: Double = 0
    var upColor: NSColor = .clear
    var downColor: NSColor = .clear
    override var isFlipped: Bool { false }
    init() {
        super.init(height: 44)
        widthAnchor.constraint(equalToConstant: 44).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        drawRingArc(fraction: down, radius: 19, width: 5, color: downColor)
        drawRingArc(fraction: up, radius: 12.5, width: 5, color: upColor)
    }
}

// 非翻转弧线绘制（NSBezierPath 几何 y 向上）：轨道 + 自顶部顺时针填充
private extension NSView {
    func drawRingArc(fraction: Double, radius: CGFloat, width: CGFloat, color: NSColor) {
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let track = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
        track.lineWidth = width
        akTrack.setStroke()
        track.stroke()
        let clamped = min(max(fraction, 0), 1)
        guard clamped > 0 else { return }
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: radius, startAngle: 90, endAngle: 90 - 360 * clamped, clockwise: true)
        arc.lineWidth = width
        arc.lineCapStyle = .round
        color.setStroke()
        arc.stroke()
    }
}

// 用量进度条（usageBar）：高 8 圆角胶囊，按使用率填充、档位着色
private final class BarGraphView: GraphicView {
    var percent: Double = 0
    init() {
        super.init(height: 8)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let capsule = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        akTrack.setFill()
        capsule.fill()
        let width = bounds.width * min(max(percent, 0), 100) / 100
        let fill = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: width, height: bounds.height),
                                xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        akUsageTint(percent).setFill()
        fill.fill()
    }
}

// 半高细条（上下行进度条）：高 4，按占比填充（fractionBar）
private final class FractionBarView: GraphicView {
    var fraction: Double = 0
    var color: NSColor = .clear
    init() {
        super.init(height: 4)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let capsule = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        akTrack.setFill()
        capsule.fill()
        let fill = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: bounds.width * min(max(fraction, 0), 1), height: bounds.height),
                                xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        color.setFill()
        fill.fill()
    }
}

// EntryGraphic 对位：按条目形式画曲线 / 面积 / 柱 / 堆积柱 / 进度条 / 环形，文字形式不画图
private func graphicView(form: BlockForm, series: [[(Date, Double)]] = [], colors: [NSColor] = [],
                         domain: ClosedRange<Double>? = nil, percent: Double? = nil,
                         interfaces: [(name: String, up: [(Date, Double)], down: [(Date, Double)])] = [],
                         window: TimeInterval = 60) -> NSView? {
    guard form != .text, form != .icon else { return nil }
    let palette = colors.isEmpty ? [akAccent] : colors
    let dual = series.count == 2
    let mirrored = dual ? MenuBarRender.mirrored(up: series[0].map(\.1), down: series[1].map(\.1), count: .max) : (up: [], down: [])
    let view: NSView
    switch form {
    case .area where dual:
        let v = MirroredGraphView(height: 44)
        v.up = mirrored.0
        v.down = mirrored.1
        v.upColor = palette[0]
        v.downColor = palette[min(1, palette.count - 1)]
        v.columns = false
        view = v
    case .sparkline, .area:
        let v = CurveGraphView(height: 44)
        v.series = series
        v.colors = palette
        v.fillFirst = form == .area
        v.dashedFirst = dual
        v.domain = domain
        view = v
    case .column where dual:
        let v = MirroredGraphView(height: 44)
        v.up = mirrored.0
        v.down = mirrored.1
        v.upColor = palette[0]
        v.downColor = palette[min(1, palette.count - 1)]
        v.columns = true
        view = v
    case .column:
        let v = ColumnGraphView(height: 44)
        v.series = series.map { $0.map(\.1) }
        v.colors = palette
        v.ceiling = domain?.upperBound
        view = v
    case .stacked:
        let v = StackedGraphView(height: 44)
        v.interfaces = interfaces
        v.timeWindow = window
        view = v
    case .bar where dual:
        let stack = NSStackView(views: [])
        stack.orientation = .vertical
        stack.spacing = 2
        let top = FractionBarView()
        top.fraction = mirrored.0.last ?? 0
        top.color = palette[0]
        let bottom = FractionBarView()
        bottom.fraction = mirrored.1.last ?? 0
        bottom.color = palette[min(1, palette.count - 1)]
        stack.addArrangedSubview(top)
        stack.addArrangedSubview(bottom)
        view = stack
    case .bar:
        let v = BarGraphView()
        v.percent = percent ?? 0
        view = v
    case .ring where dual:
        let v = DualRingGraphView()
        v.up = mirrored.0.last ?? 0
        v.down = mirrored.1.last ?? 0
        v.upColor = palette[0]
        v.downColor = palette[min(1, palette.count - 1)]
        view = v
    case .ring:
        let v = RingGraphView()
        v.percent = percent ?? 0
        view = v
    case .text, .icon:
        return nil
    }
    view.setAccessibilityLabel(form.title)
    view.setAccessibilityIdentifier("entry.graphic.\(form.rawValue)")
    return view
}

// 每核条形图 + 核心数 / 最高占用行（coreBars）：自底向上填充，颜色按比例着色
private func coreBarsView(_ sample: CPUSample) -> NSView {
    let container = FlippedView()
    let bars = CoreBarsGraphic()
    bars.sample = sample
    let countRow = akRow(L10n.str("%1$lld 个核心", sample.cores.count),
                            L10n.str("最高 %1$lld%%", Int((sample.cores.map(\.percent).max() ?? 0).rounded())))
    let stack = NSStackView(views: [bars, countRow])
    stack.orientation = .vertical
    stack.spacing = 4
    stack.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(stack)
    NSLayoutConstraint.activate([
        stack.topAnchor.constraint(equalTo: container.topAnchor),
        stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
    ])
    return container
}

private final class CoreBarsGraphic: FlippedView {
    var sample: CPUSample?
    // 柱自底向上填充，按非翻转（y 向上）坐标画
    override var isFlipped: Bool { false }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 41) }
    override func draw(_ dirtyRect: NSRect) {
        guard let sample, !sample.cores.isEmpty else { return }
        let n = sample.cores.count
        let slot = bounds.width / CGFloat(n)
        let barAreaHeight: CGFloat = 30
        for (index, core) in sample.cores.enumerated() {
            let x = CGFloat(index) * slot + 1
            let w = max(1, slot - 2)
            let track = NSBezierPath(roundedRect: NSRect(x: x, y: 0, width: w, height: barAreaHeight),
                                     xRadius: min(3, w / 2), yRadius: min(3, w / 2))
            akTrack.setFill()
            track.fill()
            let h = max(2, barAreaHeight * core.percent / 100)
            let fill = NSBezierPath(roundedRect: NSRect(x: x, y: barAreaHeight - h, width: w, height: h),
                                    xRadius: min(3, w / 2), yRadius: min(3, w / 2))
            akUsageTint(core.percent).setFill()
            fill.fill()
            let label = NSAttributedString(string: coreLabel(index, core.kind), attributes: [
                .font: akFont(7),
                .foregroundColor: akSecondary,
            ])
            label.draw(at: NSPoint(x: x, y: barAreaHeight + 2))
        }
    }
}

private func coreLabel(_ index: Int, _ kind: CoreKind) -> String {
    switch kind {
    case .performance: return "P\(index)"
    case .efficiency: return "E\(index)"
    case .unknown: return "\(index)"
    }
}

// 每核数字样式（coreNumbers）：4 列「核名 占用%」，按占比着色
private func coreNumbersView(_ sample: CPUSample) -> NSView {
    let container = FlippedView()
    let grid = CoreNumbersGraphic()
    grid.sample = sample
    grid.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(grid)
    NSLayoutConstraint.activate([
        grid.topAnchor.constraint(equalTo: container.topAnchor),
        grid.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        grid.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        grid.trailingAnchor.constraint(equalTo: container.trailingAnchor),
    ])
    return container
}

private final class CoreNumbersGraphic: FlippedView {
    var sample: CPUSample?
    private static let columns = 4
    private static let rowHeight: CGFloat = 17
    override var intrinsicContentSize: NSSize {
        let rows = (sample?.cores.count ?? 0 + Self.columns - 1) / Self.columns
        return NSSize(width: NSView.noIntrinsicMetric, height: CGFloat(rows) * Self.rowHeight)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let sample else { return }
        let columns = Self.columns
        let rowHeight = Self.rowHeight
        for (index, core) in sample.cores.enumerated() {
            let col = index % columns
            let row = index / columns
            let cellWidth = bounds.width / CGFloat(columns)
            let origin = NSPoint(x: CGFloat(col) * cellWidth, y: CGFloat(row) * rowHeight)
            let label = NSAttributedString(string: coreLabel(index, core.kind) + " ", attributes: [
                .font: akMono(PanelMetrics.headerFontSize),
                .foregroundColor: akSecondary,
            ])
            label.draw(at: origin)
            let value = NSAttributedString(string: "\(Int(core.percent.rounded()))%", attributes: [
                .font: akMono(PanelMetrics.headerFontSize),
                .foregroundColor: akUsageTint(core.percent),
            ])
            value.draw(at: NSPoint(x: origin.x + label.size().width, y: origin.y))
        }
    }
}

// 拨测行（ProbeStatusRow secondaryLine）：圆点 + 协议 地址 … 状态文案；次级行成功率
private func probeRowView(target: ProbeTarget, status: ProbeStatus?, rate: Double?) -> NSView {
    let tint = akProbeTint(status)
    let name = akLabel("\(target.proto.displayName) \(target.displayAddress)", size: PanelMetrics.rowFontSize, color: akText, mono: true)
    name.toolTip = target.displayAddress
    name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let statusText = akLabel(probeStatusText(status), size: PanelMetrics.rowFontSize, color: tint, mono: true)
    let row = NSStackView(views: [DotView(color: tint), name, statusText])
    row.orientation = .horizontal
    row.spacing = 6
    row.setCustomSpacing(2, after: name)
    if let rate {
        let rateText = akLabel(String(format: "%.1f%%", rate * 100), size: PanelMetrics.headerFontSize, color: akSecondary, mono: true)
        let trailing = NSStackView(views: [statusText, rateText])
        trailing.orientation = .vertical
        trailing.spacing = 2
        trailing.alignment = .trailing
        row.addArrangedSubview(trailing)
    }
    return row
}

// 时钟行（ClockEntryRow）：文案左 … 时间右，每秒刷新（TimelineView → Timer）
private final class ClockRowView: NSView {
    let entry: DropdownEntry
    private var timer: Timer?
    init(entry: DropdownEntry) {
        self.entry = entry
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityIdentifier("entry.clock.text")
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = nil
        guard window != nil else { return }
        let fraction = Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1)
        timer = Timer.scheduledTimer(withTimeInterval: 1 - fraction + 0.02, repeats: true) { [weak self] _ in
            self?.needsDisplay = true
        }
    }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 22) }
    override func draw(_ dirtyRect: NSRect) {
        let clock = entry.clock ?? ClockSettings()
        let time = clock.text(at: Date())
        let timeAttrs: [NSAttributedString.Key: Any] = [.font: akMono(17, .light), .foregroundColor: akText]
        let timeText = NSAttributedString(string: time, attributes: timeAttrs)
        let timeSize = timeText.size()
        let timeY = (bounds.height - timeSize.height) / 2
        timeText.draw(at: NSPoint(x: bounds.width - timeSize.width, y: timeY))
        // nil 文案 = 跟随默认（旗帜 + 国名 / 城市名）；空串 = 不显示
        let label = ClockSettings.displayLabel(entry.label, clock: entry.clock)
        guard !label.isEmpty else { return }
        let labelAttrs: [NSAttributedString.Key: Any] = [.font: akFont(PanelMetrics.rowFontSize), .foregroundColor: akSecondary]
        let labelAttributed = NSAttributedString(string: label, attributes: labelAttrs)
        let maxWidth = bounds.width - timeSize.width - 8
        let labelSize = labelAttributed.size()
        if labelSize.width <= maxWidth {
            labelAttributed.draw(at: NSPoint(x: 0, y: (bounds.height - labelSize.height) / 2))
        } else {
            // 超宽截尾：按字符二分近似 Swift lineLimit(1).truncationMode(.tail)
            var low = 0
            var high = label.count
            while low < high {
                let mid = (low + high + 1) / 2
                let prefix = String(label.prefix(mid)) + "…"
                if NSAttributedString(string: prefix, attributes: labelAttrs).size().width <= maxWidth {
                    low = mid
                } else {
                    high = mid - 1
                }
            }
            let truncated = NSAttributedString(string: String(label.prefix(low)) + "…", attributes: labelAttrs)
            truncated.draw(at: NSPoint(x: 0, y: (bounds.height - truncated.size().height) / 2))
        }
    }
}

// MARK: - 区块容器（PanelBlock：圆角 10、块底色、描边 0.5、内边距 8 / 12）

class PanelBlockView: FlippedView {
    let content: NSStackView

    init() {
        content = NSStackView(views: [])
        content.orientation = .vertical
        content.alignment = .leading
        content.distribution = .fill
        content.spacing = 4
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: PanelMetrics.blockPaddingVertical),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -PanelMetrics.blockPaddingVertical),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PanelMetrics.blockPaddingHorizontal),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PanelMetrics.blockPaddingHorizontal),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: PanelMetrics.blockCornerRadius, yRadius: PanelMetrics.blockCornerRadius)
        akBlock.setFill()
        path.fill()
        path.lineWidth = PanelMetrics.blockStroke
        akLine.setStroke()
        path.stroke()
    }
}

// MARK: - 分区视图（每个 dropdown 条目一块：标题行 + 主数值 + 主图 / 关键值）

final class EntrySectionView: PanelBlockView {
    let entry: DropdownEntry
    private unowned let panel: DropdownPanelController
    private var chevron: ChevronView?
    private weak var probeKebab: NSButton?
    private let bodyStack = NSStackView(views: [])

    init(entry: DropdownEntry, panel: DropdownPanelController, width: CGFloat) {
        self.entry = entry
        self.panel = panel
        super.init()
        widthAnchor.constraint(equalToConstant: width).isActive = true
        bodyStack.orientation = .vertical
        bodyStack.spacing = 4
        bodyStack.alignment = .leading
        bodyStack.distribution = .fill
        content.addArrangedSubview(makeHeader())
        content.addArrangedSubview(bodyStack)
        rebuildBody()
    }

    required init?(coder: NSCoder) { fatalError() }

    // 标题行（可点展开所属模块完整卡片；时间不展开、不带 ›）
    private func makeHeader() -> NSView {
        guard let module = entry.section.module else { return emptyNSView() }
        let glyphConfig = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
            .applying(.init(paletteColors: [akSecondary]))
        let glyph = NSImageView(image: NSImage(systemSymbolName: module.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(glyphConfig) ?? NSImage())
        let title = akLabel(entry.section.title, size: PanelMetrics.headerFontSize, weight: .medium,
                            color: akSecondary, tracking: PanelMetrics.headerTracking)
        let titleStack = NSStackView(views: [glyph, title])
        titleStack.orientation = .horizontal
        titleStack.spacing = 4
        if module != .clock {
            let chevron = ChevronView(color: akSecondary)
            chevron.angle = panel.cardModel.card.expanded == entry.id ? 180 : 0
            self.chevron = chevron
            titleStack.addArrangedSubview(chevron)
        }
        let click = ClickableView { [weak self] in self?.panel.toggleEntry(self?.entry.id) }
        click.addSubview(titleStack)
        titleStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            titleStack.leadingAnchor.constraint(equalTo: click.leadingAnchor),
            titleStack.trailingAnchor.constraint(equalTo: click.trailingAnchor),
            titleStack.centerYAnchor.constraint(equalTo: click.centerYAnchor),
            titleStack.topAnchor.constraint(greaterThanOrEqualTo: click.topAnchor),
            titleStack.bottomAnchor.constraint(lessThanOrEqualTo: click.bottomAnchor),
        ])
        click.heightAnchor.constraint(greaterThanOrEqualToConstant: 20).isActive = true
        click.toolTip = L10n.str("打开%1$@完整卡片", module.displayName)
        click.setAccessibilityLabel(entry.section.title)
        click.setAccessibilityIdentifier("combined.section.\(entry.section.rawValue)")
        let row = NSStackView(views: [click])
        row.orientation = .horizontal
        row.distribution = .fill
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        row.addArrangedSubview(spacer)
        if entry.section == .probeList {
            let kebab = KebabButton { [weak self] in
                guard let self else { return [] }
                let configure = NSMenuItem(title: L10n.str("配置目标…"), action: #selector(EntrySectionView.configureProbe(_:)), keyEquivalent: "")
                configure.target = self
                let probeNow = NSMenuItem(title: L10n.str("立即拨测"), action: #selector(EntrySectionView.probeNow(_:)), keyEquivalent: "")
                probeNow.target = self
                probeNow.isEnabled = !entry.probeTargets.isEmpty
                return [configure, probeNow]
            }
            kebab.toolTip = L10n.str("拨测操作")
            kebab.setAccessibilityLabel(L10n.str("拨测操作"))
            probeKebab = kebab
            row.addArrangedSubview(kebab)
        } else if entry.form.needsHistory && !entry.section.forms.isEmpty {
            let kebab = KebabButton { [weak self] in self?.curveWindowItems() ?? [] }
            kebab.toolTip = L10n.str("曲线窗口")
            kebab.setAccessibilityLabel(L10n.str("曲线窗口"))
            row.addArrangedSubview(kebab)
        }
        return row
    }

    // 曲线窗口单选（跟随全局 / 60 秒 / 5 分钟），改条目 curveWindow（nil = 跟随全局）
    private func curveWindowItems() -> [NSMenuItem] {
        let current = entry.curveWindow ?? 0
        let global = NSMenuItem(title: L10n.str("跟随全局（%1$@）", curveWindowLabel(akCurveWindow())), action: #selector(setCurveWindow(_:)), keyEquivalent: "")
        global.tag = 0
        global.target = self
        global.state = current == 0 ? .on : .off
        let m60 = NSMenuItem(title: L10n.str("60 秒"), action: #selector(setCurveWindow(_:)), keyEquivalent: "")
        m60.tag = 60
        m60.target = self
        m60.state = current == 60 ? .on : .off
        let m300 = NSMenuItem(title: L10n.str("5 分钟"), action: #selector(setCurveWindow(_:)), keyEquivalent: "")
        m300.tag = 300
        m300.target = self
        m300.state = current == 300 ? .on : .off
        return [global, m60, m300]
    }

    @objc private func setCurveWindow(_ sender: NSMenuItem) {
        panel.updateEntry(entry.id) { $0.curveWindow = sender.tag == 0 ? nil : sender.tag }
    }

    @objc private func configureProbe(_ sender: NSMenuItem) {
        panel.presentProbeEditor(entryID: entry.id, anchor: probeKebab)
    }

    @objc private func probeNow(_ sender: NSMenuItem) {
        Shared.probeStore.probeImmediately(targets: entry.probeTargets)
    }

    func updateChevron(expandedID: UUID?) {
        chevron?.angle = expandedID == entry.id ? 180 : 0
    }

    // 重排主数值 + 主图（采样数据变化时由面板统一调）
    func rebuildBody() {
        bodyStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if let module = entry.section.module {
            if entry.section == .first(of: module) {
                headline(module).forEach { bodyStack.addArrangedSubview($0) }
            }
            summary().forEach { bodyStack.addArrangedSubview($0) }
        } else {
            switch entry.section {
            case .brightness:
                bodyStack.addArrangedSubview(BrightnessSectionView(showKeepAwake: entry.showKeepAwake ?? true))
            case .keepAwake:
                bodyStack.addArrangedSubview(KeepAwakeSectionView(compact: false))
            default:
                break
            }
        }
    }

    private func headline(_ module: AppSettings.Module) -> [NSView] {
        switch module {
        case .cpu:
            if let total = Shared.cpuStore.sample?.total {
                return [bigValueLabel("\(Int(total.rounded()))", "%", akUsageTint(total))]
            }
        case .ram:
            if let sample = Shared.ramStore.sample {
                return [bigValueLabel(gb(sample.usage.used), " GB", akUsageTint(sample.usagePercent))]
            }
        case .gpu:
            if let utilization = Shared.gpuStore.metrics?.utilizationPercent {
                return [bigValueLabel("\(Int(utilization.rounded()))", "%", akUsageTint(utilization))]
            }
        case .load:
            if let sample = Shared.loadStore.sample {
                return [bigValueLabel(String(format: "%.2f", sample.averages.load1), nil, akUsageTint(sample.usagePercent))]
            }
        case .disk:
            if let capacity = capacity() {
                return [bigValueLabel(gb(capacity.usedBytes), " GB", akUsageTint(capacity.usagePercent))]
            }
        case .net, .probe, .clock:
            break
        }
        return []
    }

    private func summary() -> [NSView] {
        var views: [NSView] = []
        let window = TimeInterval(entry.curveWindow ?? akCurveWindow())
        switch entry.section {
        case .cpuOverview:
            if let total = Shared.cpuStore.sample?.total {
                if let graphic = graphicView(form: entry.form,
                                             series: [Shared.cpuStore.series(window: window).map { ($0.date, $0.percent) }],
                                             domain: 0...100, percent: total) {
                    views.append(graphic)
                }
                if entry.form == .text {
                    views.append(akRow(L10n.str("使用率"), "\(Int(total.rounded()))%", valueColor: akUsageTint(total)))
                }
            } else {
                views.append(samplingLabel())
            }
        case .cpuCores:
            if let sample = Shared.cpuStore.sample {
                if entry.coreStyle == .numbers {
                    views.append(coreNumbersView(sample))
                } else {
                    views.append(coreBarsView(sample))
                }
            } else {
                views.append(samplingLabel())
            }
        case .cpuProcesses, .memProcesses:
            // shortcut: 还没有进程排行数据源，分区只占位；接上数据源时换成排行
            views.append(akLabel(L10n.str("暂无数据"), size: PanelMetrics.headerFontSize, color: akSecondary))
        case .netInterfaces:
            interfaceRows(into: &views)
        case .memOverview:
            if let sample = Shared.ramStore.sample {
                let total = Double(max(sample.totalBytes, 1))
                if let graphic = graphicView(form: entry.form,
                                             series: [Shared.ramStore.series(window: window).map { ($0.date, Double($0.usedBytes) / total * 100) }],
                                             domain: 0...100, percent: sample.usagePercent) {
                    views.append(graphic)
                }
                views.append(akRow(L10n.str("应用 · 联动 · 已压缩"),
                                      "\(gb(sample.usage.application)) · \(gb(sample.usage.wired)) · \(gb(sample.usage.compressed)) GB"))
            } else {
                views.append(samplingLabel())
            }
        case .gpuOverview:
            if let utilization = Shared.gpuStore.metrics?.utilizationPercent {
                if let graphic = graphicView(form: entry.form,
                                             series: [Shared.gpuStore.series(window: window).map { ($0.date, $0.utilization) }],
                                             domain: 0...100, percent: utilization) {
                    views.append(graphic)
                }
                if entry.form == .text {
                    views.append(akRow(L10n.str("使用率"), "\(Int(utilization.rounded()))%", valueColor: akUsageTint(utilization)))
                }
                if let memory = Shared.gpuStore.metrics?.memoryBytes {
                    views.append(akRow(L10n.str("显存估算"), String(format: "%.2f GB", MemoryUsage.gigabytes(memory))))
                }
            } else {
                views.append(samplingLabel())
            }
        case .loadAverage:
            if let sample = Shared.loadStore.sample {
                if let graphic = graphicView(form: entry.form,
                                             series: [Shared.loadStore.series(window: window).map { ($0.date, $0.load1) }]) {
                    views.append(graphic)
                }
                views.append(akRow(L10n.str("1 · 5 · 15 分钟"),
                                      String(format: "%.2f · %.2f · %.2f", sample.averages.load1, sample.averages.load5, sample.averages.load15)))
            } else {
                views.append(samplingLabel())
            }
        case .netRate:
            if let rate = entry.interface.map({ Shared.netStore.interfaceSamples[$0] }) ?? Shared.netStore.sample {
                let up = akNetTint(rate, up: true)
                let down = akNetTint(rate, up: false)
                if let name = entry.interface {
                    views.append(akRow(L10n.str("接口"), name))
                }
                if entry.interface == nil {
                    interfaceRows(into: &views) // 汇总条目带接口明细；单接口条目不重复
                }
                // 曲线形式图例同线型：上行虚线、下行实线
                let line = entry.form == .sparkline
                let columns = NSStackView(views: [
                    rateColumn(networkRate(rate.upBytesPerSecond), up, L10n.str("上行 ↑"), valueColor: up, legend: line ? .dashed : .dot),
                    rateColumn(networkRate(rate.downBytesPerSecond), down, L10n.str("下行 ↓"), valueColor: down, legend: line ? .solid : .dot),
                ])
                columns.orientation = .horizontal
                columns.distribution = .fillEqually
                columns.spacing = 0
                views.append(columns)
                if entry.form == .stacked {
                    if let graphic = graphicView(form: entry.form,
                                                 interfaces: Shared.netStore.stackedSeries(window: window, selected: entry.interface),
                                                 window: window) {
                        views.append(graphic)
                    }
                } else {
                    let series = Shared.netStore.series(window: window, interface: entry.interface)
                    if let graphic = graphicView(form: entry.form,
                                                 series: [series.map { ($0.date, $0.up) }, series.map { ($0.date, $0.down) }],
                                                 colors: [up, down]) {
                        views.append(graphic)
                    }
                }
            } else {
                views.append(samplingLabel())
            }
        case .diskSpace:
            if let capacity = capacity() {
                if let volume = entry.volume {
                    views.append(akRow(L10n.str("卷"), volume))
                }
                if let graphic = graphicView(form: entry.form, percent: capacity.usagePercent) {
                    views.append(graphic)
                }
                views.append(akRow(L10n.str("已用 %1$@%%", String(format: "%.0f", capacity.usagePercent)),
                                      L10n.str("可用 %1$@ GB", gb(capacity.availableBytes))))
            } else {
                views.append(samplingLabel())
            }
        case .diskIO:
            if let rate = Shared.diskStore.rate {
                if let graphic = graphicView(form: entry.form,
                                             series: [Shared.diskStore.series(window: window).map { ($0.date, $0.read + $0.write) }]) {
                    views.append(graphic)
                }
                views.append(akRow(L10n.str("读 · 写"),
                                      String(format: "%.1f · %.1f MB/s", rate.readBytesPerSecond / 1_000_000, rate.writeBytesPerSecond / 1_000_000)))
            } else {
                views.append(samplingLabel())
            }
        case .probeList:
            let probe = Shared.probeStore
            for target in entry.probeTargets {
                views.append(probeRowView(target: target, status: probe.status(for: target),
                                          rate: probe.samples?.successRate(targetID: target.id)))
            }
            if entry.probeTargets.isEmpty {
                views.append(panelEmptyState(L10n.str("没有拨测目标"), detail: L10n.str("在设置中添加目标，查看连接状态。")))
            }
        case .clockTime:
            views.append(ClockRowView(entry: entry))
        case .brightness, .keepAwake:
            break
        }
        return views
    }

    // 根卷读采样值；其它卷按需现读（随磁盘采样重绘刷新）
    private func capacity() -> DiskCapacity? {
        entry.volume.map { DiskCapacity.of(volume: $0) } ?? Shared.diskStore.capacity
    }

    // 网络接口明细：每个活动接口一行，最多 3 行，按上下行合计降序
    private func interfaceRows(into views: inout [NSView]) {
        for interface in NetRate.busiest(Shared.netStore.interfaceSamples) {
            views.append(akRow(interface.name,
                                  "↑ \(networkRate(interface.rate.upBytesPerSecond)) · ↓ \(networkRate(interface.rate.downBytesPerSecond))",
                                  valueColor: akNetTint(interface.rate, up: true)))
        }
    }
}

// 只响应鼠标点击的透明容器（分区标题）
private final class ClickableView: NSView {
    let onClick: () -> Void
    init(onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseDown(with event: NSEvent) {
        onClick()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private func emptyNSView() -> NSView { NSView() }

// MARK: - 屏幕亮度区块（BrightnessCard 非预览路径）

final class BrightnessSectionView: FlippedView {
    private let store = Shared.brightnessStore
    private let keys = Shared.brightnessKeys
    private let showKeepAwake: Bool
    private var baseline: [BrightnessDisplay]?
    private var combinedDraft: Double?
    private var cancellables: Set<AnyCancellable> = []
    private let bodyStack = NSStackView(views: [])

    init(showKeepAwake: Bool) {
        self.showKeepAwake = showKeepAwake
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        bodyStack.orientation = .vertical
        bodyStack.spacing = 6
        bodyStack.alignment = .leading
        bodyStack.distribution = .fill
        addSubview(bodyStack)
        bodyStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            bodyStack.topAnchor.constraint(equalTo: topAnchor),
            bodyStack.bottomAnchor.constraint(equalTo: bottomAnchor),
            bodyStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            bodyStack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        rebuild()
        store.objectWillChange.sink { [weak self] _ in self?.scheduleRebuild() }.store(in: &cancellables)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var rebuildPending = false
    private func scheduleRebuild() {
        guard window != nil, !rebuildPending else { return }
        rebuildPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            rebuildPending = false
            rebuild()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        keys.start()
        Task { await store.probe() }
    }

    private var combinedTargets: [UUID: Double] {
        guard let baseline, let combinedDraft else { return [:] }
        return BrightnessStore.combinedTargets(combinedPercentage: combinedDraft * 100, baseline: baseline)
    }

    private func rebuild() {
        bodyStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
            .applying(.init(paletteColors: [akSecondary]))
        let glyph = NSImageView(image: NSImage(systemSymbolName: "sun.max", accessibilityDescription: nil)?
            .withSymbolConfiguration(config) ?? NSImage())
        let header = NSStackView(views: [glyph, akLabel(L10n.str("屏幕亮度"), size: PanelMetrics.headerFontSize, weight: .medium, color: akSecondary)])
        header.orientation = .horizontal
        header.spacing = 4
        bodyStack.addArrangedSubview(header)
        let disabled = store.isProbing
        if let combined = store.combinedPercentage() {
            let targets = combinedTargets
            for display in store.displays {
                bodyStack.addArrangedSubview(makeSlider(title: display.name, value: targets[display.uuid] ?? display.fraction, disabled: disabled) { [weak self] value, finished in
                    guard let self, finished || display.route == .displayServices else { return }
                    store.setBrightness(display, value)
                })
            }
            bodyStack.addArrangedSubview(DividerView())
            bodyStack.addArrangedSubview(makeSlider(title: L10n.str("综合亮度"), value: combined / 100, disabled: disabled) { [weak self] value, finished in
                guard let self else { return }
                let captured = baseline ?? store.displays
                store.setCombined(combinedPercentage: value * 100, baseline: captured, includeDDC: finished)
                baseline = finished ? nil : captured
                combinedDraft = finished ? nil : value
            })
            if store.displays.contains(where: { store.autoBrightnessDisabledByUs.contains($0.uuid) }) {
                let restore = capsuleButton(L10n.str("恢复自动亮度"), size: PanelMetrics.headerFontSize, weight: .regular, target: self, action: #selector(restoreAutoBrightness))
                restore.toolTip = L10n.str("自动亮度已关闭，点按恢复")
                bodyStack.addArrangedSubview(restore)
            }
        } else {
            bodyStack.addArrangedSubview(akLabel(store.isProbing ? L10n.str("正在识别显示器…") : L10n.str("未发现可调亮度的显示器"),
                                                 size: PanelMetrics.rowFontSize, color: akSecondary))
        }
        if let title = keys.status.authorizationTitle {
            let auth = NSButton(title: title, target: self, action: #selector(requestAuthorization))
            auth.isBordered = false
            auth.font = akFont(PanelMetrics.rowFontSize)
            auth.contentTintColor = akText
            auth.toolTip = L10n.str("开启这项权限后，亮度键可跟随鼠标所在的屏幕")
            bodyStack.addArrangedSubview(auth)
        }
        if showKeepAwake {
            bodyStack.addArrangedSubview(DividerView())
            bodyStack.addArrangedSubview(KeepAwakeSectionView(compact: true))
        }
    }

    private func makeSlider(title: String, value: Double, disabled: Bool,
                            change: @escaping (Double, Bool) -> Void) -> NSView {
        let titleField = akLabel(title, size: PanelMetrics.rowFontSize, color: akText)
        titleField.toolTip = title
        titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let percent = PercentLabel(value: value)
        let row = NSStackView(views: [titleField, percent])
        row.orientation = .horizontal
        row.spacing = 4
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        row.addArrangedSubview(spacer)
        let slider = BrightnessSlider(value: value, change: { [weak percent] fraction, finished in
            percent?.update(fraction)
            change(fraction, finished)
        })
        slider.isEnabled = !disabled
        let stack = NSStackView(views: [row, slider])
        stack.orientation = .vertical
        stack.spacing = 2
        stack.alignment = .leading
        stack.distribution = .fill
        return stack
    }

    @objc private func restoreAutoBrightness() {
        store.reenableAutoBrightness()
    }

    @objc private func requestAuthorization() {
        keys.requestAuthorization()
    }
}

private final class PercentLabel: NSTextField {
    init(value: Double) {
        super.init(frame: .zero)
        stringValue = "\(Int((value * 100).rounded()))%"
        font = akMono(PanelMetrics.rowFontSize)
        textColor = akText
        lineBreakMode = .byTruncatingTail
    }
    required init?(coder: NSCoder) { fatalError() }
    func update(_ fraction: Double) {
        stringValue = "\(Int((fraction * 100).rounded()))%"
    }
}

// 亮度滑杆：拖动中只记草稿（change(_, false)），松手提交（change(_, true)）；键盘直接提交
private final class BrightnessSlider: NSSlider {
    private let change: (Double, Bool) -> Void
    private var dragging = false

    init(value: Double, change: @escaping (Double, Bool) -> Void) {
        self.change = change
        // super.init(value:...) 会被编译器解析成类工厂选择器 sliderWithValue:…，运行时发实例崩溃；frame 初始化再设属性
        super.init(frame: .zero)
        minValue = 0
        maxValue = 1
        doubleValue = value
        isContinuous = true
        target = self
        action = #selector(valueChanged)
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func valueChanged() {
        change(doubleValue, !dragging)
    }

    override func mouseDown(with event: NSEvent) {
        dragging = true
        super.mouseDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        dragging = false
        change(doubleValue, true)
    }
}

// MARK: - 一直常亮区块（KeepAwakeCard 非预览路径；compact = 亮度卡内折叠行）

final class KeepAwakeSectionView: FlippedView {
    private let store = Shared.keepAwakeStore
    private let compact: Bool
    private var expanded = false
    private var editingDuration = false
    private var customAmount = ""
    private var customUnit = KeepAwakeUnit.minutes
    private var cancellables: Set<AnyCancellable> = []
    private var countdownTimer: Timer?
    private let bodyStack = NSStackView(views: [])
    private var statusField: NSTextField?

    private enum KeepAwakeUnit: Int, CaseIterable {
        case minutes, hours, days
        var title: String {
            switch self {
            case .minutes: return L10n.str("分钟")
            case .hours: return L10n.str("小时")
            case .days: return L10n.str("天")
            }
        }
        var seconds: Double {
            switch self {
            case .minutes: return 60
            case .hours: return 3_600
            case .days: return 86_400
            }
        }
    }

    private static let presets: [(String, TimeInterval)] = [
        ("30 分钟", 1_800), ("1 小时", 3_600), ("2 小时", 7_200),
        ("8 小时", 28_800), ("12 小时", 43_200), ("24 小时", 86_400),
    ]

    init(compact: Bool) {
        self.compact = compact
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        bodyStack.orientation = .vertical
        bodyStack.spacing = 6
        bodyStack.alignment = .leading
        bodyStack.distribution = .fill
        addSubview(bodyStack)
        bodyStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            bodyStack.topAnchor.constraint(equalTo: topAnchor),
            bodyStack.bottomAnchor.constraint(equalTo: bottomAnchor),
            bodyStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            bodyStack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        rebuild()
        store.objectWillChange.sink { [weak self] _ in self?.scheduleRebuild() }.store(in: &cancellables)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var rebuildPending = false
    private func scheduleRebuild() {
        guard window != nil, !rebuildPending else { return }
        rebuildPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            rebuildPending = false
            rebuild()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        countdownTimer?.invalidate()
        countdownTimer = nil
        guard window != nil else { return }
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.statusField?.needsDisplay = true
            self?.statusField?.stringValue = Self.statusString(deadline: self?.store.deadline)
        }
    }

    private func titleRow() -> NSView {
        let tint = store.mode == .off ? akSecondary : akAccent
        let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
            .applying(.init(paletteColors: [tint]))
        let glyph = NSImageView(image: NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(config) ?? NSImage())
        let title = akLabel(L10n.str("一直常亮"), size: PanelMetrics.headerFontSize, weight: .medium, color: tint)
        let status = statusLabel()
        let row = NSStackView(views: [glyph, title])
        row.orientation = .horizontal
        row.spacing = 4
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        row.addArrangedSubview(spacer)
        row.addArrangedSubview(status)
        if compact {
            let chevron = akLabel(expanded ? "⌃" : "⌄", size: PanelMetrics.rowFontSize, color: akSecondary)
            row.addArrangedSubview(chevron)
            let click = ClickableView { [weak self] in
                guard let self else { return }
                expanded.toggle()
                rebuild()
            }
            click.addSubview(row)
            row.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: click.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: click.trailingAnchor),
                row.centerYAnchor.constraint(equalTo: click.centerYAnchor),
                click.heightAnchor.constraint(greaterThanOrEqualToConstant: 18),
            ])
            click.setAccessibilityIdentifier("keepAwake.brightnessButton")
            return click
        }
        return row
    }

    private func statusLabel() -> NSTextField {
        if let deadline = store.deadline {
            let field = akLabel(Self.statusString(deadline: deadline), size: PanelMetrics.rowFontSize, color: akText, mono: true)
            statusField = field
            return field
        }
        statusField = nil
        let text = store.mode == .off ? L10n.str("关") : store.deadline == nil ? L10n.str("不限时") : L10n.str("限时")
        return akLabel(text, size: PanelMetrics.rowFontSize, color: akSecondary)
    }

    private static func statusString(deadline: Date?) -> String {
        guard let deadline else { return "" }
        let seconds = max(0, Int(ceil(deadline.timeIntervalSince(Date()))))
        return Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond))
    }

    private func rebuild() {
        bodyStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        statusField = nil
        bodyStack.addArrangedSubview(titleRow())
        if !compact || expanded {
            controls().forEach { bodyStack.addArrangedSubview($0) }
        }
    }

    private func controls() -> [NSView] {
        var views: [NSView] = []
        let modeNames = [L10n.str("关"), L10n.str("仅屏幕"), L10n.str("屏幕+系统")]
        let mode = NSSegmentedControl(labels: modeNames, trackingMode: .selectOne, target: self, action: #selector(modeChanged(_:)))
        mode.selectedSegment = [
            KeepAwakeStore.Mode.off, .display, .displayAndSystem,
        ].firstIndex(of: store.mode) ?? 0
        mode.setAccessibilityIdentifier("keepAwake.mode")
        views.append(mode)

        let durationLabel = akLabel(L10n.str("时长"), size: PanelMetrics.rowFontSize, color: akText)
        let duration = NSPopUpButton(frame: .zero, pullsDown: false)
        duration.font = akFont(PanelMetrics.rowFontSize)
        var itemIndex = 0
        var selectedIndex = 0
        // 当前时长标题置顶占位（无匹配预设时显示格式化值），其后预设 + 不限时 + 自定义…
        let placeholder = NSMenuItem(title: durationTitle(), action: nil, keyEquivalent: "")
        duration.menu?.addItem(placeholder)
        selectedIndex = 0
        itemIndex = 1
        for preset in Self.presets {
            let item = NSMenuItem(title: L10n.str(preset.0), action: #selector(durationSelected(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(preset.1)
            duration.menu?.addItem(item)
            if store.duration == preset.1 { selectedIndex = itemIndex }
            itemIndex += 1
        }
        let none = NSMenuItem(title: L10n.str("不限时"), action: #selector(durationSelected(_:)), keyEquivalent: "")
        none.target = self
        none.tag = -1
        duration.menu?.addItem(none)
        if store.duration == nil { selectedIndex = itemIndex }
        itemIndex += 1
        let custom = NSMenuItem(title: L10n.str("自定义…"), action: #selector(editCustomDuration(_:)), keyEquivalent: "")
        custom.target = self
        duration.menu?.addItem(custom)
        duration.selectItem(at: selectedIndex)
        duration.setAccessibilityIdentifier("keepAwake.duration")
        let durationRow = NSStackView(views: [durationLabel, duration])
        durationRow.orientation = .horizontal
        durationRow.spacing = 4
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        durationRow.addArrangedSubview(spacer)
        views.append(durationRow)

        if editingDuration {
            let field = NSTextField(string: customAmount)
            field.font = akFont(PanelMetrics.rowFontSize)
            field.placeholderString = L10n.str("时长")
            field.delegate = self
            field.target = self
            field.action = #selector(applyCustomDuration)
            field.widthAnchor.constraint(equalToConstant: 64).isActive = true
            let unit = NSPopUpButton(frame: .zero, pullsDown: false)
            unit.font = akFont(PanelMetrics.rowFontSize)
            for unitCase in KeepAwakeUnit.allCases {
                unit.addItem(withTitle: unitCase.title)
                unit.lastItem?.tag = unitCase.rawValue
            }
            unit.selectItem(at: customUnit.rawValue)
            unit.target = self
            unit.action = #selector(unitChanged(_:))
            let apply = NSButton(title: L10n.str("应用"), target: self, action: #selector(applyCustomDuration))
            apply.isBordered = false
            apply.font = akFont(PanelMetrics.rowFontSize)
            apply.contentTintColor = akText
            let close = NSButton(title: "✕", target: self, action: #selector(cancelCustomDuration))
            close.isBordered = false
            close.font = akFont(PanelMetrics.rowFontSize)
            close.contentTintColor = akSecondary
            close.setAccessibilityLabel(L10n.str("取消自定义时长"))
            let row = NSStackView(views: [field, unit, apply, close])
            row.orientation = .horizontal
            row.spacing = 4
            views.append(row)
        }

        if store.didFail {
            views.append(akLabel(L10n.str("无法更改常亮设置"), size: PanelMetrics.rowFontSize, color: akSecondary))
        }
        return views
    }

    private func durationTitle() -> String {
        guard let duration = store.duration else { return L10n.str("不限时") }
        if let preset = Self.presets.first(where: { $0.1 == duration }) { return L10n.str(preset.0) }
        return Duration.seconds(duration).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], maximumUnitCount: 2))
    }

    private var customSeconds: TimeInterval? {
        guard let amount = Double(customAmount) else { return nil }
        let seconds = (amount * customUnit.seconds).rounded()
        return KeepAwakeStore.isValidDuration(seconds) ? seconds : nil
    }

    @objc private func modeChanged(_ sender: NSSegmentedControl) {
        let modes: [KeepAwakeStore.Mode] = [.off, .display, .displayAndSystem]
        guard sender.selectedSegment < modes.count else { return }
        store.setMode(modes[sender.selectedSegment])
        rebuild()
    }

    @objc private func durationSelected(_ sender: NSMenuItem) {
        store.setDuration(sender.tag < 0 ? nil : TimeInterval(sender.tag))
        if !store.didFail {
            editingDuration = false
            rebuild()
        }
    }

    @objc private func editCustomDuration(_ sender: NSMenuItem) {
        editingDuration = true
        rebuild()
    }

    @objc private func unitChanged(_ sender: NSPopUpButton) {
        customUnit = KeepAwakeUnit(rawValue: sender.selectedItem?.tag ?? 0) ?? .minutes
    }

    @objc private func applyCustomDuration() {
        guard let seconds = customSeconds else { return }
        store.setDuration(seconds)
        if !store.didFail {
            editingDuration = false
            rebuild()
        }
    }

    @objc private func cancelCustomDuration() {
        editingDuration = false
        rebuild()
    }
}

extension KeepAwakeSectionView: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        customAmount = (obj.object as? NSTextField)?.stringValue ?? ""
    }
}

// MARK: - 面板控制器（CombinedPanel 对位）

final class DropdownPanelController: NSViewController {
    let cardModel: CombinedCardModel
    let maxHeight: Double? // 非 nil = 分区区滚动 + 固定总高（CombinedCard.maxHeight 已算好）
    private var sectionsStack: NSStackView?
    private var scrollView: NSScrollView?
    private var contentStack: NSStackView?
    private var footer: PanelFooterView?
    private var sectionViews: [EntrySectionView] = []
    private var cancellables: Set<AnyCancellable> = []
    private var refreshPending = false
    private var builtEntries: [DropdownEntry] = []

    init(model: CombinedCardModel, maxHeight: Double? = nil) {
        cardModel = model
        self.maxHeight = maxHeight
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = PanelRootView(isLight: akPalette.isLight)
        view = root
        let stack = NSStackView(views: [])
        stack.orientation = .vertical
        stack.spacing = PanelMetrics.blockSpacing
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: PanelMetrics.cardPadding, left: PanelMetrics.cardPadding,
                                        bottom: PanelMetrics.cardPadding, right: PanelMetrics.cardPadding)
        root.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            root.widthAnchor.constraint(equalToConstant: DropdownPanelUI.width),
        ])
        if let maxHeight {
            root.heightAnchor.constraint(equalToConstant: CGFloat(maxHeight)).isActive = true
        }
        contentStack = stack

        if maxHeight != nil {
            let scroll = NSScrollView()
            scroll.hasVerticalScroller = true
            scroll.drawsBackground = false
            scroll.autohidesScrollers = true
            let flipped = FlippedView()
            let sections = NSStackView(views: [])
            sections.orientation = .vertical
            sections.spacing = PanelMetrics.blockSpacing
            sections.alignment = .leading
            sections.translatesAutoresizingMaskIntoConstraints = false
            flipped.addSubview(sections)
            NSLayoutConstraint.activate([
                sections.topAnchor.constraint(equalTo: flipped.topAnchor),
                sections.bottomAnchor.constraint(equalTo: flipped.bottomAnchor),
                sections.leadingAnchor.constraint(equalTo: flipped.leadingAnchor),
                sections.trailingAnchor.constraint(equalTo: flipped.trailingAnchor),
            ])
            scroll.documentView = flipped
            sectionsStack = sections
            scrollView = scroll
            stack.addArrangedSubview(scroll)
            scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
            if let docView = scroll.documentView {
                docView.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
            }
        } else {
            let sections = NSStackView(views: [])
            sections.orientation = .vertical
            sections.spacing = PanelMetrics.blockSpacing
            sections.alignment = .leading
            sectionsStack = sections
            stack.addArrangedSubview(sections)
        }
        let footer = PanelFooterView(kebab: true)
        self.footer = footer
        stack.addArrangedSubview(footer)
        rebuildSections()
        observeSources()
    }

    // MARK: 观察

    private func observeSources() {
        func observe<T: ObservableObject>(_ store: T) {
            store.objectWillChange.sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &cancellables)
        }
        observe(Shared.cpuStore)
        observe(Shared.ramStore)
        observe(Shared.netStore)
        observe(Shared.loadStore)
        observe(Shared.diskStore)
        observe(Shared.gpuStore)
        observe(Shared.probeStore)
        ThemeManager.shared.objectWillChange.sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &cancellables)
        cardModel.objectWillChange.sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &cancellables)
        NotificationCenter.default
            .publisher(for: UserDefaults.didChangeNotification, object: nil)
            .sink { [weak self] _ in self?.scheduleRefresh() }
            .store(in: &cancellables)
    }

    private func scheduleRefresh() {
        guard view.window != nil, !refreshPending else { return }
        refreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            refreshPending = false
            refresh()
        }
    }

    private func refresh() {
        let scrollOffset = scrollView?.documentVisibleRect.origin
        if cardModel.card.entries != builtEntries {
            rebuildSections()
            if let scrollOffset {
                scrollView?.documentView?.scroll(scrollOffset)
            }
        } else {
            applyTheme()
            for section in sectionViews {
                section.rebuildBody()
                section.updateChevron(expandedID: cardModel.card.expanded)
            }
        }
        updateSectionTops()
        view.needsLayout = true
    }

    private func applyTheme() {
        (view as? PanelRootView)?.refresh(isLight: akPalette.isLight)
    }

    // MARK: 分区构建

    private func rebuildSections() {
        guard let sectionsStack else { return }
        sectionViews = []
        sectionsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        builtEntries = cardModel.card.entries
        applyTheme()
        if cardModel.card.entries.isEmpty {
            // 空 dropdown 仍弹出下拉：点击有反馈，底行 ⋮（设置 / 退出）照常可用
            let block = PanelBlockView()
            block.content.addArrangedSubview(panelEmptyState(L10n.str("此菜单栏项的下拉没有内容"), detail: L10n.str("在设置中添加下拉内容。")))
            sectionsStack.addArrangedSubview(block)
            return
        }
        // R62 D2 两列网格：相邻半宽条目并排一行，落单半宽 / 整宽条目占满一行（CombinedCard.rows）
        for row in cardModel.card.rows {
            let rowStack = NSStackView(views: [])
            rowStack.orientation = .horizontal
            rowStack.spacing = PanelMetrics.blockSpacing
            rowStack.alignment = .top
            rowStack.distribution = .fill
            for entry in row {
                let section = EntrySectionView(entry: entry, panel: self, width: DropdownPanelUI.entryWidth(row))
                sectionViews.append(section)
                rowStack.addArrangedSubview(section)
            }
            sectionsStack.addArrangedSubview(rowStack)
        }
        for section in sectionViews {
            section.updateChevron(expandedID: cardModel.card.expanded)
        }
    }

    // MARK: 交互（写缝与卡片回声照抄 SwiftUI 版）

    func toggleEntry(_ id: UUID?) {
        guard let id else { return }
        var card = cardModel.card
        card.toggle(id)
        cardModel.card = card
        for section in sectionViews {
            section.updateChevron(expandedID: cardModel.card.expanded)
        }
        updateSectionTops()
    }

    // 弹出层写 menubar.config 唯一走 MenuBarConfigModel.edit 写缝（与设置页同缝）；
    // 卡片 entries 回声保留（CombinedCardModel 是弹出层临时模型，与常驻 model 生命周期不同）。
    func updateEntry(_ id: UUID, _ change: (inout DropdownEntry) -> Void) {
        guard let itemID = cardModel.itemID else { return }
        MenuBarConfigModel().edit { $0.updateEntry(id: id, in: itemID, change) }
        if let entries = AppSettings.shared.menuBarConfig.items.first(where: { $0.id == itemID })?.dropdown {
            cardModel.card.setEntries(entries)
        }
        refreshNow()
    }

    func removeEntry(_ id: UUID) {
        guard let itemID = cardModel.itemID else { return }
        MenuBarConfigModel().edit { $0.removeEntry(id: id, from: itemID) }
        if let entries = AppSettings.shared.menuBarConfig.items.first(where: { $0.id == itemID })?.dropdown {
            cardModel.card.setEntries(entries)
        }
        refreshNow()
    }

    private func refreshNow() {
        refresh()
        updateSectionTops()
        view.needsLayout = true
    }

    private func updateSectionTops() {
        var tops: [UUID: Double] = [:]
        for section in sectionViews {
            let frame = section.convert(section.bounds, to: view)
            // 卡片顶到分区顶（顶向下距离，同 SwiftUI 命名坐标空间）
            tops[section.entry.id] = Double(view.bounds.height - frame.maxY)
        }
        cardModel.sectionTops = tops
        if cardModel.card.expanded != nil {
            cardModel.onChange?() // 滚动后子卡片跟着分区走
        }
    }

    // 拨测条目 kebab → 配置目标浮层（EntryEditor 拨测路径的 AppKit 对位）
    func presentProbeEditor(entryID: UUID, anchor: NSView?) {
        let editor = ProbeEntryEditorController(entryID: entryID, panel: self)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = editor
        editor.presentingPopover = popover
        if let anchor {
            popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updateSectionTops()
        let height = maxHeight.map { CGFloat($0) } ?? view.fittingSize.height
        let size = NSSize(width: DropdownPanelUI.width, height: height)
        if preferredContentSize != size {
            preferredContentSize = size // NSPopover 跟随，等价 sizingOptions = .preferredContentSize
        }
    }
}

// 面板外壳：系统 popover 材质（R62 全主题统一），浅色面板外圈 0.5px 18% 黑；圆角 14
final class PanelRootView: NSVisualEffectView {
    init(isLight: Bool) {
        super.init(frame: .zero)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = PanelMetrics.cardCornerRadius
        layer?.masksToBounds = true
        refresh(isLight: isLight)
    }
    required init?(coder: NSCoder) { fatalError() }

    func refresh(isLight: Bool) {
        appearance = NSAppearance(named: isLight ? .aqua : .darkAqua)
        if isLight {
            layer?.borderWidth = PanelMetrics.blockStroke
            layer?.borderColor = NSColor.black.withAlphaComponent(PanelMetrics.lightOutlineOpacity).cgColor
        } else {
            layer?.borderWidth = 0
        }
    }
}

// 底行（PanelFooter kebab）：左档位提示（TierMonitor），右 ⋮ 菜单（曲线窗口 60/300、设置、检查更新）
final class PanelFooterView: NSView {
    private let monitor = TierMonitor()
    private let hint = akLabel("", size: PanelMetrics.headerFontSize, color: akSecondary, mono: true)
    private var kebab: NSButton?
    private var cancellables: Set<AnyCancellable> = []

    init(kebab: Bool) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let row = NSStackView(views: [hint])
        row.orientation = .horizontal
        row.spacing = 4
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        row.addArrangedSubview(spacer)
        let button = KebabButton { [weak self] in self?.menuItems() ?? [] }
        button.toolTip = L10n.str("更多")
        button.setAccessibilityLabel(L10n.str("更多"))
        button.setAccessibilityIdentifier("panel.more")
        self.kebab = button
        row.addArrangedSubview(button)
        addSubview(row)
        row.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PanelMetrics.blockPaddingHorizontal),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 20),
        ])
        hint.stringValue = monitor.hint
        monitor.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                self?.hint.stringValue = self?.monitor.hint ?? ""
            }
        }.store(in: &cancellables)
    }

    required init?(coder: NSCoder) { fatalError() }

    // 每次展开菜单时重读 curveWindow（ Picker 单选的 AppKit 对位：单选项）
    private func menuItems() -> [NSMenuItem] {
        let current = akCurveWindow()
        let m60 = NSMenuItem(title: L10n.str("60 秒"), action: #selector(setCurveWindow(_:)), keyEquivalent: "")
        m60.tag = 60
        m60.target = self
        m60.state = current == 60 ? .on : .off
        let m300 = NSMenuItem(title: L10n.str("5 分钟"), action: #selector(setCurveWindow(_:)), keyEquivalent: "")
        m300.tag = 300
        m300.target = self
        m300.state = current == 300 ? .on : .off
        var items: [NSMenuItem] = [m60, m300, NSMenuItem.separator()]
        let settings = NSMenuItem(title: L10n.str("设置…（⌘,）"), action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        items.append(settings)
        #if canImport(Sparkle)
        if AppUpdater.isAvailable {
            let update = NSMenuItem(title: L10n.str("检查更新…"), action: #selector(checkUpdates), keyEquivalent: "")
            update.target = self
            items.append(update)
        }
        #endif
        return items
    }

    @objc private func setCurveWindow(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.tag, forKey: "popover.curveWindow")
    }

    @objc private func openSettings() {
        SettingsWindowOpener.open()
    }

    #if canImport(Sparkle)
    @objc private func checkUpdates() {
        AppUpdater.checkForUpdates()
    }
    #endif
}

// MARK: - 拨测条目编辑浮层（EntryEditor probeList 路径：宽度 + 目标列表 + 移除；写缝同弹出层）

final class ProbeEntryEditorController: NSViewController {
    private let entryID: UUID
    private unowned let panel: DropdownPanelController
    // 移除条目时关掉自己（NSPopover 无从视图反查的公开 API）
    weak var presentingPopover: NSPopover?

    init(entryID: UUID, panel: DropdownPanelController) {
        self.entryID = entryID
        self.panel = panel
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var entry: DropdownEntry? {
        panel.cardModel.card.entries.first { $0.id == entryID }
    }

    override func loadView() {
        view = FlippedView()
        rebuild()
    }

    private func rebuild() {
        guard let root = view as? FlippedView else { return }
        root.subviews.forEach { $0.removeFromSuperview() }
        guard let entry else { return }
        let stack = NSStackView(views: [])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        root.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            root.widthAnchor.constraint(equalToConstant: 360),
        ])

        stack.addArrangedSubview(akLabel(entry.section.title, size: 13, weight: .semibold, color: akText))

        // 宽度（自动 / 1 列 / 2 列）
        stack.addArrangedSubview(row(label: L10n.str("宽度"), control: segmented(items: [L10n.str("自动"), L10n.str("1 列"), L10n.str("2 列")],
            selected: entry.columns.map { $0 == 1 ? 1 : 2 } ?? 0) { [weak self] segment in
                guard let self else { return }
                panel.updateEntry(entry.id) { $0.columns = segment == 0 ? nil : segment }
                rebuildAfterEdit()
            }, identifier: "menubar.entry.columns"))

        // 拨测目标列表：每个目标一组字段 + 删除；末尾添加（默认目标）
        for (i, target) in entry.probeTargets.enumerated() {
            let block = NSStackView(views: [])
            block.orientation = .vertical
            block.spacing = 6
            block.alignment = .leading
            let header = NSStackView(views: [
                akLabel(L10n.str("目标 %1$lld", i + 1), size: 11, weight: .semibold, color: akSecondary),
            ])
            header.orientation = .horizontal
            let spacer = NSView()
            spacer.setContentHuggingPriority(.init(1), for: .horizontal)
            header.addArrangedSubview(spacer)
            let remove = NSButton(title: L10n.str("删除"), target: self, action: #selector(removeTarget(_:)))
            remove.isBordered = false
            remove.font = akFont(11)
            remove.contentTintColor = akSecondary
            remove.setAccessibilityIdentifier("menubar.entry.probe.\(i).remove")
            remove.identifier = NSUserInterfaceItemIdentifier(target.id.uuidString)
            header.addArrangedSubview(remove)
            block.addArrangedSubview(header)

            let protos = ProbeProtocol.allCases
            let protoControl = segmented(items: protos.map(\.displayName), selected: protos.firstIndex(of: target.proto) ?? 0) { [weak self] segment in
                guard let self, segment < protos.count else { return }
                panel.updateEntry(entry.id) { change in
                    guard let j = change.probeTargets.firstIndex(where: { $0.id == target.id }) else { return }
                    change.probeTargets[j].proto = protos[segment]
                    change.probeTargets[j].port = nil // 切协议回落默认端口
                }
                rebuildAfterEdit()
            }
            block.addArrangedSubview(row(label: L10n.str("协议"), control: protoControl))

            let isHTTP = target.proto == .http
            let address = NSTextField(string: isHTTP ? (target.url ?? "") : target.host)
            address.font = akFont(PanelMetrics.rowFontSize)
            address.placeholderString = isHTTP ? "https://" : L10n.str("主机名或 IP")
            address.delegate = self
            // 字段身份：目标 id + url / host（结束编辑时回写）
            address.identifier = NSUserInterfaceItemIdentifier("\(target.id.uuidString)|\(isHTTP ? "url" : "host")")
            address.setAccessibilityIdentifier("menubar.entry.probe.\(i).\(isHTTP ? "url" : "host")")
            block.addArrangedSubview(row(label: isHTTP ? "URL" : L10n.str("地址"), control: address))

            let values = NSStackView(views: [])
            values.orientation = .horizontal
            values.spacing = 6
            if let defaultPort = target.proto.defaultPort {
                values.addArrangedSubview(numberField(label: L10n.str("端口"), value: target.port ?? defaultPort, range: 1...65535,
                                                      id: "menubar.entry.probe.\(i).port") { [weak self] port in
                    guard let self else { return }
                    panel.updateEntry(entry.id) { change in
                        guard let j = change.probeTargets.firstIndex(where: { $0.id == target.id }) else { return }
                        change.probeTargets[j].port = port == defaultPort ? nil : port
                    }
                })
            }
            values.addArrangedSubview(numberField(label: L10n.str("间隔(秒)"), value: target.intervalSeconds, range: 1...3600,
                                                  id: "menubar.entry.probe.\(i).interval") { [weak self] v in
                guard let self else { return }
                panel.updateEntry(entry.id) { change in
                    guard let j = change.probeTargets.firstIndex(where: { $0.id == target.id }) else { return }
                    change.probeTargets[j].intervalSeconds = v
                }
            })
            values.addArrangedSubview(numberField(label: L10n.str("超时(秒)"), value: target.timeoutSeconds, range: 1...60,
                                                  id: "menubar.entry.probe.\(i).timeout") { [weak self] v in
                guard let self else { return }
                panel.updateEntry(entry.id) { change in
                    guard let j = change.probeTargets.firstIndex(where: { $0.id == target.id }) else { return }
                    change.probeTargets[j].timeoutSeconds = v
                }
            })
            block.addArrangedSubview(row(label: L10n.str("数值"), control: values))
            stack.addArrangedSubview(block)
        }

        let add = NSButton(title: L10n.str("添加目标"), target: self, action: #selector(addTarget))
        add.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        add.imagePosition = .imageLeading
        add.isBordered = false
        add.font = akFont(PanelMetrics.rowFontSize)
        add.contentTintColor = akText
        add.setAccessibilityIdentifier("menubar.entry.probe.add")
        stack.addArrangedSubview(add)

        let bottom = NSStackView(views: [])
        bottom.orientation = .horizontal
        let bottomSpacer = NSView()
        bottomSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        bottom.addArrangedSubview(bottomSpacer)
        let removeEntry = NSButton(title: L10n.str("移除"), target: self, action: #selector(removeEntryAction))
        removeEntry.isBordered = false
        removeEntry.font = akFont(PanelMetrics.rowFontSize)
        removeEntry.contentTintColor = NSColor.systemRed
        removeEntry.setAccessibilityIdentifier("menubar.entry.remove")
        bottom.addArrangedSubview(removeEntry)
        stack.addArrangedSubview(bottom)

        preferredContentSize = NSSize(width: 360, height: root.fittingSize.height)
    }

    private func rebuildAfterEdit() {
        DispatchQueue.main.async { [weak self] in self?.rebuild() }
    }

    private func row(label: String, control: NSView, identifier: String? = nil) -> NSView {
        let labelField = akLabel(label, size: PanelMetrics.rowFontSize, color: akSecondary)
        let row = NSStackView(views: [labelField, control])
        row.orientation = .horizontal
        row.spacing = 10
        labelField.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        labelField.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        if let identifier {
            row.setAccessibilityIdentifier(identifier)
        }
        return row
    }

    // 分段控件闭包 target：经关联对象挂在控件上，生命周期 = 控件，无全局登记
    private func segmented(items: [String], selected: Int, change: @escaping (Int) -> Void) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: items, trackingMode: .selectOne, target: nil, action: nil)
        control.selectedSegment = min(max(selected, 0), items.count - 1)
        control.font = akFont(PanelMetrics.rowFontSize)
        let target = SegmentTarget(change)
        control.target = target
        control.action = #selector(SegmentTarget.changed(_:))
        objc_setAssociatedObject(control, &SegmentTarget.assocKey, target, .OBJC_ASSOCIATION_RETAIN)
        return control
    }

    private func numberField(label: String, value: Int, range: ClosedRange<Int>, id: String,
                             set: @escaping (Int) -> Void) -> NSView {
        let labelField = akLabel(label, size: 11, color: akSecondary)
        let field = NumberField(value: value, range: range, set: set)
        field.setAccessibilityIdentifier(id)
        let row = NSStackView(views: [labelField, field])
        row.orientation = .horizontal
        row.spacing = 3
        return row
    }

    @objc private func addTarget() {
        guard let entry else { return }
        panel.updateEntry(entry.id) { $0.probeTargets.append(ProbeTarget.defaultTarget()) }
        rebuildAfterEdit()
    }

    @objc private func removeTarget(_ sender: NSButton) {
        guard let entry, let idString = sender.identifier?.rawValue, let id = UUID(uuidString: idString) else { return }
        panel.updateEntry(entry.id) { $0.probeTargets.removeAll { $0.id == id } }
        rebuildAfterEdit()
    }

    @objc private func removeEntryAction() {
        guard let entry else { return }
        panel.removeEntry(entry.id)
        presentingPopover?.close()
    }
}

// NSSegmentedControl 的闭包 target（控件经关联对象持有）
private final class SegmentTarget: NSObject {
    static var assocKey: UInt8 = 0
    let handler: (Int) -> Void

    init(_ handler: @escaping (Int) -> Void) {
        self.handler = handler
        super.init()
    }

    @objc func changed(_ sender: NSSegmentedControl) {
        handler(sender.selectedSegment)
    }
}

// 数值输入框：结束编辑时解析并夹范围后写回（TextField(format: .number.grouping(.never)) 对位）
private final class NumberField: NSTextField, NSTextFieldDelegate {
    private let range: ClosedRange<Int>
    private let set: (Int) -> Void

    init(value: Int, range: ClosedRange<Int>, set: @escaping (Int) -> Void) {
        self.range = range
        self.set = set
        super.init(string: String(value))
        font = akFont(PanelMetrics.rowFontSize)
        usesSingleLineMode = true
        widthAnchor.constraint(equalToConstant: 54).isActive = true
        delegate = self
        target = self
        action = #selector(submit)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func submit() {
        guard let value = Int(stringValue.replacingOccurrences(of: ",", with: "")) else {
            return
        }
        set(min(max(value, range.lowerBound), range.upperBound))
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        submit()
    }
}

extension ProbeEntryEditorController: NSTextFieldDelegate {
    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, let entry,
              let identity = field.identifier?.rawValue, identity.contains("|") else { return }
        let parts = identity.split(separator: "|")
        guard parts.count == 2, let targetID = UUID(uuidString: String(parts[0])) else { return }
        let kind = String(parts[1])
        guard kind == "url" || kind == "host" else { return }
        let text = field.stringValue
        panel.updateEntry(entry.id) { change in
            guard let j = change.probeTargets.firstIndex(where: { $0.id == targetID }) else { return }
            if kind == "url" {
                change.probeTargets[j].url = text.isEmpty ? nil : text
            } else {
                change.probeTargets[j].host = text
            }
        }
    }
}
