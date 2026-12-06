import AppKit

/// Manages application-wide Light / Dark / Device appearance modes.
enum AppAppearance: String, CaseIterable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    private static var effectiveAppearanceObservation: NSKeyValueObservation?

    var localizedTitle: String {
        switch self {
        case .system: return String(localized: "Device")
        case .light: return String(localized: "Light Mode")
        case .dark: return String(localized: "Dark Mode")
        }
    }

    func apply() {
        switch self {
        case .system:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        UserDefaults.standard.set(rawValue, forKey: "AppAppearance")
        Self.syncApplicationIcon()
    }

    static func startObserving() {
        guard effectiveAppearanceObservation == nil else { return }
        effectiveAppearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { _, _ in
            DispatchQueue.main.async {
                Self.syncApplicationIcon()
            }
        }
    }

    static func syncApplicationIcon() {
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isDark, let darkIcon = NSImage(named: "AppIconDark") {
            NSApp.applicationIconImage = darkIcon
        } else {
            NSApp.applicationIconImage = nil
        }
        NSApp.dockTile.display()
    }

    static var current: AppAppearance {
        get {
            guard let raw = UserDefaults.standard.string(forKey: "AppAppearance"),
                  let appearance = AppAppearance(rawValue: raw) else {
                return .system
            }
            return appearance
        }
        set {
            newValue.apply()
        }
    }
}
