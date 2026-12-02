import AppKit
import IstatusCore

// Menu bar block, direction D2 "dial" (.scratch/菜单栏-重设计/spec.md): a graphic in a 20×18 dial window on the left,
// label (secondary, small caps tracking) over the reading on the right, or one line side by side.
// Rings and icons sit without a dial window. Blocks have no chip background or dividers.
// 轻量 NSView 自绘，不用 SwiftUI hosting（内存预算）；只在 apply(新快照) 时 needsDisplay 重绘，无常驻定时器。
final class TrayItemView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var snapshot: TraySnapshot?
    // 模块主色（设置页可配，nil = 跟随主题）：有值时曲线/色块/文字按主色，双色模块次序列取亮度派生变体
    var moduleAccent: NSColor?
    // 展示块字号（数值行）；文案行与单位 = 字号 − 3
    var fontSize: CGFloat = 11
    // 展示块行数与两行对齐（一行时对齐不起作用）
    var lines: BlockLines = .two
    var alignment: BlockAlignment = .leading
    // 左右边距（MenuBarRender.padding）：多块项里块与块相接一侧为 0，内容间距只剩 blockGap
    var leadingPad: CGFloat = 4
    var trailingPad: CGFloat = 10
    // 只画迷你图（设置页预览条复用本视图画图形，文字由 SwiftUI 排），宽度 = 迷你图宽
    var graphicOnly = false
    private static let inlineGap: CGFloat = 3
    private static let sparkHeight: CGFloat = 18
    private static let sparkGap: CGFloat = 4
    private var valueFont: NSFont { NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold) }

    func apply(_ snap: TraySnapshot) {
        snapshot = snap
        needsDisplay = true
        invalidateIntrinsicContentSize()
    }

    // 菜单栏项宽度 = 左边距 + 迷你图 + 间距 5 + 文字宽 + 右边距；AppDelegate 据此设 item.length
    var desiredWidth: CGFloat {
        guard let snap = snapshot else { return 40 }
        if graphicOnly { return sparkWidth(snap.spark) }
        let top = attributed(snap.top).size().width
        var bottom = attributed(snap.bottom).size().width
        if snap.spark.probeDot != nil { bottom += 8 } // 状态点直径 5 + 间距 3
        let textWidth = lines == .one ? top + (top > 0 ? Self.inlineGap : 0) + bottom : max(top, bottom)
        let spark = sparkWidth(snap.spark)
        let gap: CGFloat = spark > 0 ? Self.sparkGap : 0
        return (leadingPad + spark + gap + textWidth + trailingPad).rounded(.up)
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: desiredWidth, height: 24)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let snap = snapshot else { return }
        var x = graphicOnly ? 0 : leadingPad
        let spark = sparkWidth(snap.spark)
        if spark > 0 {
            let rect = NSRect(
                x: x,
                y: (bounds.height - Self.sparkHeight) / 2,
                width: spark,
                height: Self.sparkHeight
            )
            drawSpark(snap.spark, in: rect)
            x += spark + Self.sparkGap
        }
        if graphicOnly { return }
        let top = attributed(snap.top)
        let bottom = attributed(snap.bottom)
        let w1 = top.size().width
        var w2 = bottom.size().width
        if snap.spark.probeDot != nil { w2 += 8 }
        let h1 = top.size().height
        let h2 = bottom.size().height
        let x1, x2, y1, y2: CGFloat
        if lines == .one {
            // 一行：文案在左、读数紧随其后，各自垂直居中
            x1 = x
            x2 = x + w1 + (w1 > 0 ? Self.inlineGap : 0)
            y1 = (bounds.height - h1) / 2
            y2 = (bounds.height - h2) / 2
        } else {
            // 两行：较短的一行按对齐方式在文字列（两行中较宽者）内摆放
            let factor: CGFloat = alignment == .leading ? 0 : alignment == .center ? 0.5 : 1
            let textWidth = max(w1, w2)
            y2 = (bounds.height - (h1 + 1 + h2)) / 2
            y1 = y2 + h2 + 1
            x1 = x + (textWidth - w1) * factor
            x2 = x + (textWidth - w2) * factor
        }
        if let (status, text) = snap.spark.probeDot {
            drawProbe(status: status, text: text, in: NSRect(x: x2, y: y2, width: bounds.width - x2, height: h2))
        } else {
            bottom.draw(at: NSPoint(x: x2, y: y2))
        }
        top.draw(at: NSPoint(x: x1, y: y1))
    }

    // MARK: - 文字

    private func attributed(_ parts: [TraySnapshot.TextPart]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for part in parts {
            let font: NSFont
            let color: NSColor
            switch (part.role, part.isUnit) {
            case (.dim, _):
                font = NSFont.systemFont(ofSize: fontSize - 3, weight: .semibold)
                color = readableLabel(alpha: 0.62)
            case (_, true):
                font = NSFont.systemFont(ofSize: fontSize - 3, weight: .medium)
                color = readableLabel(alpha: 0.62)
            default:
                // 读数按负载档取色（低档让位块色），无档读数用块色，否则系统标签色
                font = valueFont
                color = TrayTint.text(part, block: blockHex, palette: trayPalette).map { readable(hex($0)) } ?? readableLabel(alpha: 1)
            }
            // 行高压到字号（9/11px），两行 + 1px 间距控制在菜单栏 24px 内
            let para = NSMutableParagraphStyle()
            para.minimumLineHeight = font.pointSize
            para.maximumLineHeight = font.pointSize
            out.append(NSAttributedString(string: part.text, attributes: [
                .font: font,
                .foregroundColor: color,
                .kern: part.role == .dim ? font.pointSize * 0.04 : 0,
                .paragraphStyle: para,
            ]))
        }
        return out
    }

    // MARK: - 迷你图

    // 托盘色板：跟随系统时深色 One Dark、浅色高对比亮色线（定稿 HTML 亮部色），固定主题按主题色板
    private var trayPalette: ThemePalette {
        AppSettings.shared.theme.trayPalette(darkAppearance: isDark)
    }
    private var blockHex: UInt32? { moduleAccent?.rgbHex }

    // 图形色（曲线、柱、图标、拨测点）：按快照负载档取色，规则同读数文字（TrayTint）
    private func graphicColor(_ level: UsageLevel?, fallback: KeyPath<ThemePalette, UInt32>) -> NSColor {
        hex(TrayTint.graphic(level, block: blockHex, palette: trayPalette, fallback: fallback))
    }
    private var isDark: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    // 托盘显示色：按本视图（菜单栏）外观取稿参照底色（D2 起多块项也不叠灰底），
    // 不足 minimum（文字 4.6、曲线/色点 3）时保持色相调亮度（面板不走此路径）
    private var menuBarBackground: UInt32 {
        ModuleColor.trayBackground(dark: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua,
                                   combined: false)
    }

    // Dial window and graphic tracks: the label colour at low alpha, so it follows the menu bar appearance
    private func faint(_ alpha: CGFloat = 0.12) -> NSColor {
        var label = NSColor.black
        effectiveAppearance.performAsCurrentDrawingAppearance {
            label = NSColor.labelColor.usingColorSpace(.sRGB) ?? .black
        }
        return label.withAlphaComponent(alpha)
    }

    private func readable(_ color: NSColor, minimum: Double = ModuleColor.trayTextMinimum) -> NSColor {
        hex(ModuleColor.readable(color.rgbHex, on: menuBarBackground, minimum: minimum))
    }

    // 系统标签色（按本视图外观解析）乘 alpha 合成到参照底色后再过可读性校正
    private func readableLabel(alpha: Double) -> NSColor {
        var label = NSColor.black
        effectiveAppearance.performAsCurrentDrawingAppearance {
            label = NSColor.labelColor.usingColorSpace(.sRGB) ?? .black
        }
        let shown = ModuleColor.composite(label.rgbHex, alpha: alpha * label.alphaComponent, over: menuBarBackground)
        return hex(ModuleColor.readable(shown, on: menuBarBackground, minimum: ModuleColor.trayTextMinimum))
    }

    // 上/下行成对取色：两色并排显示，除对比度外还保证 OKLab ΔE ≥ 0.10
    private func trayColor(_ role: TraySnapshot.Role, minimum: Double) -> NSColor {
        let pair = ModuleColor.readablePair(sparkColor(.up).rgbHex, sparkColor(.down).rgbHex, on: menuBarBackground, minimum: minimum)
        return hex(role == .up ? pair.0 : pair.1)
    }

    private func sparkColor(_ role: TraySnapshot.Role) -> NSColor {
        if let accent = moduleAccent {
            switch role {
            case .up: return accent
            // 菜单栏随壁纸可为浅色而系统仍是深色模式：按本视图（菜单栏）外观判定明暗
            case .down: return accent.derivedSecondary(onDark: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
            case .ink, .dim: return .labelColor
            }
        }
        switch role {
        case .up: return hex(trayPalette.yellow)
        case .down: return hex(trayPalette.green)
        case .ink, .dim: return .labelColor
        }
    }

    // 中性色（RAM 块阵）同文字门槛 4.6（稿：#8c8878 → #706d60）
    private var neutralColor: NSColor {
        readable(moduleAccent ?? hex(trayPalette.foreground))
    }

    private func hex(_ value: UInt32) -> NSColor {
        NSColor(
            srgbRed: Double((value >> 16) & 0xff) / 255,
            green: Double((value >> 8) & 0xff) / 255,
            blue: Double(value & 0xff) / 255,
            alpha: 1
        )
    }

    private func sparkWidth(_ spark: TraySnapshot.Spark) -> CGFloat {
        switch spark {
        case .line, .dual, .probeLine, .dualBar: return 20 // dial window
        case .blocks: return 33
        case .bar: return 12 // narrow dial window around a vertical battery bar
        case .ring, .dualRing: return 18
        case .icon: return 16
        case .pins: return 38
        case .probe: return 0 // 拨测块的点+文字并入文字宽（attributed 不含点，宽度里补点径+间距）
        case .hidden: return 0
        }
    }

    private func drawSpark(_ spark: TraySnapshot.Spark, in rect: NSRect) {
        let level = snapshot?.level()
        // Series, bar and dual-bar forms sit in a dial window (rounded 5, faint fill); rings and icons do not
        switch spark {
        case .line, .probeLine, .dual, .bar, .dualBar:
            faint(0.1).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
        default:
            break
        }
        let inner = rect.insetBy(dx: 2, dy: 3) // 16×12 graphic inside the 20×18 window
        switch spark {
        case .hidden:
            break
        case .line(let data, let style):
            drawSeries(data, rect: inner, color: readable(graphicColor(level, fallback: \.accent), minimum: 3), style: style)
        case .probeLine(let data, _, _, let style): // 状态点随读数画在文字旁；序列同延迟档
            drawSeries(data, rect: inner, color: readable(graphicColor(level, fallback: \.accent), minimum: 3), style: style)
        case .dual(let up, let down, let style): // 上下行各按本方向的档；方向靠读数里的 ↑ ↓ 区分
            let (upColor, downColor) = dualColors
            if style == .line {
                // 同一坐标轴：两条线共用刻度（MenuBarRender 已按共同刻度折成占比），上行虚线、下行实线
                drawSeries(up, rect: inner, color: upColor, style: style, dashed: true)
                drawSeries(down, rect: inner, color: downColor, style: style)
            } else {
                drawMirrored(up: up, down: down, colors: (upColor, downColor), columns: style == .columns,
                             in: rect.insetBy(dx: 2, dy: 2))
            }
        case .dualBar(let up, let down):
            // Two 14×4 bars, upload on top
            let (upColor, downColor) = dualColors
            let bar = NSRect(x: rect.midX - 7, y: rect.midY + 1, width: 14, height: 4)
            drawBar(up, in: bar, color: upColor)
            drawBar(down, in: bar.offsetBy(dx: 0, dy: -6), color: downColor)
        case .dualRing(let up, let down):
            // Outer ring download (stroke 2.4), inner ring upload (stroke 2, gap 1)
            let (upColor, downColor) = dualColors
            drawRing(down, in: rect, color: downColor, radius: 7.8, width: 2.4)
            drawRing(up, in: rect, color: upColor, radius: 4.6, width: 2)
        case .blocks(let fraction):
            drawBlocks(fraction, in: rect)
        case .bar(let fraction):
            drawBattery(fraction, in: rect, color: readable(graphicColor(level, fallback: \.foreground), minimum: 3))
        case .ring(let fraction):
            drawRing(fraction, in: rect, color: readable(graphicColor(level, fallback: \.foreground), minimum: 3), radius: 7.7, width: 2.6)
        case .pins(let write, let read):
            drawPins(write: write, read: read, in: rect)
        case .probe(let status, let text):
            drawProbe(status: status, text: text, in: rect)
        case .icon(let symbol):
            drawIcon(symbol, in: rect)
        }
    }

    // 图标形式：SF Symbol 代替文案，用基础色（标签色），不按档着色（R62 q6）；居中画在迷你图位
    private func drawIcon(_ symbol: String, in rect: NSRect) {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            .applying(.init(paletteColors: [readableLabel(alpha: 1)]))
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
        let size = image.size
        image.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
    }

    // 上下行图形色：各按本方向读数的档
    private var dualColors: (NSColor, NSColor) {
        (readable(graphicColor(snapshot?.level(.up), fallback: \.accent), minimum: 3),
         readable(graphicColor(snapshot?.level(.down), fallback: \.accent), minimum: 3))
    }

    // 折线：数据已是 0…1 占比（MenuBarRender.scaled：百分比 0–100 绝对刻度，速率按窗口峰值 ×1.15）；面积图加 30% 填充；柱状图转 drawColumns
    private func drawSeries(_ data: [Double], rect: NSRect, color: NSColor, style: TraySnapshot.SeriesStyle, dashed: Bool = false) {
        if style == .columns { return drawColumns([data], colors: [color], in: rect) }
        guard data.count > 1 else { return }
        let pts = MenuBarRender.linePoints(data, in: rect, lo: 0, hi: 1)
        if style == .area {
            let area = NSBezierPath()
            area.move(to: pts[0])
            pts.dropFirst().forEach { area.line(to: $0) }
            area.line(to: CGPoint(x: pts[pts.count - 1].x, y: rect.minY))
            area.line(to: CGPoint(x: pts[0].x, y: rect.minY))
            area.close()
            color.withAlphaComponent(0.3).setFill()
            area.fill()
        }
        let path = NSBezierPath()
        path.move(to: pts[0])
        pts.dropFirst().forEach { path.line(to: $0) }
        path.lineWidth = dashed ? 1 : 1.2
        path.lineCapStyle = dashed ? .butt : .round
        path.lineJoinStyle = .round
        if dashed { path.setLineDash([2, 1.5], count: 2, phase: 0) }
        color.setStroke()
        path.stroke()
    }

    // RAM 记忆块阵：块高随位置递增，活跃度（已用占比）向右平滑衰减（keep_soft，±2 块软边）
    private func drawBlocks(_ fraction: Double, in rect: NSRect) {
        let count = 14
        let soft = 0.16
        let color = neutralColor
        for i in 0..<count {
            let position = Double(i + 1) / Double(count)
            let height = 4.0 + min(1.0, position) * 11.0
            var activity = max(0, min(1, 0.5 + (fraction - position) / (2 * soft)))
            activity = activity * activity * (3 - 2 * activity) // smoothstep 软边
            let block = NSBezierPath(roundedRect: NSRect(
                x: rect.minX + CGFloat(i) * 2.4,
                y: rect.minY + (rect.height - 1.5 - height),
                width: 1.7,
                height: height
            ), xRadius: 0.8, yRadius: 0.8)
            color.withAlphaComponent(0.2 + activity * 0.75).setFill()
            block.fill()
        }
    }

    // D2 dial columns: the 6 newest samples, 1pt gaps, newest on the right
    private static let columnSlots = 6

    // 柱状图：每个样本一根柱（新的在右），数据已是 0…1 占比（ceiling 1）；多序列（上下行）同列堆叠，几何同 MenuBarRender.columns
    private func drawColumns(_ series: [[Double]], colors: [NSColor], in rect: NSRect) {
        let slots = Self.columnSlots
        let slot = rect.width / CGFloat(slots)
        let columns = MenuBarRender.columns(series, count: slots, ceiling: 1)
        for (i, column) in columns.enumerated() {
            let x = rect.maxX - CGFloat(columns.count - i) * slot
            var y = rect.minY
            for (j, fraction) in column.enumerated() {
                let h = max(0.6, CGFloat(fraction) * rect.height) // 零值也留一道底线，看得出有样本
                colors[min(j, colors.count - 1)].setFill()
                NSRect(x: x, y: y, width: max(1, slot - 1), height: h).fill(using: .sourceOver)
                y += h
            }
        }
    }

    // 上下行镜像图：中线以上上行（向上长）、中线以下下行（向下长）；数据已按共同刻度折成 0…1 占比（MenuBarRender.spark）；
    // 柱状图取最新 6 个样本（新的在右），面积图为折线 + 30% 填充到中线
    private func drawMirrored(up: [Double], down: [Double], colors: (NSColor, NSColor), columns: Bool, in rect: NSRect) {
        let half = rect.height / 2
        let mid = rect.midY
        let n = min(up.count, down.count, columns ? Self.columnSlots : .max)
        let u = Array(up.suffix(n)), d = Array(down.suffix(n))
        if columns {
            let slot = rect.width / CGFloat(Self.columnSlots)
            for i in u.indices {
                let x = rect.maxX - CGFloat(u.count - i) * slot
                let w = max(1, slot - 1)
                colors.0.setFill()
                NSRect(x: x, y: mid, width: w, height: max(0.4, CGFloat(u[i]) * half)).fill(using: .sourceOver)
                colors.1.setFill()
                let h = max(0.4, CGFloat(d[i]) * half)
                NSRect(x: x, y: mid - h, width: w, height: h).fill(using: .sourceOver)
            }
            return
        }
        guard u.count > 1 else { return }
        let step = rect.width / CGFloat(u.count - 1)
        for (values, color, sign) in [(u, colors.0, CGFloat(1)), (d, colors.1, CGFloat(-1))] {
            let pts = values.enumerated().map { CGPoint(x: rect.minX + CGFloat($0.offset) * step, y: mid + sign * CGFloat($0.element) * half) }
            let area = NSBezierPath()
            area.move(to: CGPoint(x: pts[0].x, y: mid))
            pts.forEach { area.line(to: $0) }
            area.line(to: CGPoint(x: pts[pts.count - 1].x, y: mid))
            area.close()
            color.withAlphaComponent(0.3).setFill()
            area.fill()
            let line = NSBezierPath()
            line.move(to: pts[0])
            pts.dropFirst().forEach { line.line(to: $0) }
            line.lineWidth = 1
            line.lineJoinStyle = .round
            color.setStroke()
            line.stroke()
        }
    }

    // 环形：18pt 圆环，faint 轨道 + 自顶部顺时针按占比填充；上下行同心双环（外环下行、内环上行）
    private func drawRing(_ fraction: Double, in rect: NSRect, color: NSColor, radius: CGFloat, width: CGFloat) {
        let center = NSPoint(x: rect.midX, y: rect.midY)
        let track = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
        track.lineWidth = width
        faint(0.18).setStroke()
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

    // 上下行横条：rect 宽的轨道 + 按占比自左填充，圆角 2
    private func drawBar(_ fraction: Double, in rect: NSRect, color: NSColor) {
        faint(0.18).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
        let width = max(2.5, min(rect.width, fraction * rect.width))
        color.setFill()
        NSBezierPath(roundedRect: NSRect(x: rect.minX, y: rect.minY, width: width, height: rect.height), xRadius: 2, yRadius: 2).fill()
    }

    // 进度条形式：表盘窗里一根 6×14 竖向电量条，自底部按占比填充
    private func drawBattery(_ fraction: Double, in rect: NSRect, color: NSColor) {
        let track = NSRect(x: rect.midX - 3, y: rect.midY - 7, width: 6, height: 14)
        faint(0.18).setFill()
        NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).fill()
        let height = max(2, min(14, CGFloat(fraction) * 14))
        color.setFill()
        NSBezierPath(roundedRect: NSRect(x: track.minX, y: track.minY, width: 6, height: height), xRadius: 2, yRadius: 2).fill()
    }

    // 磁盘读写双针：写琥珀 / 读绿，16MB/s 满格
    private func drawPins(write: Double, read: Double, in rect: NSRect) {
        func pin(_ value: Double, x: CGFloat, color: NSColor) {
            let width = max(2.5, min(18, value / 16_000_000 * 18))
            color.withAlphaComponent(0.3).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: rect.midY - 1, width: 18, height: 2), xRadius: 1, yRadius: 1).fill()
            color.setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: rect.midY - 1, width: width, height: 2), xRadius: 1, yRadius: 1).fill()
        }
        pin(write, x: rect.minX, color: trayColor(.up, minimum: 3))
        pin(read, x: rect.minX + 20, color: trayColor(.down, minimum: 3)) // 主色模式下读针 = 亮度派生变体
    }

    // 拨测块：状态色点 + 延迟文字，同色按延迟档（失败红、超时黄、正常按延迟阈值；无读数灰，同 ProbePanel）
    private func drawProbe(status: Int, text: String, in rect: NSRect) {
        let displayColor = graphicColor(snapshot?.level(), fallback: \.gray)
        let dotR: CGFloat = 2.5
        let y = rect.midY
        readable(displayColor, minimum: 3).setFill()
        NSBezierPath(ovalIn: NSRect(x: rect.minX, y: y - dotR, width: dotR * 2, height: dotR * 2)).fill()
        let para = NSMutableParagraphStyle()
        para.minimumLineHeight = fontSize
        para.maximumLineHeight = fontSize
        NSAttributedString(string: text, attributes: [
            .font: valueFont,
            .foregroundColor: readable(displayColor),
            .paragraphStyle: para,
        ]).draw(at: NSPoint(x: rect.minX + dotR * 2 + 3, y: rect.minY))
    }
}

private extension NSColor {
    // 次序列色：按菜单栏明暗向白/黑混合（IstatusCore.ModuleColor 派生，保证面板/托盘同规则）
    func derivedSecondary(onDark: Bool) -> NSColor {
        let hex = ModuleColor.secondaryVariant(of: rgbHex, onDark: onDark)
        return NSColor(hex: hex)
    }

    var rgbHex: UInt32 {
        let c = usingColorSpace(.sRGB) ?? self
        return (UInt32(round(c.redComponent * 255)) << 16) | (UInt32(round(c.greenComponent * 255)) << 8) | UInt32(round(c.blueComponent * 255))
    }
}
