import Foundation

/// 当前时间的小时制：跟随系统 / 24 小时 / 12 小时。
public enum HourCycle: String, Codable, CaseIterable {
    case system, h24, h12
}

/// 当前时间（展示块 / 下拉条目）的设置：显示哪些部分、小时制、时区与可选国家。
public struct ClockSettings: Codable, Equatable {
    public var showTime = true
    public var showSeconds = true
    public var showDate = true
    public var showWeekday = true
    public var hourCycle = HourCycle.system
    /// 时区标识（TimeZone.knownTimeZoneIdentifiers）；nil = 本地时区。
    public var timeZone: String?
    /// 国家 / 地区代码（ISO 3166-1，如 JP）；nil = 不选国家。
    public var country: String?

    public init() {}

    /// 后加字段缺键时取默认值，不让整份配置解码失败回落默认配置。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showTime = try c.decodeIfPresent(Bool.self, forKey: .showTime) ?? true
        showSeconds = try c.decodeIfPresent(Bool.self, forKey: .showSeconds) ?? true
        showDate = try c.decodeIfPresent(Bool.self, forKey: .showDate) ?? true
        showWeekday = try c.decodeIfPresent(Bool.self, forKey: .showWeekday) ?? true
        hourCycle = (try? c.decodeIfPresent(HourCycle.self, forKey: .hourCycle)) ?? .system
        timeZone = try c.decodeIfPresent(String.self, forKey: .timeZone)
        country = try c.decodeIfPresent(String.self, forKey: .country)
    }

    public var zone: TimeZone { timeZone.flatMap(TimeZone.init(identifier:)) ?? .current }

    /// 系统设置是否为 24 小时制（模板 j 展开后不含上午 / 下午标记 a）。
    public static var systemUses24Hour: Bool {
        !(DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .autoupdatingCurrent) ?? "H").contains("a")
    }

    /// 显示文字：日期 MM/dd、星期、时间（时:分[:秒]，12 小时制带上午 / 下午），按此顺序空格分隔；全不选时显示时:分。
    public func text(at date: Date, systemUses24Hour: Bool = ClockSettings.systemUses24Hour) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: L10n.language.localeIdentifier)
        formatter.timeZone = zone
        let h24 = hourCycle == .h24 || (hourCycle == .system && systemUses24Hour)
        let clock = (h24 ? "HH:mm" : "ah:mm") + (showSeconds ? ":ss" : "")
        let parts = [showDate ? "MM/dd" : nil, showWeekday ? "EEE" : nil, showTime || showSeconds ? clock : nil].compactMap { $0 }
        formatter.dateFormat = parts.isEmpty ? clock : parts.joined(separator: " ")
        return formatter.string(from: date)
    }

    public func reading(at date: Date) -> MetricReading {
        MetricReading(parts: [TraySnapshot.TextPart(text(at: date))])
    }

    /// 自动文案：选了国家 = 旗帜 + 国名；否则所选时区的城市名；本地时区为空。随当前语言实时变化。
    public func autoLabel(locale override: Locale? = nil) -> String {
        if let country { return ClockSettings.countryLabel(country, locale: override) }
        guard let timeZone else { return "" }
        return ClockSettings.cityName(timeZone, locale: override)
    }

    /// 简体中文下的自动文案：旧配置把自动文案写实了，迁移时按它识别「没改过」的文案。
    public var zhAutoLabel: String { autoLabel(locale: Locale(identifier: "zh_Hans")) }

    /// 时钟文案规则单源（展示块与下拉条目共用）：显式文案优先；nil = 跟随默认（autoLabel，本地时区为空），空串 = 不显示。
    public static func displayLabel(_ label: String?, clock: ClockSettings?) -> String {
        label ?? (clock?.autoLabel() ?? "")
    }

    // MARK: 目录

    public static func flag(_ country: String) -> String {
        String(String.UnicodeScalarView(country.uppercased().unicodeScalars.compactMap {
            ("A"..."Z").contains($0) ? Unicode.Scalar(0x1F1E6 + $0.value - 65) : nil
        }))
    }

    public static func countryName(_ country: String, locale override: Locale? = nil) -> String {
        (override ?? Locale(identifier: L10n.language.localeIdentifier)).localizedString(forRegionCode: country) ?? country
    }

    public static func countryLabel(_ country: String, locale override: Locale? = nil) -> String {
        "\(flag(country)) \(countryName(country, locale: override))"
    }

    /// 时区的城市名（ICU 代表城市 VVV）；Etc/UTC 等没有城市的时区用标识末段。
    /// 「未知地点」是 ICU zh locale 对无城市时区的输出（comparison token，非展示文本）。
    public static func cityName(_ identifier: String, locale override: Locale? = nil) -> String {
        let fallback = (identifier.split(separator: "/").last.map(String.init) ?? identifier).replacingOccurrences(of: "_", with: " ")
        guard let zone = TimeZone(identifier: identifier) else { return fallback }
        let formatter = DateFormatter()
        formatter.locale = override ?? Locale(identifier: L10n.language.localeIdentifier)
        formatter.timeZone = zone
        formatter.dateFormat = "VVV"
        let city = formatter.string(from: Date())
        return city.isEmpty || city == "未知地点" ? fallback : city
    }

    /// 国家 → 时区（zone.tab 顺序，首个为该国主时区）。
    /// shortcut: 读系统 /usr/share/zoneinfo/zone.tab，文件缺失时国家列表为空；要脱离系统文件可改为内嵌表。
    public static let countryZones: [String: [String]] = parseZoneTab((try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8)) ?? "")

    static func parseZoneTab(_ text: String) -> [String: [String]] {
        var map: [String: [String]] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let fields = line.split(separator: "\t")
            if fields.count >= 3 { map[String(fields[0]), default: []].append(String(fields[2])) }
        }
        return map
    }

    /// 预置国家列表：zone.tab 中出现的全部国家 / 地区，按当前语言的国名排序。
    public static let countries: [String] = countryZones.keys.sorted {
        countryName($0).compare(countryName($1), locale: Locale(identifier: L10n.language.localeIdentifier)) == .orderedAscending
    }

    /// 可选时区：选了国家时只列该国时区，否则列系统全部时区。
    public static func zones(country: String?) -> [String] {
        country.flatMap { countryZones[$0] } ?? TimeZone.knownTimeZoneIdentifiers
    }

    /// 搜索：关键字为空全部保留；否则不区分大小写匹配标识、城市名（时区）或代码、国名（国家）。
    public static func matches(zone identifier: String, query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || identifier.replacingOccurrences(of: "_", with: " ").localizedCaseInsensitiveContains(q)
            || cityName(identifier).localizedCaseInsensitiveContains(q)
    }

    public static func matches(country code: String, query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || code.localizedCaseInsensitiveContains(q) || countryName(code).localizedCaseInsensitiveContains(q)
    }

    /// 选国家：时区不属于该国时换成该国主时区；取消国家保留当前时区。
    public mutating func select(country code: String?) {
        country = code
        guard let code, let zones = ClockSettings.countryZones[code], !zones.isEmpty else { return }
        if !zones.contains(timeZone ?? TimeZone.current.identifier) { timeZone = zones[0] }
    }
}
