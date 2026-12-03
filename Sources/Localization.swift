import Foundation

enum AppLanguage: String, CaseIterable {
    case system
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"
    case english = "en"
    case japanese = "ja"
    case german = "de"
    case french = "fr"

    var displayName: String {
        switch self {
        case .system: L10n.text("跟随系统")
        case .simplifiedChinese: "简体中文"
        case .traditionalChinese: "繁體中文"
        case .english: "English"
        case .japanese: "日本語"
        case .german: "Deutsch"
        case .french: "Français"
        }
    }

    func resolved(for preferences: [String]) -> AppLanguage {
        guard self == .system else { return self }
        let supported = [AppLanguage.english, .simplifiedChinese, .traditionalChinese, .japanese, .german, .french]
        let match = Bundle.preferredLocalizations(from: supported.map(\.rawValue), forPreferences: preferences).first
        return match.flatMap(AppLanguage.init(rawValue:)) ?? .english
    }
}

enum L10n {
    private static let preferenceKey = "interfaceLanguage"
    private(set) static var language = AppLanguage.system
    private(set) static var resolvedLanguage = AppLanguage.simplifiedChinese
    private static var strings: Bundle?

    static func load(from defaults: UserDefaults = .standard, preferences: [String] = Locale.preferredLanguages) {
        let saved = defaults.string(forKey: preferenceKey).flatMap(AppLanguage.init(rawValue:))
        apply(saved ?? .system, preferences: preferences)
    }

    static func select(_ language: AppLanguage, in defaults: UserDefaults = .standard,
                       preferences: [String] = Locale.preferredLanguages) {
        defaults.set(language.rawValue, forKey: preferenceKey)
        apply(language, preferences: preferences)
    }

    private static func apply(_ selection: AppLanguage, preferences: [String]) {
        language = selection
        resolvedLanguage = selection.resolved(for: preferences)
        let resource = Bundle.main.url(forResource: resolvedLanguage.rawValue, withExtension: "lproj")
        strings = resource.flatMap(Bundle.init(url:))
    }

    static func text(_ key: String) -> String {
        strings?.localizedString(forKey: key, value: key, table: nil) ?? key
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: Locale(identifier: resolvedLanguage.rawValue), arguments: arguments)
    }
}
