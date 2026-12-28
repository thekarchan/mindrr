import AppKit
import MindKit

/// Manages persistent user preferences for default mind map appearance and style.
enum AppDefaultStyle {
    private static let themeNameKey = "DefaultThemeName"
    private static let branchConnectorKey = "DefaultBranchConnector"
    private static let branchColorsKey = "DefaultBranchColorsMulti"
    private static let nodeShapeKey = "DefaultNodeShape"
    private static let fontSizeKey = "DefaultFontSize"
    private static let hasNodeBorderKey = "DefaultHasNodeBorder"

    static var defaultThemeName: String {
        get { UserDefaults.standard.string(forKey: themeNameKey) ?? "Default" }
        set { UserDefaults.standard.set(newValue, forKey: themeNameKey) }
    }

    static var defaultBranchStyle: BranchStyle {
        get {
            guard let raw = UserDefaults.standard.string(forKey: branchConnectorKey),
                  let style = BranchStyle(rawValue: raw) else {
                return .curve
            }
            return style
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: branchConnectorKey) }
    }

    static var defaultMultiColorBranches: Bool {
        get {
            if UserDefaults.standard.object(forKey: branchColorsKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: branchColorsKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: branchColorsKey) }
    }

    static var defaultNodeShape: NodeShape {
        get {
            guard let raw = UserDefaults.standard.string(forKey: nodeShapeKey),
                  let shape = NodeShape(rawValue: raw) else {
                return .roundedRect
            }
            return shape
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: nodeShapeKey) }
    }

    static var defaultFontSize: Double {
        get {
            let sz = UserDefaults.standard.double(forKey: fontSizeKey)
            return sz > 0 ? sz : 16
        }
        set { UserDefaults.standard.set(newValue, forKey: fontSizeKey) }
    }

    static var defaultHasNodeBorder: Bool {
        get {
            if UserDefaults.standard.object(forKey: hasNodeBorderKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: hasNodeBorderKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: hasNodeBorderKey) }
    }

    static func resetDefaults() {
        UserDefaults.standard.removeObject(forKey: themeNameKey)
        UserDefaults.standard.removeObject(forKey: branchConnectorKey)
        UserDefaults.standard.removeObject(forKey: branchColorsKey)
        UserDefaults.standard.removeObject(forKey: nodeShapeKey)
        UserDefaults.standard.removeObject(forKey: fontSizeKey)
        UserDefaults.standard.removeObject(forKey: hasNodeBorderKey)
    }

    static func createDefaultSheet() -> Sheet {
        var theme: Theme = {
            if defaultThemeName != "Default", let preset = Theme.named(defaultThemeName) {
                return preset
            }
            let isDark = (NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
            return isDark ? .dark : .light
        }()

        theme.branchStyle = defaultBranchStyle
        theme.multiColorBranches = defaultMultiColorBranches
        theme.hasNodeBorder = defaultHasNodeBorder
        theme.fontSize = defaultFontSize

        var root = Topic(String(localized: "Central Topic"))
        if defaultNodeShape != .roundedRect {
            root.style = TopicStyle(shape: defaultNodeShape)
        }

        return Sheet(
            title: "Canvas 1",
            structure: .logicRight,
            theme: theme,
            root: root
        )
    }
}

/// Manages persistent user preferences for subtle PNG export/copy watermarks.
enum AppWatermarkSettings {
    private static let enabledKey = "ExportWatermarkEnabled"
    private static let textKey = "ExportWatermarkText"

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static var text: String {
        get { UserDefaults.standard.string(forKey: textKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: textKey) }
    }

    /// Returns the trimmed watermark text when enabled and non-empty; otherwise `nil`.
    static var activeText: String? {
        guard isEnabled else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
