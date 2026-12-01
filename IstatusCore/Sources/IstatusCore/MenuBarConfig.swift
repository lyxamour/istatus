import Foundation

/// 展示块的呈现形式。
public enum BlockForm: String, Codable, CaseIterable {
    case text, sparkline, bar, icon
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

    public var module: AppSettings.Module {
        switch self {
        case .cpuUsage: return .cpu
        case .gpuUsage: return .gpu
        case .memUsage, .memPressure: return .ram
        case .diskUsage, .diskIO: return .disk
        case .netDown, .netUp, .netBoth: return .net
        case .loadOne: return .load
        case .probeRTT: return .probe
        }
    }

    /// 百分比类指标有上限，支持柱；速率、负载、延迟无上限，不支持柱；压力是三档状态，不画曲线。
    public var forms: [BlockForm] {
        switch self {
        case .cpuUsage, .gpuUsage, .memUsage, .diskUsage: return [.text, .sparkline, .bar, .icon]
        case .memPressure: return [.text, .bar, .icon]
        case .diskIO, .netDown, .netUp, .netBoth, .loadOne, .probeRTT: return [.text, .sparkline, .icon]
        }
    }

    public var defaultLabel: String {
        switch self {
        case .cpuUsage: return "CPU"
        case .gpuUsage: return "GPU"
        case .memUsage: return "MEM"
        case .memPressure: return "压力"
        case .diskUsage: return "SSD"
        case .diskIO: return "IO"
        case .netDown: return "↓"
        case .netUp: return "↑"
        case .netBoth: return "NET"
        case .loadOne: return "LOAD"
        case .probeRTT: return "PING"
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

    public var module: AppSettings.Module {
        switch self {
        case .cpuOverview, .cpuCores, .cpuProcesses: return .cpu
        case .gpuOverview: return .gpu
        case .memOverview, .memProcesses: return .ram
        case .diskSpace, .diskIO: return .disk
        case .netRate, .netInterfaces: return .net
        case .loadAverage: return .load
        case .probeList: return .probe
        }
    }

    public static func first(of module: AppSettings.Module) -> DropdownSection? {
        allCases.first { $0.module == module }
    }

    /// 下拉分区标题（同设置原型 menu-settings.html）。
    public var title: String {
        switch self {
        case .cpuOverview: return "CPU 概览"
        case .cpuCores: return "CPU 每核"
        case .cpuProcesses: return "CPU 进程排行"
        case .gpuOverview: return "GPU"
        case .memOverview: return "内存"
        case .memProcesses: return "内存 进程排行"
        case .diskSpace: return "磁盘 容量"
        case .diskIO: return "磁盘 读写"
        case .netRate: return "网络"
        case .netInterfaces: return "网络 接口"
        case .loadAverage: return "负载"
        case .probeList: return "拨测"
        }
    }
}

/// 展示块：菜单栏项里的一个指标显示单元。
public struct DisplayBlock: Codable, Identifiable, Equatable {
    public var id: UUID
    public var metric: Metric
    public var form: BlockForm
    /// nil = 跟随主题 / 用量配色（同 AppSettings.colorHex 约定）
    public var colorHex: UInt32?
    public var label: String
    /// 0 = 自动宽度
    public var width: Int
    public var fontSize: Int
    /// 仅拨测块：自带目标（地址、协议、间隔、超时）
    public var probe: ProbeTarget?

    public init(id: UUID = UUID(), metric: Metric) {
        self.id = id
        self.metric = metric
        form = .text
        colorHex = nil
        label = metric.defaultLabel
        width = 0
        fontSize = 11
        probe = metric.module == .probe ? ProbeTarget(host: ProbeTarget.defaultTargets[0].host) : nil
    }
}

/// 菜单栏项：一组有序展示块 + 自己的下拉（启用的分区，按显示顺序）。
public struct MenuBarItem: Codable, Identifiable, Equatable {
    public var id: UUID
    public var blocks: [DisplayBlock]
    public var dropdown: [DropdownSection]

    /// 新项的下拉：每个用到的模块开它的首个分区，按目录顺序。
    public init(id: UUID = UUID(), metrics: [Metric]) {
        self.id = id
        blocks = metrics.map { DisplayBlock(metric: $0) }
        let used = Set(metrics.map(\.module))
        dropdown = DropdownSection.allCases.filter { used.contains($0.module) && $0 == .first(of: $0.module) }
    }

    /// 下拉「拨测」分区列出的目标 = 本项拨测展示块自带的目标，按块顺序。
    public var probeTargets: [ProbeTarget] {
        blocks.compactMap(\.probe)
    }
}

/// 菜单栏配置全集：有序菜单栏项；零项合法。
public struct MenuBarConfig: Codable, Equatable {
    public var items: [MenuBarItem]

    public init(items: [MenuBarItem]) {
        self.items = items
    }

    /// 全新安装与升级（不迁移旧设置）：一个含 CPU、内存、网络的菜单栏项。
    public static func makeDefault() -> MenuBarConfig {
        MenuBarConfig(items: [MenuBarItem(metrics: [.cpuUsage, .memUsage, .netBoth])])
    }

    /// 需要采样的模块 = 任一展示块用到的模块，按 Module.allCases 顺序。
    public var sampledModules: [AppSettings.Module] {
        let used = Set(items.flatMap { $0.blocks.map(\.metric.module) })
        return AppSettings.Module.allCases.filter(used.contains)
    }

    /// 需要拨测的目标 = 全部拨测展示块自带的目标，按项、块顺序（去重由 ProbeStore 做）。
    public var probeTargets: [ProbeTarget] {
        items.flatMap(\.probeTargets)
    }

    /// 末尾追加一个只含该指标的菜单栏项，返回其 id。
    @discardableResult
    public mutating func addItem(metric: Metric) -> UUID {
        let item = MenuBarItem(metrics: [metric])
        items.append(item)
        return item.id
    }

    public mutating func removeItem(id: UUID) {
        items.removeAll { $0.id == id }
    }

    public mutating func moveItem(from: Int, to: Int) {
        items.insert(items.remove(at: from), at: to)
    }

    /// 末尾追加展示块，返回其 id；该模块在此项下拉里还没有启用的分区时，追加该模块的首个分区。
    /// probe：拨测块的目标，nil 用默认目标；非拨测指标忽略。
    @discardableResult
    public mutating func addBlock(metric: Metric, to itemID: UUID, probe: ProbeTarget? = nil) -> UUID? {
        guard let i = items.firstIndex(where: { $0.id == itemID }) else { return nil }
        var block = DisplayBlock(metric: metric)
        if let probe, block.probe != nil { block.probe = probe }
        items[i].blocks.append(block)
        if !items[i].dropdown.contains(where: { $0.module == metric.module }), let first = DropdownSection.first(of: metric.module) {
            items[i].dropdown.append(first)
        }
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
