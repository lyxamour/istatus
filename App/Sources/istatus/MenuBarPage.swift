import AppKit
import SwiftUI
import UniformTypeIdentifiers
import IstatusCore

// 菜单栏设置页（#50，原型变体 1 = iStat 7 式「在预览上编辑」）：预览条上点项选中、点展示块弹出设置，
// 拖动项 / 展示块排序，+ 先选指标再建项；下方左侧为选中项的下拉预览，悬停显示分区开关与把手。
// 只依赖 SwiftUI + IstatusCore（离屏渲染脚本单独编译本文件）；颜色用系统语义色随深浅切换。

/// 页面数据：每次编辑经 MenuBarConfig 的 API 改动并立即写 menubar.config，菜单栏经 UserDefaults.didChangeNotification 跟随。
final class MenuBarConfigModel: ObservableObject {
    let settings: AppSettings
    @Published private(set) var config: MenuBarConfig

    init(settings: AppSettings = .shared) {
        self.settings = settings
        config = settings.menuBarConfig
    }

    func edit(_ change: (inout MenuBarConfig) -> Void) {
        var next = config
        change(&next)
        guard next != config else { return }
        config = next
        settings.menuBarConfig = next
    }

    /// 别处写了 menubar.config（另一窗口、自己的写入回声）时同步；值相同不重发。
    func reloadIfChanged() {
        let fresh = settings.menuBarConfig
        if fresh != config { config = fresh }
    }
}

struct MenuBarPage: View {
    @StateObject private var model: MenuBarConfigModel
    @State private var selectedItem: UUID?
    @State private var editingBlock: UUID?
    @State private var reorder: Reorder?
    @State private var dragCount = 0
    @State private var dropdownHover = false

    /// 拖动中的实时排序预览：拖动期间按预览次序显示，松手才写配置。
    enum Reorder: Equatable {
        case items(ReorderPreview<UUID>)
        case blocks(ReorderPreview<UUID>, item: UUID)
        case sections(ReorderPreview<DropdownSection>, item: UUID)
    }

    init(model: @autoclosure @escaping () -> MenuBarConfigModel = MenuBarConfigModel()) {
        _model = StateObject(wrappedValue: model())
    }

    private var config: MenuBarConfig { model.config }

    /// 选中项：用户点过且仍存在的项，否则第一项；零项时为 nil。
    private var selectedIndex: Int? {
        config.items.firstIndex { $0.id == selectedItem } ?? (config.items.isEmpty ? nil : 0)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("菜单栏").font(.system(size: 24, weight: .bold)).padding(.bottom, 6)
                Text("点菜单栏中的项选中它，点项内的展示块弹出设置；拖动菜单栏项、展示块排序；点 + 添加。悬停下方下拉预览可开关、拖动分区。")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)
                strip.padding(.bottom, 28)
                if let index = selectedIndex {
                    HStack(alignment: .top, spacing: 24) {
                        dropdownEditor(config.items[index], index: index)
                        itemCard(config.items[index], index: index)
                    }
                } else {
                    Text("菜单栏上还没有 istatus 的项。点预览条右侧的 + 选择一个指标添加。")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("menubar.empty")
                }
            }
            .padding(EdgeInsets(top: 26, leading: 28, bottom: 28, trailing: 28))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in
            model.reloadIfChanged()
        }
    }

    // MARK: 预览条

    private var strip: some View {
        HStack(spacing: 6) {
            Spacer(minLength: 0)
            ForEach(Array(shownItems.enumerated()), id: \.element.id) { index, item in
                itemChip(item, index: index)
            }
            MetricMenu(help: "添加菜单栏项") { metric in
                var id: UUID?
                model.edit { id = $0.addItem(metric: metric) }
                selectedItem = id
            } label: {
                Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
            }
            // 虚线框加在 Menu 外层：borderlessButton 菜单的 label 只保留文字 / 图像，加在 label 上的描边不画
            .frame(width: 18, height: 18)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.secondary, style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
            .accessibilityIdentifier("menubar.addItem")
            Text(Date.now.formatted(.dateTime.month().day().weekday().hour().minute()))
                .font(.system(size: 12, weight: .medium)).monospacedDigit()
                .padding(.leading, 8)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 30)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
        // 落在项之间的空隙也按预览提交
        .onDrop(of: [UTType.text], delegate: ReorderDrop(enter: {}, commit: commitReorder))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("菜单栏预览")
        .accessibilityIdentifier("menubar.strip")
    }

    private func itemChip(_ item: MenuBarItem, index: Int) -> some View {
        let selected = item.id == selectedIndex.map { config.items[$0].id }
        return HStack(spacing: MenuBarRender.blockGap) {
            ForEach(Array(shownBlocks(item).enumerated()), id: \.element.id) { j, block in
                blockChip(block, item: item, itemIndex: index, blockIndex: j)
            }
            MetricMenu(help: "添加展示块") { metric in
                selectedItem = item.id
                model.edit { $0.addBlock(metric: metric, to: item.id) }
            } label: {
                Image(systemName: "plus").font(.system(size: 9, weight: .semibold))
            }
            .frame(width: 14, height: 14)
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.secondary.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
            .accessibilityIdentifier("menubar.item.\(index).addBlock")
        }
        .padding(.horizontal, 4)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 5).fill(selected ? Color.accentColor.opacity(0.12) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1))
        .opacity(isDragged(item.id) ? 0.5 : 1)
        .contentShape(Rectangle())
        .onTapGesture { selectedItem = item.id }
        .onDrag {
            startReorder(.items(ReorderPreview(original: config.items.map(\.id), dragged: item.id)))
            return NSItemProvider(object: item.id.uuidString as NSString)
        }
        .onDrop(of: [UTType.text], delegate: ReorderDrop(enter: { hover(item: item.id, block: nil) }, commit: commitReorder))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("菜单栏项 \(index + 1)")
        .accessibilityIdentifier("menubar.item.\(index)")
    }

    private func blockChip(_ block: DisplayBlock, item: MenuBarItem, itemIndex: Int, blockIndex: Int) -> some View {
        let tint = block.colorHex.map { Color(hexValue: $0) } ?? usageColor(block.metric.sampleUsage)
        let editing = editingBlock == block.id
        return Button {
            selectedItem = item.id
            editingBlock = block.id
        } label: {
            // 同菜单栏 TrayItemView：图形在左，右侧文字一行并排或两行（较短一行按对齐方式摆放）
            HStack(spacing: 3) {
                switch block.form {
                case .icon: Image(systemName: block.metric.symbol).font(.system(size: CGFloat(block.fontSize))).foregroundStyle(tint)
                case .sparkline: Image(systemName: "chart.xyaxis.line").font(.system(size: CGFloat(block.fontSize))).foregroundStyle(tint)
                case .bar: Capsule().fill(tint).frame(width: 14, height: 3)
                case .text: EmptyView()
                }
                // 行内容取 MenuBarRender.model（同菜单栏）：文案行弱化，读数行按块色
                let snapshot = MenuBarRender.model(for: block, reading: MetricReading(parts: block.metric.sampleParts)).snapshot
                let size = CGFloat(block.fontSize)
                let line = { (parts: [TraySnapshot.TextPart]) in
                    parts.first?.role == .dim
                        ? Text(parts.map(\.text).joined()).font(.system(size: size - 2, weight: .bold)).foregroundStyle(.secondary)
                        : Text(parts.map(\.text).joined()).font(.system(size: size).monospacedDigit()).foregroundStyle(tint)
                }
                if block.lines == .one {
                    HStack(spacing: 3) {
                        if !snapshot.top.isEmpty { line(snapshot.top) }
                        line(snapshot.bottom)
                    }
                } else {
                    VStack(alignment: block.alignment.horizontal, spacing: 0) {
                        if !snapshot.top.isEmpty {
                            line(snapshot.top).frame(height: snapshot.top.first?.role == .dim ? size - 1 : size + 1)
                        }
                        line(snapshot.bottom).frame(height: size + 1)
                    }
                    .fixedSize()
                }
            }
            .lineLimit(1)
            .padding(.leading, MenuBarRender.padding(index: blockIndex, count: item.blocks.count).leading)
            .padding(.trailing, MenuBarRender.padding(index: blockIndex, count: item.blocks.count).trailing)
            // 固定宽度照实截断，预览即可看到过窄的效果（#47 交接风险）
            .frame(width: block.width > 0 ? CGFloat(block.width) : nil, height: 24, alignment: .leading)
            .clipped()
            .background(RoundedRectangle(cornerRadius: 4).strokeBorder(editing ? Color.primary.opacity(0.7) : Color.clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isDragged(block.id) ? 0.5 : 1)
        .onDrag {
            startReorder(.blocks(ReorderPreview(original: item.blocks.map(\.id), dragged: block.id), item: item.id))
            return NSItemProvider(object: block.id.uuidString as NSString)
        }
        .onDrop(of: [UTType.text], delegate: ReorderDrop(enter: { hover(item: item.id, block: block.id) }, commit: commitReorder))
        .popover(isPresented: Binding(get: { editing }, set: { if !$0 { editingBlock = nil } }), arrowEdge: .bottom) {
            BlockEditor(block: block, update: { change in
                model.edit { $0.updateBlock(id: block.id, in: item.id, change) }
            }, remove: {
                editingBlock = nil
                model.edit { $0.removeBlock(id: block.id, from: item.id) }
            })
        }
        .help("点按编辑\(block.metric.title)，拖动排序")
        .accessibilityLabel("\(block.metric.title) 展示块")
        .accessibilityIdentifier("menubar.item.\(itemIndex).block.\(blockIndex)")
    }

    // MARK: 拖动排序

    private var shownItems: [MenuBarItem] {
        guard case .items(let preview) = reorder else { return config.items }
        return preview.order.compactMap { id in config.items.first { $0.id == id } }
    }

    private func shownBlocks(_ item: MenuBarItem) -> [DisplayBlock] {
        guard case .blocks(let preview, let owner) = reorder, owner == item.id else { return item.blocks }
        return preview.order.compactMap { id in item.blocks.first { $0.id == id } }
    }

    private func shownSections(_ item: MenuBarItem) -> [DropdownSection] {
        guard case .sections(let preview, let owner) = reorder, owner == item.id else { return item.dropdown }
        return preview.order
    }

    private func isDragged(_ id: UUID) -> Bool {
        switch reorder {
        case .items(let preview), .blocks(let preview, _): return preview.dragged == id
        default: return false
        }
    }

    private func isDraggedSection(_ section: DropdownSection, item: UUID) -> Bool {
        guard case .sections(let preview, let owner) = reorder else { return false }
        return owner == item && preview.dragged == section
    }

    /// SwiftUI 不回调拖动取消（拖到别处松手、Esc）：拖动期间轮询鼠标左键，松开后还没 performDrop 就丢弃预览、回到原序。
    private func startReorder(_ start: Reorder) {
        reorder = start
        dragCount += 1
        let drag = dragCount
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { timer in
            guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
            timer.invalidate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                // 只还原本次拖动：其间又开始的新拖动不受影响
                if dragCount == drag, reorder != nil { withAnimation(.easeOut(duration: 0.15)) { reorder = nil } }
            }
        }
    }

    /// 悬停：拖项时悬停到项（或其块）上，拖块时悬停到本项的块上，拖到的位置立即在预览里让位。
    private func hover(item itemID: UUID, block blockID: UUID?) {
        switch reorder {
        case .items(var preview):
            preview.hover(over: itemID)
            reorder = .items(preview)
        case .blocks(var preview, let owner) where owner == itemID:
            guard let blockID else { return }
            preview.hover(over: blockID)
            reorder = .blocks(preview, item: owner)
        default:
            break
        }
    }

    /// 松手：按预览次序提交一次移动；拖动期间配置被别处改过则放弃。
    private func commitReorder() -> Bool {
        defer { reorder = nil }
        switch reorder {
        case .items(let preview):
            guard preview.original == config.items.map(\.id), let move = preview.move else { return false }
            model.edit { $0.moveItem(from: move.from, to: move.to) }
        case .blocks(let preview, let item):
            guard preview.original == config.items.first(where: { $0.id == item })?.blocks.map(\.id),
                  let move = preview.move else { return false }
            model.edit { $0.moveBlock(in: item, from: move.from, to: move.to) }
        case .sections(let preview, let item):
            guard preview.original == config.items.first(where: { $0.id == item })?.dropdown,
                  let move = preview.move else { return false }
            model.edit { $0.moveSection(in: item, from: move.from, to: move.to) }
        case nil:
            return false
        }
        return true
    }

    // MARK: 下拉编辑

    private func dropdownEditor(_ item: MenuBarItem, index: Int) -> some View {
        let hidden = DropdownSection.allCases.filter { !item.dropdown.contains($0) }
        return VStack(alignment: .leading, spacing: 8) {
            Text("菜单栏项 \(index + 1) · 下拉菜单").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            // 行距由各行上下 3pt 补齐：空隙也落在行的放置目标里，松手按预览提交
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shownSections(item), id: \.self) { section in
                    sectionRow(section, item: item, enabled: true)
                }
                if dropdownHover {
                    ForEach(hidden, id: \.self) { sectionRow($0, item: item, enabled: false) }
                } else if item.dropdown.isEmpty {
                    Text("下拉没有分区。悬停这里开启分区。").foregroundStyle(.secondary).padding(8)
                }
            }
            .padding(6)
            .frame(width: 300, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .windowBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
            .onHover { dropdownHover = $0 }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("下拉菜单")
            .accessibilityIdentifier("menubar.dropdown")
            Text("悬停预览显示开关与把手（同 iStat 7 Edit Menu）").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private func sectionRow(_ section: DropdownSection, item: MenuBarItem, enabled: Bool) -> some View {
        HStack(spacing: 8) {
            if dropdownHover {
                Image(systemName: "line.3.horizontal").font(.system(size: 10)).foregroundStyle(.secondary)
                    .opacity(enabled ? 1 : 0)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(section.title).font(.system(size: 11)).foregroundStyle(.secondary)
                sectionSample(section)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if dropdownHover {
                Toggle("显示\(section.title)", isOn: Binding(get: { enabled }, set: { on in
                    model.edit { $0.setSection(section, enabled: on, in: item.id) }
                }))
                .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                .accessibilityIdentifier("menubar.dropdown.toggle.\(section.rawValue)")
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.1)))
        .opacity(enabled ? (isDraggedSection(section, item: item.id) ? 0.5 : 1) : 0.5)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onDrag {
            if enabled { startReorder(.sections(ReorderPreview(original: item.dropdown, dragged: section), item: item.id)) }
            return NSItemProvider(object: section.rawValue as NSString)
        }
        .onDrop(of: [UTType.text], delegate: ReorderDrop(enter: {
            guard enabled, case .sections(var preview, let owner) = reorder, owner == item.id else { return }
            preview.hover(over: section)
            reorder = .sections(preview, item: owner)
        }, commit: commitReorder))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(section.title)
        .accessibilityIdentifier("menubar.dropdown.section.\(section.rawValue)")
    }

    /// 分区示例内容（同原型 secBody）：一行示例读数 + 按用量着色的柱 / 每核小柱 / 曲线。
    @ViewBuilder private func sectionSample(_ section: DropdownSection) -> some View {
        Text(section.sampleRow).font(.system(size: 12)).lineLimit(1)
        switch section {
        case .cpuOverview: usageBar(23)
        case .gpuOverview: usageBar(8)
        case .memOverview: usageBar(61)
        case .diskSpace: usageBar(47)
        case .cpuCores:
            HStack(spacing: 4) { ForEach([40, 12, 65, 8, 20, 5, 33, 11], id: \.self) { usageBar($0).frame(width: 22) } }
        case .diskIO: sampleSparkline(color: Color(hexValue: 0x61afef))
        case .netRate: sampleSparkline(color: Color(hexValue: 0x56b6c2))
        default: EmptyView()
        }
    }

    private func usageBar(_ percent: Int) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.25))
                Capsule().fill(usageColor(percent)).frame(width: geo.size.width * CGFloat(percent) / 100)
            }
        }
        .frame(height: 6)
    }

    private func sampleSparkline(color: Color) -> some View {
        let points: [CGFloat] = [0.3, 0.55, 0.4, 0.7, 0.2, 0.5, 0.65, 0.45, 0.8, 0.35, 0.6, 0.4]
        return Path { path in
            for (i, y) in points.enumerated() {
                let p = CGPoint(x: CGFloat(i) * 120 / CGFloat(points.count - 1), y: 16 * (1 - y))
                i == 0 ? path.move(to: p) : path.addLine(to: p)
            }
        }
        .stroke(color, lineWidth: 1.3)
        .frame(width: 120, height: 16)
    }

    // MARK: 选中项卡片

    private func itemCard(_ item: MenuBarItem, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("选中的菜单栏项").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("菜单栏项 \(index + 1)").font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 8)
                    Text("\(item.blocks.count) 个展示块").font(.system(size: 11)).foregroundStyle(.secondary)
                    MetricMenu(help: "添加展示块") { metric in
                        model.edit { $0.addBlock(metric: metric, to: item.id) }
                    } label: {
                        Label("展示块", systemImage: "plus")
                    }
                    .accessibilityIdentifier("menubar.selected.addBlock")
                    Button("移除项", role: .destructive) {
                        selectedItem = nil
                        model.edit { $0.removeItem(id: item.id) }
                    }
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("menubar.selected.remove")
                }
                Text("在上方菜单栏预览中直接点击展示块编辑。").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 用量配色（同原型 colorOf）：<50 绿、<80 黄、其余红。
private func usageColor(_ percent: Int) -> Color {
    Color(hexValue: percent < 50 ? 0x98c379 : percent < 80 ? 0xe5c07b : 0xe06c75)
}

/// 「+」指标菜单：按模块分组，选中指标后才建项 / 加块。
private struct MetricMenu<Label: View>: View {
    let help: String
    let pick: (Metric) -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Menu {
            ForEach(AppSettings.Module.allCases, id: \.self) { module in
                Section(module.displayName) {
                    ForEach(Metric.allCases.filter { $0.module == module }, id: \.self) { metric in
                        Button(metric.name) { pick(metric) }
                    }
                }
            }
        } label: { label }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(help)
        .accessibilityLabel(help)
    }
}

/// 展示块设置浮层：指标、形式（限指标支持的形式）、颜色、文案、宽度、行数、对齐、字号、移除；拨测块另有目标字段。
struct BlockEditor: View {
    let block: DisplayBlock
    let update: ((inout DisplayBlock) -> Void) -> Void
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(block.metric.name).font(.system(size: 13, weight: .semibold))
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    rowLabel("指标")
                    Picker("指标", selection: binding(\.metric)) {
                        ForEach(Metric.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("menubar.block.metric")
                }
                GridRow {
                    rowLabel("形式")
                    Picker("形式", selection: binding(\.form)) {
                        ForEach(block.metric.forms, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .accessibilityIdentifier("menubar.block.form")
                }
                GridRow {
                    rowLabel("颜色")
                    HStack(spacing: 8) {
                        swatch(nil, name: "跟随主题", index: 0)
                        ForEach(Array(moduleColorPresets.enumerated()), id: \.offset) { i, preset in
                            swatch(preset.0, name: preset.1, index: i + 1)
                        }
                    }
                }
                GridRow {
                    rowLabel("文案")
                    TextField("文案", text: binding(\.label)).textFieldStyle(.roundedBorder).labelsHidden()
                        .accessibilityIdentifier("menubar.block.label")
                }
                GridRow {
                    rowLabel("宽度")
                    slider(\.width, range: DisplayBlock.widthRange, id: "menubar.block.width",
                           text: block.width == 0 ? "自动" : "\(block.width) pt")
                }
                GridRow {
                    rowLabel("行数")
                    Picker("行数", selection: binding(\.lines)) {
                        ForEach(BlockLines.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .accessibilityIdentifier("menubar.block.lines")
                }
                GridRow {
                    rowLabel("对齐")
                    Picker("对齐", selection: binding(\.alignment)) {
                        ForEach(BlockAlignment.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .accessibilityIdentifier("menubar.block.alignment")
                }
                GridRow {
                    rowLabel("字号")
                    slider(\.fontSize, range: DisplayBlock.fontSizeRange(block.lines), id: "menubar.block.fontSize", text: "\(block.fontSize) pt")
                }
                if block.probe != nil { probeRows }
            }
            Text("字号上限：一行 \(DisplayBlock.fontSizeRange(.one).upperBound) pt、两行 \(DisplayBlock.fontSizeRange(.two).upperBound) pt，须放进 24 px 菜单栏；对齐只作用于两行文字；固定宽度过窄会截断文字。")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("移除展示块", role: .destructive, action: remove)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("menubar.block.remove")
            }
        }
        .padding(14)
        .frame(width: 360)
    }

    @ViewBuilder private var probeRows: some View {
        let target = block.probe ?? ProbeTarget(host: "")
        GridRow {
            rowLabel("协议")
            Picker("协议", selection: Binding(get: { target.proto }, set: { proto in
                update { $0.probe?.proto = proto; $0.probe?.port = nil } // 切协议回落默认端口
            })) {
                ForEach(ProbeProtocol.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .accessibilityIdentifier("menubar.block.probe.proto")
        }
        if target.proto == .http {
            GridRow {
                rowLabel("URL")
                TextField("https://", text: Binding(get: { target.url ?? "" }, set: { url in update { $0.probe?.url = url.isEmpty ? nil : url } }))
                    .textFieldStyle(.roundedBorder).labelsHidden()
                    .accessibilityIdentifier("menubar.block.probe.url")
            }
        } else {
            GridRow {
                rowLabel("地址")
                TextField("主机名或 IP", text: Binding(get: { target.host }, set: { host in update { $0.probe?.host = host } }))
                    .textFieldStyle(.roundedBorder).labelsHidden()
                    .accessibilityIdentifier("menubar.block.probe.host")
            }
        }
        GridRow {
            rowLabel("数值")
            HStack(spacing: 6) {
                if let defaultPort = target.proto.defaultPort {
                    number("端口", value: target.port ?? defaultPort, range: 1...65535, id: "menubar.block.probe.port") { port in
                        update { $0.probe?.port = port == defaultPort ? nil : port }
                    }
                }
                number("间隔(秒)", value: target.intervalSeconds, range: 1...3600, id: "menubar.block.probe.interval") { v in
                    update { $0.probe?.intervalSeconds = v }
                }
                number("超时(秒)", value: target.timeoutSeconds, range: 1...60, id: "menubar.block.probe.timeout") { v in
                    update { $0.probe?.timeoutSeconds = v }
                }
            }
        }
    }

    private func rowLabel(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
    }

    private func binding<Value>(_ key: WritableKeyPath<DisplayBlock, Value>) -> Binding<Value> {
        Binding(get: { block[keyPath: key] }, set: { value in update { $0[keyPath: key] = value } })
    }

    private func slider(_ key: WritableKeyPath<DisplayBlock, Int>, range: ClosedRange<Int>, id: String, text: String) -> some View {
        HStack(spacing: 8) {
            // 不设 step：宽度 0…160 逐 1 会画满刻度；取整在 set 里做
            Slider(value: Binding(get: { Double(block[keyPath: key]) }, set: { value in update { $0[keyPath: key] = Int(value.rounded()) } }),
                   in: Double(range.lowerBound)...Double(range.upperBound))
                .accessibilityIdentifier(id)
            Text(text).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit().frame(width: 44, alignment: .leading)
        }
    }

    private func number(_ label: String, value: Int, range: ClosedRange<Int>, id: String, set: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 3) {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
            TextField(label, value: Binding(get: { value }, set: { set(min(max($0, range.lowerBound), range.upperBound)) }),
                      format: .number.grouping(.never))
                .textFieldStyle(.roundedBorder).labelsHidden().frame(width: 54)
                .accessibilityIdentifier(id)
        }
    }

    private func swatch(_ hex: UInt32?, name: String, index: Int) -> some View {
        let selected = block.colorHex == hex
        return Button { update { $0.colorHex = hex } } label: {
            Group {
                if let hex {
                    Circle().fill(Color(hexValue: hex))
                } else {
                    Circle().strokeBorder(Color.secondary, lineWidth: 1.5)
                }
            }
            .frame(width: 16, height: 16)
            .padding(2)
            .overlay(Circle().strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("menubar.block.color.\(index)")
    }
}

/// 拖动排序的放置目标：进入时更新预览（带让位动画），松手时提交。
private struct ReorderDrop: DropDelegate {
    let enter: () -> Void
    let commit: () -> Bool

    func dropEntered(info: DropInfo) { hover() }
    // 预览让位重排后，进入下一个目标时 dropEntered 可能不回调（UI 测试实测只让位一格），悬停期间持续更新兜底；
    // 同一目标重复悬停由 ReorderPreview 忽略
    func dropUpdated(info: DropInfo) -> DropProposal? {
        hover()
        return DropProposal(operation: .move)
    }
    private func hover() { withAnimation(.easeInOut(duration: 0.15)) { enter() } }
    func performDrop(info: DropInfo) -> Bool { commit() }
}

extension Metric {
    /// 指标名（菜单、浮层标题）。
    var name: String {
        switch self {
        case .cpuUsage, .gpuUsage: return "使用率"
        case .memUsage: return "内存占用"
        case .memPressure: return "内存压力"
        case .diskUsage: return "容量占用"
        case .diskIO: return "读写"
        case .netDown: return "下行"
        case .netUp: return "上行"
        case .netBoth: return "上下行"
        case .loadOne: return "1 分钟负载"
        case .probeRTT: return "延迟"
        }
    }

    /// 「模块 · 指标」，同原型指标下拉。
    var title: String { "\(module.displayName) · \(name)" }

    /// 预览条示例读数（设置页不接实时数据）。
    var sampleValue: String {
        switch self {
        case .cpuUsage: return "23%"
        case .gpuUsage: return "8%"
        case .memUsage: return "61%"
        case .memPressure: return "正常"
        case .diskUsage: return "48%"
        case .diskIO: return "1.2M"
        case .netDown: return "↓2.4M"
        case .netUp: return "↑120K"
        case .netBoth: return "↓2.4M ↑120K"
        case .loadOne: return "2.15"
        case .probeRTT: return "18ms"
        }
    }

    /// 示例读数分段：上下行拆成下行 / 上行两段（同 MetricReadings），供 MenuBarRender.model 分行。
    var sampleParts: [TraySnapshot.TextPart] {
        guard self == .netBoth else { return [TraySnapshot.TextPart(sampleValue)] }
        return [TraySnapshot.TextPart("↓2.4M", role: .down), TraySnapshot.TextPart(" "), TraySnapshot.TextPart("↑120K", role: .up)]
    }

    /// 示例读数的用量（0…100），只用于预览配色（同原型 METRICS.val）。
    var sampleUsage: Int {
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
        }
    }
}

extension DropdownSection {
    /// 下拉预览的示例行（设置页不接实时数据，同原型 secBody）。
    var sampleRow: String {
        switch self {
        case .cpuOverview: return "用户 15% · 系统 8% · 空闲 77%"
        case .cpuCores: return "8 核"
        case .cpuProcesses: return "Xcode 31% · Safari 12% · WindowServer 6%"
        case .gpuOverview: return "渲染 8% · 显存 1.2 GB"
        case .memOverview: return "已用 19.5 / 32 GB · 压力 正常"
        case .memProcesses: return "Xcode 4.1 GB · Chrome 2.3 GB · Slack 0.9 GB"
        case .diskSpace: return "Macintosh HD 470 / 1000 GB"
        case .diskIO: return "读 12 MB/s · 写 3 MB/s"
        case .netRate: return "↑ 120 KB/s · ↓ 2.4 MB/s"
        case .netInterfaces: return "Wi-Fi 192.168.1.23 · utun3 10.8.0.2"
        case .loadAverage: return "1.82 · 1.64 · 1.40"
        case .probeList: return "1.1.1.1 icmp 18 ms · git.corp tcp:22 42 ms"
        }
    }
}

extension BlockForm {
    var title: String {
        switch self {
        case .text: return "文字"
        case .sparkline: return "曲线"
        case .bar: return "柱"
        case .icon: return "图标"
        }
    }
}

extension BlockLines {
    var title: String { self == .one ? "一行" : "两行" }
}

extension BlockAlignment {
    var title: String {
        switch self {
        case .leading: return "左对齐"
        case .center: return "居中"
        case .trailing: return "右对齐"
        }
    }

    var horizontal: HorizontalAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}
