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

// 波次 2（内存 hard-push）：模块飞出卡片的 AppKit 实现（无 SwiftUI 树）。
// 规格 = main.swift 的 PopoverRoot + ModulePanelRegistry 各 SwiftUI 面板（CPU/RAM/Net/Load/Disk/GPU/Probe）
// + PanelFooter（kebab=false）+ CurveCanvas；语义件（PanelMetrics / CombinedPanel.width / UsageLevel 判档）照用。
// BrightnessCard / KeepAwakeCard 的运行时行为在波 1 已是 BrightnessSectionView / KeepAwakeSectionView
//（亮度、常亮分区 module == nil，不展开飞出卡片）；两个 SwiftUI 文件只剩设置页预览路径（波 3 迁移）。
// 数据刷新：Combine 订阅各 Store（objectWillChange → 下一 runloop 合并一次重建）；子窗口关闭时不再排重建。
// 尺寸：内容高度变化经 viewDidLayout 上报 onContentSizeChange（main.swift 的 updateFlyout 据此重摆窗口），
// 等价原 NSHostingController sizingOptions = .preferredContentSize + KVO。

// MARK: - 取色 / 字体（与 DropdownPanelAppKit.swift 同映射；该文件的同名件为 private，此处独立成套）

private func fyHex(_ value: UInt32, alpha: Double = 1) -> NSColor {
    NSColor(hex: value & 0xffffff, alpha: alpha)
}

private var fyPalette: ThemePalette { ThemeManager.shared.palette }

// line 高字节是 alpha（稿 rgba 描边）
private var fyLine: NSColor { fyHex(fyPalette.line, alpha: Double(fyPalette.line >> 24) / 255) }
private var fyAccent: NSColor { fyHex(fyPalette.accent) }
private var fyWrite: NSColor { fyHex(fyPalette.green) }
private var fyTrack: NSColor { fyHex(fyPalette.track) }
private var fyText: NSColor { fyHex(fyPalette.text) }
private var fySecondary: NSColor { fyHex(fyPalette.secondary) }

private func fyFont(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
    .systemFont(ofSize: size, weight: weight)
}

private func fyMono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
    .monospacedDigitSystemFont(ofSize: size, weight: weight)
}

private func fyLabel(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular,
                     color: NSColor, mono: Bool = false, tracking: CGFloat = 0) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = mono ? fyMono(size, weight) : fyFont(size, weight)
    field.textColor = color
    field.lineBreakMode = .byTruncatingTail
    field.usesSingleLineMode = true
    if tracking != 0 { field.attributedStringValue = NSAttributedString(string: text, attributes: [.kern: tracking, .font: field.font!, .foregroundColor: color]) }
    return field
}

private func fyLevelTint(_ level: UsageLevel?) -> NSColor {
    let palette = fyPalette
    return fyHex(level?.hex(in: palette) ?? palette.gray)
}

private func fyUsageTint(_ percent: Double) -> NSColor {
    fyLevelTint(UsageLevel.percent(percent,
                                   warning: Double(AppSettings.shared.warningThreshold),
                                   critical: Double(AppSettings.shared.criticalThreshold)))
}

private func fyNetTint(_ rate: NetRate, up: Bool) -> NSColor {
    let thresholds = AppSettings.shared.levelThresholds
    return fyLevelTint(up ? thresholds.upload(rate.upBytesPerSecond) : thresholds.download(rate.downBytesPerSecond))
}

private func fyCurveWindow() -> Int {
    UserDefaults.standard.object(forKey: "popover.curveWindow") as? Int ?? 60
}

private func fySamplingLabel() -> NSTextField {
    fyLabel(L10n.str("采样中…"), size: PanelMetrics.rowFontSize, color: fySecondary)
}

// 打开设置的目标（SettingsWindowOpener 是 enum，不能直接当 NSButton target）
private final class FlyoutOpenSettingsTarget: NSObject {
    static let shared = FlyoutOpenSettingsTarget()
    @objc func open() { SettingsWindowOpener.open() }
}

private func fyCapsuleButton(_ title: String, size: CGFloat, weight: NSFont.Weight) -> NSButton {
    let button = NSButton(title: title, target: FlyoutOpenSettingsTarget.shared, action: #selector(FlyoutOpenSettingsTarget.open))
    button.isBordered = false
    button.font = fyFont(size, weight)
    button.wantsLayer = true
    button.layer?.backgroundColor = fySecondary.withAlphaComponent(0.12).cgColor
    button.layer?.cornerRadius = 11
    button.contentTintColor = fyText
    button.heightAnchor.constraint(equalToConstant: size + 8).isActive = true
    return button
}

// 正文行（稿 `.r`）：13px 标签 … 右对齐值，等宽数字
private func fyRow(_ label: String, _ value: String, valueColor: NSColor? = nil) -> NSView {
    let labelField = fyLabel(label, size: PanelMetrics.rowFontSize, color: fyText, mono: true)
    labelField.toolTip = label
    let valueField = fyLabel(value, size: PanelMetrics.rowFontSize, color: valueColor ?? fyText, mono: true)
    valueField.toolTip = value
    let spacer = NSView()
    spacer.setContentHuggingPriority(.init(1), for: .horizontal)
    let stack = NSStackView(views: [labelField, spacer, valueField])
    stack.orientation = .horizontal
    stack.distribution = .fill
    stack.spacing = 2
    return stack
}

// 区块头大数字（稿 `.bh b`）：24 / 细体 / 字距 -.02em，阈值色
private func fyBigNumber(_ text: String, _ color: NSColor) -> NSTextField {
    let field = NSTextField(labelWithAttributedString: NSAttributedString(string: text, attributes: [
        .font: fyMono(PanelMetrics.bigNumberFontSize, .light),
        .foregroundColor: color,
        .kern: PanelMetrics.bigNumberTracking,
    ]))
    field.lineBreakMode = .byTruncatingTail
    field.usesSingleLineMode = true
    return field
}

// 区块头（稿 `.bh`）：标题 12px 加字距 … 右侧内容、kebab
private func fyBlockHeader(_ title: String, kebab items: (() -> [NSMenuItem])? = nil, right: NSView? = nil) -> NSView {
    let titleField = fyLabel(title, size: PanelMetrics.headerFontSize, weight: .medium,
                             color: fySecondary, tracking: PanelMetrics.headerTracking)
    let row = NSStackView(views: [titleField])
    row.orientation = .horizontal
    row.spacing = 6
    if let right { row.addArrangedSubview(right) }
    if let items {
        let kebab = KebabButton(items: items)
        row.addArrangedSubview(kebab)
    }
    let spacer = NSView()
    spacer.setContentHuggingPriority(.init(1), for: .horizontal)
    // 标题贴左：插 spacer 后保持 [title, spacer, right, kebab] 顺序
    row.insertArrangedSubview(spacer, at: 1)
    row.translatesAutoresizingMaskIntoConstraints = false
    let wrap = FlippedView()
    wrap.addSubview(row)
    NSLayoutConstraint.activate([
        row.leadingAnchor.constraint(equalTo: wrap.leadingAnchor),
        row.trailingAnchor.constraint(equalTo: wrap.trailingAnchor),
        row.topAnchor.constraint(greaterThanOrEqualTo: wrap.topAnchor),
        row.bottomAnchor.constraint(lessThanOrEqualTo: wrap.bottomAnchor),
        row.centerYAnchor.constraint(equalTo: wrap.centerYAnchor),
        wrap.heightAnchor.constraint(greaterThanOrEqualToConstant: 20),
    ])
    return wrap
}

private func fyEmptyState(_ title: String, detail: String) -> NSView {
    let stack = NSStackView(views: [
        fyLabel(title, size: PanelMetrics.rowFontSize, weight: .medium, color: fyText),
        fyLabel(detail, size: PanelMetrics.headerFontSize, color: fySecondary),
        fyCapsuleButton(L10n.str("打开设置"), size: PanelMetrics.headerFontSize, weight: .medium),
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

// MARK: - 图形（Canvas → NSView draw，顶左原点，翻转视图）

class FlyoutGraphicView: FlippedView {
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: graphicHeight)
    }
    let graphicHeight: CGFloat
    init(height: CGFloat) {
        graphicHeight = height
        super.init(frame: .zero)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// 轻量曲线（main.swift CurveCanvas 的 AppKit 对位，可复用类型：合并下拉 EntryGraphic 迁移时直接用）。
/// 折线 + 可选首序列填充；domain 缺省时 Y 轴从 0 到数据最大值。
final class CurveCanvasView: FlyoutGraphicView {
    var series: [[(Date, Double)]] = []
    var colors: [NSColor] = []
    var fillFirst = false
    // 首序列画虚线（上下行曲线的上行）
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

// 环形（UsageRing）：自顶部顺时针按占比填充，中间百分比读数；弧线几何 y 向上，视图非翻转
private final class UsageRingView: FlyoutGraphicView {
    var percent: Double = 0
    override var isFlipped: Bool { false }
    init() {
        super.init(height: 44)
        widthAnchor.constraint(equalToConstant: 44).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let clamped = min(max(percent, 0), 100)
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let track = NSBezierPath(ovalIn: NSRect(x: center.x - 19, y: center.y - 19, width: 38, height: 38))
        track.lineWidth = 6
        fyTrack.setStroke()
        track.stroke()
        if clamped > 0 {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: 19, startAngle: 90, endAngle: 90 - 360 * clamped / 100, clockwise: true)
            arc.lineWidth = 6
            arc.lineCapStyle = .round
            fyUsageTint(percent).setStroke()
            arc.stroke()
        }
        let text = NSAttributedString(string: "\(Int(percent.rounded()))%", attributes: [
            .font: fyMono(11, .medium),
            .foregroundColor: fyText,
        ])
        let size = text.size()
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }
}

// 用量进度条（usageBar）：高 8 圆角胶囊，按使用率填充、档位着色
private final class UsageBarView: FlyoutGraphicView {
    var percent: Double = 0
    init() {
        super.init(height: 8)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let capsule = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        fyTrack.setFill()
        capsule.fill()
        let width = bounds.width * min(max(percent, 0), 100) / 100
        let fill = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: width, height: bounds.height),
                                xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        fyUsageTint(percent).setFill()
        fill.fill()
    }
}

// 1pt 主题描边线（SwiftUI Divider().overlay(Theme.line)）
private final class FlyoutDivider: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 1) }
    override func draw(_ dirtyRect: NSRect) {
        fyLine.setFill()
        NSRect(x: 0, y: bounds.midY - 0.5, width: bounds.width, height: 1).fill(using: .sourceOver)
    }
}

// 圆点（速率图例）
private final class FlyoutDot: NSView {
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

// 两列速率（稿 `.two`，网络 / 磁盘 / 负载共用）：22 细体数字居中 + 色点标签
private func fyRateColumn(_ value: String, _ color: NSColor, _ label: String, valueColor: NSColor? = nil) -> NSView {
    let valueField = fyLabel(value, size: PanelMetrics.rateNumberFontSize, weight: .light,
                             color: valueColor ?? fyText, mono: true)
    valueField.alignment = .center
    let legendRow = NSStackView(views: [FlyoutDot(color: color), fyLabel(label, size: PanelMetrics.headerFontSize, color: fySecondary)])
    legendRow.orientation = .horizontal
    legendRow.spacing = 5
    let column = NSStackView(views: [valueField, legendRow])
    column.orientation = .vertical
    column.spacing = 2
    column.alignment = .centerX
    let wrap = FlippedView()
    wrap.wantsLayer = true
    wrap.layer?.backgroundColor = fyAccent.withAlphaComponent(0.08).cgColor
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

private func fyRateColumns(_ views: [NSView]) -> NSView {
    let stack = NSStackView(views: views)
    stack.orientation = .horizontal
    stack.distribution = views.count == 3 ? .fillEqually : .fill
    stack.spacing = views.count == 3 ? 4 : 0
    return stack
}

// 每核条形图 + 核心数 / 最高占用行（coreBars）：自底向上填充，颜色按比例着色
private final class FlyoutCoreBars: FlyoutGraphicView {
    var sample: CPUSample?
    // 柱自底向上填充，按非翻转（y 向上）坐标画
    override var isFlipped: Bool { false }
    init() {
        super.init(height: 41)
    }
    required init?(coder: NSCoder) { fatalError() }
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
            fyTrack.setFill()
            track.fill()
            let h = max(2, barAreaHeight * core.percent / 100)
            let fill = NSBezierPath(roundedRect: NSRect(x: x, y: barAreaHeight - h, width: w, height: h),
                                    xRadius: min(3, w / 2), yRadius: min(3, w / 2))
            fyUsageTint(core.percent).setFill()
            fill.fill()
            let label = NSAttributedString(string: fyCoreLabel(index, core.kind), attributes: [
                .font: fyFont(7),
                .foregroundColor: fySecondary,
            ])
            label.draw(at: NSPoint(x: x, y: barAreaHeight + 2))
        }
    }
}

private func fyCoreLabel(_ index: Int, _ kind: CoreKind) -> String {
    switch kind {
    case .performance: return "P\(index)"
    case .efficiency: return "E\(index)"
    case .unknown: return "\(index)"
    }
}

private func fyCoreBars(_ sample: CPUSample) -> NSView {
    let bars = FlyoutCoreBars()
    bars.sample = sample
    let countRow = fyRow(L10n.str("%1$lld 个核心", sample.cores.count),
                         L10n.str("最高 %1$lld%%", Int((sample.cores.map(\.percent).max() ?? 0).rounded())))
    let stack = NSStackView(views: [bars, countRow])
    stack.orientation = .vertical
    stack.spacing = 4
    return stack
}

// 拨测行（ProbeStatusRow）：圆点 + 协议 地址 … 状态文案；次级行成功率
private func fyProbeRow(target: ProbeTarget, status: ProbeStatus?, rate: Double?) -> NSView {
    let tint = fyLevelTint(AppSettings.shared.levelThresholds.probeLevel(status))
    let name = fyLabel("\(target.proto.displayName) \(target.displayAddress)", size: PanelMetrics.rowFontSize, color: fyText, mono: true)
    name.toolTip = target.displayAddress
    name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let statusText = fyLabel(probeStatusText(status), size: PanelMetrics.rowFontSize, color: tint, mono: true)
    let row = NSStackView(views: [FlyoutDot(color: tint), name, statusText])
    row.orientation = .horizontal
    row.spacing = 6
    row.setCustomSpacing(2, after: name)
    if let rate {
        let rateText = fyLabel(String(format: "%.1f%%", rate * 100), size: PanelMetrics.headerFontSize, color: fySecondary, mono: true)
        let trailing = NSStackView(views: [statusText, rateText])
        trailing.orientation = .vertical
        trailing.spacing = 2
        trailing.alignment = .trailing
        row.addArrangedSubview(trailing)
    }
    return row
}

// MARK: - 模块卡片（各 SwiftUI 面板的对位；每块一个 PanelBlockView）

private func fyModuleBlocks(for module: AppSettings.Module) -> [NSView] {
    let window = TimeInterval(fyCurveWindow())
    switch module {
    case .cpu:
        return [fyCPUBlock(window: window)]
    case .ram:
        return [fyRAMBlock(window: window)]
    case .net:
        return [fyNetBlock(window: window)]
    case .load:
        return [fyLoadBlock(window: window)]
    case .disk:
        return fyDiskBlocks(window: window)
    case .gpu:
        return fyGPUBlocks(window: window)
    case .probe:
        return [fyProbeBlock()]
    case .clock:
        return [] // 时间没有完整卡片，分区标题不展开
    }
}

private func fyCPUBlock(window: TimeInterval) -> NSView {
    let block = PanelBlockView()
    guard let sample = Shared.cpuStore.sample else {
        block.content.addArrangedSubview(fySamplingLabel())
        return block
    }
    let curve = CurveCanvasView(height: 90)
    curve.series = [Shared.cpuStore.series(window: window).map { ($0.date, $0.percent) }]
    curve.colors = [fyAccent]
    curve.fillFirst = true
    curve.domain = 0...100
    block.content.addArrangedSubview(fyBlockHeader("CPU", kebab: { fyCurveWindowMenu() },
                                                   right: fyBigNumber("\(Int(sample.total.rounded()))%", fyUsageTint(sample.total))))
    block.content.addArrangedSubview(curve)
    block.content.addArrangedSubview(FlyoutDivider())
    block.content.addArrangedSubview(fyBlockHeader(L10n.str("每核使用率")))
    block.content.addArrangedSubview(fyCoreBars(sample))
    return block
}

private func fyRAMBlock(window: TimeInterval) -> NSView {
    let block = PanelBlockView()
    guard let sample = Shared.ramStore.sample else {
        block.content.addArrangedSubview(fySamplingLabel())
        return block
    }
    let total = MemoryUsage.gigabytes(sample.totalBytes)
    let ring = UsageRingView()
    ring.percent = sample.usagePercent
    let rows = NSStackView(views: [
        fyRow(L10n.str("应用内存"), "\(gb(sample.usage.application)) GB"),
        fyRow(L10n.str("联动内存"), "\(gb(sample.usage.wired)) GB"),
        fyRow(L10n.str("已压缩"), "\(gb(sample.usage.compressed)) GB"),
        fyRow(L10n.str("总内存"), "\(String(format: "%.0f", total)) GB"),
    ])
    rows.orientation = .vertical
    rows.spacing = 4
    let top = NSStackView(views: [ring, rows])
    top.orientation = .horizontal
    top.spacing = 12
    let curve = CurveCanvasView(height: 90)
    curve.series = [Shared.ramStore.series(window: window).map { ($0.date, MemoryUsage.gigabytes($0.usedBytes)) }]
    curve.colors = [fyAccent]
    curve.fillFirst = true
    curve.domain = 0...max(total, 1)
    block.content.addArrangedSubview(fyBlockHeader(L10n.str("内存"), kebab: { fyCurveWindowMenu() },
                                                   right: fyBigNumber("\(gb(sample.usage.used)) GB", fyUsageTint(sample.usagePercent))))
    block.content.addArrangedSubview(top)
    block.content.addArrangedSubview(fyBlockHeader(L10n.str("历史")))
    block.content.addArrangedSubview(curve)
    return block
}

private func fyNetBlock(window: TimeInterval) -> NSView {
    let block = PanelBlockView()
    block.content.addArrangedSubview(fyBlockHeader(L10n.str("网络"), kebab: { fyCurveWindowMenu() }))
    guard let rate = Shared.netStore.sample else {
        block.content.addArrangedSubview(fySamplingLabel())
        return block
    }
    // 稿 `.two`：上行 / 下行两列大数字 + 图例；颜色按各自方向的网速阈值判档
    let up = fyNetTint(rate, up: true)
    let down = fyNetTint(rate, up: false)
    block.content.addArrangedSubview(fyRateColumns([
        fyRateColumn(networkRate(rate.upBytesPerSecond), up, L10n.str("上行 ↑"), valueColor: up),
        fyRateColumn(networkRate(rate.downBytesPerSecond), down, L10n.str("下行 ↓"), valueColor: down),
    ]))
    let curve = CurveCanvasView(height: 90)
    curve.series = [
        Shared.netStore.series(window: window).map { ($0.date, $0.up) },
        Shared.netStore.series(window: window).map { ($0.date, $0.down) },
    ]
    curve.colors = [up, down]
    block.content.addArrangedSubview(curve)
    return block
}

private func fyLoadBlock(window: TimeInterval) -> NSView {
    let block = PanelBlockView()
    guard let sample = Shared.loadStore.sample else {
        block.content.addArrangedSubview(fyBlockHeader(L10n.str("负载"), kebab: { fyCurveWindowMenu() }))
        block.content.addArrangedSubview(fySamplingLabel())
        return block
    }
    let tint = fyUsageTint(sample.usagePercent)
    let curve = CurveCanvasView(height: 90)
    curve.series = [Shared.loadStore.series(window: window).map { ($0.date, $0.load1) }]
    curve.colors = [fyAccent]
    curve.fillFirst = true
    block.content.addArrangedSubview(fyBlockHeader(L10n.str("负载"), kebab: { fyCurveWindowMenu() },
                                                   right: fyBigNumber(String(format: "%.2f", sample.averages.load1), tint)))
    block.content.addArrangedSubview(fyRateColumns([
        fyRateColumn(String(format: "%.2f", sample.averages.load1), tint, L10n.str("1 分钟")),
        fyRateColumn(String(format: "%.2f", sample.averages.load5), tint, L10n.str("5 分钟")),
        fyRateColumn(String(format: "%.2f", sample.averages.load15), tint, L10n.str("15 分钟")),
    ]))
    block.content.addArrangedSubview(fyRow(L10n.str("%1$lld 核 · 比例", sample.cores),
                                           "\(Int(sample.usagePercent.rounded()))%", valueColor: tint))
    block.content.addArrangedSubview(curve)
    return block
}

// 写入主色、读取亮度派生变体（无主色时：One Dark 绿/蓝）
private func fyDiskBlocks(window: TimeInterval) -> [NSView] {
    let block = PanelBlockView()
    guard let capacity = Shared.diskStore.capacity else {
        block.content.addArrangedSubview(fyBlockHeader(L10n.str("磁盘"), kebab: { fyCurveWindowMenu() }))
        block.content.addArrangedSubview(fySamplingLabel())
        return [block]
    }
    let percent = capacity.usagePercent
    let bar = UsageBarView()
    bar.percent = percent
    let caption = fyLabel(L10n.str("已用 %1$@%% · 可用 %2$@ GB / 总 %3$@ GB",
                                   String(format: "%.0f", percent), gb(capacity.availableBytes),
                                   String(format: "%.0f", MemoryUsage.gigabytes(capacity.totalBytes))),
                          size: PanelMetrics.headerFontSize, color: fySecondary)
    block.content.addArrangedSubview(fyBlockHeader(L10n.str("磁盘"), kebab: { fyCurveWindowMenu() },
                                                   right: fyBigNumber("\(gb(capacity.usedBytes)) GB", fyUsageTint(percent))))
    block.content.addArrangedSubview(bar)
    block.content.addArrangedSubview(caption)

    var blocks: [NSView] = [block]
    if let rate = Shared.diskStore.rate {
        // 十进制 MB/s
        let io = PanelBlockView()
        io.content.addArrangedSubview(fyRateColumns([
            fyRateColumn(String(format: "%.1f MB/s", rate.readBytesPerSecond / 1_000_000), fyAccent, L10n.str("读取")),
            fyRateColumn(String(format: "%.1f MB/s", rate.writeBytesPerSecond / 1_000_000), fyWrite, L10n.str("写入")),
        ]))
        if !Shared.diskStore.history.isEmpty {
            let curve = CurveCanvasView(height: 90)
            curve.series = [
                Shared.diskStore.series(window: window).map { ($0.date, $0.write) },
                Shared.diskStore.series(window: window).map { ($0.date, $0.read) },
            ]
            curve.colors = [fyWrite, fyAccent]
            io.content.addArrangedSubview(curve)
        }
        blocks.append(io)
    }
    return blocks
}

private func fyGPUBlocks(window: TimeInterval) -> [NSView] {
    let block = PanelBlockView()
    guard let metrics = Shared.gpuStore.metrics else {
        block.content.addArrangedSubview(fyBlockHeader("GPU", kebab: { fyCurveWindowMenu() }))
        block.content.addArrangedSubview(fySamplingLabel())
        return [block]
    }
    block.content.addArrangedSubview(fyBlockHeader("GPU", kebab: { fyCurveWindowMenu() },
                                                   right: fyBigNumber("\(Int((metrics.utilizationPercent ?? 0).rounded()))%",
                                                                      fyUsageTint(metrics.utilizationPercent ?? 0))))
    if metrics.utilizationPercent != nil {
        let curve = CurveCanvasView(height: 90)
        curve.series = [Shared.gpuStore.series(window: window).map { ($0.date, $0.utilization) }]
        curve.colors = [fyAccent]
        curve.fillFirst = true
        curve.domain = 0...100
        block.content.addArrangedSubview(curve)
    } else {
        block.content.addArrangedSubview(fySamplingLabel())
    }
    var blocks: [NSView] = [block]
    if let memory = metrics.memoryBytes {
        let memoryBlock = PanelBlockView()
        memoryBlock.content.addArrangedSubview(fyRow(L10n.str("显存估算"), String(format: "%.2f GB", MemoryUsage.gigabytes(memory))))
        memoryBlock.content.addArrangedSubview(fyLabel(L10n.str("Apple Silicon GPU 占用系统内存近似值"),
                                                       size: PanelMetrics.headerFontSize, color: fySecondary))
        blocks.append(memoryBlock)
    }
    return blocks
}

// 拨测卡片：各目标 名称（地址）/ 延迟 / 状态三色；kebab = 打开设置、立即拨测
private func fyProbeBlock() -> NSView {
    let block = PanelBlockView()
    let probe = Shared.probeStore
    let header = fyBlockHeader(L10n.str("拨测"), kebab: { [weak probe] in
        let configure = NSMenuItem(title: L10n.str("在设置中配置目标…"), action: #selector(FlyoutOpenSettingsTarget.open), keyEquivalent: "")
        configure.target = FlyoutOpenSettingsTarget.shared
        let probeNow = NSMenuItem(title: L10n.str("立即拨测"), action: #selector(FlyoutProbeTarget.probeNow), keyEquivalent: "")
        probeNow.target = FlyoutProbeTarget.shared
        probeNow.isEnabled = (probe?.targets.isEmpty == false)
        return [configure, probeNow]
    }, right: fyLabel(L10n.str("%1$lld 个目标", probe.targets.count),
                      size: PanelMetrics.headerFontSize, color: fySecondary))
    block.content.addArrangedSubview(header)
    for target in probe.targets {
        block.content.addArrangedSubview(fyProbeRow(target: target, status: probe.status(for: target),
                                                    rate: probe.samples?.successRate(targetID: target.id)))
    }
    if probe.targets.isEmpty {
        block.content.addArrangedSubview(fyEmptyState(L10n.str("没有拨测目标"), detail: L10n.str("在设置中添加拨测展示块。")))
    }
    return block
}

// 立即拨测的按钮目标（ProbeStore 是类但 action 需要 @objc 入口）
private final class FlyoutProbeTarget: NSObject {
    static let shared = FlyoutProbeTarget()
    @objc func probeNow() {
        Shared.probeStore.probeImmediately(targets: Shared.probeStore.targets)
    }
}

// kebab 曲线窗口菜单（每次展开重读当前值；写 UserDefaults，控制器经 didChangeNotification 重建）
private func fyCurveWindowMenu() -> [NSMenuItem] {
    let current = fyCurveWindow()
    let m60 = NSMenuItem(title: L10n.str("60 秒"), action: #selector(FlyoutCurveWindowTarget.setCurveWindow(_:)), keyEquivalent: "")
    m60.tag = 60
    m60.target = FlyoutCurveWindowTarget.shared
    m60.state = current == 60 ? .on : .off
    let m300 = NSMenuItem(title: L10n.str("5 分钟"), action: #selector(FlyoutCurveWindowTarget.setCurveWindow(_:)), keyEquivalent: "")
    m300.tag = 300
    m300.target = FlyoutCurveWindowTarget.shared
    m300.state = current == 300 ? .on : .off
    return [m60, m300]
}

private final class FlyoutCurveWindowTarget: NSObject {
    static let shared = FlyoutCurveWindowTarget()
    @objc func setCurveWindow(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.tag, forKey: "popover.curveWindow")
    }
}

// MARK: - 底行（PanelFooter kebab=false）：左档位提示（TierMonitor），右「曲线 N」胶囊

private final class FlyoutFooterView: NSView {
    private let monitor = TierMonitor()
    private let hint = fyLabel("", size: PanelMetrics.headerFontSize, color: fySecondary, mono: true)
    private let capsule = FlippedView()
    private let capsuleLabel = fyLabel("", size: PanelMetrics.headerFontSize, color: fySecondary, mono: true)
    private var cancellables: Set<AnyCancellable> = []

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        capsule.wantsLayer = true
        capsule.layer?.backgroundColor = fySecondary.withAlphaComponent(0.12).cgColor
        capsule.layer?.cornerRadius = 9
        capsule.addSubview(capsuleLabel)
        capsuleLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            capsuleLabel.centerXAnchor.constraint(equalTo: capsule.centerXAnchor),
            capsuleLabel.centerYAnchor.constraint(equalTo: capsule.centerYAnchor),
            capsuleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: capsule.leadingAnchor, constant: 8),
            capsuleLabel.topAnchor.constraint(greaterThanOrEqualTo: capsule.topAnchor, constant: 3),
            capsuleLabel.bottomAnchor.constraint(lessThanOrEqualTo: capsule.bottomAnchor, constant: -3),
        ])
        let row = NSStackView(views: [hint, capsule])
        row.orientation = .horizontal
        row.spacing = 4
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        row.insertArrangedSubview(spacer, at: 1)
        addSubview(row)
        row.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PanelMetrics.blockPaddingHorizontal),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PanelMetrics.blockPaddingHorizontal),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 20),
        ])
        refresh()
        monitor.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                hint.stringValue = monitor.hint
            }
        }.store(in: &cancellables)
    }

    required init?(coder: NSCoder) { fatalError() }

    // 曲线窗口标签随设置变化（UserDefaults.didChange → 控制器调 refresh）
    func refresh() {
        hint.stringValue = monitor.hint
        capsuleLabel.stringValue = L10n.str("曲线 %1$@", curveWindowLabel(fyCurveWindow()))
    }
}

// MARK: - 面板控制器（PopoverRoot 对位：模块卡片 + 底行，卡片外壳同 PanelRootView）

final class FlyoutPanelController: NSViewController {
    let module: AppSettings.Module
    // 内容高度变化上报（等价 hosting.sizingOptions = .preferredContentSize + KVO）
    var onContentSizeChange: (() -> Void)?
    private let contentStack = NSStackView(views: [])
    private var moduleArea: NSView?
    private var footer: FlyoutFooterView?
    private var cancellables: Set<AnyCancellable> = []
    private var refreshPending = false
    private var reportedHeight: CGFloat = 0

    init(module: AppSettings.Module) {
        self.module = module
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = PanelRootView(isLight: fyPalette.isLight)
        view = root
        contentStack.orientation = .vertical
        contentStack.spacing = PanelMetrics.blockSpacing
        contentStack.alignment = .leading
        contentStack.edgeInsets = NSEdgeInsets(top: PanelMetrics.cardPadding, left: PanelMetrics.cardPadding,
                                               bottom: PanelMetrics.cardPadding, right: PanelMetrics.cardPadding)
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(contentStack)
        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: root.topAnchor),
            contentStack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            contentStack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            root.widthAnchor.constraint(equalToConstant: CombinedPanel.width),
        ])
        rebuild()
        observeSources()
    }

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
        // 主题变化换面板色（文字色在建视图时定格，需整卡重建）；曲线窗口 / 阈值等设置同走此通知
        ThemeManager.shared.objectWillChange.sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &cancellables)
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
            rebuild()
        }
    }

    private func rebuild() {
        (view as? PanelRootView)?.refresh(isLight: fyPalette.isLight)
        if let moduleArea { contentStack.removeArrangedSubview(moduleArea); moduleArea.removeFromSuperview() }
        let area = FlippedView()
        let stack = NSStackView(views: fyModuleBlocks(for: module))
        stack.orientation = .vertical
        stack.spacing = PanelMetrics.blockSpacing
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        area.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: area.topAnchor),
            stack.bottomAnchor.constraint(equalTo: area.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: area.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: area.trailingAnchor),
        ])
        moduleArea = area
        contentStack.insertArrangedSubview(area, at: 0)
        if footer == nil {
            footer = FlyoutFooterView()
            contentStack.addArrangedSubview(footer!)
        } else {
            footer?.refresh()
        }
        view.needsLayout = true
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let height = view.fittingSize.height
        guard height != reportedHeight else { return }
        reportedHeight = height
        onContentSizeChange?()
    }
}
