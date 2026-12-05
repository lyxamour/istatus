import SwiftUI
import IstatusCore
import CPU
import RAM
import Net
import Load
import Disk
import GPU
import Probe

// 下拉面板深模块（R62 Combined 式）：输入 config entry + 各模块 Store，输出面板视图。
// 菜单栏 popover 与设置页预览共用同一份实现（预览 = 实际）；原 main.swift:786-1447 整体搬入，行为不变。

// GB 数字（下拉与模块卡共用）：一位小数。
func gb(_ bytes: UInt64) -> String { String(format: "%.1f", MemoryUsage.gigabytes(bytes)) }

// 拨测状态色（下拉分区与拨测卡片共用）：按档位取主题色。
func probeColor(_ status: ProbeStatus?) -> Color { levelTint(probeLevel(status)) }

/// 下拉面板与设置页的拨测判档：ProbeStatus → 负载档（失败红、超时黄、正常按延迟），无读数为 nil（灰）。
func probeLevel(_ status: ProbeStatus?) -> UsageLevel? {
    let thresholds = AppSettings.shared.levelThresholds
    switch status {
    case .normal(let ms): return thresholds.probe(statusCode: 1, latencyMs: ms)
    case .timeout: return thresholds.probe(statusCode: 2, latencyMs: nil)
    case .failure: return thresholds.probe(statusCode: 3, latencyMs: nil)
    case nil: return nil
    }
}

// 合并下拉状态源：分区 / 展开状态在 IstatusCore.CombinedCard，展开变化时通知 AppDelegate 摆放子卡片。
final class CombinedCardModel: ObservableObject {
    var itemID: UUID?
    @Published var card = CombinedCard() {
        didSet { if card.expanded != oldValue.expanded { onChange?() } }
    }
    // 各条目顶边距卡片顶（卡片坐标，随滚动更新）；子卡片顶边按此对齐，不触发重绘
    var sectionTops: [UUID: Double] = [:]
    var onChange: (() -> Void)?
}

private struct SectionTopsKey: PreferenceKey {
    static var defaultValue: [UUID: Double] = [:]
    static func reduce(value: inout [UUID: Double], nextValue: () -> [UUID: Double]) {
        value.merge(nextValue()) { $1 }
    }
}

// 菜单栏项下拉（R39c iStat Combined 式，#48 起分区 = 该项 dropdown，按存储顺序）：每个分区 = 标题 + 主图 + 关键值，不用下钻即可读；
// 点分区标题在右侧展开所属模块完整卡片。内容超出屏幕可见高度时（maxHeight 非 nil）分区区域滚动。底行档位 + ⋮。
struct CombinedPanel: View {
    private static let space = "combined.card"
    static let width: CGFloat = 380
    static func entryWidth(_ row: [DropdownEntry]) -> CGFloat {
        let content = width - 2 * PanelMetrics.cardPadding
        return row.count == 2 || row.first?.columns == 1 ? (content - PanelMetrics.blockSpacing) / 2 : content
    }
    @ObservedObject private var themeMgr = ThemeManager.shared
    @ObservedObject var model: CombinedCardModel
    var maxHeight: Double? = nil
    @ObservedObject private var cpu = Shared.cpuStore
    @ObservedObject private var ram = Shared.ramStore
    @ObservedObject private var net = Shared.netStore
    @ObservedObject private var load = Shared.loadStore
    @ObservedObject private var disk = Shared.diskStore
    @ObservedObject private var gpu = Shared.gpuStore
    @ObservedObject private var probe = Shared.probeStore
    @AppStorage("popover.curveWindow") private var curveWindow = 60
    @State private var editingProbe: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.blockSpacing) {
            if maxHeight != nil {
                ScrollView { sections }
            } else {
                sections
            }
            PanelFooter(kebab: true)
        }
        .frame(height: maxHeight.map { CGFloat($0 - 2 * PanelMetrics.cardPadding) })
        .cardChrome(isLight: themeMgr.palette.isLight)
        .environment(\.colorScheme, themeMgr.palette.isLight ? .light : .dark)
        .coordinateSpace(name: Self.space)
        .onPreferenceChange(SectionTopsKey.self) { tops in
            model.sectionTops = tops
            if model.card.expanded != nil { model.onChange?() } // 滚动后子卡片跟着分区走
        }
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.blockSpacing) {
            if model.card.entries.isEmpty {
                // 空 dropdown 仍弹出下拉：点击有反馈，底行 ⋮（设置 / 退出）照常可用
                PanelBlock {
                    panelEmptyState(L10n.str("此菜单栏项的下拉没有内容"), detail: L10n.str("在设置中添加下拉内容。"))
                }
            }
            // R62 D2 两列网格：相邻半宽条目并排一行，落单半宽 / 整宽条目占满一行（CombinedCard.rows）
            ForEach(Array(model.card.rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: PanelMetrics.blockSpacing) {
                    ForEach(row) { entry in
                        entryBlock(entry)
                        .frame(width: Self.entryWidth(row), alignment: .leading)
                        .clipped()
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: SectionTopsKey.self, value: [entry.id: proxy.frame(in: .named(Self.space)).minY])
                        })
                    }
                }
            }
        }
    }

    @ViewBuilder
    func entryBlock(_ entry: DropdownEntry, preview: Bool = false) -> some View {
        if let module = entry.section.module {
            PanelBlock {
                header(entry, module: module)
                if entry.section == .first(of: module) { headline(module, entry: entry) }
                summary(entry)
            }
        } else {
            PanelBlock {
                switch entry.section {
                case .brightness: BrightnessCard(preview: preview, showKeepAwake: entry.showKeepAwake ?? true)
                case .keepAwake: KeepAwakeCard(preview: preview)
                default: EmptyView()
                }
            }
        }
    }

    // 分区标题（可点，› 提示可展开所属模块完整卡片）… 右侧主数值（只在该模块的首个分区，如「CPU 概览」）
    private func header(_ entry: DropdownEntry, module: AppSettings.Module) -> some View {
        let section = entry.section
        return HStack(spacing: 6) {
            // 时间没有完整卡片：标题不展开、不带 ›
            Button { if module != .clock { model.card.toggle(entry.id) } } label: {
                HStack(spacing: 4) {
                    // R62 D2：块头 = 字形 + 名称
                    Image(systemName: module.symbol)
                        .font(.system(size: 10, weight: .medium))
                    Text(section.title)
                        .font(.system(size: PanelMetrics.headerFontSize, weight: .medium))
                        .tracking(PanelMetrics.headerTracking)
                    if module != .clock {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees(model.card.expanded == entry.id ? 180 : 0))
                    }
                }
                .foregroundStyle(Theme.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.str("打开%1$@完整卡片", module.displayName))
            .accessibilityLabel(section.title)
            .accessibilityIdentifier("combined.section.\(section.rawValue)")
            Spacer(minLength: 2)
            if section == .probeList {
                Menu {
                    Button(L10n.str("配置目标…")) { editingProbe = entry.id }
                    Button(L10n.str("立即拨测")) { probe.probeImmediately(targets: entry.probeTargets) }
                        .disabled(entry.probeTargets.isEmpty)
                } label: { Image(systemName: "ellipsis").rotationEffect(.degrees(90)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(L10n.str("拨测操作")).accessibilityLabel(L10n.str("拨测操作"))
                .popover(isPresented: Binding(get: { editingProbe == entry.id }, set: { if !$0 { editingProbe = nil } })) {
                    probeEditor(entry.id)
                }
            } else if entry.form.needsHistory && !section.forms.isEmpty {
                Menu {
                    Picker(L10n.str("曲线窗口"), selection: Binding(
                        get: { entry.curveWindow ?? 0 },
                        set: { value in updateEntry(entry.id) { $0.curveWindow = value == 0 ? nil : value } }
                    )) {
                        Text(L10n.str("跟随全局（%1$@）", curveWindowLabel(curveWindow))).tag(0)
                        Text(L10n.str("60 秒")).tag(60)
                        Text(L10n.str("5 分钟")).tag(300)
                    }
                } label: { Image(systemName: "ellipsis").rotationEffect(.degrees(90)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(L10n.str("曲线窗口")).accessibilityLabel(L10n.str("曲线窗口"))
            }
        }
        .frame(minHeight: 20)
    }

    private func updateEntry(_ id: UUID, _ change: (inout DropdownEntry) -> Void) {
        guard let itemID = model.itemID else { return }
        var config = AppSettings.shared.menuBarConfig
        config.updateEntry(id: id, in: itemID, change)
        guard let entries = config.items.first(where: { $0.id == itemID })?.dropdown else { return }
        model.card.setEntries(entries)
        AppSettings.shared.menuBarConfig = config
    }

    @ViewBuilder
    private func probeEditor(_ id: UUID) -> some View {
        if let entry = model.card.entries.first(where: { $0.id == id }) {
            EntryEditor(entry: entry, update: { change in updateEntry(id, change) }, remove: {
                guard let itemID = model.itemID else { return }
                var config = AppSettings.shared.menuBarConfig
                config.removeEntry(id: id, from: itemID)
                if let entries = config.items.first(where: { $0.id == itemID })?.dropdown {
                    model.card.setEntries(entries)
                }
                AppSettings.shared.menuBarConfig = config
                editingProbe = nil
            })
        }
    }

    @ViewBuilder
    private func headline(_ module: AppSettings.Module, entry: DropdownEntry) -> some View {
        switch module {
        case .cpu:
            if let total = cpu.sample?.total { bigValue("\(Int(total.rounded()))", "%", usageTint(total).color) }
        case .ram:
            if let sample = ram.sample { bigValue(gb(sample.usage.used), " GB", usageTint(ramPercent(sample)).color) }
        case .gpu:
            if let utilization = gpu.metrics?.utilizationPercent { bigValue("\(Int(utilization.rounded()))", "%", usageTint(utilization).color) }
        case .load:
            if let sample = load.sample { bigValue(String(format: "%.2f", sample.averages.load1), nil, usageTint(sample.usagePercent).color) }
        case .disk:
            if let capacity = capacity(entry) { bigValue(gb(capacity.usedBytes), " GB", usageTint(capacity.usagePercent).color) }
        case .net, .probe, .clock:
            EmptyView() // 拨测分区逐目标列出延迟，不另给汇总
        }
    }

    // 分区主图 + 关键值：曲线复用模块卡片的 CurveCanvas（矮版），两列速率复用 rateColumn，每核复用 coreBars
    @ViewBuilder
    private func summary(_ entry: DropdownEntry) -> some View {
        let window = TimeInterval(entry.curveWindow ?? curveWindow)
        switch entry.section {
        case .cpuOverview:
            if let total = cpu.sample?.total {
                EntryGraphic(form: entry.form, series: [cpu.series(window: window).map { ($0.date, $0.percent) }], domain: 0...100, percent: total)
                if entry.form == .text { panelRow(L10n.str("使用率"), "\(Int(total.rounded()))%", valueColor: usageTint(total).color) }
            } else { sampling }
        case .cpuCores:
            if let sample = cpu.sample {
                if entry.coreStyle == .numbers { coreNumbers(sample) } else { coreBars(sample) }
            } else { sampling }
        case .cpuProcesses, .memProcesses:
            // shortcut: 还没有进程排行数据源，分区只占位；接上数据源时换成排行
            Text(L10n.str("暂无数据")).font(.system(size: PanelMetrics.headerFontSize)).foregroundStyle(Theme.secondary)
        case .netInterfaces:
            interfaceRows
        case .memOverview:
            if let sample = ram.sample {
                let total = Double(max(sample.totalBytes, 1))
                EntryGraphic(form: entry.form, series: [ram.series(window: window).map { ($0.date, Double($0.usedBytes) / total * 100) }],
                             domain: 0...100, percent: ramPercent(sample))
                panelRow(L10n.str("应用 · 联动 · 已压缩"), "\(gb(sample.usage.application)) · \(gb(sample.usage.wired)) · \(gb(sample.usage.compressed)) GB")
            } else { sampling }
        case .gpuOverview:
            if let utilization = gpu.metrics?.utilizationPercent {
                EntryGraphic(form: entry.form, series: [gpu.series(window: window).map { ($0.date, $0.utilization) }], domain: 0...100, percent: utilization)
                if entry.form == .text { panelRow(L10n.str("使用率"), "\(Int(utilization.rounded()))%", valueColor: usageTint(utilization).color) }
                if let memory = gpu.metrics?.memoryBytes { panelRow(L10n.str("显存估算"), String(format: "%.2f GB", MemoryUsage.gigabytes(memory))) }
            } else { sampling }
        case .loadAverage:
            if let sample = load.sample {
                EntryGraphic(form: entry.form, series: [load.series(window: window).map { ($0.date, $0.load1) }])
                panelRow(L10n.str("1 · 5 · 15 分钟"), String(format: "%.2f · %.2f · %.2f", sample.averages.load1, sample.averages.load5, sample.averages.load15))
            } else { sampling }
        case .netRate:
            if let rate = entry.interface.map({ net.interfaceSamples[$0] }) ?? net.sample {
                let up = netTint(rate, up: true), down = netTint(rate, up: false)
                if let name = entry.interface { panelRow(L10n.str("接口"), name) }
                if entry.interface == nil { interfaceRows } // 汇总条目带接口明细；单接口条目不重复
                // 曲线形式图例同线型：上行虚线、下行实线
                let line = entry.form == .sparkline
                HStack(alignment: .top, spacing: 0) {
                    rateColumn(networkRate(rate.upBytesPerSecond), up, L10n.str("上行 ↑"), valueColor: up, legend: line ? .dashed : .dot)
                    rateColumn(networkRate(rate.downBytesPerSecond), down, L10n.str("下行 ↓"), valueColor: down, legend: line ? .solid : .dot)
                }
                if entry.form == .stacked {
                    // 堆积柱：按网卡堆叠，每网卡上下行同色不同深浅，网卡间色相区分
                    EntryGraphic(form: entry.form, interfaces: stackedInterfaces(window: window, selected: entry.interface), window: window)
                } else {
                    let series = net.series(window: window, interface: entry.interface)
                    EntryGraphic(form: entry.form, series: [series.map { ($0.date, $0.up) }, series.map { ($0.date, $0.down) }], colors: [up, down])
                }
            } else { sampling }
        case .diskSpace:
            if let capacity = capacity(entry) {
                if let volume = entry.volume { panelRow(L10n.str("卷"), volume) }
                EntryGraphic(form: entry.form, percent: capacity.usagePercent)
                panelRow(L10n.str("已用 %1$@%%", String(format: "%.0f", capacity.usagePercent)), L10n.str("可用 %1$@ GB", gb(capacity.availableBytes)))
            } else { sampling }
        case .diskIO:
            if let rate = disk.rate {
                EntryGraphic(form: entry.form, series: [disk.series(window: window).map { ($0.date, $0.read + $0.write) }])
                panelRow(L10n.str("读 · 写"), String(format: "%.1f · %.1f MB/s", rate.readBytesPerSecond / 1_000_000, rate.writeBytesPerSecond / 1_000_000))
            } else { sampling }
        case .probeList:
            ForEach(Array(entry.probeTargets.enumerated()), id: \.offset) { _, target in
                let status = probeStatus(target)
                HStack(spacing: 6) {
                    Circle().fill(probeColor(status)).frame(width: 8, height: 8)
                    Text("\(target.proto.displayName) \(target.displayAddress)")
                        .lineLimit(1).truncationMode(.tail)
                        .help(target.displayAddress)
                        .accessibilityLabel("\(target.proto.displayName) \(target.displayAddress)")
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(probeText(status)).foregroundStyle(probeColor(status))
                        if let rate = probe.samples?.successRate(targetID: target.id) {
                            Text(String(format: "%.1f%%", rate * 100))
                                .font(.system(size: PanelMetrics.headerFontSize))
                                .foregroundStyle(Theme.secondary)
                        }
                    }
                }
                .font(.system(size: PanelMetrics.rowFontSize).monospacedDigit())
                .foregroundStyle(Theme.text)
            }
            if entry.probeTargets.isEmpty {
                panelEmptyState(L10n.str("没有拨测目标"), detail: L10n.str("在设置中添加目标，查看连接状态。"))
            }
        case .clockTime:
            ClockEntryRow(entry: entry)
        case .brightness, .keepAwake:
            EmptyView()
        }
    }

    // 根卷读采样值；其它卷按需现读（随磁盘采样重绘刷新）
    private func capacity(_ entry: DropdownEntry) -> DiskCapacity? {
        entry.volume.map { DiskCapacity.of(volume: $0) } ?? disk.capacity
    }

    private func probeStatus(_ target: ProbeTarget) -> ProbeStatus? {
        probe.status(for: target)
    }

    private var sampling: some View { Text(L10n.str("采样中…")).foregroundStyle(Theme.secondary) }

    // R62：网络接口明细——每个活动接口一行（名称 … 右对齐上下行速率，完整单位）；最多 3 行，按上下行合计降序
    private var interfaceRows: some View {
        let busiest = NetRate.busiest(net.interfaceSamples)
        return ForEach(busiest.indices, id: \.self) { i in
            panelRow(busiest[i].name,
                     "↑ \(networkRate(busiest[i].rate.upBytesPerSecond)) · ↓ \(networkRate(busiest[i].rate.downBytesPerSecond))",
                     valueColor: netTint(busiest[i].rate, up: true))
        }
    }

    /// 堆积柱数据：窗口内每网卡的上行 / 下行序列；指定接口只取该接口，汇总条目取全部有历史的接口（名字排序保证颜色稳定）。
    private func stackedInterfaces(window: TimeInterval, selected: String?)
        -> [(name: String, up: [(Date, Double)], down: [(Date, Double)])] {
        let cutoff = Date().addingTimeInterval(-window)
        let names = selected.map { [$0] } ?? net.interfaceHistory.keys.sorted()
        return names.compactMap { name in
            guard let points = net.interfaceHistory[name]?.filter({ $0.date >= cutoff }), !points.isEmpty else { return nil }
            return (name, points.map { ($0.date, $0.up) }, points.map { ($0.date, $0.down) })
        }
    }


    private func ramPercent(_ sample: RAMSample) -> Double {
        sample.totalBytes > 0 ? Double(sample.usage.used) / Double(sample.totalBytes) * 100 : 0
    }


    private func probeText(_ status: ProbeStatus?) -> String {
        switch status {
        case .normal(let ms): return String(format: "%.0f ms", ms)
        case .timeout: return L10n.str("超时")
        case .failure: return L10n.str("失败")
        case nil: return "—"
        }
    }
}

// 下拉「时间」条目：文案（国家旗帜 + 国名 / 城市名，空则不显示）… 右侧时间，每秒刷新。菜单栏下拉与设置页预览共用。
struct ClockEntryRow: View {
    let entry: DropdownEntry

    var body: some View {
        TimelineView(.periodic(from: .clockEpoch, by: 1)) { context in
            HStack {
                // nil 文案 = 跟随默认（旗帜 + 国名 / 城市名，随语言实时变化）；空串 = 不显示
                let label = entry.label ?? (entry.clock?.autoLabel() ?? "")
                if !label.isEmpty {
                    Text(label)
                        .font(.system(size: PanelMetrics.rowFontSize))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(label)
                        .accessibilityLabel(label)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Spacer(minLength: 0)
                }
                Text((entry.clock ?? ClockSettings()).text(at: context.date))
                    .font(.system(size: 17, weight: .light).monospacedDigit())
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .help((entry.clock ?? ClockSettings()).text(at: context.date))
                    .layoutPriority(1)
                    .accessibilityIdentifier("entry.clock.text")
            }
        }
    }
}

extension Date {
    // 时间刷新节拍起点：固定整秒，视图重绘时节拍不变（.now 每次重绘都换起点）
    static let clockEpoch = Date(timeIntervalSinceReferenceDate: 0)
}

// 下拉条目主图（R56）：按条目形式画曲线 / 面积图 / 柱状图 / 进度条 / 环形，文字形式不画图。
// 菜单栏下拉与设置页下拉预览共用（预览 = 实际）；colors 为空用主题强调色，柱状图与曲线同 domain 上限归一。
// 两条序列 = 上下行（上行在前）：柱状图 / 面积图以中线上下镜像，曲线同一坐标轴（上行虚线），
// 进度条两根半高细条、环形同心双环（外环下行），刻度共用两者窗内较大值（MenuBarRender.mirrored）。
struct EntryGraphic: View {
    let form: BlockForm
    var series: [[(Date, Double)]] = []
    var colors: [Color] = []
    var domain: ClosedRange<Double>? = nil
    var percent: Double? = nil
    /// 堆积柱（网络下拉）用：每网卡的上行 / 下行时间序列
    var interfaces: [(name: String, up: [(Date, Double)], down: [(Date, Double)])] = []
    var window: TimeInterval = 60

    var body: some View {
        if form != .text, form != .icon {
            content
                .accessibilityElement()
                .accessibilityLabel(form.title)
                .accessibilityIdentifier("entry.graphic.\(form.rawValue)")
        }
    }

    @ViewBuilder private var content: some View {
        let colors = self.colors.isEmpty ? [Theme.accent] : self.colors
        let dual = series.count == 2
        let mirrored = dual ? MenuBarRender.mirrored(up: series[0].map(\.1), down: series[1].map(\.1), count: .max) : (up: [], down: [])
        switch form {
        case .area where dual:
            MirroredCanvas(up: mirrored.0, down: mirrored.1, colors: colors, columns: false)
        case .sparkline, .area:
            CurveCanvas(series: series, colors: colors, fillFirst: form == .area, dashedFirst: dual, domain: domain, height: 44)
        case .column where dual:
            MirroredCanvas(up: mirrored.0, down: mirrored.1, colors: colors, columns: true)
        case .column:
            ColumnCanvas(series: series.map { $0.map(\.1) }, colors: colors, ceiling: domain?.upperBound, height: 44)
        case .stacked:
            StackedColumnsCanvas(interfaces: interfaces, window: window)
        case .bar where dual:
            VStack(spacing: 2) {
                fractionBar(mirrored.0.last ?? 0, colors[0])
                fractionBar(mirrored.1.last ?? 0, colors[min(1, colors.count - 1)])
            }
        case .bar:
            usageBar(percent ?? 0)
        case .ring where dual:
            DualRing(up: mirrored.0.last ?? 0, down: mirrored.1.last ?? 0, colors: (colors[0], colors[min(1, colors.count - 1)]))
        case .ring:
            UsageRing(percent: percent ?? 0)
        case .text, .icon:
            EmptyView()
        }
    }
}

// 半高细条（上下行进度条）：高 4（单根进度条 8 的一半），按占比填充
private func fractionBar(_ fraction: Double, _ color: Color) -> some View {
    GeometryReader { geo in
        ZStack(alignment: .leading) {
            Capsule().fill(Theme.track)
            Capsule().fill(color).frame(width: geo.size.width * min(max(fraction, 0), 1))
        }
    }
    .frame(height: 4)
}

// 上下行镜像图：中线以上上行（向上长）、以下下行（向下长），占比已按共同刻度归一（MenuBarRender.mirrored）；
// 柱状图每个样本一根柱（最多 60 根，新的在右），面积图折线 + 15% 填充到中线。
struct MirroredCanvas: View {
    let up: [Double]
    let down: [Double]
    let colors: [Color]
    let columns: Bool

    var body: some View {
        Canvas { context, size in
            let mid = size.height / 2
            let upColor = colors[0], downColor = colors[min(1, colors.count - 1)]
            if columns {
                let slots = 60
                let slot = size.width / CGFloat(slots)
                let n = min(slots, up.count)
                for i in 0..<n {
                    let x = size.width - CGFloat(n - i) * slot
                    let (u, d) = (up[up.count - n + i], down[down.count - n + i])
                    let w = max(1, slot - 1.5)
                    let hu = max(0.5, CGFloat(u) * mid), hd = max(0.5, CGFloat(d) * mid)
                    context.fill(Path(CGRect(x: x, y: mid - hu, width: w, height: hu)), with: .color(upColor))
                    context.fill(Path(CGRect(x: x, y: mid, width: w, height: hd)), with: .color(downColor))
                }
                return
            }
            guard up.count > 1 else { return }
            let step = size.width / CGFloat(up.count - 1)
            for (values, color, sign) in [(up, upColor, CGFloat(-1)), (down, downColor, CGFloat(1))] {
                let points = values.enumerated().map { CGPoint(x: CGFloat($0.offset) * step, y: mid + sign * CGFloat($0.element) * mid) }
                var line = Path()
                line.addLines(points)
                var area = line
                area.addLine(to: CGPoint(x: points[points.count - 1].x, y: mid))
                area.addLine(to: CGPoint(x: points[0].x, y: mid))
                area.closeSubpath()
                context.fill(area, with: .color(color.opacity(0.15)))
                context.stroke(line, with: .color(color), lineWidth: 1.5)
            }
        }
        .frame(height: 44)
    }
}

// 上下行环形：同心双环，外环下行、内环上行，自顶部顺时针按占比（共同刻度）填充
struct DualRing: View {
    let up: Double
    let down: Double
    let colors: (Color, Color)

    var body: some View {
        HStack {
            ZStack {
                ring(down, colors.1).frame(width: 44, height: 44)
                ring(up, colors.0).frame(width: 30, height: 30)
            }
            .frame(width: 44, height: 44)
            Spacer(minLength: 0)
        }
    }

    private func ring(_ fraction: Double, _ color: Color) -> some View {
        ZStack {
            Circle().stroke(Theme.track, lineWidth: 5)
            Circle().trim(from: 0, to: min(max(fraction, 0), 1))
                .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

// 柱状图：每个样本一根柱（最多 60 根，新的在右），多序列同列堆叠；几何同菜单栏（MenuBarRender.columns）。
// shortcut: 窗口样本多于 60 时只画最近 60 个；要整窗可先按 CurveSeries 降采样再画。
struct ColumnCanvas: View {
    let series: [[Double]]
    let colors: [Color]
    var ceiling: Double? = nil
    var height: CGFloat = 44

    var body: some View {
        Canvas { context, size in
            let slots = 60
            let slot = size.width / CGFloat(slots)
            let columns = MenuBarRender.columns(series, count: slots, ceiling: ceiling)
            for (i, column) in columns.enumerated() {
                let x = size.width - CGFloat(columns.count - i) * slot
                var y = size.height
                for (j, fraction) in column.enumerated() {
                    let h = max(1, CGFloat(fraction) * size.height)
                    y -= h
                    context.fill(Path(CGRect(x: x, y: y, width: max(1, slot - 1.5), height: h)),
                                 with: .color(colors[min(j, colors.count - 1)]))
                }
            }
        }
        .frame(height: height)
    }
}

// 堆积柱状图（网络下拉）：每个时间槽一根柱，段 = 网卡；上半自中线上行、下半下行，中线即分割线。
// 同一网卡上下行同色不同深浅（实色 = 上行、半透明 = 下行），网卡间色相区分，避免把不同来源误读成同一色。
// shortcut: 时间槽内多样本只取最后一个（同 ColumnCanvas 取尾样本）；窗口样本对齐精度受采样间隔限制。
struct StackedColumnsCanvas: View {
    let interfaces: [(name: String, up: [(Date, Double)], down: [(Date, Double)])]
    let window: TimeInterval
    var height: CGFloat = 44

    /// 网卡色板（色相互异的固定 8 色）；颜色按接口名的稳定哈希分配，进程重启不变。
    private static let palette: [Color] = [0x61afef, 0x98c379, 0xe5c07b, 0xc678dd, 0x56b6c2, 0xe06c75, 0xd19a66, 0x61d345].map { Color(hexValue: $0) }
    static func color(for name: String) -> Color {
        var hash: UInt64 = 5381
        for byte in name.utf8 { hash = hash &* 33 &+ UInt64(byte) }
        return palette[Int(hash % UInt64(palette.count))]
    }

    var body: some View {
        Canvas { context, size in
            let mid = size.height / 2
            // 中线：上 / 下行的分割线
            context.fill(Path(CGRect(x: 0, y: mid - 0.5, width: size.width, height: 1)), with: .color(Theme.secondary))
            guard !interfaces.isEmpty, window > 0 else { return }
            let slots = 60
            let slotDuration = window / TimeInterval(slots)
            let now = Date()
            // 按时间槽桶化（槽内取最后一个样本），返回每槽各网卡的值（nil = 该槽无样本）；
            // 超窗样本钳进最旧槽不丢弃（index 取 min 钳位），未来时间戳（时钟偏差）按最新槽算
            func bucket(_ points: [(Date, Double)]) -> [Double?] {
                var slots_: [Double?] = .init(repeating: nil, count: slots)
                for (date, value) in points {
                    let age = max(0, now.timeIntervalSince(date))
                    let index = slots - 1 - min(Int(age / slotDuration), slots - 1)
                    slots_[index] = value  // 样本按时间升序，后写覆盖 = 槽内最新
                }
                return slots_
            }
            let ups = interfaces.map { bucket($0.up) }
            let downs = interfaces.map { bucket($0.down) }
            // 上下行共用一个刻度（窗口内槽合计较大者），保证两半可比
            let totals = (0..<slots).map { s in max(ups.compactMap { $0[s] }.reduce(0, +), downs.compactMap { $0[s] }.reduce(0, +)) }
            let scale = totals.max() ?? 0
            guard scale > 0 else { return }
            let slot = size.width / CGFloat(slots)
            for s in 0..<slots {
                let x = size.width - CGFloat(slots - s) * slot
                let w = max(1, slot - 1.5)
                var upY = mid
                var downY = mid
                for i in 0..<interfaces.count {
                    let color = Self.color(for: interfaces[i].name)
                    if let v = ups[i][s] {
                        let h = max(0.5, CGFloat(v / scale) * mid)
                        upY -= h
                        context.fill(Path(CGRect(x: x, y: upY, width: w, height: h)), with: .color(color))
                    }
                    if let v = downs[i][s] {
                        let h = max(0.5, CGFloat(v / scale) * mid)
                        context.fill(Path(CGRect(x: x, y: downY, width: w, height: h)), with: .color(color.opacity(0.5)))
                        downY += h
                    }
                }
            }
        }
        .frame(height: height)
    }
}

// 环形：按百分比自顶部顺时针填充，中间百分比读数；颜色按用量档（同进度条）。
struct UsageRing: View {
    let percent: Double

    var body: some View {
        let clamped = min(max(percent, 0), 100)
        HStack {
            ZStack {
                Circle().stroke(Theme.track, lineWidth: 6)
                Circle().trim(from: 0, to: clamped / 100)
                    .stroke(usageTint(percent).color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int(percent.rounded()))%")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.text)
            }
            .frame(width: 44, height: 44)
            Spacer(minLength: 0)
        }
    }
}

// 用量进度条（磁盘容量、合并下拉内存 / 磁盘分区共用）：宽度按使用率填充，颜色按比例着色
func usageBar(_ percent: Double) -> some View {
    GeometryReader { geo in
        ZStack(alignment: .leading) {
            Capsule().fill(Theme.track)
            Capsule().fill(usageTint(percent).color).frame(width: geo.size.width * min(max(percent, 0), 100) / 100)
        }
    }
    .frame(height: 8)
}

// 稿 `.crow .cv`：17 细体数值 + 12 次色单位（原 CombinedPanel 私有方法，提升为文件级）。
private func bigValue(_ number: String, _ unit: String? = nil, _ color: Color? = nil) -> some View {
    (Text(number).foregroundColor(color ?? Theme.text)
        + Text(unit ?? "").font(.system(size: PanelMetrics.headerFontSize)).foregroundColor(Theme.secondary))
        .font(.system(size: 24, weight: .light).monospacedDigit())
        .tracking(-0.24)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
}
