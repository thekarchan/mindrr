import Foundation

/// The language used for Mindrr's own UI, independent of AppKit's system dialogs.
enum AppLanguage: String, CaseIterable {
    case system
    case en
    case zhHans = "zh-Hans"
    case zhHK = "zh-HK"
    case zhTW = "zh-TW"

    static let didChange = Notification.Name("MapletAppLanguageDidChange")
    private static let key = "AppLanguage"

    var title: String {
        switch self {
        case .system: String(localized: "Device")
        case .en: String(localized: "English")
        case .zhHans: String(localized: "Simplified Chinese")
        case .zhHK: String(localized: "Traditional Chinese (Hong Kong / Macau)")
        case .zhTW: String(localized: "Traditional Chinese (Taiwan)")
        }
    }

    static var current: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system
    }

    @MainActor
    static func select(_ language: AppLanguage) {
        guard current != language else { return }
        UserDefaults.standard.set(language.rawValue, forKey: key)
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    static func migrateLanguageOverride() {
        let defaults = UserDefaults.standard
        guard current != .system,
              let identifier = Bundle.main.bundleIdentifier,
              let languages = defaults.persistentDomain(forName: identifier)?["AppleLanguages"] as? [String],
              languages == [current.rawValue] else { return }
        defaults.removeObject(forKey: "AppleLanguages")
    }

    fileprivate static let bundles: [AppLanguage: Bundle] = {
        var result: [AppLanguage: Bundle] = [:]
        for language in allCases where language != .system {
            if let url = Bundle.main.url(forResource: language.rawValue, withExtension: "lproj"),
               let bundle = Bundle(url: url) {
                result[language] = bundle
            }
        }
        return result
    }()
}

extension String {
    /// Uses Mindrr's live language for the existing string-catalog call sites.
    init(localized value: String.LocalizationValue) {
        let language = AppLanguage.current
        if let bundle = AppLanguage.bundles[language] {
            // The locale and its resource bundle must both match for interpolated strings.
            self.init(localized: value, bundle: bundle, locale: Locale(identifier: language.rawValue))
        } else {
            self.init(localized: value, bundle: .main)
        }
    }
}
