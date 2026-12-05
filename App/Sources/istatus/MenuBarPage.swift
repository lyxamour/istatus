import AppKit
import SwiftUI
import UniformTypeIdentifiers
import IstatusCore
import Probe

// 菜单栏设置页（#50，原型变体 1 = iStat 7 式「在预览上编辑」）：预览条上点项选中、点展示块弹出设置，
// 拖动项 / 展示块排序，+ 先选指标再建项；下方左侧为选中项的下拉预览：+ 添加条目、点条目弹出设置、拖动条目排序。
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
    @StateObject private var previewCard = CombinedCardModel()
    @State private var selectedItem: UUID?
    @State private var editingBlock: UUID?
    @State private var reorder: Reorder?
    @State private var dragCount = 0
    @State private var editingEntry: UUID?
    // 预览深浅不再看系统 colorScheme：统一取当前主题深浅（previewDark），固定主题下预览才与实际一致

    /// 拖动中的实时排序预览：拖动期间按预览次序显示，松手才写配置。
    enum Reorder: Equatable {
        case items(ReorderPreview<UUID>)
        case blocks(ReorderPreview<UUID>, item: UUID)
        case entries(ReorderPreview<UUID>, item: UUID)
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
                pageTitle(L10n.str("菜单栏")).padding(.bottom, 6)
                note(L10n.str("点菜单栏中的项选中它，点项内的展示块弹出设置；拖动菜单栏项、展示块排序；点 + 添加。下方下拉预览点底部 + 添加内容、点条目编辑、拖动排序。"))
                    .padding(.bottom, 12)
                settingRow(L10n.str("展示块间距")) {
                    Stepper(value: Binding(get: { config.blockGap }, set: { value in model.edit { $0.blockGap = value } }),
                            in: 0...20, step: 1) {
                        Text("\(Int(config.blockGap)) pt").monospacedDigit()
                    }
                    .fixedSize()
                    .accessibilityIdentifier("menubar.blockGap")
                }
                .padding(.bottom, 12)
                strip.padding(.bottom, 28)
                if let index = selectedIndex {
                    HStack(alignment: .top, spacing: 24) {
                        dropdownEditor(config.items[index], index: index)
                        itemCard(config.items[index], index: index)
                    }
                } else {
                    Text(L10n.str("菜单栏上还没有 istatus 的项。点预览条右侧的 + 选择一个指标添加。"))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("menubar.empty")
                }
            }
            .padding(EdgeInsets(top: 8, leading: 28, bottom: 28, trailing: 28))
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
            MetricMenu(help: L10n.str("添加菜单栏项")) { metric in
                var id: UUID?
                model.edit { id = $0.addItem(metric: metric, probe: metric.module == .probe ? ProbeTarget.defaultTarget() : nil) }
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
        // 假菜单栏条：同 ThemeSample 用托盘条底，随主题深浅而不是系统控件色
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(hexValue: ModuleColor.trayBackground(dark: previewDark, combined: false))))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.line, lineWidth: 0.5))
        // 落在项之间的空隙也按预览提交
        .onDrop(of: [UTType.text], delegate: ReorderDrop(enter: {}, commit: commitReorder))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.str("菜单栏预览"))
        .accessibilityIdentifier("menubar.strip")
    }

    private func itemChip(_ item: MenuBarItem, index: Int) -> some View {
        let selected = item.id == selectedIndex.map { config.items[$0].id }
        return HStack(spacing: config.blockGap) {
            ForEach(Array(shownBlocks(item).enumerated()), id: \.element.id) { j, block in
                blockChip(block, item: item, itemIndex: index, blockIndex: j)
            }
            MetricMenu(help: L10n.str("添加展示块")) { metric in
                selectedItem = item.id
                model.edit { $0.addBlock(metric: metric, to: item.id, probe: metric.module == .probe ? ProbeTarget.defaultTarget() : nil) }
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
        .accessibilityLabel(L10n.str("菜单栏项 %1$lld", index + 1))
        .accessibilityIdentifier("menubar.item.\(index)")
    }

    /// 预览的深浅 = 当前主题的深浅（固定主题不随系统，预览才与实际菜单栏一致）。
    private var previewDark: Bool { !ThemeManager.shared.palette.isLight }

    /// 展示块编辑提交：指标换到拨测时补默认目标（核心不再制造默认，laneC）；已在拨测的块保留原目标。
    private func updateBlock(_ block: DisplayBlock, in item: MenuBarItem, _ change: (inout DisplayBlock) -> Void) {
        model.edit { config in
            config.updateBlock(id: block.id, in: item.id) { edited in
                change(&edited)
                if edited.metric == .probeRTT, block.metric != .probeRTT { edited.probe = edited.probe ?? ProbeTarget.defaultTarget() }
            }
        }
    }

    private func blockChip(_ block: DisplayBlock, item: MenuBarItem, itemIndex: Int, blockIndex: Int) -> some View {
        // 取色同菜单栏 TrayItemView：示例读数带负载档，按托盘色板与 TrayTint 规则着色（预览 = 实际）
        let settings = AppSettings.shared
        let palette = settings.theme.trayPalette(darkAppearance: previewDark)
        let editing = editingBlock == block.id
        return Button {
            selectedItem = item.id
            editingBlock = block.id
        } label: {
          // 当前时间块显示实时时间（同菜单栏，每秒刷新），其余指标用示例读数
          TimelineView(.periodic(from: .clockEpoch, by: block.metric == .clockTime ? 1 : 86_400)) { context in
            let reading = block.clock.map { $0.reading(at: context.date) } ?? block.metric.sampleReading(settings.levelThresholds)
            let snapshot = MenuBarRender.model(for: block, reading: reading).snapshot
            // 同菜单栏 TrayItemView：图形在左（就用 TrayItemView 画，预览 = 实际），右侧文字一行并排或两行（较短一行按对齐方式摆放）
            HStack(spacing: 4) {
                if block.form != .text {
                    TrayGraphic(snapshot: snapshot, colorHex: block.colorHex)
                }
                // 行内容取 MenuBarRender.model（同菜单栏）：文案行弱化，读数逐段按 TrayTint 着色（无色为标签色）；D2 字重 semibold，单位次级色小 3pt
                let size = CGFloat(block.fontSize)
                // 同 TrayItemView：两行块两行都是读数行时读数降 2pt，行高与其他两行块一致
                let readingSize: CGFloat = block.lines == .two && !snapshot.top.isEmpty && !snapshot.bottom.isEmpty
                    && snapshot.top.first?.role != .dim && snapshot.bottom.first?.role != .dim ? size - 2 : size
                let line = { (parts: [TraySnapshot.TextPart]) in
                    parts.first?.role == .dim
                        ? Text(parts.map(\.text).joined()).font(.system(size: size - 3, weight: .semibold)).foregroundColor(.secondary)
                        : parts.reduce(Text("")) { text, part in
                            part.isUnit
                                ? text + Text(part.text).font(.system(size: size - 3, weight: .medium)).foregroundColor(.secondary)
                                : text + Text(part.text).font(.system(size: readingSize, weight: .semibold).monospacedDigit())
                                    .foregroundColor(TrayTint.text(part, block: block.colorHex, palette: palette)
                                        .map { Color(hexValue: $0) } ?? .primary)
                        }
                }
                if block.lines == .one {
                    HStack(spacing: 3) {
                        if !snapshot.top.isEmpty { line(snapshot.top) }
                        line(snapshot.bottom)
                    }
                } else {
                    VStack(alignment: block.alignment.horizontal, spacing: 0) {
                        if !snapshot.top.isEmpty {
                            line(snapshot.top).frame(height: snapshot.top.first?.role == .dim ? size - 1 : readingSize + 1)
                        }
                        line(snapshot.bottom).frame(height: readingSize + 1)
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
                updateBlock(block, in: item, change)
            }, remove: {
                editingBlock = nil
                model.edit { $0.removeBlock(id: block.id, from: item.id) }
            })
        }
        .help(L10n.str("点按编辑%1$@，拖动排序", block.metric.title))
        .accessibilityLabel(L10n.str("%1$@ 展示块", block.metric.title))
        .accessibilityValue(block.form.title)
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

    private func shownEntries(_ item: MenuBarItem) -> [DropdownEntry] {
        guard case .entries(let preview, let owner) = reorder, owner == item.id else { return item.dropdown }
        return preview.order.compactMap { id in item.dropdown.first { $0.id == id } }
    }

    private func isDragged(_ id: UUID) -> Bool {
        switch reorder {
        case .items(let preview), .blocks(let preview, _), .entries(let preview, _): return preview.dragged == id
        case nil: return false
        }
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
        case .entries(let preview, let item):
            guard preview.original == config.items.first(where: { $0.id == item })?.dropdown.map(\.id),
                  let move = preview.move else { return false }
            model.edit { $0.moveEntry(in: item, from: move.from, to: move.to) }
        case nil:
            return false
        }
        return true
    }

    // MARK: 下拉编辑

    private func dropdownEditor(_ item: MenuBarItem, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            groupLabel(L10n.str("菜单栏项 %1$lld · 下拉菜单", index + 1))
            VStack(alignment: .leading, spacing: PanelMetrics.blockSpacing) {
                ForEach(Array(CombinedCard(entries: shownEntries(item)).rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: PanelMetrics.blockSpacing) {
                        ForEach(row) { entry in
                            entryRow(entry, item: item, index: shownEntries(item).firstIndex(where: { $0.id == entry.id }) ?? 0)
                                .frame(width: CombinedPanel.entryWidth(row), alignment: .leading)
                                .clipped()
                        }
                    }
                }
                if item.dropdown.isEmpty {
                    Text(L10n.str("下拉没有内容。点下方 + 添加。")).foregroundStyle(.secondary).padding(8)
                }
                Menu {
                    ForEach(DropdownSection.addGroups, id: \.self) { group in
                        Section(group) {
                            ForEach(DropdownSection.allCases.filter { $0.isAddable && $0.addGroup == group }, id: \.self) { section in
                                Button(section.title) {
                                    var id: UUID?
                                    model.edit { id = $0.addEntry(section, to: item.id, probeTargets: section == .probeList ? [ProbeTarget.defaultTarget()] : nil) }
                                    editingEntry = id
                                }
                            }
                        }
                    }
                } label: {
                    // 按钮式菜单才按 SwiftUI 布局渲染 label，虚线框和点击区域才能占满整行
                    Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24)
                        .contentShape(Rectangle())
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .help(L10n.str("添加下拉内容"))
                .accessibilityLabel(L10n.str("添加下拉内容"))
                .accessibilityIdentifier("menubar.dropdown.add")
                .padding(.vertical, 3)
            }
            .cardChrome(isLight: ThemeManager.shared.palette.isLight, solid: true)
            .onDrop(of: [UTType.text], delegate: ReorderDrop(enter: {}, commit: commitReorder))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.str("下拉菜单"))
            .accessibilityIdentifier("menubar.dropdown")
        }
    }

    private func entryRow(_ entry: DropdownEntry, item: MenuBarItem, index: Int) -> some View {
        let editing = editingEntry == entry.id
        return Button {
            selectedItem = item.id
            editingEntry = entry.id
        } label: {
            CombinedPanel(model: previewCard).entryBlock(entry, preview: true)
            .allowsHitTesting(false)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: PanelMetrics.blockCornerRadius).strokeBorder(editing ? Color.primary.opacity(0.7) : Color.clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isDragged(entry.id) ? 0.5 : 1)
        .onDrag {
            startReorder(.entries(ReorderPreview(original: item.dropdown.map(\.id), dragged: entry.id), item: item.id))
            return NSItemProvider(object: entry.id.uuidString as NSString)
        }
        .onDrop(of: [UTType.text], delegate: ReorderDrop(enter: {
            guard case .entries(var preview, let owner) = reorder, owner == item.id else { return }
            preview.hover(over: entry.id)
            reorder = .entries(preview, item: owner)
        }, commit: commitReorder))
        .popover(isPresented: Binding(get: { editing }, set: { if !$0 { editingEntry = nil } }), arrowEdge: .trailing) {
            EntryEditor(entry: entry, update: { change in
                model.edit { $0.updateEntry(id: entry.id, in: item.id, change) }
            }, remove: {
                editingEntry = nil
                model.edit { $0.removeEntry(id: entry.id, from: item.id) }
            })
        }
        .help(L10n.str("点按编辑%1$@，拖动排序", entry.section.title))
        .accessibilityLabel(entry.section.title)
        .accessibilityValue(entry.section.forms.isEmpty ? "" : entry.form.title)
        .accessibilityIdentifier("menubar.dropdown.entry.\(index)")
    }

    // MARK: 选中项卡片

    private func itemCard(_ item: MenuBarItem, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            groupLabel(L10n.str("选中的菜单栏项"))
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(L10n.str("菜单栏项 %1$lld", index + 1)).font(Fonts.group)
                    Spacer(minLength: 8)
                    Text(L10n.str("%1$lld 个展示块", item.blocks.count)).font(Fonts.note).foregroundStyle(Palette.sub)
                    MetricMenu(help: L10n.str("添加展示块")) { metric in
                        model.edit { $0.addBlock(metric: metric, to: item.id, probe: metric.module == .probe ? ProbeTarget.defaultTarget() : nil) }
                    } label: {
                        Label(L10n.str("展示块"), systemImage: "plus")
                    }
                    .accessibilityIdentifier("menubar.selected.addBlock")
                    Button(L10n.str("移除项"), role: .destructive) {
                        selectedItem = nil
                        model.edit { $0.removeItem(id: item.id) }
                    }
                    .buttonStyle(.plain)
                    .font(Fonts.sentence)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    // 实色胶囊：主题红低透明度打底（深浅两态都可读，系统 bordered 胶囊透出桌面会发浊）
                    .background(Capsule().fill(Color(hexValue: ThemeManager.shared.palette.red).opacity(0.16)))
                    .accessibilityIdentifier("menubar.selected.remove")
                }
                Text(L10n.str("在上方菜单栏预览中直接点击展示块编辑。")).font(Fonts.note).foregroundStyle(Palette.sub)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14).fill(Palette.wash))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.line, lineWidth: 0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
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
                        Button(L10n.str(metric.name)) { pick(metric) }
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
            Text(L10n.str(block.metric.name)).font(.system(size: 13, weight: .semibold))
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    rowLabel(L10n.str("指标"))
                    Picker(L10n.str("指标"), selection: binding(\.metric)) {
                        ForEach(Metric.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("menubar.block.metric")
                }
                GridRow {
                    rowLabel(L10n.str("形式"))
                    // 形式多达 7 种，分段控件放不下，用弹出菜单；只列指标能画的形式
                    Picker(L10n.str("形式"), selection: binding(\.form)) {
                        ForEach(block.metric.forms, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("menubar.block.form")
                }
                GridRow {
                    rowLabel(L10n.str("颜色"))
                    HStack(spacing: 8) {
                        swatch(nil, name: L10n.str("跟随主题"), index: 0)
                        ForEach(Array(moduleColorPresets.enumerated()), id: \.offset) { i, preset in
                            swatch(preset.0, name: preset.1, index: i + 1)
                        }
                    }
                }
                GridRow {
                    rowLabel(L10n.str("文案"))
                    // nil 文案 = 跟随指标默认（随语言实时变化）；清空或改回默认即恢复跟随
                    TextField(L10n.str("文案"), text: Binding(
                        get: { binding(\.label).wrappedValue ?? binding(\.metric).wrappedValue.defaultLabel },
                        set: { v in binding(\.label).wrappedValue = v.isEmpty || v == binding(\.metric).wrappedValue.defaultLabel ? nil : v }
                    )).textFieldStyle(.roundedBorder).labelsHidden()
                        .accessibilityIdentifier("menubar.block.label")
                }
                GridRow {
                    rowLabel(L10n.str("宽度"))
                    slider(\.width, range: DisplayBlock.widthRange, id: "menubar.block.width",
                           text: block.width == 0 ? L10n.str("自动") : "\(block.width) pt")
                }
                GridRow {
                    rowLabel(L10n.str("行数"))
                    Picker(L10n.str("行数"), selection: binding(\.lines)) {
                        ForEach(BlockLines.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .accessibilityIdentifier("menubar.block.lines")
                }
                GridRow {
                    rowLabel(L10n.str("对齐"))
                    Picker(L10n.str("对齐"), selection: binding(\.alignment)) {
                        ForEach(BlockAlignment.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .accessibilityIdentifier("menubar.block.alignment")
                }
                GridRow {
                    rowLabel(L10n.str("字号"))
                    slider(\.fontSize, range: DisplayBlock.fontSizeRange(block.lines), id: "menubar.block.fontSize", text: "\(block.fontSize) pt")
                }
                if block.probe != nil { probeRows }
                if let clock = block.clock {
                    ClockRows(clock: clock, idPrefix: "menubar.block.clock") { change in
                        update { block in
                            guard var clock = block.clock else { return }
                            change(&clock)
                            block.clock = clock
                        }
                    }
                }
            }
            Text(L10n.str("字号上限：一行 %1$lld pt、两行 %2$lld pt，须放进 24 px 菜单栏；对齐只作用于两行文字；固定宽度过窄会截断文字。", DisplayBlock.fontSizeRange(.one).upperBound, DisplayBlock.fontSizeRange(.two).upperBound))
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(L10n.str("移除展示块"), role: .destructive, action: remove)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("menubar.block.remove")
            }
        }
        .padding(14)
        .frame(width: 360)
    }

    private var probeRows: some View {
        ProbeTargetRows(target: block.probe ?? ProbeTarget(host: ""), idPrefix: "menubar.block.probe") { change in
            update { block in
                guard var target = block.probe else { return }
                change(&target)
                block.probe = target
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
        .help(L10n.str(name))
        .accessibilityLabel(L10n.str(name))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("menubar.block.color.\(index)")
    }
}

/// 拨测目标字段（Grid 行）：协议、地址或 URL、端口 / 间隔 / 超时；展示块浮层与拨测下拉条目浮层共用。
struct ProbeTargetRows: View {
    let target: ProbeTarget
    let idPrefix: String
    let update: ((inout ProbeTarget) -> Void) -> Void

    var body: some View {
        GridRow {
            rowLabel(L10n.str("协议"))
            Picker(L10n.str("协议"), selection: Binding(get: { target.proto }, set: { proto in
                update { $0.proto = proto; $0.port = nil } // 切协议回落默认端口
            })) {
                ForEach(ProbeProtocol.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .accessibilityIdentifier("\(idPrefix).proto")
        }
        if target.proto == .http {
            GridRow {
                rowLabel("URL")
                TextField("https://", text: Binding(get: { target.url ?? "" }, set: { url in update { $0.url = url.isEmpty ? nil : url } }))
                    .textFieldStyle(.roundedBorder).labelsHidden()
                    .accessibilityIdentifier("\(idPrefix).url")
            }
        } else {
            GridRow {
                rowLabel(L10n.str("地址"))
                TextField(L10n.str("主机名或 IP"), text: Binding(get: { target.host }, set: { host in update { $0.host = host } }))
                    .textFieldStyle(.roundedBorder).labelsHidden()
                    .accessibilityIdentifier("\(idPrefix).host")
            }
        }
        GridRow {
            rowLabel(L10n.str("数值"))
            HStack(spacing: 6) {
                if let defaultPort = target.proto.defaultPort {
                    number(L10n.str("端口"), value: target.port ?? defaultPort, range: 1...65535, id: "\(idPrefix).port") { port in
                        update { $0.port = port == defaultPort ? nil : port }
                    }
                }
                number(L10n.str("间隔(秒)"), value: target.intervalSeconds, range: 1...3600, id: "\(idPrefix).interval") { v in
                    update { $0.intervalSeconds = v }
                }
                number(L10n.str("超时(秒)"), value: target.timeoutSeconds, range: 1...60, id: "\(idPrefix).timeout") { v in
                    update { $0.timeoutSeconds = v }
                }
            }
        }
    }

    private func rowLabel(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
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
}

/// 当前时间字段（Grid 行）：显示部分、小时制、国家（可搜索）、时区（可搜索，选了国家只列该国时区）；展示块与下拉条目浮层共用。
struct ClockRows: View {
    let clock: ClockSettings
    let idPrefix: String
    let update: ((inout ClockSettings) -> Void) -> Void
    @State private var countryQuery = ""
    @State private var zoneQuery = ""

    var body: some View {
        GridRow {
            rowLabel(L10n.str("显示"))
            HStack(spacing: 8) {
                toggle(L10n.str("时:分"), \.showTime, "time")
                toggle(L10n.str("秒"), \.showSeconds, "seconds")
                toggle(L10n.str("日期"), \.showDate, "date")
                toggle(L10n.str("星期"), \.showWeekday, "weekday")
            }
        }
        GridRow {
            rowLabel(L10n.str("小时制"))
            Picker(L10n.str("小时制"), selection: Binding(get: { clock.hourCycle }, set: { v in update { $0.hourCycle = v } })) {
                Text(L10n.str("跟随系统")).tag(HourCycle.system)
                Text(L10n.str("24 小时")).tag(HourCycle.h24)
                Text(L10n.str("12 小时")).tag(HourCycle.h12)
            }
            .pickerStyle(.segmented).labelsHidden()
            .accessibilityIdentifier("\(idPrefix).hourCycle")
        }
        GridRow {
            rowLabel(L10n.str("国家"))
            SearchList(query: $countryQuery, prompt: L10n.str("搜索国家"), id: "\(idPrefix).country",
                       options: [nil] + ClockSettings.countries.filter { ClockSettings.matches(country: $0, query: countryQuery) },
                       selected: clock.country,
                       title: { $0.map { ClockSettings.countryLabel($0) } ?? L10n.str("不选国家") }) { code in update { $0.select(country: code) } }
        }
        GridRow {
            rowLabel(L10n.str("时区"))
            SearchList(query: $zoneQuery, prompt: L10n.str("搜索城市"), id: "\(idPrefix).zone",
                       options: [nil] + ClockSettings.zones(country: clock.country).filter { ClockSettings.matches(zone: $0, query: zoneQuery) },
                       selected: clock.timeZone,
                       title: { $0.map { "\(ClockSettings.cityName($0)) · \($0)" } ?? L10n.str("本地时区（%1$@）", TimeZone.current.identifier) }) { zone in
                update { $0.timeZone = zone }
            }
        }
    }

    private func toggle(_ title: String, _ key: WritableKeyPath<ClockSettings, Bool>, _ id: String) -> some View {
        Toggle(title, isOn: Binding(get: { clock[keyPath: key] }, set: { v in update { $0[keyPath: key] = v } }))
            .toggleStyle(.checkbox)
            .accessibilityIdentifier("\(idPrefix).\(id)")
    }

    private func rowLabel(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
    }
}

/// 可搜索的单选列表：上方搜索框，下方固定高度的选项列表，选中项打勾。
private struct SearchList: View {
    @Binding var query: String
    let prompt: String
    let id: String
    let options: [String?]
    let selected: String?
    let title: (String?) -> String
    let pick: (String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(prompt, text: $query).textFieldStyle(.roundedBorder).labelsHidden()
                .accessibilityIdentifier("\(id).search")
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(options, id: \.self) { option in
                            Button { pick(option) } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "checkmark").opacity(option == selected ? 1 : 0)
                                    Text(title(option)).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(option ?? "")
                            .accessibilityIdentifier("\(id).option.\(option ?? "none")")
                        }
                    }
                }
                .frame(height: 96)
                .onAppear { proxy.scrollTo(selected ?? "") }
            }
            .padding(4)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }
}

/// 下拉条目设置浮层：按种类给参数（形式、曲线时间窗、卷、接口、每核样式、拨测目标），底部移除。
struct EntryEditor: View {
    let entry: DropdownEntry
    let update: ((inout DropdownEntry) -> Void) -> Void
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(entry.section.title).font(.system(size: 13, weight: .semibold))
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    rowLabel(L10n.str("宽度"))
                    Picker(L10n.str("宽度"), selection: Binding(get: { entry.columns ?? 0 }, set: { value in update { $0.columns = value == 0 ? nil : value } })) {
                        Text(L10n.str("自动")).tag(0)
                        Text(L10n.str("1 列")).tag(1)
                        Text(L10n.str("2 列")).tag(2)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .accessibilityIdentifier("menubar.entry.columns")
                }
                if entry.section == .brightness {
                    GridRow {
                        rowLabel(L10n.str("一直常亮"))
                        Toggle(L10n.str("显示开关"), isOn: Binding(
                            get: { entry.showKeepAwake ?? true },
                            set: { visible in update { $0.showKeepAwake = visible ? nil : false } }
                        ))
                        .accessibilityIdentifier("menubar.entry.showKeepAwake")
                    }
                }
                if !entry.section.forms.isEmpty {
                    GridRow {
                        rowLabel(L10n.str("形式"))
                        // 只列该内容能画的形式（无历史不给曲线类，无百分比不给进度条 / 环形）
                        Picker(L10n.str("形式"), selection: Binding(get: { entry.form }, set: { v in update { $0.form = v } })) {
                            ForEach(entry.section.forms, id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .accessibilityIdentifier("menubar.entry.form")
                    }
                }
                if entry.form.needsHistory, !entry.section.forms.isEmpty {
                    GridRow {
                        rowLabel(L10n.str("曲线"))
                        Picker(L10n.str("曲线时间窗"), selection: Binding(get: { entry.curveWindow ?? 0 }, set: { v in update { $0.curveWindow = v == 0 ? nil : v } })) {
                            Text(L10n.str("跟随全局")).tag(0)
                            Text(L10n.str("60 秒")).tag(60)
                            Text(L10n.str("5 分钟")).tag(300)
                        }
                        .pickerStyle(.segmented).labelsHidden()
                        .accessibilityIdentifier("menubar.entry.curveWindow")
                    }
                }
                if entry.section == .diskSpace {
                    GridRow {
                        rowLabel(L10n.str("卷"))
                        Picker(L10n.str("卷"), selection: Binding(get: { entry.volume ?? "" }, set: { v in update { $0.volume = v.isEmpty || v == "/" ? nil : v } })) {
                            Text(L10n.str("启动卷")).tag("")
                            ForEach(DiskCapacity.volumes().filter { $0.path != "/" }, id: \.path) { Text($0.name).tag($0.path) }
                            if let volume = entry.volume, !DiskCapacity.volumes().contains(where: { $0.path == volume }) {
                                Text(L10n.str("%1$@（未挂载）", volume)).tag(volume)
                            }
                        }
                        .labelsHidden()
                        .accessibilityIdentifier("menubar.entry.volume")
                    }
                }
                if entry.section == .netRate {
                    GridRow {
                        rowLabel(L10n.str("接口"))
                        Picker(L10n.str("接口"), selection: Binding(get: { entry.interface ?? "" }, set: { v in update { $0.interface = v.isEmpty ? nil : v } })) {
                            Text(L10n.str("全部接口")).tag("")
                            ForEach(NetAggregator.interfaceNames(), id: \.self) { Text($0).tag($0) }
                            if let name = entry.interface, !NetAggregator.interfaceNames().contains(name) {
                                Text(L10n.str("%1$@（不存在）", name)).tag(name)
                            }
                        }
                        .labelsHidden()
                        .accessibilityIdentifier("menubar.entry.interface")
                    }
                }
                if let clock = entry.clock {
                    GridRow {
                        rowLabel(L10n.str("文案"))
                        // nil 文案 = 跟随默认（旗帜 + 国名 / 城市名，随语言实时变化）；清空或改回默认即恢复跟随
                        TextField(L10n.str("文案"), text: Binding(
                            get: { entry.label ?? clock.autoLabel() },
                            set: { v in update { $0.label = v.isEmpty || v == clock.autoLabel() ? nil : v } }
                        )).textFieldStyle(.roundedBorder).labelsHidden()
                            .accessibilityIdentifier("menubar.entry.clock.label")
                    }
                    ClockRows(clock: clock, idPrefix: "menubar.entry.clock") { change in
                        update { entry in
                            guard var clock = entry.clock else { return }
                            change(&clock)
                            entry.clock = clock
                        }
                    }
                }
                if entry.section == .cpuCores {
                    GridRow {
                        rowLabel(L10n.str("样式"))
                        Picker(L10n.str("每核样式"), selection: Binding(get: { entry.coreStyle }, set: { v in update { $0.coreStyle = v } })) {
                            Text(L10n.str("柱")).tag(CoreStyle.bars)
                            Text(L10n.str("数字")).tag(CoreStyle.numbers)
                        }
                        .pickerStyle(.segmented).labelsHidden()
                        .accessibilityIdentifier("menubar.entry.coreStyle")
                    }
                }
            }
            if entry.section == .probeList { probeTargets }
            HStack {
                Spacer()
                Button(L10n.str("移除"), role: .destructive, action: remove)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("menubar.entry.remove")
            }
        }
        .padding(14)
        .frame(width: 360)
    }

    // 拨测目标列表：每个目标一组字段 + 删除；末尾添加（默认目标）
    @ViewBuilder private var probeTargets: some View {
        ForEach(Array(entry.probeTargets.enumerated()), id: \.element.id) { i, target in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L10n.str("目标 %1$lld", i + 1)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Button(L10n.str("删除")) { update { $0.probeTargets.removeAll { $0.id == target.id } } }
                        .controlSize(.small)
                        .accessibilityIdentifier("menubar.entry.probe.\(i).remove")
                }
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                    ProbeTargetRows(target: target, idPrefix: "menubar.entry.probe.\(i)") { change in
                        update { entry in
                            guard let j = entry.probeTargets.firstIndex(where: { $0.id == target.id }) else { return }
                            change(&entry.probeTargets[j])
                        }
                    }
                }
            }
        }
        Button {
            update { $0.probeTargets.append(ProbeTarget.defaultTarget()) }
        } label: {
            Label(L10n.str("添加目标"), systemImage: "plus")
        }
        .accessibilityIdentifier("menubar.entry.probe.add")
    }

    private func rowLabel(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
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
        case .cpuUsage, .gpuUsage: return L10n.str("使用率")
        case .memUsage: return L10n.str("内存占用")
        case .memPressure: return L10n.str("内存压力")
        case .diskUsage: return L10n.str("容量占用")
        case .diskIO: return L10n.str("读写")
        case .netDown: return L10n.str("下行")
        case .netUp: return L10n.str("上行")
        case .netBoth: return L10n.str("上下行")
        case .loadOne: return L10n.str("1 分钟负载")
        case .probeRTT: return L10n.str("延迟")
        case .clockTime: return L10n.str("当前时间")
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

    /// 示例读数分段：上下行拆成下行 / 上行两段（同 MetricReadings），供 MenuBarRender.model 分行；
    /// 各段带负载档，判档规则同 MetricReadings（预览配色 = 菜单栏配色）。
    func sampleParts(_ t: LevelThresholds) -> [TraySnapshot.TextPart] {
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

    /// 示例读数的用量（0…100；拨测为毫秒），只用于预览判档（同原型 METRICS.val）。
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
        case .clockTime: return 0
        }
    }
}

extension DropdownSection {
    /// 下拉预览的示例行（设置页不接实时数据，同原型 secBody）。
    var sampleRow: String {
        switch self {
        case .cpuOverview: return L10n.str("用户 15% · 系统 8% · 空闲 77%")
        case .cpuCores: return L10n.str("8 核")
        case .cpuProcesses: return "Xcode 31% · Safari 12% · WindowServer 6%"
        case .gpuOverview: return L10n.str("渲染 8% · 显存 1.2 GB")
        case .memOverview: return L10n.str("已用 19.5 / 32 GB · 压力 正常")
        case .memProcesses: return "Xcode 4.1 GB · Chrome 2.3 GB · Slack 0.9 GB"
        case .diskSpace: return "Macintosh HD 470 / 1000 GB"
        case .diskIO: return L10n.str("读 12 MB/s · 写 3 MB/s")
        case .netRate: return "↑ 120 KB/s · ↓ 2.4 MB/s"
        case .netInterfaces: return "Wi-Fi 192.168.1.23 · utun3 10.8.0.2"
        case .loadAverage: return "1.82 · 1.64 · 1.40"
        case .probeList: return "1.1.1.1 icmp 18 ms · git.corp tcp:22 42 ms"
        case .clockTime: return L10n.str("12/02 周三 14:03:27")
        case .brightness: return L10n.str("内建显示器 75% · 综合亮度 72%")
        case .keepAwake: return L10n.str("一直常亮")
        }
    }
}

extension DropdownEntry {
    /// 条目示例行：种类示例 + 参数（卷、接口、拨测目标），与运行时下拉显示的内容对应。
    var sampleRow: String {
        switch section {
        case .diskSpace: return volume.map { "\(($0 as NSString).lastPathComponent) 470 / 1000 GB" } ?? section.sampleRow
        case .netRate: return interface.map { "\($0) ↑ 120 KB/s · ↓ 2.4 MB/s" } ?? section.sampleRow
        case .cpuCores where coreStyle == .numbers: return "P0 40% · P1 12% · P2 65% · E3 8%"
        case .probeList:
            return probeTargets.isEmpty ? L10n.str("没有目标") : probeTargets.map { "\($0.displayAddress) \($0.proto.displayName)" }.joined(separator: " · ")
        default: return section.sampleRow
        }
    }
}

extension BlockForm {
    var title: String {
        switch self {
        case .text: return L10n.str("文字")
        case .sparkline: return L10n.str("曲线")
        case .column: return L10n.str("柱状图")
        case .area: return L10n.str("面积图")
        case .stacked: return L10n.str("堆积柱")
        case .bar: return L10n.str("进度条")
        case .ring: return L10n.str("环形")
        case .icon: return L10n.str("图标")
        }
    }
}

extension Metric {
    /// 预览条示例读数（含序列、占比、拨测状态），经 MenuBarRender.model 得到与菜单栏同构的快照。
    func sampleReading(_ t: LevelThresholds) -> MetricReading {
        let wave: [Double] = [0.3, 0.55, 0.4, 0.7, 0.2, 0.5, 0.65, 0.45, 0.8, 0.35, 0.6, 0.4, 0.5]
        let scale = Double(sampleUsage)
        return MetricReading(parts: sampleParts(t), fraction: Double(sampleUsage) / 100,
                             series: hasHistory ? wave.map { $0 * scale } : [],
                             downSeries: self == .netBoth ? wave.reversed().map { $0 * scale } : nil,
                             probeStatus: self == .probeRTT ? 1 : nil)
    }
}

extension DropdownSection {
    /// 下拉预览示例序列（设置页不接实时数据）：百分比类在 0…100 内；网络为上行、下行两条（同下拉）。
    var sampleSeries: [[(Date, Double)]] {
        let wave: [Double] = [0.3, 0.55, 0.4, 0.7, 0.2, 0.5, 0.65, 0.45, 0.8, 0.35, 0.6, 0.4]
        let start = Date(timeIntervalSince1970: 0)
        func line(_ scale: Double, reversed: Bool = false) -> [(Date, Double)] {
            (reversed ? wave.reversed() : wave).enumerated().map { (start.addingTimeInterval(Double($0.offset)), $0.element * scale) }
        }
        switch self {
        case .netRate: return [line(150_000), line(3_000_000, reversed: true)]
        case .cpuOverview: return [line(40)]
        case .gpuOverview: return [line(15)]
        case .memOverview: return [line(10).map { ($0.0, $0.1 + 55) }]
        default: return [line(1)]
        }
    }

    /// 下拉预览示例百分比（同 sampleRow）；无百分比的内容为 nil。
    var samplePercent: Double? {
        switch self {
        case .cpuOverview: return 23
        case .gpuOverview: return 8
        case .memOverview: return 61
        case .diskSpace: return 47
        default: return nil
        }
    }
}

extension BlockLines {
    var title: String { self == .one ? L10n.str("一行") : L10n.str("两行") }
}

extension BlockAlignment {
    var title: String {
        switch self {
        case .leading: return L10n.str("左对齐")
        case .center: return L10n.str("居中")
        case .trailing: return L10n.str("右对齐")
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

/// 预览条展示块的图形：直接用菜单栏的 TrayItemView（只画迷你图）绘制，取色、几何与菜单栏一致。
private struct TrayGraphic: NSViewRepresentable {
    let snapshot: TraySnapshot
    let colorHex: UInt32?

    func makeNSView(context: Context) -> TrayItemView {
        let view = TrayItemView(frame: .zero)
        view.graphicOnly = true
        return view
    }

    func updateNSView(_ view: TrayItemView, context: Context) {
        view.moduleAccent = colorHex.map { NSColor(hex: $0) }
        view.apply(snapshot)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: TrayItemView, context: Context) -> CGSize? {
        CGSize(width: nsView.desiredWidth, height: 24)
    }
}
