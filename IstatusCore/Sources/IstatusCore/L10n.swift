import Foundation

/// 界面语言。`system` 仅作设置项取值，解析发生在 `AppLanguage.effective`；
/// 表以简体中文原文为 key（查不到即原文兜底），各语言译文放 Bundle 资源 `L10n/<code>.json`。
public enum AppLanguage: String, CaseIterable, Codable, Sendable {
    case system
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case en = "en"
    case ja = "ja"
    case fr = "fr"
    case ko = "ko"
    case es = "es"
    case pt = "pt"
    case ar = "ar"
    case ru = "ru"

    /// 设置值为 system 时按系统首选语言解析（首次启动读系统语言）；找不到匹配回退英文。
    public var effective: AppLanguage {
        guard self == .system else { return self }
        for raw in Locale.preferredLanguages {
            let tag = raw.replacingOccurrences(of: "_", with: "-")
            if tag.hasPrefix("zh") {
                return tag.contains("Hant") || tag.contains("HK") || tag.contains("MO") || tag.contains("TW") ? .zhHant : .zhHans
            }
            switch tag.prefix(2) {
            case "en": return .en
            case "ja": return .ja
            case "fr": return .fr
            case "ko": return .ko
            case "es": return .es
            case "pt": return .pt
            case "ar": return .ar
            case "ru": return .ru
            default: continue
            }
        }
        return .en
    }

    /// 语言选择器里的本地化名称：每项用该语言自己的文字书写。
    public var nativeName: String {
        switch self {
        case .system: return L10n.str("跟随系统")
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .en: return "English"
        case .ja: return "日本語"
        case .fr: return "Français"
        case .ko: return "한국어"
        case .es: return "Español"
        case .pt: return "Português"
        case .ar: return "العربية"
        case .ru: return "Русский"
        }
    }

    /// ICU locale 标识（ClockSettings 的 DateFormatter / 国名城市名用）。
    public var localeIdentifier: String {
        switch self {
        case .system: return "en_US"  // effective 已解析，system 不会走到这里
        case .zhHans: return "zh_Hans"
        case .zhHant: return "zh_Hant"
        case .en: return "en_US"
        case .ja: return "ja_JP"
        case .fr: return "fr_FR"
        case .ko: return "ko_KR"
        case .es: return "es_ES"
        case .pt: return "pt_BR"
        case .ar: return "ar_SA"
        case .ru: return "ru_RU"
        }
    }
}

/// 集中式本地化查表。key 是简体中文原文（含 %@ / %1$@ 占位符），译文缺失时原样返回 key，
/// 所以 zh-Hans 不需要表文件，CI 英文 locale 下测试输出仍与旧字符串一致。
public enum L10n {
    private static let lock = NSLock()
    private static var _language: AppLanguage = AppLanguage.system.effective
    private static var _table: [String: String] = [:]
    private static var _translations: [String: Set<String>] = [:]

    /// 当前生效语言（已解析 system；App 启动与语言设置变化时经 sync 更新）。
    public static var language: AppLanguage {
        lock.lock(); defer { lock.unlock() }
        return _language
    }

    /// 读取单条文案；查表语言 → 简体中文原文兜底。
    public static func str(_ key: String) -> String {
        lock.lock(); defer { lock.unlock() }
        return _table[key] ?? key
    }

    /// 读取并格式化（占位符 %@ / %1$@ / %lld 等）。
    public static func str(_ key: String, _ args: CVarArg...) -> String {
        String(format: str(key), arguments: args)
    }

    /// 按设置生效语言加载表；语言未变时不动表、不发通知。语言变化时 post `.istatusLanguageChanged`。
    @discardableResult
    public static func sync(_ language: AppLanguage) -> Bool {
        let effective = language.effective
        lock.lock()
        if effective == _language { lock.unlock(); return false }
        _language = effective
        _table = Self.load(tableFor: effective)
        lock.unlock()
        NotificationCenter.default.post(name: .istatusLanguageChanged, object: nil)
        return true
    }

    /// 一条 key 在全部语言表里的译文集合（含原文）；旧配置迁移用：存的就是某语言的默认译文视为未自定义。
    public static func allTranslations(of key: String) -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        if let cached = _translations[key] { return cached }
        var set: Set<String> = [key]
        for lang in AppLanguage.allCases where lang != .system {
            if let t = load(tableFor: lang)[key] { set.insert(t) }
        }
        _translations[key] = set
        return set
    }

    private static func load(tableFor code: AppLanguage) -> [String: String] {
        // SwiftPM .process("Resources") 把 L10n/*.json 拍平到 bundle 根目录
        guard let url = Bundle.module.url(forResource: code.rawValue, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let table = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return table
    }
}

public extension Notification.Name {
    static let istatusLanguageChanged = Notification.Name("istatus.languageChanged")
}
