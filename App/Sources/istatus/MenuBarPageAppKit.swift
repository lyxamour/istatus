import AppKit
import Combine
import UniformTypeIdentifiers
import IstatusCore
import Probe

// 波次 3（内存 hard-push）：菜单栏设置页的 AppKit 实现（无 SwiftUI 树）。
// 规格 = MenuBarPage.swift：预览条上点项选中、点展示块弹出设置，拖动项 / 展示块排序，
// + 先选指标再建项；下方左侧为选中项的下拉预览：+ 添加条目、点条目编辑、拖动条目排序。
// 预览展示块直接用菜单栏的 TrayItemView（预览 = 实际）；下拉条目预览用样例数据（同原 sampleRow / sampleSeries）。
// 每次编辑经 MenuBarConfigModel.edit 改动并立即写 menubar.config（单一写缝，config-compat 规则）。

// MARK: - 写缝（原 MenuBarConfigModel 原样保留：Combine ObservableObject，无 SwiftUI 依赖）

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

    // MARK: 拨测目标注入（C3 收口：probe 指标的默认目标注入规则只在这几个入口，UI 调用点不再各自复制条件表达式）

    /// probe 指标补默认目标，其余指标不注入。默认目标本体在 Probe 模块（ProbeDefaults），核心不制造默认。
    private static func probeDefault(for metric: Metric) -> ProbeTarget? {
        metric.module == .probe ? ProbeTarget.defaultTarget() : nil
    }

    /// 新建菜单栏项：probe 指标补默认目标。
    @discardableResult func addItem(metric: Metric) -> UUID? {
        var id: UUID?
        edit { id = $0.addItem(metric: metric, probe: Self.probeDefault(for: metric)) }
        return id
    }

    /// 添加展示块：probe 指标补默认目标。
    func addBlock(metric: Metric, to itemID: UUID) {
        edit { $0.addBlock(metric: metric, to: itemID, probe: Self.probeDefault(for: metric)) }
    }

    /// 添加下拉条目：拨测目标列表条目补默认目标。
    @discardableResult func addEntry(_ section: DropdownSection, to itemID: UUID) -> UUID? {
        var id: UUID?
        edit { id = $0.addEntry(section, to: itemID, probeTargets: section == .probeList ? [ProbeTarget.defaultTarget()] : nil) }
        return id
    }

    /// 展示块编辑提交：指标换到拨测时补默认目标（核心不制造默认，laneC）；已在拨测的块保留原目标；
    /// 换出拨测由 DisplayBlock.normalized 清目标。
    func updateBlock(_ block: DisplayBlock, in item: MenuBarItem, _ change: (inout DisplayBlock) -> Void) {
        edit { config in
            config.updateBlock(id: block.id, in: item.id) { edited in
                change(&edited)
                if edited.metric == .probeRTT, block.metric != .probeRTT { edited.probe = edited.probe ?? ProbeTarget.defaultTarget() }
            }
        }
    }
}

// 预置主色板（One Dark 谱系）；「跟随主题」= color 为 nil
let moduleColorPresets: [(UInt32, String)] = [
    (0x61afef, "蓝"), (0x56b6c2, "青"), (0x1a7a34, "绿"), (0xe5c07b, "黄"),
    (0xd19a66, "橙"), (0xe06c75, "红"), (0xc678dd, "紫"), (0xef8fa3, "粉"),
]

// MARK: - 展示枚举文案（原 SwiftUI extension 原样保留）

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
}

extension DropdownSection {
    /// 下拉预览的示例行（设置页不接实时数据，同原 secBody）。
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
}

// MARK: - 菜单栏页控制器

final class MenuBarPageController: SettingsPageController {
    let model = MenuBarConfigModel()
    var selectedItem: UUID?
    var editingBlock: UUID?
    var editingEntry: UUID?
    /// 拖动中的实时排序预览：拖动期间按预览次序显示，松手才写配置。
    var reorder: Reorder?
    private var cancellables: Set<AnyCancellable> = []
    private var clockTimer: Timer?
    private var buildHeight: NSLayoutConstraint?

    /// 拖动排序状态（SwiftUI Reorder 对位）。
    enum Reorder {
        case items(ReorderPreview<UUID>)
        case blocks(ReorderPreview<UUID>, item: UUID)
        case entries(ReorderPreview<UUID>, item: UUID)
    }

    var config: MenuBarConfig { model.config }

    /// 选中项：用户点过且仍存在的项，否则第一项；零项时为 nil。
    var selectedIndex: Int? {
        config.items.firstIndex { $0.id == selectedItem } ?? (config.items.isEmpty ? nil : 0)
    }

    /// 预览的深浅 = 当前主题的深浅（固定主题不随系统，预览才与实际菜单栏一致）。
    var previewDark: Bool { !ThemeManager.shared.palette.isLight }

    private var strip: MenuStripView?
    private var editorArea: NSView?
    // 视图复用：同一展示块 / 条目的 chip 在重建时原实例更新（编辑浮层锚着在上面，不能拆）
    var blockChips: [UUID: BlockChipView] = [:]
    var itemChips: [UUID: ItemChipView] = [:]
    var entryBlocks: [UUID: EntryPreviewBlock] = [:]

    override func loadView() {
        super.loadView()
        content.spacing = 0
        content.addArrangedSubview(settingsTitle(L10n.str("菜单栏")))
        let titleNote = settingsNote(L10n.str("点菜单栏中的项选中它，点项内的展示块弹出设置；拖动菜单栏项、展示块排序；点 + 添加。下方下拉预览点底部 + 添加内容、点条目编辑、拖动排序。"))
        content.setCustomSpacing(6, after: content.arrangedSubviews[content.arrangedSubviews.count - 1])
        content.addArrangedSubview(titleNote)
        content.setCustomSpacing(12, after: titleNote)

        // 展示块间距（Stepper 0…20）
        let gapField = NSTextField(labelWithString: "\(Int(config.blockGap)) pt")
        gapField.font = .monospacedDigitSystemFont(ofSize: SettingsUI.sentenceSize, weight: .regular)
        gapField.textColor = SettingsUI.text
        let stepper = NSStepper()
        stepper.minValue = 0
        stepper.maxValue = 20
        stepper.increment = 1
        stepper.intValue = Int32(config.blockGap)
        stepper.target = self
        stepper.action = #selector(gapChanged(_:))
        let gapRow = settingsRow(L10n.str("展示块间距"), gapControl(gapField, stepper))
        gapRow.setAccessibilityIdentifier("menubar.blockGap")
        content.addArrangedSubview(gapRow)
        content.setCustomSpacing(12, after: gapRow)

        let stripView = MenuStripView(controller: self)
        strip = stripView
        content.addArrangedSubview(stripView)
        content.setCustomSpacing(28, after: stripView)

        rebuildEditorArea()

        // 别处写了 menubar.config（另一窗口、自己的写入回声）时同步重建
        model.objectWillChange.sink { [weak self] _ in self?.scheduleRebuild() }.store(in: &cancellables)
        NotificationCenter.default
            .publisher(for: UserDefaults.didChangeNotification, object: nil)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.model.reloadIfChanged() }
            .store(in: &cancellables)

        // 当前时间块的预览每秒刷新（等价 SwiftUI TimelineView periodic 1s）
        clockTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tickClockChips() }
    }

    deinit { clockTimer?.invalidate() }

    private func gapControl(_ field: NSTextField, _ stepper: NSStepper) -> NSView {
        let stack = NSStackView(views: [field, stepper])
        stack.orientation = .horizontal
        stack.spacing = 4
        return stack
    }

    @objc private func gapChanged(_ sender: NSStepper) {
        model.edit { $0.blockGap = CGFloat(sender.intValue) }
    }

    // MARK: 重建（chip 复用：编辑浮层锚在 chip 上，结构重建时同一 UUID 保留原视图实例）

    private var rebuildPending = false
    func scheduleRebuild() {
        guard !rebuildPending else { return }
        rebuildPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            rebuildPending = false
            strip?.rebuild()
            rebuildEditorArea()
        }
    }

    func refreshClockDateLabel() {
        strip?.refreshDateLabel()
    }

    private func tickClockChips() {
        guard view.window != nil else { return }
        strip?.refreshClockChips()
    }

    func rebuildEditorArea() {
        editorArea?.removeFromSuperview()
        if let index = selectedIndex {
            let pair = NSStackView(views: [
                DropdownEditorView(controller: self, item: config.items[index]),
                ItemCardView(controller: self, item: config.items[index], index: index),
            ])
            pair.orientation = .horizontal
            pair.alignment = .top
            pair.spacing = 24
            pair.translatesAutoresizingMaskIntoConstraints = false
            content.addArrangedSubview(pair)
            editorArea = pair
        } else {
            let empty = NSTextField(labelWithString: L10n.str("菜单栏上还没有 istatus 的项。点预览条右侧的 + 选择一个指标添加。"))
            empty.textColor = SettingsUI.sub
            empty.setAccessibilityIdentifier("menubar.empty")
            content.addArrangedSubview(empty)
            editorArea = empty
        }
    }

    // MARK: 拖动排序（SwiftUI 版语义对位）

    var shownItems: [MenuBarItem] {
        guard case .items(let preview) = reorder else { return config.items }
        return preview.order.compactMap { id in config.items.first { $0.id == id } }
    }

    func shownBlocks(_ item: MenuBarItem) -> [DisplayBlock] {
        guard case .blocks(let preview, let owner) = reorder, owner == item.id else { return item.blocks }
        return preview.order.compactMap { id in item.blocks.first { $0.id == id } }
    }

    func shownEntries(_ item: MenuBarItem) -> [DropdownEntry] {
        guard case .entries(let preview, let owner) = reorder, owner == item.id else { return item.dropdown }
        return preview.order.compactMap { id in item.dropdown.first { $0.id == id } }
    }

    func isDragged(_ id: UUID) -> Bool {
        switch reorder {
        case .items(let preview), .blocks(let preview, _), .entries(let preview, _): return preview.dragged == id
        case nil: return false
        }
    }

    func startReorder(_ start: Reorder) {
        reorder = start
    }

    /// 悬停：拖项时悬停到项（或其块）上，拖块时悬停到本项的块上，拖到的位置立即在预览里让位。
    func hover(item itemID: UUID, block blockID: UUID?) {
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

    func hover(entry entryID: UUID, in item: MenuBarItem) {
        guard case .entries(var preview, let owner) = reorder, owner == item.id else { return }
        preview.hover(over: entryID)
        reorder = .entries(preview, item: owner)
    }

    /// 松手：按预览次序提交一次移动；拖动期间配置被别处改过则放弃。
    @discardableResult func commitReorder() -> Bool {
        defer {
            reorder = nil
            scheduleRebuild()
        }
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

    /// 拖到别处松手 / Esc：AppKit 拖动会话以空操作结束，直接丢弃预览回到原序
    ///（SwiftUI 不回调取消、要轮询鼠标键 + ReorderCancel；AppKit 有 endedAt 回调，不需要）。
    func cancelReorderIfNeeded(operation: NSDragOperation) {
        guard reorder != nil, operation == [] else { return }
        reorder = nil
        scheduleRebuild()
    }

    // MARK: 编辑浮层

    func select(item id: UUID?) {
        selectedItem = id
        strip?.refreshSelection()
        rebuildEditorArea()
    }

    func showBlockEditor(for block: DisplayBlock, in item: MenuBarItem, anchor: NSView) {
        selectedItem = item.id
        editingBlock = block.id
        strip?.refreshSelection()
        let editor = BlockEditorController(controller: self, item: item, blockID: block.id)
        presentPopover(editor, anchoredTo: anchor, edge: .maxY)
    }

    func closeBlockEditorAndRemove(blockID: UUID, item: MenuBarItem) {
        dismissPopovers()
        editingBlock = nil
        model.edit { $0.removeBlock(id: blockID, from: item.id) }
    }

    func showEntryEditor(for entry: DropdownEntry, in item: MenuBarItem, anchor: NSView) {
        selectedItem = item.id
        editingEntry = entry.id
        let editor = EntryEditorController(controller: self, item: item, entryID: entry.id)
        presentPopover(editor, anchoredTo: anchor, edge: .minX)
    }

    func closeEntryEditorAndRemove(entryID: UUID, item: MenuBarItem) {
        dismissPopovers()
        editingEntry = nil
        model.edit { $0.removeEntry(id: entryID, from: item.id) }
    }

    private var popover: NSPopover?
    private func presentPopover(_ content: NSViewController, anchoredTo anchor: NSView, edge: NSRectEdge) {
        if popover == nil {
            popover = NSPopover()
            popover?.behavior = .transient
            NotificationCenter.default.addObserver(forName: NSPopover.didCloseNotification, object: popover, queue: .main) { [weak self] _ in
                guard let self else { return }
                editingBlock = nil
                editingEntry = nil
                popover = nil
                scheduleRebuild()
            }
        }
        popover?.appearance = NSAppearance(named: ThemeManager.shared.palette.isLight ? .aqua : .darkAqua)
        popover?.contentViewController = content
        popover?.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: edge)
    }

    func dismissPopovers() { popover?.close() }

    // MARK: 指标菜单（「+」按模块分组，选中指标后才建项 / 加块）

    func metricMenu(help: String, pick: @escaping (Metric) -> Void) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for module in AppSettings.Module.allCases {
            let header = NSMenuItem(title: module.displayName, action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for metric in Metric.allCases.filter({ $0.module == module }) {
                let item = NSMenuItem(title: metric.title, action: nil, keyEquivalent: "")
                item.isEnabled = true
                item.representedObject = metric
                item.action = #selector(metricPicked(_:))
                item.target = self
                item.onPick = pick
                menu.addItem(item)
            }
        }
        return menu
    }

    private var metricPick: ((Metric) -> Void)?
    @objc private func metricPicked(_ sender: NSMenuItem) {
        guard let metric = sender.representedObject as? Metric else { return }
        sender.onPick?(metric)
    }
}

extension NSMenuItem {
    // 指标菜单的闭包载荷（representedObject 存 Metric 值，回调存关联对象）
    private static var pickKey: UInt8 = 0
    var onPick: ((Metric) -> Void)? {
        get { objc_getAssociatedObject(self, &Self.pickKey) as? ((Metric) -> Void) }
        set { objc_setAssociatedObject(self, &Self.pickKey, newValue, .OBJC_ASSOCIATION_RETAIN) }
    }
}

// MARK: - 拖动 + 放置基类：UUID 载荷的拖动会话、点选判定、下拉放置目标（chip 同时扮演两角）

class ReorderDragView: NSView, NSDraggingSource {
    /// 拖动载荷（返回 nil 表示不可拖）
    var dragPayload: (() -> UUID?)?
    var onClick: (() -> Void)?
    var sessionStartedAt: NSPoint?
    weak var page: MenuBarPageController?
    var onHover: (() -> Void)?
    var onCommit: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        guard let id = dragPayload?() else { return }
        let item = NSDraggingItem(pasteboardWriter: id.uuidString as NSString)
        item.setDraggingFrame(bounds, contents: bitmapImage())
        sessionStartedAt = NSEvent.mouseLocation
        beginDraggingSession(with: [item], event: event, source: self)
    }

    private func bitmapImage() -> NSImage {
        let image = NSImage(size: bounds.size)
        image.lockFocus()
        layer?.render(in: NSGraphicsContext.current!.cgContext)
        if layer == nil { draw(bounds) }
        image.unlockFocus()
        return image
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor draggingContext: NSDraggingContext) -> NSDragOperation {
        .move
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        // 无位移的会话结束 = 点击；空操作 = 拖动取消，丢弃预览
        let moved = hypot(screenPoint.x - (sessionStartedAt?.x ?? 0), screenPoint.y - (sessionStartedAt?.y ?? 0)) > 4
        page?.cancelReorderIfNeeded(operation: operation)
        if operation == [], !moved { onClick?() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        registerForDraggedTypes([.string])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onHover?()
        return .move
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        // 预览让位重排后，进入下一个目标时 draggingEntered 可能不回调（UI 测试实测只让位一格），悬停期间持续更新兜底；
        // 同一目标重复悬停由 ReorderPreview 忽略
        onHover?()
        return .move
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onCommit?()
        return true
    }
}

// MARK: - 预览条（假菜单栏条：托盘条底随主题深浅，右侧 + 与日期）

final class MenuStripView: ReorderDragView {
    private weak var controller: MenuBarPageController?
    private let contentRow = NSStackView(views: [])
    private let leadingSpacer = NSView()
    private var dateLabel: NSTextField?
    private var addButton: DashedPlusButton?

    init(controller: MenuBarPageController) {
        self.controller = controller
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 0.5
        onHover = { [weak self] in } // 落在项之间的空隙也按预览提交（hover 不动，松手 commit）
        onCommit = { [weak controller] in controller?.commitReorder() }

        contentRow.orientation = .horizontal
        contentRow.spacing = 6
        contentRow.translatesAutoresizingMaskIntoConstraints = false
        leadingSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        addSubview(contentRow)
        NSLayoutConstraint.activate([
            contentRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            contentRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            contentRow.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 2),
            contentRow.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -2),
            contentRow.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 30),
        ])
        setAccessibilityElement(true)
        setAccessibilityLabel(L10n.str("菜单栏预览"))
        setAccessibilityIdentifier("menubar.strip")
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        // 假菜单栏条：托盘条底随主题深浅而不是系统控件色
        let color = NSColor(hex: ModuleColor.trayBackground(dark: controller?.previewDark ?? true, combined: false))
        color.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        SettingsUI.line.setStroke()
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), xRadius: 6, yRadius: 6)
        path.lineWidth = 0.5
        path.stroke()
    }

    func rebuild() {
        guard let controller else { return }
        contentRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, item) in controller.shownItems.enumerated() {
            let chip = controller.itemChips[item.id] ?? ItemChipView(controller: controller, itemID: item.id)
            controller.itemChips[item.id] = chip
            chip.removeFromSuperview()
            chip.update(item: item, index: index)
            contentRow.addArrangedSubview(chip)
        }
        if addButton == nil {
            let button = DashedPlusButton(symbolSize: 10, side: 18, corner: 4)
            button.setAccessibilityIdentifier("menubar.addItem")
            button.setAccessibilityLabel(L10n.str("添加菜单栏项"))
            button.onClick = { [weak controller, weak button] in
                guard let controller, let button else { return }
                let menu = controller.metricMenu(help: L10n.str("添加菜单栏项")) { metric in
                    controller.select(item: controller.model.addItem(metric: metric))
                }
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
            }
            addButton = button
        }
        contentRow.addArrangedSubview(addButton!)
        if dateLabel == nil {
            let field = NSTextField(labelWithString: Date.now.formatted(.dateTime.month().day().weekday().hour().minute()))
            field.font = .systemFont(ofSize: 12, weight: .medium)
            field.setAccessibilityHidden(true)
            dateLabel = field
        }
        contentRow.addArrangedSubview(dateLabel!)
        refreshDateLabel()
        needsDisplay = true
    }

    func refreshDateLabel() {
        dateLabel?.stringValue = Date.now.formatted(.dateTime.month().day().weekday().hour().minute())
    }

    func refreshClockChips() {
        for (_, chip) in controller?.blockChips ?? [:] where chip.block?.metric == .clockTime {
            chip.refreshReading()
        }
    }

    func refreshSelection() {
        for (_, chip) in controller?.itemChips ?? [:] { chip.refreshSelectionState() }
        for (_, chip) in controller?.blockChips ?? [:] { chip.refreshEditingOutline() }
    }
}

/// 菜单栏项 chip：块 chip 横排 + 小号 +；点选中，拖动排序。
final class ItemChipView: ReorderDragView {
    private weak var controller: MenuBarPageController?
    let itemID: UUID
    private let row = NSStackView(views: [])

    init(controller: MenuBarPageController, itemID: UUID) {
        self.controller = controller
        self.itemID = itemID
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 5
        onHover = { [weak self] in
            guard let controller = self?.controller else { return }
            controller.hover(item: self?.itemID ?? UUID(), block: nil)
            controller.scheduleRebuild()
        }
        onCommit = { [weak controller] in controller?.commitReorder() }
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 26),
        ])
        setAccessibilityElement(true)
        setAccessibilityLabel(L10n.str("菜单栏项"))
        // 拖动项排序：整 chip 可拖
        dragPayload = { [weak controller] in controller?.config.items.first { $0.id == itemID }?.id }
        page = controller
        onClick = { [weak controller] in controller?.select(item: itemID) }
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(item: MenuBarItem, index: Int) {
        guard let controller else { return }
        setAccessibilityLabel(L10n.str("菜单栏项 %1$lld", index + 1))
        setAccessibilityIdentifier("menubar.item.\(index)")
        row.spacing = CGFloat(controller.config.blockGap)
        row.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let blocks = controller.shownBlocks(item)
        for (j, block) in blocks.enumerated() {
            let chip = controller.blockChips[block.id] ?? BlockChipView(controller: controller, itemID: itemID, blockID: block.id)
            controller.blockChips[block.id] = chip
            chip.removeFromSuperview()
            chip.update(block: block, item: item, itemIndex: index, blockIndex: j)
            row.addArrangedSubview(chip)
        }
        let add = DashedPlusButton(symbolSize: 9, side: 14, corner: 3, dimmed: true)
        add.setAccessibilityIdentifier("menubar.item.\(index).addBlock")
        add.setAccessibilityLabel(L10n.str("添加展示块"))
        add.onClick = { [weak controller, weak add] in
            guard let controller, let add else { return }
            let menu = controller.metricMenu(help: L10n.str("添加展示块")) { metric in
                controller.select(item: self.itemID)
                controller.model.addBlock(metric: metric, to: self.itemID)
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: add.bounds.height), in: add)
        }
        row.addArrangedSubview(add)
        refreshSelectionState()
    }

    func refreshSelectionState() {
        guard let controller else { return }
        let selected = controller.selectedIndex.map { controller.config.items[$0].id } == itemID
        layer?.backgroundColor = selected ? SettingsUI.accent.withAlphaComponent(0.12).cgColor : NSColor.clear.cgColor
        layer?.borderWidth = selected ? 1 : 0
        layer?.borderColor = selected ? SettingsUI.accent.cgColor : NSColor.clear.cgColor
        alphaValue = controller.isDragged(itemID) ? 0.5 : 1
    }
}

/// 展示块 chip：直接用菜单栏的 TrayItemView 画（预览 = 实际），点编辑、拖排序、固定宽度照实截断。
final class BlockChipView: ReorderDragView {
    private weak var controller: MenuBarPageController?
    private let itemID: UUID
    // 首次 update 前为 nil（IstatusCore 类型无公开逐成员 init）
    private(set) var block: DisplayBlock?
    private let tray = TrayItemView(frame: .zero)
    private var widthConstraint: NSLayoutConstraint?

    init(controller: MenuBarPageController, itemID: UUID, blockID: UUID) {
        self.controller = controller
        self.itemID = itemID
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = 4
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.clear.cgColor
        addSubview(tray)
        NSLayoutConstraint.activate([
            tray.leadingAnchor.constraint(equalTo: leadingAnchor),
            tray.topAnchor.constraint(equalTo: topAnchor),
            tray.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 24),
        ])
        onHover = { [weak self] in
            guard let self, let block, let controller = self.controller else { return }
            controller.hover(item: itemID, block: block.id)
            controller.scheduleRebuild()
        }
        onCommit = { [weak controller] in controller?.commitReorder() }
        dragPayload = { [weak controller] in
            controller?.config.items.first { $0.id == itemID }?.blocks.first { $0.id == blockID }?.id
        }
        page = controller
        setAccessibilityElement(true)
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(block newBlock: DisplayBlock, item: MenuBarItem, itemIndex: Int, blockIndex: Int) {
        guard let controller else { return }
        block = newBlock
        setAccessibilityIdentifier("menubar.item.\(itemIndex).block.\(blockIndex)")
        setAccessibilityLabel(L10n.str("%1$@ 展示块", newBlock.metric.title))
        setAccessibilityValue(newBlock.form.title)
        toolTip = L10n.str("点按编辑%1$@，拖动排序", newBlock.metric.title)
        let reading = newBlock.clock.map { $0.reading(at: Date()) } ?? newBlock.metric.sampleReading(AppSettings.shared.levelThresholds)
        let model = MenuBarRender.model(for: newBlock, reading: reading)
        (tray.leadingPad, tray.trailingPad) = MenuBarRender.padding(index: blockIndex, count: item.blocks.count)
        tray.moduleAccent = model.colorHex.map { NSColor(hex: $0) }
        tray.fontSize = model.fontSize
        tray.lines = model.lines
        tray.alignment = model.alignment
        tray.apply(model.snapshot)
        widthConstraint?.isActive = false
        // 固定宽度照实截断，预览即可看到过窄的效果（#47 交接风险）
        let width = newBlock.width > 0 ? CGFloat(newBlock.width) : tray.desiredWidth
        widthConstraint = widthAnchor.constraint(equalToConstant: width)
        widthConstraint?.isActive = true
        refreshEditingOutline()
        alphaValue = controller.isDragged(newBlock.id) ? 0.5 : 1
        onClick = { [weak controller] in
            guard let controller, let block = self.block, let anchor = self.superview?.superview else { return }
            controller.showBlockEditor(for: block, in: controller.config.items.first { $0.id == self.itemID } ?? item, anchor: self)
        }
    }

    /// 当前时间块显示实时时间（同菜单栏，每秒刷新）
    func refreshReading() {
        guard let block, block.metric == .clockTime else { return }
        let reading = block.clock?.reading(at: Date()) ?? block.metric.sampleReading(AppSettings.shared.levelThresholds)
        let model = MenuBarRender.model(for: block, reading: reading)
        tray.apply(model.snapshot)
    }

    func refreshEditingOutline() {
        guard let controller else { return }
        let editing = controller.editingBlock == block?.id
        layer?.borderColor = editing ? NSColor.labelColor.withAlphaComponent(0.7).cgColor : NSColor.clear.cgColor
    }

    override func layout() {
        super.layout()
        refreshEditingOutline()
    }
}

/// 虚线框「+」按钮（预览条 / 下拉添加行）：自绘虚线圆角框 + SF Symbol 加号。
final class DashedPlusButton: NSButton {
    private let symbolSize: CGFloat
    private let corner: CGFloat
    private let dimmed: Bool
    var onClick: (() -> Void)?

    init(symbolSize: CGFloat, side: CGFloat, corner: CGFloat, dimmed: Bool = false) {
        self.symbolSize = symbolSize
        self.corner = corner
        self.dimmed = dimmed
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        title = ""
        widthAnchor.constraint(equalToConstant: side).isActive = true
        heightAnchor.constraint(equalToConstant: side).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let color = dimmed ? NSColor.secondaryLabelColor.withAlphaComponent(0.7) : NSColor.secondaryLabelColor
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: corner, yRadius: corner)
        path.lineWidth = 1
        path.setLineDash([2, 2], count: 2, phase: 0)
        color.setStroke()
        path.stroke()
        let config = NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .semibold)
        if let plus = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
            let size = plus.size
            plus.draw(in: NSRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                                 width: size.width, height: size.height))
        }
    }

    override func mouseDown(with event: NSEvent) { onClick?() }
}

// MARK: - 下拉编辑器（选中项左侧：条目按 CombinedCard.rows 两列网格，+ 添加整行）

final class DropdownEditorView: ReorderDragView {
    private weak var controller: MenuBarPageController?
    private let itemID: UUID
    private let stack = NSStackView(views: [])

    init(controller: MenuBarPageController, item: MenuBarItem) {
        self.controller = controller
        self.itemID = item.id
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        // 实色容器：主题条底（卡片色向正文混 8%），比内部 PanelBlock 的卡片色浅一档（原 cardChrome(solid: true)）
        layer?.backgroundColor = SettingsUI.wash.cgColor
        layer?.cornerRadius = PanelMetrics.cardCornerRadius

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = PanelMetrics.blockSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: PanelMetrics.cardPadding),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -PanelMetrics.cardPadding),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PanelMetrics.cardPadding),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PanelMetrics.cardPadding),
            widthAnchor.constraint(equalToConstant: CombinedPanel.width),
        ])
        setAccessibilityElement(true)
        setAccessibilityLabel(L10n.str("下拉菜单"))
        setAccessibilityIdentifier("menubar.dropdown")
        onHover = {} // 落在网格空隙也按预览提交
        onCommit = { [weak controller] in controller?.commitReorder() }

        rebuild(item: item)
    }

    required init?(coder: NSCoder) { fatalError() }

    func rebuild(item: MenuBarItem) {
        guard let controller else { return }
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let rows = CombinedCard(entries: controller.shownEntries(item)).rows
        for row in rows {
            let rowView = NSStackView(views: [])
            rowView.orientation = .horizontal
            rowView.alignment = .top
            rowView.spacing = PanelMetrics.blockSpacing
            for entry in row {
                let block = controller.entryBlocks[entry.id] ?? EntryPreviewBlock(controller: controller, itemID: itemID, entryID: entry.id)
                controller.entryBlocks[entry.id] = block
                block.removeFromSuperview()
                block.update(entry: entry, item: item)
                block.widthAnchor.constraint(equalToConstant: CombinedPanel.entryWidth(row)).isActive = true
                rowView.addArrangedSubview(block)
            }
            stack.addArrangedSubview(rowView)
        }
        if item.dropdown.isEmpty {
            let empty = NSTextField(labelWithString: L10n.str("下拉没有内容。点下方 + 添加。"))
            empty.textColor = SettingsUI.sub
            let wrap = FlippedView()
            empty.translatesAutoresizingMaskIntoConstraints = false
            wrap.addSubview(empty)
            NSLayoutConstraint.activate([
                empty.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 8),
                empty.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 8),
                empty.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -8),
            ])
            stack.addArrangedSubview(wrap)
        }
        // 整行 +：点开添加菜单（按 DropdownSection.addGroups 分组）
        let add = AddEntryButton(controller: controller, itemID: itemID)
        stack.addArrangedSubview(add)
    }
}

/// 下拉添加按钮（整行虚线框 + 加号，点开按组分节的添加菜单）。
final class AddEntryButton: NSButton {
    private weak var controller: MenuBarPageController?
    private let itemID: UUID

    init(controller: MenuBarPageController, itemID: UUID) {
        self.controller = controller
        self.itemID = itemID
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        title = ""
        setAccessibilityLabel(L10n.str("添加下拉内容"))
        setAccessibilityIdentifier("menubar.dropdown.add")
        heightAnchor.constraint(equalToConstant: 30).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let color = NSColor.secondaryLabelColor.withAlphaComponent(0.7)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 3.5), xRadius: 6, yRadius: 6)
        path.lineWidth = 1
        path.setLineDash([2, 2], count: 2, phase: 0)
        color.setStroke()
        path.stroke()
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        if let plus = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
            plus.draw(in: NSRect(x: (bounds.width - plus.size.width) / 2, y: (bounds.height - plus.size.height) / 2,
                                 width: plus.size.width, height: plus.size.height))
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let controller else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for group in DropdownSection.addGroups {
            let header = NSMenuItem(title: L10n.str(group), action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for section in DropdownSection.allCases.filter({ $0.isAddable && $0.addGroup == group }) {
                let item = NSMenuItem(title: section.title, action: nil, keyEquivalent: "")
                item.isEnabled = true
                item.representedObject = section
                item.target = self
                item.action = #selector(sectionPicked(_:))
                menu.addItem(item)
            }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height), in: self)
    }

    @objc private func sectionPicked(_ sender: NSMenuItem) {
        guard let section = sender.representedObject as? DropdownSection, let controller else { return }
        controller.editingEntry = controller.model.addEntry(section, to: itemID)
        controller.scheduleRebuild()
    }
}

/// 下拉条目预览块：标题行 + 示例行 + 样例曲线（设置页不接实时数据）；点编辑、拖排序。
final class EntryPreviewBlock: ReorderDragView {
    private weak var controller: MenuBarPageController?
    private let itemID: UUID
    // 首次 update 前为 nil（IstatusCore 类型无公开逐成员 init）
    private(set) var entry: DropdownEntry?
    private let container = PanelBlockView()
    private let content = NSStackView(views: [])

    init(controller: MenuBarPageController, itemID: UUID, entryID: UUID) {
        self.controller = controller
        self.itemID = itemID
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = PanelMetrics.blockCornerRadius
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.clear.cgColor
        container.translatesAutoresizingMaskIntoConstraints = false
        addSubview(container)
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: topAnchor),
            container.bottomAnchor.constraint(equalTo: bottomAnchor),
            container.leadingAnchor.constraint(equalTo: leadingAnchor),
            container.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 4
        container.content.addArrangedSubview(content)
        onHover = { [weak self] in
            guard let self, let entry, let controller = self.controller else { return }
            controller.hover(entry: entry.id, in: controller.config.items.first { $0.id == itemID } ?? controller.config.items[0])
            controller.scheduleRebuild()
        }
        onCommit = { [weak controller] in controller?.commitReorder() }
        dragPayload = { [weak controller] in
            controller?.config.items.first { $0.id == itemID }?.dropdown.first { $0.id == entryID }?.id
        }
        page = controller
        setAccessibilityElement(true)
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(entry newEntry: DropdownEntry, item: MenuBarItem) {
        guard let controller else { return }
        entry = newEntry
        setAccessibilityLabel(newEntry.section.title)
        setAccessibilityValue(newEntry.section.forms.isEmpty ? "" : newEntry.form.title)
        setAccessibilityIdentifier("menubar.dropdown.entry.\(item.dropdown.firstIndex { $0.id == newEntry.id } ?? 0)")
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }

        // 标题行：字形 + 名称（同下拉块头 R62 D2）
        let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
            .applying(.init(paletteColors: [SettingsUI.sub]))
        let glyph = NSImageView(image: NSImage(systemSymbolName: newEntry.section.module?.symbol ?? "rectangle.stack", accessibilityDescription: nil)?
            .withSymbolConfiguration(config) ?? NSImage())
        let titleField = akLabelForSettings(newEntry.section.title)
        let header = NSStackView(views: [glyph, titleField])
        header.orientation = .horizontal
        header.spacing = 4
        content.addArrangedSubview(header)

        if let module = newEntry.section.module {
            // 模块分区预览：示例读数行 + 曲线形式的样例序列（设置页不接实时数据）
            let rowField = akLabelForSettings(newEntry.sampleRow, mono: true)
            content.addArrangedSubview(rowField)
            if newEntry.form != .text {
                let curve = CurveCanvasView(height: 36)
                curve.series = newEntry.section.sampleSeries
                curve.colors = [SettingsUI.accent]
                curve.fillFirst = newEntry.form == .sparkline || newEntry.form == .area
                curve.dashedFirst = newEntry.form == .sparkline && newEntry.section.sampleSeries.count > 1
                content.addArrangedSubview(curve)
            }
            _ = module
        } else {
            // 亮度 / 常亮：直接用运行时 AppKit 分区（实时数据，预览 = 实际）
            switch newEntry.section {
            case .brightness:
                content.addArrangedSubview(BrightnessSectionView(showKeepAwake: newEntry.showKeepAwake ?? true))
            case .keepAwake:
                content.addArrangedSubview(KeepAwakeSectionView(compact: true))
            default:
                content.addArrangedSubview(akLabelForSettings(newEntry.sampleRow, mono: true))
            }
        }
        alphaValue = controller.isDragged(newEntry.id) ? 0.5 : 1
        refreshEditingOutline()
        onClick = { [weak controller] in
            guard let controller, let entry = self.entry else { return }
            let live = controller.config.items.first { $0.id == self.itemID }?.dropdown.first { $0.id == entry.id }
            guard let live else { return }
            controller.showEntryEditor(for: live, in: controller.config.items.first { $0.id == self.itemID } ?? item, anchor: self)
        }
    }

    func refreshEditingOutline() {
        guard let controller else { return }
        let editing = controller.editingEntry == entry?.id
        layer?.borderColor = editing ? NSColor.labelColor.withAlphaComponent(0.7).cgColor : NSColor.clear.cgColor
    }
}

/// 下拉预览的文字标签（正文 13 / mono）
private func akLabelForSettings(_ text: String, mono: Bool = false) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = mono ? .monospacedDigitSystemFont(ofSize: PanelMetrics.rowFontSize, weight: .regular)
                      : .systemFont(ofSize: PanelMetrics.rowFontSize)
    field.textColor = SettingsUI.text
    field.lineBreakMode = .byTruncatingTail
    field.usesSingleLineMode = true
    return field
}

// MARK: - 选中项卡片（右侧）

final class ItemCardView: NSView {
    private weak var controller: MenuBarPageController?

    init(controller: MenuBarPageController, item: MenuBarItem, index: Int) {
        self.controller = controller
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = NSTextField(labelWithString: L10n.str("菜单栏项 %1$lld", index + 1))
        titleLabel.font = .systemFont(ofSize: SettingsUI.groupSize, weight: .semibold)
        titleLabel.textColor = SettingsUI.text
        let countLabel = NSTextField(labelWithString: L10n.str("%1$lld 个展示块", item.blocks.count))
        countLabel.font = .systemFont(ofSize: SettingsUI.noteSize)
        countLabel.textColor = SettingsUI.sub

        let addBlock = NSButton(title: "＋ " + L10n.str("展示块"), target: nil, action: nil)
        addBlock.isBordered = false
        addBlock.font = .systemFont(ofSize: SettingsUI.sentenceSize)
        addBlock.contentTintColor = SettingsUI.text
        addBlock.setAccessibilityIdentifier("menubar.selected.addBlock")
        addBlock.onClickAction = { [weak self, weak controller] in
            guard let controller, let self else { return }
            let menu = controller.metricMenu(help: L10n.str("添加展示块")) { metric in
                if let id = self.itemID {
                    controller.model.addBlock(metric: metric, to: id)
                }
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: addBlock.bounds.height), in: addBlock)
        }

        let remove = NSButton(title: L10n.str("移除项"), target: nil, action: nil)
        remove.isBordered = false
        remove.font = .systemFont(ofSize: SettingsUI.sentenceSize)
        remove.contentTintColor = .systemRed
        remove.wantsLayer = true
        remove.layer?.backgroundColor = NSColor(hex: ThemeManager.shared.palette.red).withAlphaComponent(0.16).cgColor
        remove.layer?.cornerRadius = 11
        remove.setAccessibilityIdentifier("menubar.selected.remove")
        remove.onClickAction = { [weak controller] in
            guard let controller else { return }
            controller.select(item: nil)
            controller.model.edit { $0.removeItem(id: item.id) }
        }

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let header = NSStackView(views: [titleLabel, spacer, countLabel, addBlock, remove])
        header.orientation = .horizontal
        header.spacing = 8
        header.translatesAutoresizingMaskIntoConstraints = false

        let note = NSTextField(labelWithString: L10n.str("在上方菜单栏预览中直接点击展示块编辑。"))
        note.font = .systemFont(ofSize: SettingsUI.noteSize)
        note.textColor = SettingsUI.sub
        note.translatesAutoresizingMaskIntoConstraints = false

        let box = FlippedView()
        box.wantsLayer = true
        box.layer?.backgroundColor = SettingsUI.wash.cgColor
        box.layer?.cornerRadius = 14
        box.layer?.borderColor = SettingsUI.line.cgColor
        box.layer?.borderWidth = 0.5
        box.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(header)
        box.addSubview(note)
        addSubview(box)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: box.topAnchor, constant: 12),
            header.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            header.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12),
            note.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            note.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            note.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -12),
        ])
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(greaterThanOrEqualTo: superview?.leadingAnchor ?? leadingAnchor),
        ])
        let group = settingsGroupLabel(L10n.str("选中的菜单栏项"))
        group.translatesAutoresizingMaskIntoConstraints = false
        addSubview(group)
        NSLayoutConstraint.activate([
            group.topAnchor.constraint(equalTo: topAnchor),
            group.leadingAnchor.constraint(equalTo: leadingAnchor),
            box.topAnchor.constraint(equalTo: group.bottomAnchor, constant: 8),
            box.leadingAnchor.constraint(equalTo: leadingAnchor),
            box.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomAnchor.constraint(equalTo: box.bottomAnchor),
        ])
    }

    var itemID: UUID? { controller?.selectedIndex.map { controller?.config.items[$0].id ?? UUID() } }

    required init?(coder: NSCoder) { fatalError() }
}

// MARK: - 编辑浮层共用控件

/// 行标签（Grid 首列，右对齐次级色）
private func editorRowLabel(_ text: String) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = .systemFont(ofSize: SettingsUI.sentenceSize)
    field.textColor = SettingsUI.sub
    field.alignment = .right
    field.setContentHuggingPriority(.required, for: .horizontal)
    return field
}

/// 编辑浮层网格（NSGridView 对位 SwiftUI Grid：标签列右对齐）
class EditorGridView: NSGridView {
    func addRow(label: String, control: NSView) {
        addRow(with: [editorRowLabel(label), control])
        rowAlignment = .firstBaseline
    }
}

/// 分段选择（SwiftUI Picker .segmented 对位）
private func editorSegment(titles: [String], selected: Int, onChange: @escaping (NSSegmentedControl) -> Void) -> NSSegmentedControl {
    let segment = NSSegmentedControl(labels: titles, trackingMode: .selectOne, target: nil, action: nil)
    segment.selectedSegment = selected
    segment.segmentStyle = .roundRect
    segment.onChangeAction { onChange($0) }
    return segment
}

private extension NSSegmentedControl {
    func onChangeAction(_ handler: @escaping (NSSegmentedControl) -> Void) {
        let target = SegmentTarget(handler)
        objc_setAssociatedObject(self, &SegmentTarget.key, target, .OBJC_ASSOCIATION_RETAIN)
        target.segment.target = target
        target.segment.action = #selector(SegmentTarget.changed(_:))
    }
}

private final class SegmentTarget: NSObject {
    static var key: UInt8 = 0
    let segment: NSSegmentedControl
    let handler: (NSSegmentedControl) -> Void
    init(_ handler: @escaping (NSSegmentedControl) -> Void) {
        self.handler = handler
        segment = NSSegmentedControl()
        super.init()
    }
    @objc func changed(_ sender: NSSegmentedControl) { handler(sender) }
}

private extension NSButton {
    var onClickAction: (() -> Void)? {
        get { nil }
        set {  // 无边框按钮的自定义 action：包 target-object 挂关联对象
            let target = ButtonTarget(newValue ?? {})
            objc_setAssociatedObject(self, &ButtonTarget.key, target, .OBJC_ASSOCIATION_RETAIN)
            self.target = target
            self.action = #selector(ButtonTarget.fire(_:))
        }
    }
}

private final class ButtonTarget: NSObject {
    static var key: UInt8 = 0
    let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler; super.init() }
    @objc func fire(_ sender: NSButton) { handler() }
}

/// 颜色小圆片（含「跟随主题」空心）
private final class SwatchButton: NSButton {
    private let hexValue: UInt32?
    private let selected: Bool
    let onSelect: () -> Void

    init(hex: UInt32?, name: String, index: Int, selected: Bool, onSelect: @escaping () -> Void) {
        self.hexValue = hex
        self.selected = selected
        self.onSelect = onSelect
        super.init(frame: .zero)
        isBordered = false
        title = ""
        wantsLayer = true
        layer?.cornerRadius = 10
        toolTip = L10n.str(name)
        setAccessibilityLabel(L10n.str(name))
        setAccessibilitySelected(selected)
        setAccessibilityIdentifier("menubar.block.color.\(index)")
        widthAnchor.constraint(equalToConstant: 20).isActive = true
        heightAnchor.constraint(equalToConstant: 20).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let circle = NSBezierPath(ovalIn: NSRect(x: 2, y: 2, width: 16, height: 16))
        if let hexValue {
            NSColor(hex: hexValue).setFill()
            circle.fill()
        } else {
            NSColor.secondaryLabelColor.setStroke()
            circle.lineWidth = 1.5
            circle.stroke()
        }
        if selected {
            let ring = NSBezierPath(ovalIn: NSRect(x: 0, y: 0, width: 20, height: 20))
            SettingsUI.accent.setStroke()
            ring.lineWidth = 2
            ring.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) { onSelect() }
}

/// 可搜索的单选列表：上方搜索框，下方固定高度的选项列表，选中项打勾。
final class SearchListView: NSView, NSTextFieldDelegate {
    private let prompt: String
    private let options: () -> [String?]
    private let title: (String?) -> String
    private let pick: (String?) -> Void
    private var query = ""
    private let listStack = NSStackView(views: [])
    private let searchField = NSTextField()

    init(prompt: String, id: String, options: @escaping () -> [String?], title: @escaping (String?) -> String, pick: @escaping (String?) -> Void) {
        self.prompt = prompt
        self.options = options
        self.title = title
        self.pick = pick
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = prompt
        searchField.font = .systemFont(ofSize: SettingsUI.sentenceSize)
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.setAccessibilityIdentifier("\(id).search")
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 0
        listStack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        let document = FlippedView()
        document.addSubview(listStack)
        NSLayoutConstraint.activate([
            listStack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            listStack.topAnchor.constraint(equalTo: document.topAnchor),
            listStack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            listStack.widthAnchor.constraint(equalTo: document.widthAnchor),
        ])
        scroll.documentView = document
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(searchField)
        addSubview(scroll)
        NSLayoutConstraint.activate([
            searchField.leadingAnchor.constraint(equalTo: leadingAnchor),
            searchField.trailingAnchor.constraint(equalTo: trailingAnchor),
            searchField.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            scroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 4),
            scroll.heightAnchor.constraint(equalToConstant: 96),
            bottomAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 4),
        ])
        setAccessibilityIdentifier(id)
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func rebuild() {
        listStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for option in options() {
            let button = NSButton(title: (option == selectedOption ? "✓ " : "    ") + title(option), target: nil, action: nil)
            button.isBordered = false
            button.font = .systemFont(ofSize: SettingsUI.sentenceSize)
            button.contentTintColor = SettingsUI.text
            button.lineBreakMode = .byTruncatingTail
            let value = option
            button.onClickAction = { [weak self] in self?.pick(value) }
            button.setAccessibilityIdentifier("option.\(value ?? "none")")
            listStack.addArrangedSubview(button)
        }
    }

    private var selectedOption: String?
    func setSelected(_ value: String?) {
        selectedOption = value
        rebuild()
    }

    func controlTextDidChange(_ obj: Notification) {
        query = searchField.stringValue
        rebuild()
    }
}

/// 拨测目标字段（编辑浮层共用）：协议、地址或 URL、端口 / 间隔 / 超时。
final class ProbeTargetRowsView: EditorGridView {
    private var target: ProbeTarget
    // 整值回调（非 inout 缝）：编辑器自持最新值，提交新整体
    private let update: (ProbeTarget) -> Void
    private var idPrefix = ""

    init(target: ProbeTarget, idPrefix: String, update: @escaping (ProbeTarget) -> Void) {
        self.target = target
        self.update = update
        self.idPrefix = idPrefix
        super.init(frame: .zero)
        rowAlignment = .firstBaseline
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 就地改一份后提交
    private func apply(_ change: (inout ProbeTarget) -> Void) {
        var next = target
        change(&next)
        target = next
        update(next)
    }

    private func build() {
        let idPrefix = idPrefix
        while numberOfRows > 0 { removeRow(at: 0) }
        let protos = ProbeProtocol.allCases
        let protoSegment = editorSegment(titles: protos.map(\.displayName),
                                         selected: protos.firstIndex(of: target.proto) ?? 0) { [weak self] segment in
            guard let self else { return }
            self.apply { $0.proto = protos[segment.selectedSegment]; $0.port = nil } // 切协议回落默认端口
            self.build()
        }
        addRow(label: L10n.str("协议"), control: protoSegment)
        protoSegment.setAccessibilityIdentifier("\(idPrefix).proto")

        let addressField = NSTextField()
        addressField.font = .systemFont(ofSize: SettingsUI.sentenceSize)
        addressField.placeholderString = target.proto == .http ? "https://" : L10n.str("主机名或 IP")
        addressField.stringValue = target.proto == .http ? (target.url ?? "") : target.host
        let fieldCommit: (String) -> Void = { [weak self] text in
            guard let self else { return }
            self.apply { $0.proto == .http ? ($0.url = text.isEmpty ? nil : text) : ($0.host = text) }
        }
        addressField.delegate = FieldDelegate(commit: fieldCommit)
        objc_setAssociatedObject(addressField, &FieldDelegate.key, addressField.delegate!, .OBJC_ASSOCIATION_RETAIN)
        addRow(label: target.proto == .http ? "URL" : L10n.str("地址"), control: addressField)
        addressField.setAccessibilityIdentifier(target.proto == .http ? "\(idPrefix).url" : "\(idPrefix).host")

        let numbers = NSStackView(views: [])
        numbers.orientation = .horizontal
        numbers.spacing = 6
        if let defaultPort = target.proto.defaultPort {
            numbers.addArrangedSubview(numberField(label: L10n.str("端口"), value: target.port ?? defaultPort, range: 1...65535,
                                                   id: "\(idPrefix).port") { [weak self] v in
                self?.apply { $0.port = v == defaultPort ? nil : v }
            })
        }
        numbers.addArrangedSubview(numberField(label: L10n.str("间隔(秒)"), value: target.intervalSeconds, range: 1...3600,
                                               id: "\(idPrefix).interval") { [weak self] v in
            self?.apply { $0.intervalSeconds = v }
        })
        numbers.addArrangedSubview(numberField(label: L10n.str("超时(秒)"), value: target.timeoutSeconds, range: 1...60,
                                               id: "\(idPrefix).timeout") { [weak self] v in
            self?.apply { $0.timeoutSeconds = v }
        })
        addRow(label: L10n.str("数值"), control: numbers)
    }

    private func numberField(label: String, value: Int, range: ClosedRange<Int>, id: String, set: @escaping (Int) -> Void) -> NSView {
        let labelField = NSTextField(labelWithString: label)
        labelField.font = .systemFont(ofSize: 11)
        labelField.textColor = SettingsUI.sub
        let box = NumberBoxView(value: value, range: range, width: 54)
        box.field.onCommit = set
        box.setAccessibilityIdentifier(id)
        let stack = NSStackView(views: [labelField, box])
        stack.orientation = .horizontal
        stack.spacing = 3
        return stack
    }
}

/// NSTextField 提交回调桥（编辑浮层文本字段共用）
final class FieldDelegate: NSObject, NSTextFieldDelegate {
    static var key: UInt8 = 0
    let commit: (String) -> Void
    init(commit: @escaping (String) -> Void) { self.commit = commit }
    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        commit(field.stringValue)
    }
}

/// 当前时间字段（编辑浮层共用）：显示部分、小时制、国家（可搜索）、时区（可搜索，选了国家只列该国时区）。
final class ClockRowsView: EditorGridView {
    private var clock: ClockSettings
    // 整值回调（非 inout 缝）：编辑器自持最新值，提交新整体
    private let update: (ClockSettings) -> Void
    private let idPrefix: String
    private var countryQuery = ""
    private var zoneQuery = ""

    init(clock: ClockSettings, idPrefix: String, update: @escaping (ClockSettings) -> Void) {
        self.clock = clock
        self.idPrefix = idPrefix
        self.update = update
        super.init(frame: .zero)
        rowAlignment = .firstBaseline
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 就地改一份后提交
    private func apply(_ change: (inout ClockSettings) -> Void) {
        var next = clock
        change(&next)
        clock = next
        update(next)
    }

    func rebuild() {
        while numberOfRows > 0 { removeRow(at: 0) }

        // 显示部分（时:分 / 秒 / 日期 / 星期）
        let toggles = NSStackView(views: [])
        toggles.orientation = .horizontal
        toggles.spacing = 8
        func toggle(_ title: String, _ key: WritableKeyPath<ClockSettings, Bool>, _ id: String) {
            let box = NSButton(title: title, target: nil, action: nil)
            box.setButtonType(.switch)
            box.font = .systemFont(ofSize: SettingsUI.sentenceSize)
            box.contentTintColor = SettingsUI.text
            box.state = clock[keyPath: key] ? .on : .off
            box.onClickAction = { [weak self] in
                guard let self else { return }
                let on = box.state == .on
                self.apply { $0[keyPath: key] = on }
            }
            box.setAccessibilityIdentifier("\(idPrefix).\(id)")
            toggles.addArrangedSubview(box)
        }
        toggle(L10n.str("时:分"), \.showTime, "time")
        toggle(L10n.str("秒"), \.showSeconds, "seconds")
        toggle(L10n.str("日期"), \.showDate, "date")
        toggle(L10n.str("星期"), \.showWeekday, "weekday")
        addRow(label: L10n.str("显示"), control: toggles)

        let cycles: [(String, HourCycle)] = [(L10n.str("跟随系统"), .system), (L10n.str("24 小时"), .h24), (L10n.str("12 小时"), .h12)]
        let cycleSegment = editorSegment(titles: cycles.map(\.0),
                                         selected: cycles.firstIndex { $0.1 == clock.hourCycle } ?? 0) { [weak self] segment in
            guard let self else { return }
            self.apply { $0.hourCycle = cycles[segment.selectedSegment].1 }
        }
        cycleSegment.setAccessibilityIdentifier("\(idPrefix).hourCycle")
        addRow(label: L10n.str("小时制"), control: cycleSegment)

        let country = SearchListView(
            prompt: L10n.str("搜索国家"), id: "\(idPrefix).country",
            options: { [weak self] in [nil] + ClockSettings.countries.filter { ClockSettings.matches(country: $0, query: self?.countryQuery ?? "") } },
            title: { $0.map { ClockSettings.countryLabel($0) } ?? L10n.str("不选国家") }
        ) { [weak self] code in
            guard let self else { return }
            self.apply { $0.select(country: code) }
        }
        country.setSelected(clock.country)
        addRow(label: L10n.str("国家"), control: country)

        let zone = SearchListView(
            prompt: L10n.str("搜索城市"), id: "\(idPrefix).zone",
            options: { [weak self] in
                [nil] + ClockSettings.zones(country: self?.clock.country).filter { ClockSettings.matches(zone: $0, query: self?.zoneQuery ?? "") }
            },
            title: { $0.map { "\(ClockSettings.cityName($0)) · \($0)" } ?? L10n.str("本地时区（%1$@）", TimeZone.current.identifier) }
        ) { [weak self] zoneID in
            guard let self else { return }
            self.apply { $0.timeZone = zoneID }
        }
        zone.setSelected(clock.timeZone)
        addRow(label: L10n.str("时区"), control: zone)
    }

    /// 时区列表随国家过滤；重读最新 clock 后重建行
    private func refreshClock() {
        rebuild()
    }

    func refresh(with clock: ClockSettings) {
        self.clock = clock
        rebuild()
    }
}

// MARK: - 展示块设置浮层：指标、形式、颜色、文案、宽度、行数、对齐、字号、移除；拨测块另有目标字段

final class BlockEditorController: NSViewController {
    private weak var page: MenuBarPageController?
    private let item: MenuBarItem
    private let blockID: UUID
    private var grid = EditorGridView()
    private var widthText: NSTextField?
    private var fontSizeText: NSTextField?
    private let noteField = NSTextField()

    /// 最新展示块（编辑写回后从模型重读）
    private var currentBlock: DisplayBlock? {
        page?.model.config.items.first { $0.id == item.id }?.blocks.first { $0.id == blockID }
    }

    init(controller: MenuBarPageController, item: MenuBarItem, blockID: UUID) {
        self.page = controller
        self.item = item
        self.blockID = blockID
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = FlippedView()
        root.translatesAutoresizingMaskIntoConstraints = false
        grid = EditorGridView()
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 10
        grid.columnSpacing = 10
        grid.rowAlignment = .firstBaseline
        noteField.font = .systemFont(ofSize: 11)
        noteField.textColor = SettingsUI.sub
        noteField.translatesAutoresizingMaskIntoConstraints = false

        let remove = NSButton(title: L10n.str("移除展示块"), target: nil, action: nil)
        remove.isBordered = false
        remove.contentTintColor = .systemRed
        remove.setAccessibilityIdentifier("menubar.block.remove")
        remove.onClickAction = { [weak self] in
            guard let self, let page else { return }
            page.closeBlockEditorAndRemove(blockID: blockID, item: item)
        }
        let removeRow = NSStackView(views: [NSView(), remove])
        removeRow.orientation = .horizontal
        removeRow.translatesAutoresizingMaskIntoConstraints = false
        if let spacer = removeRow.arrangedSubviews.first { spacer.setContentHuggingPriority(.init(1), for: .horizontal) }

        root.addSubview(grid)
        root.addSubview(noteField)
        root.addSubview(removeRow)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            grid.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            grid.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            noteField.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 12),
            noteField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            noteField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            removeRow.topAnchor.constraint(equalTo: noteField.bottomAnchor, constant: 12),
            removeRow.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            removeRow.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            root.bottomAnchor.constraint(equalTo: removeRow.bottomAnchor, constant: 14),
            root.widthAnchor.constraint(equalToConstant: 360),
        ])
        view = root
        rebuildRows()
    }

    /// 控件整体重建：指标 / 形式 / 行数等相互依赖的字段换值后调（由弹出菜单、分段控件触发，非连续拖动）
    private func rebuildRows() {
        guard let block = currentBlock else { return }
        while grid.numberOfRows > 0 { grid.removeRow(at: 0) }
        noteField.stringValue = L10n.str("字号上限：一行 %1$lld pt、两行 %2$lld pt，须放进 24 px 菜单栏；对齐只作用于两行文字；固定宽度过窄会截断文字。",
                                         DisplayBlock.fontSizeRange(.one).upperBound, DisplayBlock.fontSizeRange(.two).upperBound)

        // 指标
        let metrics = Metric.allCases
        let metricPopUp = SettingsPopUp(items: metrics.map { ($0.title, nil as NSImage?) },
                                        selection: metrics.firstIndex(of: block.metric) ?? 0)
        metricPopUp.setAccessibilityIdentifier("menubar.block.metric")
        metricPopUp.onChange = { [weak self] i in
            guard let self else { return }
            updateBlock { $0.metric = metrics[i] }
            rebuildRows()
        }
        grid.addRow(label: L10n.str("指标"), control: metricPopUp)

        // 形式（限指标支持的形式）
        let forms = block.metric.forms
        if forms.contains(block.form) == false, let first = forms.first {
            updateBlockSilent { $0.form = first }
        }
        let formPopUp = SettingsPopUp(items: forms.map { ($0.title, nil as NSImage?) },
                                      selection: forms.firstIndex(of: block.form) ?? 0)
        formPopUp.setAccessibilityIdentifier("menubar.block.form")
        formPopUp.onChange = { [weak self] i in
            self?.updateBlock { $0.form = forms[i] }
        }
        grid.addRow(label: L10n.str("形式"), control: formPopUp)

        // 颜色：跟随主题 + 预置色板
        let swatches = NSStackView(views: [])
        swatches.orientation = .horizontal
        swatches.spacing = 8
        swatches.addArrangedSubview(SwatchButton(hex: nil, name: L10n.str("跟随主题"), index: 0, selected: block.colorHex == nil) {
            self.updateBlock { $0.colorHex = nil }
            self.rebuildRows()
        })
        for (i, preset) in moduleColorPresets.enumerated() {
            swatches.addArrangedSubview(SwatchButton(hex: preset.0, name: preset.1, index: i + 1, selected: block.colorHex == preset.0) {
                self.updateBlock { $0.colorHex = preset.0 }
                self.rebuildRows()
            })
        }
        grid.addRow(label: L10n.str("颜色"), control: swatches)

        // 文案（nil 文案 = 跟随指标默认；清空或改回默认即恢复跟随）
        let labelField = NSTextField()
        labelField.placeholderString = L10n.str("文案")
        labelField.stringValue = block.label ?? block.metric.defaultLabel
        labelField.font = .systemFont(ofSize: SettingsUI.sentenceSize)
        labelField.setAccessibilityIdentifier("menubar.block.label")
        let labelCommit: (String) -> Void = { [weak self] text in
            guard let self else { return }
            self.updateBlock { $0.label = text.isEmpty || text == $0.metric.defaultLabel ? nil : text }
        }
        labelField.delegate = FieldDelegate(commit: labelCommit)
        objc_setAssociatedObject(labelField, &FieldDelegate.key, labelField.delegate!, .OBJC_ASSOCIATION_RETAIN)
        grid.addRow(label: L10n.str("文案"), control: labelField)

        // 宽度（0 = 自动，不设 step、取整在 set 里做）
        let widthSlider = NSSlider(value: Double(block.width), minValue: Double(DisplayBlock.widthRange.lowerBound),
                                   maxValue: Double(DisplayBlock.widthRange.upperBound), target: nil, action: nil)
        widthSlider.setAccessibilityIdentifier("menubar.block.width")
        let widthLabel = NSTextField(labelWithString: block.width == 0 ? L10n.str("自动") : "\(block.width) pt")
        widthLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        widthLabel.textColor = SettingsUI.sub
        widthText = widthLabel
        widthSlider.target = self
        widthSlider.action = #selector(widthChanged(_:))
        widthSlider.isContinuous = true
        let widthRow = NSStackView(views: [widthSlider, widthLabel])
        widthRow.orientation = .horizontal
        widthRow.spacing = 8
        grid.addRow(label: L10n.str("宽度"), control: widthRow)

        // 行数 / 对齐（分段）
        let lines = BlockLines.allCases
        let linesSegment = editorSegment(titles: lines.map(\.title), selected: lines.firstIndex(of: block.lines) ?? 0) { [weak self] segment in
            guard let self else { return }
            updateBlock { $0.lines = lines[segment.selectedSegment] }
            rebuildRows() // 字号范围随行数变
        }
        linesSegment.setAccessibilityIdentifier("menubar.block.lines")
        grid.addRow(label: L10n.str("行数"), control: linesSegment)

        let alignments = BlockAlignment.allCases
        let alignSegment = editorSegment(titles: alignments.map(\.title),
                                         selected: alignments.firstIndex(of: block.alignment) ?? 0) { [weak self] segment in
            self?.updateBlock { $0.alignment = alignments[segment.selectedSegment] }
        }
        alignSegment.setAccessibilityIdentifier("menubar.block.alignment")
        grid.addRow(label: L10n.str("对齐"), control: alignSegment)

        // 字号
        let range = DisplayBlock.fontSizeRange(block.lines)
        let fontSizeSlider = NSSlider(value: Double(block.fontSize), minValue: Double(range.lowerBound),
                                      maxValue: Double(range.upperBound), target: nil, action: nil)
        fontSizeSlider.setAccessibilityIdentifier("menubar.block.fontSize")
        let fontSizeLabel = NSTextField(labelWithString: "\(block.fontSize) pt")
        fontSizeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        fontSizeLabel.textColor = SettingsUI.sub
        fontSizeText = fontSizeLabel
        fontSizeSlider.target = self
        fontSizeSlider.action = #selector(fontSizeChanged(_:))
        fontSizeSlider.isContinuous = true
        let fontSizeRow = NSStackView(views: [fontSizeSlider, fontSizeLabel])
        fontSizeRow.orientation = .horizontal
        fontSizeRow.spacing = 8
        grid.addRow(label: L10n.str("字号"), control: fontSizeRow)

        // 拨测块目标字段
        if block.probe != nil {
            let probe = ProbeTargetRowsView(target: block.probe ?? ProbeTarget(host: ""), idPrefix: "menubar.block.probe") { [weak self] newTarget in
                self?.updateBlock { $0.probe = newTarget }
            }
            grid.addRow(with: [NSView(), probe])
        }
        // 当前时间字段
        if let clock = block.clock {
            let clockRows = ClockRowsView(clock: clock, idPrefix: "menubar.block.clock") { [weak self] newClock in
                self?.updateBlock { $0.clock = newClock }
            }
            grid.addRow(with: [NSView(), clockRows])
        }
    }

    private func updateBlock(_ change: @escaping (inout DisplayBlock) -> Void) {
        guard let block = currentBlock, let page else { return }
        page.model.updateBlock(block, in: item, change)
        page.scheduleRebuild()
    }

    /// 仅供 rebuildRows 内部落定合法值（不触发整页重建）
    private func updateBlockSilent(_ change: (inout DisplayBlock) -> Void) {
        guard let block = currentBlock, let page else { return }
        page.model.updateBlock(block, in: item, change)
    }

    @objc private func widthChanged(_ sender: NSSlider) {
        let value = Int(sender.doubleValue.rounded())
        updateBlock { $0.width = value }
        widthText?.stringValue = value == 0 ? L10n.str("自动") : "\(value) pt"
    }

    @objc private func fontSizeChanged(_ sender: NSSlider) {
        let value = Int(sender.doubleValue.rounded())
        updateBlock { $0.fontSize = value }
        fontSizeText?.stringValue = "\(value) pt"
    }
}

// MARK: - 下拉条目设置浮层：按种类给参数（形式、曲线时间窗、卷、接口、每核样式、拨测目标），底部移除

final class EntryEditorController: NSViewController {
    private weak var page: MenuBarPageController?
    private let item: MenuBarItem
    private let entryID: UUID
    private var grid = EditorGridView()

    private var currentEntry: DropdownEntry? {
        page?.model.config.items.first { $0.id == item.id }?.dropdown.first { $0.id == entryID }
    }

    init(controller: MenuBarPageController, item: MenuBarItem, entryID: UUID) {
        self.page = controller
        self.item = item
        self.entryID = entryID
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = FlippedView()
        root.translatesAutoresizingMaskIntoConstraints = false
        grid = EditorGridView()
        grid.rowSpacing = 10
        grid.columnSpacing = 10
        grid.rowAlignment = .firstBaseline
        grid.translatesAutoresizingMaskIntoConstraints = false

        let remove = NSButton(title: L10n.str("移除"), target: nil, action: nil)
        remove.isBordered = false
        remove.contentTintColor = .systemRed
        remove.setAccessibilityIdentifier("menubar.entry.remove")
        remove.onClickAction = { [weak self] in
            guard let self, let page else { return }
            page.closeEntryEditorAndRemove(entryID: entryID, item: item)
        }
        let removeRow = NSStackView(views: [NSView(), remove])
        removeRow.orientation = .horizontal
        removeRow.translatesAutoresizingMaskIntoConstraints = false
        if let spacer = removeRow.arrangedSubviews.first { spacer.setContentHuggingPriority(.init(1), for: .horizontal) }

        root.addSubview(grid)
        root.addSubview(removeRow)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            grid.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            grid.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            removeRow.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 12),
            removeRow.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            removeRow.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            root.bottomAnchor.constraint(equalTo: removeRow.bottomAnchor, constant: 14),
            root.widthAnchor.constraint(equalToConstant: 360),
        ])
        view = root
        rebuildRows()
    }

    private func rebuildRows() {
        guard let entry = currentEntry else { return }
        while grid.numberOfRows > 0 { grid.removeRow(at: 0) }

        // 宽度（自动 / 1 列 / 2 列）
        let columns = entry.columns ?? 0
        let columnSegment = editorSegment(titles: [L10n.str("自动"), L10n.str("1 列"), L10n.str("2 列")],
                                          selected: columns) { [weak self] segment in
            let value = segment.selectedSegment
            self?.updateEntry { $0.columns = value == 0 ? nil : value }
        }
        columnSegment.setAccessibilityIdentifier("menubar.entry.columns")
        grid.addRow(label: L10n.str("宽度"), control: columnSegment)

        // 亮度条目：一直常亮的显示开关
        if entry.section == .brightness {
            let keep = NSButton(title: L10n.str("显示开关"), target: nil, action: nil)
            keep.setButtonType(.switch)
            keep.font = .systemFont(ofSize: SettingsUI.sentenceSize)
            keep.contentTintColor = SettingsUI.text
            keep.state = (entry.showKeepAwake ?? true) ? .on : .off
            keep.setAccessibilityIdentifier("menubar.entry.showKeepAwake")
            keep.onClickAction = { [weak self] in
                let visible = keep.state == .on
                self?.updateEntry { $0.showKeepAwake = visible ? nil : false }
            }
            grid.addRow(label: L10n.str("一直常亮"), control: keep)
        }

        // 形式（只列该内容能画的形式）
        let forms = entry.section.forms
        if !forms.isEmpty {
            let formPopUp = SettingsPopUp(items: forms.map { ($0.title, nil as NSImage?) },
                                          selection: forms.firstIndex(of: entry.form) ?? 0)
            formPopUp.setAccessibilityIdentifier("menubar.entry.form")
            formPopUp.onChange = { [weak self] i in
                self?.updateEntry { $0.form = forms[i] }
                self?.rebuildRows() // 曲线时间窗随形式出现 / 消失
            }
            grid.addRow(label: L10n.str("形式"), control: formPopUp)

            // 曲线时间窗（形式需要历史时出现）
            if entry.form.needsHistory {
                let windows = [(L10n.str("跟随全局"), 0), (L10n.str("60 秒"), 60), (L10n.str("5 分钟"), 300)]
                let current = entry.curveWindow ?? 0
                let segment = editorSegment(titles: windows.map(\.0),
                                            selected: windows.firstIndex { $0.1 == current } ?? 0) { [weak self] segment in
                    let v = windows[segment.selectedSegment].1
                    self?.updateEntry { $0.curveWindow = v == 0 ? nil : v }
                }
                segment.setAccessibilityIdentifier("menubar.entry.curveWindow")
                grid.addRow(label: L10n.str("曲线"), control: segment)
            }
        }

        // 卷（磁盘容量条目）
        if entry.section == .diskSpace {
            var volumes: [(String, String?)] = [(L10n.str("启动卷"), nil)]
            volumes += DiskCapacity.volumes().filter { $0.path != "/" }.map { ($0.name, $0.path) }
            if let volume = entry.volume, !DiskCapacity.volumes().contains(where: { $0.path == volume }) {
                volumes.append((L10n.str("%1$@（未挂载）", volume), volume))
            }
            let selection = volumes.firstIndex { $0.1 == (entry.volume ?? nil) || ($0.1 == nil && entry.volume == nil) } ?? 0
            let popUp = SettingsPopUp(items: volumes.map { ($0.0, nil as NSImage?) }, selection: selection)
            popUp.setAccessibilityIdentifier("menubar.entry.volume")
            popUp.onChange = { [weak self] i in
                let path = volumes[i].1
                self?.updateEntry { $0.volume = path }
            }
            grid.addRow(label: L10n.str("卷"), control: popUp)
        }

        // 接口（网速条目）
        if entry.section == .netRate {
            var interfaces: [(String, String?)] = [(L10n.str("全部接口"), nil)]
            interfaces += NetAggregator.interfaceNames().map { ($0, $0) }
            if let name = entry.interface, !NetAggregator.interfaceNames().contains(name) {
                interfaces.append((L10n.str("%1$@（不存在）", name), name))
            }
            let selection = interfaces.firstIndex { $0.1 == (entry.interface ?? nil) } ?? 0
            let popUp = SettingsPopUp(items: interfaces.map { ($0.0, nil as NSImage?) }, selection: selection)
            popUp.setAccessibilityIdentifier("menubar.entry.interface")
            popUp.onChange = { [weak self] i in
                let name = interfaces[i].1
                self?.updateEntry { $0.interface = name }
            }
            grid.addRow(label: L10n.str("接口"), control: popUp)
        }

        // 时钟条目：文案 + 当前时间字段
        if let clock = entry.clock {
            let labelField = NSTextField()
            labelField.placeholderString = L10n.str("文案")
            labelField.stringValue = entry.label ?? clock.autoLabel()
            labelField.font = .systemFont(ofSize: SettingsUI.sentenceSize)
            labelField.setAccessibilityIdentifier("menubar.entry.clock.label")
            let commit = { [weak self] (text: String) in
                guard let self else { return }
                updateEntry { $0.label = text.isEmpty || text == clock.autoLabel() ? nil : text }
            }
            labelField.delegate = FieldDelegate(commit: commit)
            objc_setAssociatedObject(labelField, &FieldDelegate.key, labelField.delegate!, .OBJC_ASSOCIATION_RETAIN)
            grid.addRow(label: L10n.str("文案"), control: labelField)

            let clockRows = ClockRowsView(clock: clock, idPrefix: "menubar.entry.clock") { [weak self] newClock in
                self?.updateEntry { $0.clock = newClock }
            }
            grid.addRow(with: [NSView(), clockRows])
        }

        // 每核样式
        if entry.section == .cpuCores {
            let styles: [(String, CoreStyle)] = [(L10n.str("柱"), .bars), (L10n.str("数字"), .numbers)]
            let segment = editorSegment(titles: styles.map(\.0),
                                        selected: styles.firstIndex { $0.1 == entry.coreStyle } ?? 0) { [weak self] segment in
                self?.updateEntry { $0.coreStyle = styles[segment.selectedSegment].1 }
            }
            segment.setAccessibilityIdentifier("menubar.entry.coreStyle")
            grid.addRow(label: L10n.str("样式"), control: segment)
        }

        // 拨测目标列表：每个目标一组字段 + 删除；末尾添加（默认目标）
        if entry.section == .probeList {
            for (i, target) in entry.probeTargets.enumerated() {
                let wrap = NSStackView(views: [])
                wrap.orientation = .vertical
                wrap.alignment = .leading
                wrap.spacing = 6
                let header = NSStackView(views: [])
                header.orientation = .horizontal
                header.spacing = 8
                let titleLabel = NSTextField(labelWithString: L10n.str("目标 %1$lld", i + 1))
                titleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
                titleLabel.textColor = SettingsUI.sub
                let spacer = NSView()
                spacer.setContentHuggingPriority(.init(1), for: .horizontal)
                let delete = NSButton(title: L10n.str("删除"), target: nil, action: nil)
                delete.isBordered = false
                delete.controlSize = .small
                delete.contentTintColor = SettingsUI.text
                delete.setAccessibilityIdentifier("menubar.entry.probe.\(i).remove")
                delete.onClickAction = { [weak self] in
                    self?.updateEntry { $0.probeTargets.removeAll { $0.id == target.id } }
                    self?.rebuildRows()
                }
                header.addArrangedSubview(titleLabel)
                header.addArrangedSubview(spacer)
                header.addArrangedSubview(delete)
                let rows = ProbeTargetRowsView(target: target, idPrefix: "menubar.entry.probe.\(i)") { [weak self] newTarget in
                    guard let self else { return }
                    self.updateEntry { entry in
                        guard let j = entry.probeTargets.firstIndex(where: { $0.id == newTarget.id }) else { return }
                        entry.probeTargets[j] = newTarget
                    }
                }
                wrap.addArrangedSubview(header)
                wrap.addArrangedSubview(rows)
                grid.addRow(with: [NSView(), wrap])
            }
            let add = NSButton(title: "＋ " + L10n.str("添加目标"), target: nil, action: nil)
            add.isBordered = false
            add.contentTintColor = SettingsUI.text
            add.setAccessibilityIdentifier("menubar.entry.probe.add")
            add.onClickAction = { [weak self] in
                self?.updateEntry { $0.probeTargets.append(ProbeTarget.defaultTarget()) }
                self?.rebuildRows()
            }
            grid.addRow(with: [NSView(), add])
        }
    }

    private func updateEntry(_ change: @escaping (inout DropdownEntry) -> Void) {
        guard let entry = currentEntry, let page else { return }
        page.model.edit { $0.updateEntry(id: entry.id, in: item.id, change) }
        page.scheduleRebuild()
    }
}
