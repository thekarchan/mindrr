import Foundation

/// A run of styled text inside a topic title.
///
/// The on-disk shape mirrors XMind's `attributedTitle` array so that import/export
/// stays lossless for the common cases.
public struct TextRun: Codable, Hashable, Sendable {
    public var text: String
    public var bold: Bool
    public var italic: Bool
    public var underline: Bool
    public var strike: Bool
    public var colorHex: String?
    public var link: URL?

    public init(
        text: String,
        bold: Bool = false,
        italic: Bool = false,
        underline: Bool = false,
        strike: Bool = false,
        colorHex: String? = nil,
        link: URL? = nil
    ) {
        self.text = text
        self.bold = bold
        self.italic = italic
        self.underline = underline
        self.strike = strike
        self.colorHex = colorHex
        self.link = link
    }
}

/// A topic title as a list of styled runs. Never use `NSAttributedString` in the
/// model layer: it is not `Codable`, not `Hashable`, and not `Sendable`.
public struct RichText: Codable, Hashable, Sendable {
    public var runs: [TextRun]

    public init(runs: [TextRun]) {
        self.runs = runs
    }

    public init(_ plain: String) {
        self.runs = plain.isEmpty ? [] : [TextRun(text: plain)]
    }

    public var plain: String {
        runs.map(\.text).joined()
    }

    public var isEmpty: Bool {
        plain.isEmpty
    }

    public var isSingleUnstyledRun: Bool {
        runs.count == 1 && !runs[0].bold && !runs[0].italic
            && !runs[0].underline && !runs[0].strike
            && runs[0].colorHex == nil && runs[0].link == nil
    }
}
