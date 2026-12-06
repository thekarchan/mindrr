import CoreGraphics
import Foundation

/// Resolves text against the visible node background while preserving readable custom colors.
struct TopicColors {
    private static let minimumContrast: CGFloat = 4.5
    static let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    private static let black = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)

    let fill: CGColor?
    let text: CGColor
    let themeColor: CGColor
    private let background: SRGB
    private let backgroundLuminance: CGFloat
    var backdrop: CGColor { background.cgColor }

    init(topic: Topic, theme: Theme, isSummary: Bool, canvasBackground: CGColor? = nil) {
        let canvasColor = canvasBackground ?? HexColor.cgColor(theme.backgroundHex) ?? Self.white
        let canvas = SRGB(canvasColor).over(SRGB(Self.white), alpha: canvasColor.alpha)
        let fill = (topic.style?.fillHex ?? theme.nodeFillHex).flatMap(HexColor.cgColor)
            ?? (isSummary ? (HexColor.cgColor(theme.backgroundHex) ?? Self.white) : nil)
        let background = fill.map { SRGB($0).over(canvas, alpha: $0.alpha) } ?? canvas
        let luminance = background.luminance

        self.fill = fill
        self.background = background
        self.backgroundLuminance = luminance
        self.themeColor = HexColor.cgColor(theme.selectionColorHex) ?? CGColor(srgbRed: 0.06, green: 0.75, blue: 0.51, alpha: 1)

        let themeText = HexColor.cgColor(theme.textHex)
        let preferred = topic.style?.textHex.flatMap(HexColor.cgColor) ?? themeText
        if let preferred, Self.meetsContrast(preferred, over: background, luminance: luminance) {
            text = preferred
        } else if let themeText, topic.style?.textHex != nil,
                  Self.meetsContrast(themeText, over: background, luminance: luminance) {
            text = themeText
        } else {
            let blackContrast = (luminance + 0.05) / 0.05
            let whiteContrast = 1.05 / (luminance + 0.05)
            text = blackContrast >= whiteContrast ? Self.black : Self.white
        }
    }

    func readableRunColor(_ color: CGColor) -> CGColor {
        Self.meetsContrast(color, over: background, luminance: backgroundLuminance) ? color : text
    }

    var noteText: CGColor {
        guard let softer = text.copy(alpha: text.alpha * 0.65) else { return text }
        return readableRunColor(softer)
    }

    private static func meetsContrast(_ color: CGColor, over background: SRGB, luminance: CGFloat) -> Bool {
        let foreground = SRGB(color).over(background, alpha: color.alpha).luminance
        return (max(foreground, luminance) + 0.05) / (min(foreground, luminance) + 0.05) >= minimumContrast
    }
}

extension Theme {
    /// Uses the canvas fill to keep the native inline editor as legible as the rendered title.
    public func readableTextColor(for topic: Topic, isSummary: Bool = false) -> CGColor {
        TopicColors(topic: topic, theme: self, isSummary: isSummary).text
    }
}

/// Hex colors and contrast fallbacks use sRGB channels, including when a fill is translucent.
struct SRGB: Equatable {
    let red: CGFloat
    let green: CGFloat
    let blue: CGFloat

    init(_ color: CGColor) {
        let components = color.components ?? []
        let gray = components.first ?? 0
        red = gray
        green = components.count >= 3 ? components[1] : gray
        blue = components.count >= 3 ? components[2] : gray
    }

    private init(red: CGFloat, green: CGFloat, blue: CGFloat) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    func over(_ background: SRGB, alpha: CGFloat) -> SRGB {
        if alpha == 1 { return self }
        if alpha == 0 { return background }
        let remaining = 1 - alpha
        return SRGB(
            red: red * alpha + background.red * remaining,
            green: green * alpha + background.green * remaining,
            blue: blue * alpha + background.blue * remaining
        )
    }

    var luminance: CGFloat {
        func linear(_ channel: CGFloat) -> CGFloat {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    var hex: String {
        String(format: "#%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }

    var cgColor: CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }

    func contrastRatio(with other: SRGB) -> CGFloat {
        let first = luminance
        let second = other.luminance
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    func adjusted(against background: SRGB, toward endpoint: SRGB, minimumContrast: CGFloat) -> SRGB {
        if contrastRatio(with: background) >= minimumContrast { return self }
        var low: CGFloat = 0
        var high: CGFloat = 1
        for _ in 0..<10 {
            let mid = (low + high) / 2
            if endpoint.over(self, alpha: mid).contrastRatio(with: background) >= minimumContrast {
                high = mid
            } else {
                low = mid
            }
        }
        return endpoint.over(self, alpha: high)
    }
}
