import CoreGraphics

/// Derives document controls from the canvas while keeping small labels legible on their surfaces.
public struct CanvasChromeColors {
    public let panel: CGColor
    public let control: CGColor
    public let separator: CGColor
    public let text: CGColor
    public let secondaryText: CGColor
    public let accent: CGColor
    public let selectedControl: CGColor
    public let themeColor: CGColor

    /// Keeps light and dark variants of custom themes consistent with the built-in palettes.
    public init(theme: Theme) {
        let dark = theme.isDark
        let white = SRGB(TopicColors.white)
        let black = SRGB(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        let backdrop = dark ? black : white
        let ink = dark ? white : black
        let background = HexColor.cgColor(theme.backgroundHex).map {
            SRGB($0).over(backdrop, alpha: $0.alpha)
        } ?? backdrop
        let panel = ink.over(background, alpha: dark ? 0.07 : 0.05)
        let control = ink.over(panel, alpha: dark ? 0.08 : 0.06)
        let text = HexColor.cgColor(theme.textHex).map { SRGB($0).over(panel, alpha: $0.alpha) } ?? ink
        let accent = HexColor.cgColor(theme.selectionColorHex).map { SRGB($0).over(panel, alpha: $0.alpha) } ?? ink
        let rawThemeColor = HexColor.cgColor(theme.selectionColorHex) ?? CGColor(srgbRed: 0.06, green: 0.75, blue: 0.51, alpha: 1)

        let labelInk = control.contrastRatio(with: white) > control.contrastRatio(with: black) ? white : black
        self.panel = panel.cgColor
        self.control = control.cgColor
        self.separator = ink.over(panel, alpha: dark ? 0.18 : 0.14).cgColor
        self.text = text.adjusted(against: control, toward: labelInk, minimumContrast: 7).cgColor
        self.secondaryText = text.over(panel, alpha: 0.76)
            .adjusted(against: panel, toward: labelInk, minimumContrast: 4.5).cgColor
        self.accent = accent.adjusted(against: panel, toward: labelInk, minimumContrast: 4.5).cgColor
        // AppKit's colored segment bezel uses a light title.
        self.selectedControl = accent.adjusted(against: white, toward: black, minimumContrast: 4.5).cgColor
        self.themeColor = rawThemeColor
    }
}

