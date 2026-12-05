import Foundation

/// 呈现形式（展示块与下拉条目共用；图标只给展示块、堆积柱只给网络下拉条目）：文字、曲线、柱状图（每个样本一根柱，新的在右）、
/// 面积图（曲线下方填充）、堆积柱（每时间槽一根柱，按网卡堆叠、上下行分半）、进度条、环形（按百分比填充的圆环）、图标。
/// rawValue 是持久化键，已有值不改名。
///
/// 加新 case 的同步清单（r7998ebe 加 .stacked 时漏过 spark 的 switch，make test 编译报错才抓到）：
/// - 本枚举内 needsHistory / needsPercent 成员表与 available() 的显式 case 过滤：编译器不查，漏了新形式静默不出现；
/// - 渲染层 exhaustive switch（`grep -rn "case \\.sparkline" IstatusCore App` 找全）：漏臂 make test 编译即报；
/// - BlockForm.title 等 L10n 名，键要补进全部 10 份 L10n json（见 .claude/rules/l10n-gotchas.md）；
/// - IstatusCore/Tests/IstatusCoreTests/MenuBarFormsTests.swift。
public enum BlockForm: String, Codable, CaseIterable {
    case text, sparkline, column, area, stacked, bar, ring, icon

    /// 需要历史序列才能画的形式。
    public var needsHistory: Bool { [.sparkline, .column, .area, .stacked].contains(self) }
    /// 需要百分比（有上限的读数）才能画的形式。
    public var needsPercent: Bool { [.bar, .ring].contains(self) }

    /// 按能力过滤后的形式，顺序同 allCases；stacked 仅在显式声明时出现（展示块无每网卡数据，不给堆积柱）。
    public static func available(history: Bool, percent: Bool, icon: Bool, stacked: Bool = false) -> [BlockForm] {
        allCases.filter {
            ($0 != .icon || icon) && ($0 != .stacked || stacked)
                && (history || !$0.needsHistory) && (percent || !$0.needsPercent)
        }
    }
}

/// 展示块文字的行数：一行 = 文案与读数并排；两行 = 文案在上、读数在下。
public enum BlockLines: String, Codable, CaseIterable {
    case one, two
}

/// 两行文字之间的横向对齐（较短的一行在文字列内对齐）；一行时不起作用。
public enum BlockAlignment: String, Codable, CaseIterable {
    case leading, center, trailing
}

/// 指标目录：每个指标属于一个模块，并声明支持的形式与默认文案。同一指标可出现在多个展示块里。
public enum Metric: String, Codable, CaseIterable {
    case cpuUsage = "cpu.usage"
    case gpuUsage = "gpu.usage"
    case memUsage = "mem.usage"
    case memPressure = "mem.pressure"
    case diskUsage = "disk.usage"
    case diskIO = "disk.io"
    case netDown = "net.down"
    case netUp = "net.up"
    case netBoth = "net.both"
    case loadOne = "load.1"
    case probeRTT = "probe.rtt"
    case clockTime = "clock.time"

    public var module: AppSettings.Module {
        switch self {
        case .cpuUsage: return .cpu
        case .gpuUsage: return .gpu
        case .memUsage, .memPressure: return .ram
        case .diskUsage, .diskIO: return .disk
        case .netDown, .netUp, .netBoth: return .net
        case .loadOne: return .load
        case .probeRTT: return .probe
        case .clockTime: return .clock
        }
    }

    /// 有历史序列（MetricReadings 给 series）：压力是三档状态、磁盘容量、当前时间不留历史，其余都有。
    public var hasHistory: Bool { ![.memPressure, .diskUsage, .clockTime].contains(self) }
    /// 有百分比（有上限）：用量类与压力档；上下行按两者共同刻度（窗内较大值，MenuBarRender.mirrored）折成占比；
    /// 单向速率、负载、延迟无上限。
    public var hasPercent: Bool { [.cpuUsage, .gpuUsage, .memUsage, .memPressure, .diskUsage, .netBoth].contains(self) }

    /// 当前时间只有文字形式。
    public var forms: [BlockForm] { BlockForm.available(history: hasHistory, percent: hasPercent, icon: self != .clockTime) }

    public var defaultLabel: String {
        switch self {
        case .cpuUsage: return "CPU"
        case .gpuUsage: return "GPU"
        case .memUsage: return "MEM"
        case .memPressure: return L10n.str("压力")
        case .diskUsage: return "SSD"
        case .diskIO: return "IO"
        case .netDown: return "↓"
        case .netUp: return "↑"
        case .netBoth: return "NET"
        case .loadOne: return "LOAD"
        case .probeRTT: return "PING"
        case .clockTime: return "" // 本地时区不加文案；选时区 / 国家后见 ClockSettings.autoLabel
        }
    }

    /// 旧配置把默认文案写实了：等于该指标默认文案（含全部语言的译文）的视为未自定义，迁移成 nil。
    /// clockTime 的默认（空串 / 中文自动文案）在解码迁移里单独处理。
    public func isLegacyDefaultLabel(_ label: String) -> Bool {
        switch self {
        case .cpuUsage: return label == "CPU"
        case .gpuUsage: return label == "GPU"
        case .memUsage: return label == "MEM"
        case .memPressure: return L10n.allTranslations(of: "压力").contains(label)
        case .diskUsage: return label == "SSD"
        case .diskIO: return label == "IO"
        case .netDown: return label == "↓"
        case .netUp: return label == "↑"
        case .netBoth: return label == "NET"
        case .loadOne: return label == "LOAD"
        case .probeRTT: return label == "PING"
        case .clockTime: return false
        }
    }
}

/// 下拉分区目录；allCases 顺序即每个模块内的「首个分区」顺序。
public enum DropdownSection: String, Codable, CaseIterable {
    case cpuOverview = "cpu.overview"
    case cpuCores = "cpu.cores"
    case cpuProcesses = "cpu.procs"
    case gpuOverview = "gpu.overview"
    case memOverview = "mem.overview"
    case memProcesses = "mem.procs"
    case diskSpace = "disk.space"
    case diskIO = "disk.io"
    case netRate = "net.rate"
    case netInterfaces = "net.ifaces"
    case loadAverage = "load.avg"
    case probeList = "probe.list"
    case clockTime = "clock.time"
    case brightness = "display.brightness"
    case keepAwake = "display.keepAwake"

    public var module: AppSettings.Module? {
        switch self {
        case .cpuOverview, .cpuCores, .cpuProcesses: return .cpu
        case .gpuOverview: return .gpu
        case .memOverview, .memProcesses: return .ram
        case .diskSpace, .diskIO: return .disk
        case .netRate, .netInterfaces: return .net
        case .loadAverage: return .load
        case .probeList: return .probe
        case .clockTime: return .clock
        case .brightness, .keepAwake: return nil
        }
    }

    public static func first(of module: AppSettings.Module) -> DropdownSection? {
        allCases.first { $0.module == module }
    }

    /// 下拉分区标题（同设置原型 menu-settings.html）。
    public var title: String {
        switch self {
        case .cpuOverview: return L10n.str("CPU 概览")
        case .cpuCores: return L10n.str("CPU 每核")
        case .cpuProcesses: return L10n.str("CPU 进程排行")
        case .gpuOverview: return "GPU"
        case .memOverview: return L10n.str("内存")
        case .memProcesses: return L10n.str("内存 进程排行")
        case .diskSpace: return L10n.str("磁盘 容量")
        case .diskIO: return L10n.str("磁盘 读写")
        case .netRate: return L10n.str("网络")
        case .netInterfaces: return L10n.str("网络 接口")
        case .loadAverage: return L10n.str("负载")
        case .probeList: return L10n.str("拨测")
        case .clockTime: return L10n.str("时间")
        case .brightness: return L10n.str("屏幕亮度")
        case .keepAwake: return L10n.str("一直常亮")
        }
    }

    /// 「+」添加菜单的分组名（按模块分组，亮度和常亮归「屏幕」组）。
    public var addGroup: String { module?.displayName ?? L10n.str("屏幕") }

    public static var addGroups: [String] {
        allCases.filter(\.isAddable).map(\.addGroup).reduce(into: []) { groups, group in
            if !groups.contains(group) { groups.append(group) }
        }
    }

    /// 可在「+」里添加的种类：进程排行、网络接口还没有数据源，不提供（旧配置里已有的照常解码、显示占位）。
    public var isAddable: Bool {
        ![.cpuProcesses, .memProcesses, .netInterfaces].contains(self)
    }

    /// 带曲线的种类：可单独设曲线时间窗。
    public var hasCurve: Bool {
        [.cpuOverview, .gpuOverview, .netRate, .loadAverage].contains(self)
    }

    /// 可选形式：有历史序列给曲线类，有百分比给进度条 / 环形（网络上下行按共同刻度折成占比）；
    /// 网络速率另有堆积柱（每时间槽按网卡堆叠、上下行分半）；每核、进程、接口、拨测自有布局，不给形式。
    public var forms: [BlockForm] {
        let history = [.cpuOverview, .gpuOverview, .memOverview, .diskIO, .netRate, .loadAverage].contains(self)
        let percent = [.cpuOverview, .gpuOverview, .memOverview, .diskSpace, .netRate].contains(self)
        return history || percent
            ? BlockForm.available(history: history, percent: percent, icon: false, stacked: self == .netRate) : []
    }

    /// 默认形式 = 加形式选择之前的样子：带曲线的是面积图，有百分比的是进度条，其余文字。
    public var defaultForm: BlockForm {
        hasCurve ? .area : forms.contains(.bar) ? .bar : .text
    }

    /// 不支持的形式（旧配置、手写 JSON、编辑越界）回落默认形式。
    func validForm(_ form: BlockForm?) -> BlockForm {
        form.flatMap { forms.contains($0) ? $0 : nil } ?? defaultForm
    }
}

/// CPU 每核条目的显示方式。
public enum CoreStyle: String, Codable, CaseIterable {
    case bars, numbers
}

/// 下拉条目：菜单栏项下拉里的一个内容区，带自己的 id 与参数；同一种类可出现多次。
public struct DropdownEntry: Codable, Identifiable, Equatable {
    public var id: UUID
    public var section: DropdownSection
    /// nil 跟随类型默认布局；1 占一列，2 占两列。
    public var columns: Int?
    /// 曲线时间窗（秒）；nil = 跟随全局 popover.curveWindow。只对带曲线的种类生效。
    public var curveWindow: Int?
    /// 磁盘容量的卷（挂载路径）；nil = 根卷。
    public var volume: String?
    /// 网络速率的接口名；nil = 全部接口合计。
    public var interface: String?
    public var coreStyle: CoreStyle
    /// 拨测条目自带的目标，与拨测展示块独立。
    public var probeTargets: [ProbeTarget]
    /// 呈现形式，限 section.forms；种类没有可选形式时为 section.defaultForm（不起作用）。
    public var form: BlockForm
    /// 仅屏幕亮度条目：是否显示「一直常亮」附属开关；nil = 显示（旧配置缺键照常显示）。
    public var showKeepAwake: Bool?
    /// 仅当前时间条目：时间设置与文案（空 = 不显示文案）。
    public var clock: ClockSettings?
    /// 文案；nil = 跟随默认（时间条目为旗帜 + 国名 / 城市名，随语言实时变化），空串 = 不显示，非空 = 用户自定义。
    public var label: String?

    /// 新条目：参数取默认；拨测条目的目标由调用方注入（默认目标见 Probe 包 ProbeTarget.defaultTarget()）。
    public init(id: UUID = UUID(), section: DropdownSection, probeTargets: [ProbeTarget]? = nil) {
        self.id = id
        self.section = section
        form = section.defaultForm
        curveWindow = nil
        volume = nil
        interface = nil
        coreStyle = .bars
        self.probeTargets = probeTargets ?? []
        clock = section == .clockTime ? ClockSettings() : nil
        label = nil
    }

    /// 参数字段缺省时取默认值，不让整份配置解码失败回落默认配置。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        section = try c.decode(DropdownSection.self, forKey: .section)
        let columns = try? c.decodeIfPresent(Int.self, forKey: .columns)
        self.columns = columns == 1 || columns == 2 ? columns : nil
        curveWindow = try c.decodeIfPresent(Int.self, forKey: .curveWindow)
        volume = try c.decodeIfPresent(String.self, forKey: .volume)
        interface = try c.decodeIfPresent(String.self, forKey: .interface)
        coreStyle = try c.decodeIfPresent(CoreStyle.self, forKey: .coreStyle) ?? .bars
        probeTargets = try c.decodeIfPresent([ProbeTarget].self, forKey: .probeTargets) ?? []
        // 缺键（旧配置）、未知形式名、种类不支持的形式都回落默认形式
        form = section.validForm(try? c.decodeIfPresent(BlockForm.self, forKey: .form))
        clock = try c.decodeIfPresent(ClockSettings.self, forKey: .clock) ?? (section == .clockTime ? ClockSettings() : nil)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        // 旧配置把默认文案写实了：等于中文自动文案的视为未自定义（nil），切语言后跟随新语言
        if let l = label, let clock, l == clock.zhAutoLabel { label = nil }
        showKeepAwake = try? c.decodeIfPresent(Bool.self, forKey: .showKeepAwake)
    }
}

/// 展示块：菜单栏项里的一个指标显示单元。
public struct DisplayBlock: Codable, Identifiable, Equatable {
    public var id: UUID
    public var metric: Metric
    public var form: BlockForm
    /// nil = 跟随主题 / 用量配色（同 AppSettings.colorHex 约定）
    public var colorHex: UInt32?
    /// 文案；nil = 跟随指标默认（随语言实时变化），空串 = 不显示，非空 = 用户自定义。
    public var label: String?
    /// 0 = 自动宽度
    public var width: Int
    public var fontSize: Int
    /// 仅拨测块：自带目标（地址、协议、间隔、超时）
    public var probe: ProbeTarget?
    public var lines: BlockLines
    public var alignment: BlockAlignment
    /// 仅当前时间块：显示部分、小时制、时区、国家
    public var clock: ClockSettings?

    public init(id: UUID = UUID(), metric: Metric) {
        self.id = id
        self.metric = metric
        form = .text
        colorHex = nil
        label = nil
        width = 0
        fontSize = 11
        probe = nil // 拨测目标由调用方注入（默认目标见 Probe 包 ProbeTarget.defaultTarget()）
        lines = .two
        alignment = .leading
        clock = metric == .clockTime ? ClockSettings() : nil
    }

    /// 行数、对齐是后加字段：旧配置缺这两个键时取两行、左对齐，不让整份配置解码失败回落默认配置。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        metric = try c.decode(Metric.self, forKey: .metric)
        // 未知形式名或指标已不支持的形式（如磁盘容量曲线）回落文字，不让整份配置解码失败
        let forms = metric.forms
        form = (try? c.decodeIfPresent(BlockForm.self, forKey: .form)).flatMap { forms.contains($0) ? $0 : nil } ?? .text
        colorHex = try c.decodeIfPresent(UInt32.self, forKey: .colorHex)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        width = try c.decode(Int.self, forKey: .width)
        fontSize = try c.decode(Int.self, forKey: .fontSize)
        probe = try c.decodeIfPresent(ProbeTarget.self, forKey: .probe)
        lines = try c.decodeIfPresent(BlockLines.self, forKey: .lines) ?? .two
        alignment = try c.decodeIfPresent(BlockAlignment.self, forKey: .alignment) ?? .leading
        clock = try c.decodeIfPresent(ClockSettings.self, forKey: .clock) ?? (metric == .clockTime ? ClockSettings() : nil)
        // 旧配置把默认文案写实了：等于该指标默认文案（含各语言译文）/ 中文自动文案的视为未自定义（nil），切语言后跟随新语言
        if let l = label {
            if metric == .clockTime {
                if l.isEmpty || l == (clock?.zhAutoLabel ?? "") { label = nil }
            } else if metric.isLegacyDefaultLabel(l) { label = nil }
        }
    }
}

/// 菜单栏项：一组有序展示块 + 自己的下拉（用户管理的条目列表，按显示顺序，与展示块无联动）。
public struct MenuBarItem: Codable, Identifiable, Equatable {
    public var id: UUID
    public var blocks: [DisplayBlock]
    public var dropdown: [DropdownEntry]

    /// 新项的下拉：只有一个条目，对应首个指标所属模块的首个种类；之后加块、换指标都不再改下拉。
    public init(id: UUID = UUID(), metrics: [Metric]) {
        self.id = id
        blocks = metrics.map { DisplayBlock(metric: $0) }
        dropdown = metrics.first.flatMap { DropdownSection.first(of: $0.module) }.map { [DropdownEntry(section: $0)] } ?? []
    }

    /// 旧配置的 dropdown 是分区名数组：按原顺序转成默认参数的条目；旧拨测分区列的是本项拨测块的目标，迁移时照搬。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        blocks = try c.decode([DisplayBlock].self, forKey: .blocks)
        if let legacy = try? c.decode([DropdownSection].self, forKey: .dropdown) {
            let blockTargets = blocks.compactMap(\.probe)
            dropdown = legacy.map { DropdownEntry(section: $0, probeTargets: $0 == .probeList ? blockTargets : nil) }
        } else {
            dropdown = try c.decode([DropdownEntry].self, forKey: .dropdown)
        }
    }

    /// 本项需要拨测的目标 = 拨测展示块自带的目标 + 拨测下拉条目的目标，按块、条目顺序（去重由 ProbeStore 按地址做）。
    public var probeTargets: [ProbeTarget] {
        blocks.compactMap(\.probe) + dropdown.flatMap(\.probeTargets)
    }
}

/// 菜单栏配置全集：有序菜单栏项；零项合法。
public struct MenuBarConfig: Codable, Equatable {
    public var items: [MenuBarItem]
    public var blockGap: CGFloat {
        didSet { blockGap = Self.validGap(blockGap) }
    }

    private static func validGap(_ value: CGFloat) -> CGFloat {
        min(max(value.isFinite ? value : 3, 0), 20)
    }

    public init(items: [MenuBarItem], blockGap: CGFloat = 3) {
        self.items = items
        self.blockGap = Self.validGap(blockGap)
    }

    /// 旧配置缺少间距时取默认值，保留已有菜单栏项。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decode([MenuBarItem].self, forKey: .items)
        blockGap = Self.validGap(try c.decodeIfPresent(CGFloat.self, forKey: .blockGap) ?? 3)
    }

    /// 解码失败每读一次都回退 makeDefault：默认项 id 必须稳定，随机 id 会让状态项按 autosave 名每轮增删打转（r209 主线程 100% 卡死）。
    private static let defaultItemID = UUID()

    /// 全新安装与升级（不迁移旧设置）：一个含 CPU、内存、网络的菜单栏项。
    public static func makeDefault() -> MenuBarConfig {
        var item = MenuBarItem(id: defaultItemID, metrics: [.cpuUsage, .memUsage, .netBoth])
        item.dropdown = [.cpuOverview, .memOverview, .netRate].map { DropdownEntry(section: $0) }
        return MenuBarConfig(items: [item])
    }

    /// 需要采样的模块 = 任一展示块或下拉条目用到的模块，按 Module.allCases 顺序。
    public var sampledModules: [AppSettings.Module] {
        let used = Set(items.flatMap { $0.blocks.map(\.metric.module) + $0.dropdown.compactMap(\.section.module) })
        return AppSettings.Module.allCases.filter(used.contains)
    }

    /// 需要拨测的目标 = 全部拨测展示块与拨测下拉条目的目标，按项顺序（去重由 ProbeStore 做）。
    public var probeTargets: [ProbeTarget] {
        items.flatMap(\.probeTargets)
    }

    /// 末尾追加一个只含该指标的菜单栏项，返回其 id。
    /// probe：拨测默认目标，同时注入该指标的拨测展示块与拨测下拉条目；非拨测指标忽略。
    @discardableResult
    public mutating func addItem(metric: Metric, probe: ProbeTarget? = nil) -> UUID {
        var item = MenuBarItem(metrics: [metric])
        if let probe {
            for i in item.blocks.indices where item.blocks[i].metric.module == .probe { item.blocks[i].probe = probe }
            for j in item.dropdown.indices where item.dropdown[j].section == .probeList { item.dropdown[j].probeTargets = [probe] }
        }
        items.append(item)
        return item.id
    }

    public mutating func removeItem(id: UUID) {
        items.removeAll { $0.id == id }
    }

    public mutating func moveItem(from: Int, to: Int) {
        items.insert(items.remove(at: from), at: to)
    }

    /// 末尾追加展示块，返回其 id；下拉不随之改动。
    /// probe：拨测块的目标；非拨测指标忽略。
    @discardableResult
    public mutating func addBlock(metric: Metric, to itemID: UUID, probe: ProbeTarget? = nil) -> UUID? {
        guard let i = items.firstIndex(where: { $0.id == itemID }) else { return nil }
        var block = DisplayBlock(metric: metric)
        if let probe, metric.module == .probe { block.probe = probe }
        items[i].blocks.append(block)
        return block.id
    }

    /// 移除展示块；移除的是最后一块时连同菜单栏项一起移除。下拉不随之改动。
    public mutating func removeBlock(id: UUID, from itemID: UUID) {
        guard let i = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[i].blocks.removeAll { $0.id == id }
        if items[i].blocks.isEmpty { items.remove(at: i) }
    }

    public mutating func moveBlock(in itemID: UUID, from: Int, to: Int) {
        guard let i = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[i].blocks.insert(items[i].blocks.remove(at: from), at: to)
    }

    /// 编辑一个展示块，改完按 DisplayBlock.normalized 规整；下拉不随之改动。
    public mutating func updateBlock(id: UUID, in itemID: UUID, _ edit: (inout DisplayBlock) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == itemID }),
              let j = items[i].blocks.firstIndex(where: { $0.id == id }) else { return }
        let old = items[i].blocks[j]
        var block = old
        edit(&block)
        items[i].blocks[j] = block.normalized(from: old)
    }

    /// 下拉末尾追加一个该种类的条目（同种类可多个），返回其 id。
    /// probeTargets：拨测条目的目标，nil 为空。
    @discardableResult
    public mutating func addEntry(_ section: DropdownSection, to itemID: UUID, probeTargets: [ProbeTarget]? = nil) -> UUID? {
        guard let i = items.firstIndex(where: { $0.id == itemID }) else { return nil }
        let entry = DropdownEntry(section: section, probeTargets: probeTargets)
        items[i].dropdown.append(entry)
        return entry.id
    }

    public mutating func removeEntry(id: UUID, from itemID: UUID) {
        guard let i = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[i].dropdown.removeAll { $0.id == id }
    }

    public mutating func moveEntry(in itemID: UUID, from: Int, to: Int) {
        guard let i = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[i].dropdown.insert(items[i].dropdown.remove(at: from), at: to)
    }

    /// 编辑一个下拉条目的参数（id、种类不变；形式限种类支持的形式，否则回落默认形式）。
    public mutating func updateEntry(id: UUID, in itemID: UUID, _ edit: (inout DropdownEntry) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == itemID }),
              let j = items[i].dropdown.firstIndex(where: { $0.id == id }) else { return }
        var entry = items[i].dropdown[j]
        edit(&entry)
        entry.id = id
        entry.section = items[i].dropdown[j].section
        entry.form = entry.section.validForm(entry.form)
        items[i].dropdown[j] = entry
    }
}

/// 拖动排序的实时预览（设置页菜单栏项 / 展示块 / 下拉条目共用）：拖动元素悬停到哪个元素上就占到它的位置，
/// 其余元素保持相对次序；松手按 move 提交（moveItem / moveBlock / moveEntry），取消则丢弃预览、原序不变。
public struct ReorderPreview<Element: Equatable>: Equatable {
    public let original: [Element]
    public let dragged: Element
    public private(set) var order: [Element]
    /// 上一次悬停的元素：宽窄不一时让位后光标可能仍落在同一元素上，再次悬停它不算新目标，否则会来回换位
    private var lastTarget: Element?

    public init(original: [Element], dragged: Element) {
        self.original = original
        self.dragged = dragged
        order = original
    }

    /// 光标移到另一个元素上才换位；在同一元素上反复悬停（拖动中持续回调）不动
    public mutating func hover(over target: Element) {
        guard target != lastTarget else { return }
        lastTarget = target
        guard let from = order.firstIndex(of: dragged), let to = order.firstIndex(of: target), from != to else { return }
        order.insert(order.remove(at: from), at: to)
    }

    /// 松手提交用的一次移动（原序下标 → 预览序下标）；没挪动为 nil。
    public var move: (from: Int, to: Int)? {
        guard let from = original.firstIndex(of: dragged), let to = order.firstIndex(of: dragged), from != to else { return nil }
        return (from, to)
    }
}

/// 拖拽取消判定（SwiftUI 不回调拖动取消：拖到别处松手、Esc）：拖动期间轮询「鼠标是否仍按下」，
/// 松手后 `graceInterval` 内仍无 drop 则回原序；其间又开始的新拖动（序号不同）不受影响。
/// 轮询节奏与 Timer 创建留在 View，时间与按下状态由调用方注入。
public struct ReorderCancel: Equatable {
    /// 松手后宽限（秒）：期间 performDrop 会先到，超过仍无 drop 才算取消。
    public static let graceInterval: TimeInterval = 0.3

    /// 已松手待取消的拖动序号；nil = 无待取消。
    public private(set) var armedDrag: Int?
    public private(set) var armedAt: Date?

    public init() {}

    /// 轮询 tick：仍按下继续等；松手即记录本次拖动序号待到期取消。
    public mutating func poll(pressed: Bool, drag: Int, at now: Date) {
        guard !pressed else { return }
        armedDrag = drag
        armedAt = now
    }

    /// 到期判定：只取消记录的那次拖动（进行中的序号一致且已满宽限）。
    public func shouldCancel(activeDrag: Int, at now: Date) -> Bool {
        guard armedDrag == activeDrag, let armedAt else { return false }
        return now.timeIntervalSince(armedAt) >= Self.graceInterval
    }

    /// 提交或取消后复位。
    public mutating func disarm() {
        armedDrag = nil
        armedAt = nil
    }
}

extension DisplayBlock {
    /// 字号范围：两行（文案 fontSize−2 + 读数 fontSize + 1px 间距）须放进 24px 菜单栏，上限 12；一行上限 14。
    public static func fontSizeRange(_ lines: BlockLines) -> ClosedRange<Int> {
        lines == .one ? 8...14 : 8...12
    }
    /// 固定宽度范围（0 = 自动）；非 0 时不小于 24，避免过窄只剩省略号。
    public static let widthRange = 0...160
    public static let minFixedWidth = 24

    /// 规整编辑结果：形式限于指标支持的形式（否则用文字），字号（按行数）、宽度夹到范围；
    /// 换到非拨测指标时清掉拨测目标（拨测目标由编辑注入，不在此补默认）。nil 文案跟随指标默认，换指标、改时区 / 国家都自动跟着变。
    public func normalized(from old: DisplayBlock) -> DisplayBlock {
        var block = self
        if !metric.forms.contains(form) { block.form = .text }
        let range = Self.fontSizeRange(lines)
        block.fontSize = min(max(fontSize, range.lowerBound), range.upperBound)
        block.width = width <= 0 ? 0 : min(max(width, Self.minFixedWidth), Self.widthRange.upperBound)
        if metric != old.metric {
            if metric.module != .probe { block.probe = nil }
            block.clock = metric == .clockTime ? block.clock ?? ClockSettings() : nil
        }
        return block
    }
}

extension AppSettings {
    /// UserDefaults 键（JSON Data）；观察方可 KVO / UserDefaults.didChangeNotification 监听此键。
    public static let menuBarConfigKey = "menubar.config"

    /// 键缺失或无法解码时用默认配置（旧 single / combined 键不参与）。
    public var menuBarConfig: MenuBarConfig {
        get {
            guard let data = defaults.data(forKey: Self.menuBarConfigKey),
                  let config = try? JSONDecoder().decode(MenuBarConfig.self, from: data) else { return .makeDefault() }
            return config
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.menuBarConfigKey) }
    }
}
