import AppKit
import Combine
import IstatusCore

// 波次 3（内存 hard-push）：设置窗口的 AppKit 实现（无 SwiftUI 树）。
// 规格 = SettingsView.swift（页签 + 用量页 + 主题页 + 通用页 + SettingsWindowOpener），
// 菜单栏页在 MenuBarPageAppKit.swift。色板 / 字号 / 间距 token 照设计稿（SettingsUI），
// 主题或系统深浅变化整窗重建（SwiftUI 版按新色板重建整棵子树，等价）；
// 语言变化整窗重建（等价原 .id(languageRaw)）。设置写 UserDefaults 与 AppSettings 同 key，改即生效。

extension NSColor {
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(srgbRed: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255, alpha: alpha)
    }
}

extension SettingsPage {
    var identifier: String {
        switch self {
        case .menuBar: return "menubar"
        case .usage: return "usage"
        case .theme: return "theme"
        case .general: return "general"
        }
    }
}

// MARK: - 取色 / 字体 / 间距（SwiftUI Palette / Fonts / Spacing 对位）

enum SettingsUI {
    static var pal: ThemePalette { ThemeManager.shared.palette }
    static func hex(_ value: UInt32) -> NSColor { NSColor(hex: value & 0xffffff) }

    static var text: NSColor { hex(pal.text) }
    static var sub: NSColor { hex(pal.secondary) }
    // line 高字节是 alpha（稿 rgba 描边），取色后补透明度
    static var line: NSColor { hex(pal.line).withAlphaComponent(Double(pal.line >> 24) / 255) }
    static var card: NSColor { hex(pal.block) }
    // 页签条与悬停底从卡片色向正文色混合，保持「条底比卡片浅一档」的层级关系
    static var wash: NSColor { hex(mix(pal.block, pal.text, 0.08)) }
    static var hover: NSColor { hex(mix(pal.block, pal.text, 0.12)) }
    static var accent: NSColor { hex(pal.accent) }
    static var background: NSColor { hex(pal.background) }

    /// RGB 各通道向 other 线性插值 t（0–1）。
    static func mix(_ base: UInt32, _ other: UInt32, _ t: Double) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let a = Double((base >> shift) & 0xff), b = Double((other >> shift) & 0xff)
            return UInt32((a + (b - a) * t).rounded())
        }
        return channel(16) << 16 | channel(8) << 8 | channel(0)
    }

    // 设计稿字号：页标题 20、分组标题 14 semibold、行文字 13、注释 12。
    static let titleSize: CGFloat = 20
    static let groupSize: CGFloat = 14
    static let sentenceSize: CGFloat = 13
    static let noteSize: CGFloat = 12
    // 设计稿间距：组内行距 7、组间 20。
    static let inGroup: CGFloat = 7
    static let betweenGroups: CGFloat = 20

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

/// 自动换行的标签：布局时把 preferredMaxLayoutWidth 钉到实际宽度，多行注释文案才换行。
final class WrappingLabel: NSTextField {
    override func layout() {
        if preferredMaxLayoutWidth != bounds.width { preferredMaxLayoutWidth = bounds.width }
        super.layout()
    }
}

// MARK: - 共用容器与行卡片（MenuBarPage 接同一套 token）

func settingsTitle(_ title: String) -> NSTextField {
    let field = NSTextField(labelWithAttributedString: NSAttributedString(string: title, attributes: [
        .font: NSFont.systemFont(ofSize: SettingsUI.titleSize),
        .foregroundColor: SettingsUI.text,
        .kern: -0.5,
    ]))
    field.setAccessibilityElement(true)
    field.setAccessibilityRole(.staticText)
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return field
}

func settingsGroupLabel(_ title: String, hint: String? = nil) -> NSView {
    let label = NSTextField(labelWithString: title)
    label.font = .systemFont(ofSize: SettingsUI.groupSize, weight: .semibold)
    label.textColor = SettingsUI.text
    label.setAccessibilityElement(true)
    label.setAccessibilityRole(.staticText)
    var views: [NSView] = [label]
    if let hint {
        let hintField = NSTextField(labelWithString: hint)
        hintField.font = .systemFont(ofSize: SettingsUI.noteSize)
        hintField.textColor = SettingsUI.sub
        views.append(hintField)
    }
    let stack = NSStackView(views: views)
    stack.orientation = .horizontal
    stack.alignment = .firstBaseline
    stack.spacing = 8
    return stack
}

func settingsNote(_ text: String) -> NSTextField {
    let field = NSTextField(wrappingLabelWithString: text)
    field.font = .systemFont(ofSize: SettingsUI.noteSize)
    field.textColor = SettingsUI.sub
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    field.setContentHuggingPriority(.defaultLow, for: .horizontal)
    return field
}

/// 设计稿行卡片：label 左、控件右，行高 ≥44pt，圆角 8，纸色卡放在 wash 圆角容器（settingsGroupCard）内。
func settingsRow(_ label: String, _ control: NSView) -> NSView {
    let labelField = NSTextField(labelWithString: label)
    labelField.font = .systemFont(ofSize: SettingsUI.sentenceSize)
    labelField.textColor = SettingsUI.text
    let spacer = NSView()
    spacer.setContentHuggingPriority(.init(1), for: .horizontal)
    let stack = NSStackView(views: [labelField, spacer, control])
    stack.orientation = .horizontal
    stack.spacing = 12
    stack.translatesAutoresizingMaskIntoConstraints = false
    let card = FlippedView()
    card.wantsLayer = true
    card.layer?.backgroundColor = SettingsUI.card.cgColor
    card.layer?.cornerRadius = 8
    card.addSubview(stack)
    NSLayoutConstraint.activate([
        stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
        stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
        stack.centerYAnchor.constraint(equalTo: card.centerYAnchor),
        stack.topAnchor.constraint(greaterThanOrEqualTo: card.topAnchor, constant: 6),
        stack.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor, constant: -6),
        card.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
    ])
    return card
}

/// wash 底圆角容器（radius 14）包一组行卡片；分组标题在容器外，标题 14pt semibold。
func settingsGroupCard(_ title: String, hint: String? = nil, rowSpacing: CGFloat = SettingsUI.inGroup,
                       rows: [NSView]) -> NSView {
    let inner = NSStackView(views: rows)
    inner.orientation = .vertical
    inner.alignment = .leading
    inner.spacing = rowSpacing
    inner.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
    inner.translatesAutoresizingMaskIntoConstraints = false
    let washBox = FlippedView()
    washBox.wantsLayer = true
    washBox.layer?.backgroundColor = SettingsUI.wash.cgColor
    washBox.layer?.cornerRadius = 14
    washBox.addSubview(inner)
    NSLayoutConstraint.activate([
        inner.topAnchor.constraint(equalTo: washBox.topAnchor),
        inner.bottomAnchor.constraint(equalTo: washBox.bottomAnchor),
        inner.leadingAnchor.constraint(equalTo: washBox.leadingAnchor),
        inner.trailingAnchor.constraint(equalTo: washBox.trailingAnchor),
    ])
    for row in rows {
        row.setContentHuggingPriority(.defaultLow, for: .horizontal)
        row.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
    let stack = NSStackView(views: [settingsGroupLabel(title, hint: hint), washBox])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    return stack
}

// MARK: - 数字输入小框（稿 input[type=number]）：圆角 8、线描边、monospacedDigit；越界按 range 夹住，聚焦换强调描边

final class SettingsNumberField: NSTextField, NSTextFieldDelegate {
    var range: ClosedRange<Int>
    var onCommit: ((Int) -> Void)?

    init(value: Int, range: ClosedRange<Int>, width: CGFloat = 64) {
        self.range = range
        let formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.usesGroupingSeparator = false
        formatter.maximum = NSNumber(value: range.upperBound)
        formatter.minimum = NSNumber(value: range.lowerBound)
        super.init(frame: .zero)
        self.formatter = formatter
        stringValue = "\(value)"
        font = .monospacedDigitSystemFont(ofSize: SettingsUI.sentenceSize, weight: .regular)
        textColor = SettingsUI.text
        isBordered = false
        isBezeled = false
        focusRingType = .none
        alignment = .right
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: width).isActive = true
        delegate = self
    }

    required init?(coder: NSCoder) { fatalError() }

    private func commit() {
        let clamped = min(max(Int(intValue), range.lowerBound), range.upperBound)
        stringValue = "\(clamped)"
        onCommit?(clamped)
    }

    func controlTextDidEndEditing(_ obj: Notification) { commit() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) { commit(); window?.makeFirstResponder(nil); return true }
        return false
    }
}

final class NumberBoxView: NSView {
    let field: SettingsNumberField

    init(value: Int, range: ClosedRange<Int>, width: CGFloat = 64, accessibilityLabel: String? = nil) {
        field = SettingsNumberField(value: value, range: range, width: width)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = SettingsUI.hover.cgColor
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.borderColor = SettingsUI.line.cgColor
        addSubview(field)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            field.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            field.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            heightAnchor.constraint(equalToConstant: 28),
        ])
        if let accessibilityLabel {
            setAccessibilityElement(true)
            setAccessibilityLabel(accessibilityLabel)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func setValue(_ value: Int) { field.stringValue = "\(value)" }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // 聚焦换强调描边（SwiftUI focused 态）；通知只带自身 field，不会串行
        NotificationCenter.default.addObserver(
            self, selector: #selector(focusChanged(_:)),
            name: NSControl.textDidBeginEditingNotification, object: field)
        NotificationCenter.default.addObserver(
            self, selector: #selector(focusChanged(_:)),
            name: NSControl.textDidEndEditingNotification, object: field)
    }

    @objc private func focusChanged(_ note: Notification) {
        let focused = note.name == NSControl.textDidBeginEditingNotification
        layer?.borderWidth = focused ? 1.5 : 1
        layer?.borderColor = (focused ? SettingsUI.accent : SettingsUI.line).cgColor
    }
}

/// 数字行：行卡片 = 标签 + 数字框 + 单位注释；提交写 set。
func settingsNumberRow(_ label: String, value: Int, unit: String, range: ClosedRange<Int>,
                       set: @escaping (Int) -> Void) -> NSView {
    let box = NumberBoxView(value: value, range: range)
    box.field.onCommit = set
    box.setAccessibilityLabel(label)
    let unitField = NSTextField(labelWithString: unit)
    unitField.font = .systemFont(ofSize: SettingsUI.noteSize)
    unitField.textColor = SettingsUI.sub
    let stack = NSStackView(views: [box, unitField])
    stack.orientation = .horizontal
    stack.spacing = 6
    return stack
}

// MARK: - 弹出菜单（检查器下拉条：无边框 NSPopUpButton，菜单项图标按原色绘制）

final class SettingsPopUp: NSPopUpButton {
    var onChange: ((Int) -> Void)?

    init(items: [(title: String, image: NSImage?)], selection: Int) {
        super.init(frame: .zero, pullsDown: false)
        isBordered = false
        controlSize = .regular
        font = .systemFont(ofSize: SettingsUI.sentenceSize, weight: .medium)
        for item in items {
            let menuItem = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
            menuItem.image = item.image
            menu?.addItem(menuItem)
        }
        selectItem(at: selection)
        target = self
        action = #selector(changed(_:))
        setContentHuggingPriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func changed(_ sender: NSPopUpButton) {
        onChange?(max(0, sender.indexOfSelectedItem))
    }
}

// MARK: - 设置窗口单例（LSUIElement app 无 Settings 场景，用 NSWindow 承载；关闭即释放整棵视图树）

enum SettingsWindowOpener {
    private static var window: NSWindow?

    static func open() {
        if window == nil {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 880, height: 600),
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            w.title = L10n.str("istatus 设置")
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.contentMinSize = NSSize(width: 700, height: 432)
            // 关闭即释放视图树（设置窗是全应用最大的界面树，启动即弹、常驻会一直占内存），下次 open 重建
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { note in
                (note.object as? NSWindow)?.contentViewController = nil
            }
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        if window?.contentViewController == nil {
            window?.contentViewController = SettingsRootController()
        }
        syncAppearance()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// 窗口外观随主题深浅：滑块、次级文字、菜单等系统语义色跟着主题走（跟随系统主题时即随系统）。
    /// ThemeManager.refresh 在主题或系统深浅变化时调用。
    static func syncAppearance() {
        window?.appearance = NSAppearance(named: ThemeManager.shared.palette.isLight ? .aqua : .darkAqua)
    }
}

// MARK: - 根控制器：页签条 + 页容器

final class SettingsRootController: NSViewController {
    private var page: SettingsPage = .menuBar
    private var pageController: NSViewController?
    private let tabRow = NSStackView(views: [])
    private let pageContainer = NSView()
    private var tabs: [SettingsPage: SettingsTabButton] = [:]
    private var cancellables: Set<AnyCancellable> = []
    private var rebuildPending = false
    private var lastLanguageRaw = UserDefaults.standard.string(forKey: "general.language") ?? AppLanguage.system.rawValue

    override func loadView() {
        let root = SettingsBackgroundView()
        tabRow.orientation = .horizontal
        tabRow.spacing = 5
        tabRow.translatesAutoresizingMaskIntoConstraints = false
        tabRow.wantsLayer = true
        tabRow.layer?.backgroundColor = SettingsUI.wash.cgColor
        tabRow.layer?.cornerRadius = 12
        // 整条放在 wash 圆角条（radius 12、内边距 4）里，选中卡片底抬升、未选中透明
        tabRow.edgeInsets = NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)
        tabRow.distribution = .fillEqually
        for item in SettingsPage.allCases {
            let tab = SettingsTabButton(item: item) { [weak self] in self?.show(item) }
            tabs[item] = tab
            tabRow.addArrangedSubview(tab)
        }
        pageContainer.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(tabRow)
        root.addSubview(pageContainer)
        NSLayoutConstraint.activate([
            tabRow.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 28),
            tabRow.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -28),
            tabRow.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            pageContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            pageContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            pageContainer.topAnchor.constraint(equalTo: tabRow.bottomAnchor, constant: 6),
            pageContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        show(page)
        observeSources()
    }

    // 主题（含系统深浅）换整窗色；语言设置换整窗文案（等价 SwiftUI .id 重建）
    private func observeSources() {
        ThemeManager.shared.objectWillChange.sink { [weak self] _ in self?.scheduleRebuild() }.store(in: &cancellables)
        NotificationCenter.default
            .publisher(for: UserDefaults.didChangeNotification, object: nil)
            .sink { [weak self] _ in
                guard let self else { return }
                let languageRaw = UserDefaults.standard.string(forKey: "general.language") ?? AppLanguage.system.rawValue
                if languageRaw != lastLanguageRaw { scheduleRebuild() }
            }
            .store(in: &cancellables)
    }

    private func scheduleRebuild() {
        guard !rebuildPending else { return }
        rebuildPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            rebuildPending = false
            lastLanguageRaw = UserDefaults.standard.string(forKey: "general.language") ?? AppLanguage.system.rawValue
            show(page)
        }
    }

    private func show(_ item: SettingsPage) {
        page = item
        for (pageItem, tab) in tabs { tab.refreshState(selected: pageItem == item) }
        pageController?.view.removeFromSuperview()
        pageController?.removeFromParent()
        let next: NSViewController
        switch item {
        case .menuBar: next = MenuBarPageController()
        case .usage: next = UsageScheduleController()
        case .theme: next = ThemePageController()
        case .general: next = GeneralPageController()
        }
        pageController = next
        addChild(next)
        next.view.translatesAutoresizingMaskIntoConstraints = false
        pageContainer.addSubview(next.view)
        NSLayoutConstraint.activate([
            next.view.leadingAnchor.constraint(equalTo: pageContainer.leadingAnchor),
            next.view.trailingAnchor.constraint(equalTo: pageContainer.trailingAnchor),
            next.view.topAnchor.constraint(equalTo: pageContainer.topAnchor),
            next.view.bottomAnchor.constraint(equalTo: pageContainer.bottomAnchor),
        ])
        // 页签切换 150ms 淡入（降低动态时直切）
        if !SettingsUI.reduceMotion {
            next.view.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                context.allowsImplicitAnimation = true
                next.view.animator().alphaValue = 1
            }
        }
    }
}

/// 页签：选中卡片底抬升，未选中悬停淡入 hover 底（底色叠在文字下）。
final class SettingsTabButton: NSButton {
    let item: SettingsPage
    private var hovering = false
    private var selected = false
    private let tapAction: () -> Void

    init(item: SettingsPage, action: @escaping () -> Void) {
        self.item = item
        self.tapAction = action
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        title = L10n.str(item.title)
        setAccessibilityLabel(L10n.str(item.title))
        setAccessibilityIdentifier("settings.page.\(item.identifier)")
        toolTip = L10n.str(item.title)
        heightAnchor.constraint(equalToConstant: 38).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func refreshState(selected: Bool) {
        self.selected = selected
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = selected ? SettingsUI.card.cgColor : (hovering ? SettingsUI.hover.withAlphaComponent(0.55) : NSColor.clear).cgColor
        attributedTitle = NSAttributedString(string: L10n.str(item.title), attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: selected ? .semibold : .regular),
            .foregroundColor: selected ? SettingsUI.accent : SettingsUI.text,
        ])
        setAccessibilitySelected(selected)
    }

    override func mouseDown(with event: NSEvent) { tapAction() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.userInfo?["hover"] != nil { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow],
                                       owner: self, userInfo: ["hover": true]))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; refreshState(selected: selected) }
    override func mouseExited(with event: NSEvent) { hovering = false; refreshState(selected: selected) }
}

/// 整窗背景（Palette.background），随主题重建换色。
final class SettingsBackgroundView: FlippedView {
    override func draw(_ dirtyRect: NSRect) {
        SettingsUI.background.setFill()
        dirtyRect.fill()
    }
}

// MARK: - 页面基类：滚动列 + 上下留白

class SettingsPageController: NSViewController {
    let content = NSStackView(views: [])

    override func loadView() {
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = SettingsUI.betweenGroups
        content.edgeInsets = NSEdgeInsets(top: 8, left: 28, bottom: 28, right: 28)
        content.translatesAutoresizingMaskIntoConstraints = false
        let document = FlippedView()
        document.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: document.topAnchor),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: document.trailingAnchor),
        ])
        let scroll = NSScrollView()
        scroll.documentView = document
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        view = scroll
    }

    /// 页内容列随窗口拉伸（标题 / 注释外的行铺满宽度）
    func stretchAll() {
        content.arrangedSubviews.forEach {
            $0.setContentHuggingPriority(.defaultLow, for: .horizontal)
            $0.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
    }
}

// MARK: - 用量提示与调度页（合并页）

final class UsageScheduleController: SettingsPageController {
    private func defaultsInt(_ key: String, _ fallback: Int) -> Int {
        UserDefaults.standard.object(forKey: key) as? Int ?? fallback
    }

    private func numberRow(_ label: String, key: String, fallback: Int, unit: String, range: ClosedRange<Int>) -> NSView {
        settingsNumberRow(label, value: defaultsInt(key, fallback), unit: unit, range: range) {
            UserDefaults.standard.set($0, forKey: key)
        }
    }

    // 一对黄 / 红起点：改黄色起点时把红色起点推到黄 + 1 以上（同 AppSettings 读端夹取）
    private func thresholdRow(_ name: String, lowKey: String, lowFallback: Int, highKey: String, highFallback: Int,
                              unit: String, max: Int) -> NSView {
        let low = NumberBoxView(value: defaultsInt(lowKey, lowFallback), range: 1...(max - 1),
                                accessibilityLabel: L10n.str("%1$@黄色起点", name.isEmpty ? "负载" : name))
        let high = NumberBoxView(value: defaultsInt(highKey, highFallback),
                                 range: min(defaultsInt(lowKey, lowFallback) + 1, max)...max,
                                 accessibilityLabel: L10n.str("%1$@红色起点", name.isEmpty ? "负载" : name))
        low.field.onCommit = { v in
            UserDefaults.standard.set(v, forKey: lowKey)
            if UserDefaults.standard.object(forKey: highKey) as? Int ?? highFallback < v + 1 {
                UserDefaults.standard.set(v + 1, forKey: highKey)
                high.setValue(v + 1)
            }
            high.field.range = min(v + 1, max)...max
        }
        high.field.onCommit = { v in
            UserDefaults.standard.set(v, forKey: highKey)
            if UserDefaults.standard.object(forKey: lowKey) as? Int ?? lowFallback > v - 1 {
                UserDefaults.standard.set(v - 1, forKey: lowKey)
                low.setValue(v - 1)
            }
        }
        let slash = NSTextField(labelWithString: "/")
        slash.textColor = SettingsUI.sub
        let unitField = NSTextField(labelWithString: unit)
        unitField.font = .systemFont(ofSize: SettingsUI.noteSize)
        unitField.textColor = SettingsUI.sub
        let stack = NSStackView(views: [low, slash, high, unitField])
        stack.orientation = .horizontal
        stack.spacing = 6
        let title = name.isEmpty ? L10n.str("负载阈值（黄 / 红）") : L10n.str("%1$@阈值（黄 / 红）", name)
        return settingsRow(title, stack)
    }

    override func loadView() {
        super.loadView()
        content.addArrangedSubview(settingsTitle(L10n.str("用量提示与调度")))

        content.addArrangedSubview(settingsGroupCard(L10n.str("用量提示"), rows: [
            numberRow(L10n.str("托盘重绘节流"), key: "tray.interval", fallback: 15, unit: L10n.str("秒"), range: 1...3600),
            thresholdRow("", lowKey: "appearance.warning", lowFallback: 50, highKey: "appearance.critical", highFallback: 80,
                         unit: "%", max: 100),
            thresholdRow(L10n.str("下行"), lowKey: "appearance.netDown.warning", lowFallback: 10,
                         highKey: "appearance.netDown.critical", highFallback: 50, unit: "MB/s", max: 10_000),
            thresholdRow(L10n.str("上行"), lowKey: "appearance.netUp.warning", lowFallback: 2,
                         highKey: "appearance.netUp.critical", highFallback: 10, unit: "MB/s", max: 10_000),
            thresholdRow(L10n.str("延迟"), lowKey: "appearance.latency.warning", lowFallback: 100,
                         highKey: "appearance.latency.critical", highFallback: 300, unit: "ms", max: 10_000),
        ]))
        content.addArrangedSubview(settingsNote(L10n.str("""
            负载三档（低绿、中黄、高红，取主题色板）作用于菜单栏读数与曲线 / 柱 / 图标、面板大数字、网速、拨测与进度条；\
            展示块设了颜色时低档用块色，中、高档仍为黄、红。用量默认 50% · 80%（超过红色起点才红）；\
            网速按方向分设，默认下行 10 · 50 MB/s、上行 2 · 10 MB/s（十进制）；延迟默认 100 · 300 ms，拨测失败恒红、超时恒黄。
            """)))

        // 采样策略
        let rateOverride = UserDefaults.standard.string(forKey: "sampling.rateOverride") ?? ""
        let rateTitles = [L10n.str("自适应"), L10n.str("固定 ×1"), L10n.str("固定 ×5"), L10n.str("固定 ×10")]
        let rateValues = ["", "1", "5", "10"]
        let ratePopUp = SettingsPopUp(items: rateTitles.map { ($0, nil as NSImage?) },
                                      selection: rateValues.firstIndex(of: rateOverride) ?? 0)
        ratePopUp.setAccessibilityLabel(L10n.str("采样倍率"))
        ratePopUp.onChange = { UserDefaults.standard.set(rateValues[$0], forKey: "sampling.rateOverride") }
        content.addArrangedSubview(settingsGroupCard(L10n.str("采样策略"), rows: [
            settingsRow(L10n.str("采样倍率"), ratePopUp),
            numberRow(L10n.str("常规采样间隔"), key: "sampling.normal", fallback: 5, unit: L10n.str("秒"), range: 1...600),
            numberRow(L10n.str("网速采样间隔"), key: "sampling.network", fallback: 3, unit: L10n.str("秒"), range: 1...600),
        ]))
        content.addArrangedSubview(settingsNote(L10n.str("网速独立按设定间隔采样，默认 3 秒。其他模块自适应时常规、省电或电池使用常规间隔；面板打开期间固定快档 1s/10s。")))

        // 空闲采样
        content.addArrangedSubview(settingsGroupCard(L10n.str("空闲采样"), rows: [
            numberRow(L10n.str("无输入进入空闲"), key: "sampling.idleThreshold", fallback: 300, unit: L10n.str("秒"), range: 10...86400),
            numberRow(L10n.str("插电采样间隔"), key: "sampling.idleAC", fallback: 15, unit: L10n.str("秒"), range: 1...3600),
            numberRow(L10n.str("电池采样间隔"), key: "sampling.idleBattery", fallback: 30, unit: L10n.str("秒"), range: 1...3600),
        ]))
        content.addArrangedSubview(settingsNote(L10n.str("空闲档优先于固定倍率。默认常规 5 秒、插电空闲 15 秒、电池空闲 30 秒，空闲阈值 300 秒。")))

        // 面板曲线
        let curveTitles = [L10n.str("60 秒"), L10n.str("5 分钟")]
        let curveValues = [60, 300]
        let curvePopUp = SettingsPopUp(items: curveTitles.map { ($0, nil as NSImage?) },
                                       selection: curveValues.firstIndex(of: defaultsInt("popover.curveWindow", 60)) ?? 0)
        curvePopUp.setAccessibilityLabel(L10n.str("面板曲线显示窗口"))
        curvePopUp.onChange = { UserDefaults.standard.set(curveValues[$0], forKey: "popover.curveWindow") }
        content.addArrangedSubview(settingsGroupCard(L10n.str("面板曲线"), rows: [
            settingsRow(L10n.str("显示窗口"), curvePopUp),
        ]))
        content.addArrangedSubview(settingsNote(L10n.str("5 分钟窗口的曲线渲染在后续版本提供，当前仍按 60 秒绘制。")))
        stretchAll()
    }
}

// MARK: - 通用页（界面语言）

final class GeneralPageController: SettingsPageController {
    override func loadView() {
        super.loadView()
        content.addArrangedSubview(settingsTitle(L10n.str("通用")))
        let languages = AppLanguage.allCases
        let current = UserDefaults.standard.string(forKey: "general.language") ?? AppLanguage.system.rawValue
        let popUp = SettingsPopUp(items: languages.map { (L10n.str($0.nativeName), nil as NSImage?) },
                                  selection: languages.firstIndex(where: { $0.rawValue == current }) ?? 0)
        popUp.setAccessibilityLabel(L10n.str("界面语言"))
        popUp.onChange = { UserDefaults.standard.set(languages[$0].rawValue, forKey: "general.language") }
        content.addArrangedSubview(settingsGroupCard(L10n.str("语言"), rows: [
            settingsRow(L10n.str("界面语言"), popUp),
        ]))
        content.addArrangedSubview(settingsNote(L10n.str("「跟随系统」按 macOS 首选语言显示。切换后菜单栏、下拉面板与设置窗口立即生效，无需重启。")))
        stretchAll()
    }
}

// MARK: - 主题页（封面流选择：中间卡片即当前生效主题的整幅样例，两侧露出上一张 / 下一张，手滑翻卡）

final class ThemePageController: SettingsPageController {
    private let coverflow = CoverflowView()
    private let nameField = NSTextField(labelWithString: "")
    private let countField = NSTextField(labelWithString: "")
    private let familyCapsule = NSTextField(labelWithString: "")
    private let dotsStack = NSStackView(views: [])

    private var choices: [AppSettings.ThemeChoice] { Array(AppSettings.ThemeChoice.allCases) }

    override func loadView() {
        super.loadView()
        content.addArrangedSubview(settingsTitle(L10n.str("主题")))

        coverflow.translatesAutoresizingMaskIntoConstraints = false
        coverflow.onChange = { [weak self] in self?.refreshFooter() }
        let coverWrap = FlippedView()
        coverWrap.translatesAutoresizingMaskIntoConstraints = false
        coverWrap.setContentHuggingPriority(.defaultLow, for: .vertical)
        coverWrap.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        coverWrap.addSubview(coverflow)
        NSLayoutConstraint.activate([
            coverflow.topAnchor.constraint(equalTo: coverWrap.topAnchor),
            coverflow.bottomAnchor.constraint(equalTo: coverWrap.bottomAnchor),
            coverflow.leadingAnchor.constraint(equalTo: coverWrap.leadingAnchor),
            coverflow.trailingAnchor.constraint(equalTo: coverWrap.trailingAnchor),
            coverWrap.heightAnchor.constraint(greaterThanOrEqualToConstant: 290),
        ])
        content.addArrangedSubview(coverWrap)

        familyCapsule.font = .systemFont(ofSize: 11)
        familyCapsule.textColor = SettingsUI.sub
        familyCapsule.wantsLayer = true
        familyCapsule.layer?.borderColor = SettingsUI.line.cgColor
        familyCapsule.layer?.borderWidth = 1
        familyCapsule.layer?.cornerRadius = 7
        countField.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        countField.textColor = SettingsUI.sub
        let top = NSStackView(views: [nameField, familyCapsule, NSView(), countField])
        top.orientation = .horizontal
        top.spacing = 8
        top.translatesAutoresizingMaskIntoConstraints = false
        dotsStack.orientation = .horizontal
        dotsStack.spacing = 5
        dotsStack.translatesAutoresizingMaskIntoConstraints = false
        let footer = NSStackView(views: [top, dotsStack])
        footer.orientation = .vertical
        footer.alignment = .leading
        footer.spacing = 8
        content.addArrangedSubview(footer)

        content.addArrangedSubview(settingsNote(L10n.str("左右滑动翻看主题，中间卡片即当前生效主题，整个设置窗口跟随换色。每张卡片是该主题的样例：菜单栏（文案、低 / 中 / 高三档读数、下行 / 上行网速、曲线、柱、图标、拨测状态点）与下拉面板（底色、正文、次要文字、曲线）。「跟随系统」随系统深浅：深色 One Dark；浅色时面板用系统浅色、托盘用高对比亮色线。")))
        stretchAll()
        refreshFooter()
    }

    /// 圆点按族分组的间隔用；族归属是展示层概念，不进 IstatusCore
    private func family(of choice: AppSettings.ThemeChoice) -> String {
        switch choice {
        case .system, .systemLight, .systemDark, .light, .highContrastDark: return L10n.str("系统")
        case .dark, .oneLight: return "One"
        case .nord, .nordSnow: return "Nord"
        case .solarizedDark, .solarizedLight: return "Solarized"
        case .gruvboxDark, .gruvboxLight: return "Gruvbox"
        case .githubDark, .githubLight: return "GitHub"
        case .catppuccinMocha, .catppuccinLatte: return "Catppuccin"
        case .tokyoNight, .tokyoNightDay: return "Tokyo Night"
        case .rosePine, .rosePineDawn: return "Rosé Pine"
        case .everforestDark, .everforestLight: return "Everforest"
        case .kanagawaWave, .kanagawaLotus: return "Kanagawa"
        case .dracula, .alucard: return "Dracula"
        case .monokai: return "Monokai"
        case .ayuDark, .ayuLight: return "Ayu"
        }
    }

    /// 底行：主题名 + 族胶囊 … n / 总数；下方圆点按族分组
    private func refreshFooter() {
        let all = choices
        let current = coverflow.current
        let choice = all[min(max(current, 0), all.count - 1)]
        nameField.attributedStringValue = NSAttributedString(string: L10n.str(choice.displayName), attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: SettingsUI.text,
        ])
        countField.attributedStringValue = NSAttributedString(
            string: "\(current + 1) / \(all.count)",
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                         .foregroundColor: SettingsUI.sub])
        familyCapsule.stringValue = family(of: choice)
        familyCapsule.sizeToFit()

        dotsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, item) in all.enumerated() {
            let dot = ThemeDotButton(selected: i == coverflow.current) { [weak self] in self?.coverflow.apply(i) }
            dot.setAccessibilityLabel(L10n.str(item.displayName))
            dotsStack.addArrangedSubview(dot)
        }
        for i in 1..<all.count where family(of: all[i - 1]) != family(of: all[i]) {
            dotsStack.setCustomSpacing(9, after: dotsStack.arrangedSubviews[i - 1])
        }
    }
}

final class ThemeDotButton: NSButton {
    private let tapAction: () -> Void

    init(selected: Bool, action: @escaping () -> Void) {
        self.tapAction = action
        super.init(frame: .zero)
        isBordered = false
        title = ""
        wantsLayer = true
        layer?.cornerRadius = 3.5
        layer?.backgroundColor = selected ? SettingsUI.accent.cgColor : SettingsUI.sub.withAlphaComponent(0.28).cgColor
        widthAnchor.constraint(equalToConstant: selected ? 20 : 7).isActive = true
        heightAnchor.constraint(equalToConstant: 7).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }
    override func mouseDown(with event: NSEvent) { tapAction() }
}

/// 封面流舞台：卡片按与当前位置的偏移摆放（缩放、绕 Y 轴旋转、淡出），拖动跟手、松手吸附。
final class CoverflowView: NSView {
    var onChange: (() -> Void)?
    private(set) var current = 0
    private var entered = false
    private var dragOffset: Double = 0 // 拖动位移 px，布局时折算成张数
    private var dragging = false
    private var dragStartX: CGFloat = 0
    private var dragSamples: [(t: TimeInterval, x: CGFloat)] = []
    private var cards: [ThemeCardView] = []

    private var choices: [AppSettings.ThemeChoice] { Array(AppSettings.ThemeChoice.allCases) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        let theme = UserDefaults.standard.string(forKey: "appearance.theme") ?? AppSettings.ThemeChoice.system.rawValue
        current = choices.firstIndex(where: { $0.rawValue == theme }) ?? 0
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        for (i, choice) in choices.enumerated() {
            let card = ThemeCardView(choice: choice, index: i, dark: dark)
            cards.append(card)
            addSubview(card)
        }
        addChevron("chevron.left", leading: true)
        addChevron("chevron.right", leading: false)
        DispatchQueue.main.async { [weak self] in
            self?.entered = true
            self?.relayout()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func addChevron(_ symbol: String, leading: Bool) {
        let button = ChevronButton(symbolName: symbol) { [weak self] in
            guard let self else { return }
            apply(leading ? current - 1 : current + 1)
        }
        addSubview(button)
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 32),
            button.heightAnchor.constraint(equalToConstant: 32),
            button.centerYAnchor.constraint(equalTo: centerYAnchor),
            leading ? button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6)
                    : button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
        ])
    }

    override func layout() {
        super.layout()
        relayout()
    }

    /// 渲染位置：当前索引减去拖动折算张数；入场前先停在右侧远处，appear 后滑入
    private func relayout() {
        let w = max(bounds.width, 1)
        let base = entered ? Double(current) : Double(current) + 2.2
        let position = base - Double(dragOffset / Double(max(w * 0.38, 1)))
        let cardWidth = w * 0.62
        for (i, card) in cards.enumerated() {
            let off = Double(i) - position
            let absOff = abs(off)
            let hidden = absOff > 2.6
            card.isHidden = hidden
            card.selected = i == current
            card.refreshChrome()
            let scale = CGFloat(1 - min(absOff * 0.06, 0.3))
            let x = bounds.width / 2 + CGFloat(off) * w * 0.56 - cardWidth / 2
            let frame = NSRect(x: x, y: 0, width: cardWidth, height: bounds.height)
            var transform = CATransform3DIdentity
            transform.m34 = -1 / 0.8
            transform = CATransform3DRotate(transform, CGFloat(off) * -24 * .pi / 180, 0, 1, 0)
            transform = CATransform3DScale(transform, scale, scale, 1)
            card.layer?.transform = transform
            card.layer?.opacity = hidden ? 0 : Float(max(1 - absOff * 0.42, 0))
            card.layer?.zPosition = CGFloat(100 - Int(absOff * 10))
            if frame != card.frame {
                if dragging {
                    card.frame = frame
                } else {
                    card.frame = frame
                }
            }
        }
    }

    /// 翻到哪张即选中哪张（写默认库，ThemeManager 观察变化即时换色并重建整窗）
    func apply(_ index: Int) {
        guard choices.indices.contains(index) else { return }
        dragOffset = 0
        current = index
        relayout()
        UserDefaults.standard.set(choices[index].rawValue, forKey: "appearance.theme")
        onChange?()
    }

    override func mouseDown(with event: NSEvent) {
        dragging = true
        dragStartX = convert(event.locationInWindow, from: nil).x
        dragOffset = 0
        dragSamples = [(event.timestamp, dragStartX)]
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging else { return }
        let x = convert(event.locationInWindow, from: nil).x
        dragOffset = Double(x - dragStartX)
        dragSamples.append((event.timestamp, x))
        if dragSamples.count > 8 { dragSamples.removeFirst(dragSamples.count - 8) }
        relayout()
    }

    override func mouseUp(with event: NSEvent) {
        guard dragging else { return }
        dragging = false
        let x = convert(event.locationInWindow, from: nil).x
        let dx = x - dragStartX
        if abs(dx) < 3 {
            // 无位移视为点选：点中的非当前卡片即选中
            let point = convert(event.locationInWindow, from: nil)
            for (i, card) in cards.enumerated() where !card.isHidden && card.frame.contains(point) {
                if i != current { apply(i) } else { onChange?() }
                return
            }
            onChange?()
            relayout()
            return
        }
        // 松手带惯性：按近期样本估速度，把预测位移的 40% 投射进来，吸附随收势而不是戛然而止
        var velocity: CGFloat = 0
        if let first = dragSamples.first, event.timestamp > first.t {
            velocity = (x - first.x) / CGFloat(event.timestamp - first.t)
        }
        let flick = velocity * 0.15 * 0.4
        let shift = -Double(dx + flick) / Double(max(bounds.width * 0.38, 1))
        let target = min(max(Int((Double(current) + shift).rounded()), 0), choices.count - 1)
        apply(target)
    }
}

final class ChevronButton: NSButton {
    private let tapAction: () -> Void

    init(symbolName: String, action: @escaping () -> Void) {
        self.tapAction = action
        super.init(frame: .zero)
        isBordered = false
        title = ""
        image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))
        setAccessibilityLabel(symbolName.contains("left") ? L10n.str("上一主题") : L10n.str("下一主题"))
        wantsLayer = true
        layer?.cornerRadius = 16
        refreshChrome()
    }

    required init?(coder: NSCoder) { fatalError() }

    func refreshChrome() {
        layer?.backgroundColor = SettingsUI.card.withAlphaComponent(0.82).cgColor
        layer?.borderColor = SettingsUI.line.cgColor
        layer?.borderWidth = 1
    }

    override func mouseDown(with event: NSEvent) { tapAction() }
}

/// 主题卡：样例 + 圆角底 + 描边（选中强调色 2pt）+ 「生效中」徽标。
final class ThemeCardView: NSView {
    private let choice: AppSettings.ThemeChoice
    private let dark: Bool
    var selected = false
    private let badge: NSTextField

    init(choice: AppSettings.ThemeChoice, index: Int, dark: Bool) {
        self.choice = choice
        self.dark = dark
        badge = NSTextField(labelWithAttributedString: NSAttributedString(string: L10n.str("生效中"), attributes: [
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]))
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 14
        let palette = choice.panelPalette(darkAppearance: dark)
        layer?.backgroundColor = NSColor(hex: palette.background).cgColor
        let sample = ThemeSampleView(tray: choice.trayPalette(darkAppearance: dark), panel: palette, dark: dark)
        sample.translatesAutoresizingMaskIntoConstraints = false
        addSubview(sample)
        NSLayoutConstraint.activate([
            sample.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            sample.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            sample.centerXAnchor.constraint(equalTo: centerXAnchor),
            sample.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        badge.wantsLayer = true
        badge.layer?.backgroundColor = SettingsUI.accent.cgColor
        badge.layer?.cornerRadius = 8
        badge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(badge)
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            badge.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            badge.heightAnchor.constraint(equalToConstant: 18),
        ])
        setAccessibilityElement(true)
        setAccessibilityLabel(L10n.str(choice.displayName))
        setAccessibilityIdentifier("settings.theme.\(choice.rawValue)")
    }

    required init?(coder: NSCoder) { fatalError() }

    func refreshChrome() {
        let palette = choice.panelPalette(darkAppearance: dark)
        let line = NSColor(hex: palette.line).withAlphaComponent(Double(palette.line >> 24) / 255)
        layer?.borderColor = (selected ? SettingsUI.accent : line).cgColor
        layer?.borderWidth = selected ? 2 : 1
        badge.isHidden = !selected
        setAccessibilitySelected(selected)
    }
}

// MARK: - 主题样例（每张主题卡下方）：菜单栏部分用托盘色板 + TrayTint 规则 + 可读性校正（同 TrayItemView）；
// 下拉面板部分用面板色板。SwiftUI ThemeSample 的 draw(_) 单趟对位。

final class ThemeSampleView: NSView {
    private let tray: ThemePalette
    private let panel: ThemePalette
    private let dark: Bool
    private let thresholds: LevelThresholds

    init(tray: ThemePalette, panel: ThemePalette, dark: Bool) {
        self.tray = tray
        self.panel = panel
        self.dark = dark
        self.thresholds = AppSettings.shared.levelThresholds
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(greaterThanOrEqualToConstant: 240).isActive = true
        heightAnchor.constraint(equalToConstant: sampleHeight).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    private let sampleHeight: CGFloat = 100

    // 菜单栏底色（ModuleColor），可读性校正后的文字色
    private var menuBar: UInt32 { ModuleColor.trayBackground(dark: dark, combined: false) }

    private func shown(_ hex: UInt32, minimum: Double = ModuleColor.trayTextMinimum) -> NSColor {
        NSColor(hex: ModuleColor.readable(hex, on: menuBar, minimum: minimum))
    }

    // 系统标签色近似：深色白、浅色黑，85% 不透明，再乘 alpha 合成到菜单栏底
    private func label(_ alpha: Double) -> NSColor {
        shown(ModuleColor.composite(dark ? 0xffffff : 0x000000, alpha: alpha * 0.85, over: menuBar))
    }

    private func reading(_ part: TraySnapshot.TextPart) -> NSColor {
        TrayTint.text(part, block: nil, palette: tray).map { shown($0) } ?? label(1)
    }

    private func graphic(_ level: UsageLevel?, fallback: KeyPath<ThemePalette, UInt32> = \.accent, minimum: Double = 3) -> NSColor {
        shown(TrayTint.graphic(level, block: nil, palette: tray, fallback: fallback), minimum: minimum)
    }

    private func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: size, weight: weight)
    }

    private func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .monospacedDigitSystemFont(ofSize: size, weight: weight)
    }

    private func attr(_ text: String, _ font: NSFont, _ color: NSColor, kern: CGFloat = 0) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .kern: kern])
    }

    /// 读数数值按档着色，单位保持标签色（同 TrayItemView）
    private func readingString(_ reading: MetricReading) -> NSAttributedString {
        let out = NSMutableAttributedString()
        out.append(attr(reading.parts[0].text, mono(11, .bold), self.reading(reading.parts[0])))
        out.append(attr(reading.parts[1].text, mono(10, .bold), label(0.7)))
        return out
    }

    /// 样例曲线：固定形状折线 + 16% 面积填充（同菜单栏迷你曲线画法）
    private func drawCurve(_ rect: NSRect, color: NSColor) {
        let points: [Double] = [0.3, 0.5, 0.35, 0.6, 0.45, 0.8, 0.55, 0.7]
        let step = rect.width / CGFloat(points.count - 1)
        let pts = points.enumerated().map { CGPoint(x: rect.minX + CGFloat($0) * step, y: rect.minY + rect.height * CGFloat($1)) }
        let line = NSBezierPath()
        line.move(to: pts[0])
        pts.dropFirst().forEach { line.line(to: $0) }
        let area = line.copy() as! NSBezierPath
        area.line(to: CGPoint(x: rect.maxX, y: rect.minY))
        area.line(to: CGPoint(x: rect.minX, y: rect.minY))
        area.close()
        color.withAlphaComponent(0.16).setFill()
        area.fill()
        line.lineWidth = 1.2
        line.lineCapStyle = .round
        line.lineJoinStyle = .round
        color.setStroke()
        line.stroke()
    }

    private func tintedSymbol(_ name: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> (NSImage, NSSize) {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
        let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) ?? NSImage()
        let tinted = NSImage(size: base.size)
        tinted.lockFocus()
        base.draw(in: NSRect(origin: .zero, size: base.size))
        color.set()
        NSRect(origin: .zero, size: base.size).fill(using: .sourceAtop)
        tinted.unlockFocus()
        return (tinted, base.size)
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        var y: CGFloat = 0

        // 菜单栏样例：低 / 中 / 高三档读数各配一种图形（曲线 / 柱 / 图标），图形与读数同档同色
        let barHeight: CGFloat = 24
        let barPath = NSBezierPath(roundedRect: NSRect(x: 0, y: y, width: w, height: barHeight), xRadius: 5, yRadius: 5)
        NSColor(hex: menuBar).setFill()
        barPath.fill()

        let low = MetricReading.percent(10, series: [], thresholds: thresholds)
        let medium = MetricReading.percent(thresholds.usageWarning, series: [], thresholds: thresholds)
        let high = MetricReading.percent(100, series: [], thresholds: thresholds)
        let net = MetricReading.netRate(.netBoth, down: 24_000_000, up: 120_000, downSeries: [], upSeries: [], thresholds: thresholds)
        let probe = TraySnapshot.TextPart("18ms", level: thresholds.probe(statusCode: 1, latencyMs: 18))

        var x: CGFloat = 8
        let midY = y + barHeight / 2
        func drawAttr(_ string: NSAttributedString, spacingBefore: CGFloat = 0, spacingAfter: CGFloat = 10) {
            x += spacingBefore
            let size = string.size()
            string.draw(at: NSPoint(x: x, y: midY - size.height / 2))
            x += size.width + spacingAfter
        }

        drawAttr(attr("CPU", font(9, .bold), label(0.62), kern: 0.7))
        drawCurve(NSRect(x: x, y: midY - 7, width: 30, height: 14), color: graphic(low.parts[0].level))
        x += 34
        drawAttr(readingString(low), spacingBefore: 4)
        let barColor = graphic(medium.parts[0].level, fallback: \.foreground, minimum: ModuleColor.trayTextMinimum)
        barColor.setFill()
        NSRect(x: x, y: midY - 1, width: 18, height: 2).fill()
        x += 18
        drawAttr(readingString(medium), spacingBefore: 4)
        let (icon, iconSize) = tintedSymbol("cpu", size: 13, weight: .semibold, color: graphic(high.parts[0].level))
        icon.draw(in: NSRect(x: x, y: midY - iconSize.height / 2, width: iconSize.width, height: iconSize.height))
        x += iconSize.width
        drawAttr(readingString(high), spacingBefore: 4)
        // parts: ↓ / number / unit, spacer, ↑ / number / unit (MetricReading.netRate)
        drawAttr(attr(net.parts[0...2].map(\.text).joined(), mono(11, .bold), reading(net.parts[1])), spacingAfter: 6)
        drawAttr(attr(net.parts[4...6].map(\.text).joined(), mono(11, .bold), reading(net.parts[5])), spacingAfter: 6)
        let probeColor = graphic(probe.level, fallback: \.gray)
        probeColor.setFill()
        NSBezierPath(ovalIn: NSRect(x: x, y: midY - 2.5, width: 5, height: 5)).fill()
        x += 8
        drawAttr(attr(probe.text, mono(11, .bold), reading(probe)), spacingAfter: 0)

        y += barHeight + 6

        // 面板样例：底色、正文、次要文字、曲线
        let panelLine = NSColor(hex: panel.line).withAlphaComponent(Double(panel.line >> 24) / 255)
        let outer = NSRect(x: 0, y: y, width: w, height: 70)
        NSColor(hex: panel.background).setFill()
        NSBezierPath(roundedRect: outer, xRadius: 8, yRadius: 8).fill()
        let block = outer.insetBy(dx: 6, dy: 6)
        let blockPath = NSBezierPath(roundedRect: block, xRadius: 6, yRadius: 6)
        NSColor(hex: panel.block).setFill()
        blockPath.fill()
        blockPath.lineWidth = 0.5
        panelLine.setStroke()
        blockPath.stroke()
        let inner = block.insetBy(dx: 8, dy: 8)
        let text1 = attr(L10n.str("正文 23%"), font(11), NSColor(hex: panel.text))
        text1.draw(at: NSPoint(x: inner.minX, y: inner.maxY - text1.size().height))
        let text2 = attr(L10n.str("次要文字"), font(10), NSColor(hex: panel.secondary))
        text2.draw(at: NSPoint(x: inner.minX, y: inner.minY))
        drawCurve(NSRect(x: inner.minX + 96, y: inner.midY - 11, width: min(80, inner.maxX - inner.minX - 96), height: 22),
                  color: NSColor(hex: panel.accent))
    }
}
