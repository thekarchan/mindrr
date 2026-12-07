import CoreGraphics
import CoreText
import Foundation

/// Text measurement is injected so that layout stays a pure, fast function and can be
/// unit tested with a deterministic fake.
public protocol TextMeasuring {
    /// Returns the size needed to render `text` at `fontSize`, wrapping at `maxWidth`.
    func measure(_ text: RichText, fontSize: CGFloat, maxWidth: CGFloat) -> CGSize

    /// Lets layout determine overflow with the same line breaking as the text renderer.
    func twoLineNotePreview(_ text: String, fontSize: CGFloat, maxWidth: CGFloat) -> String?
}

public extension TextMeasuring {
    /// Supplies Core Text wrapping for measurers that need only override size calculations.
    func twoLineNotePreview(_ text: String, fontSize: CGFloat, maxWidth: CGFloat) -> String? {
        CoreTextMeasurer().twoLineNotePreview(text, fontSize: fontSize, maxWidth: maxWidth)
    }
}

/// Builds CoreText-ready attributed strings from the model's `RichText`.
///
/// CoreText is used instead of AppKit so this file stays usable from tests, CLI tools
/// and background queues.
public enum AttributedText {
    private static let paragraphStyles = Dictionary(uniqueKeysWithValues: TopicTextAlignment.allCases.map { alignment in
        var value: CTTextAlignment = switch alignment {
        case .left: .left
        case .center: .center
        case .right: .right
        case .justified: .justified
        }
        let style = withUnsafePointer(to: &value) { pointer in
            var setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: pointer)
            return CTParagraphStyleCreate(&setting, 1)
        }
        return (alignment, style)
    })

    public static func make(
        _ text: RichText,
        fontSize: CGFloat,
        defaultColor: CGColor,
        fontName: String? = nil,
        alignment: TopicTextAlignment? = nil
    ) -> NSAttributedString {
        make(text, fontSize: fontSize, defaultColor: defaultColor, fontName: fontName, alignment: alignment, readableRunColor: { $0 })
    }

    public static func make(
        _ text: RichText,
        fontSize: CGFloat,
        defaultColor: CGColor,
        fontName: String?,
        alignment: TopicTextAlignment? = nil,
        readableRunColor: (CGColor) -> CGColor = { $0 }
    ) -> NSAttributedString {
        let result = NSMutableAttributedString(string: "")
        let paragraphStyle = alignment.flatMap { paragraphStyles[$0] }
        for run in text.runs where !run.text.isEmpty {
            let font = makeFont(size: fontSize, bold: run.bold, italic: run.italic, name: fontName)
            var attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String):
                    run.colorHex.flatMap(HexColor.cgColor).map(readableRunColor) ?? defaultColor,
            ]
            if run.underline {
                attributes[NSAttributedString.Key(kCTUnderlineStyleAttributeName as String)] =
                    NSNumber(value: CTUnderlineStyle.single.rawValue)
            }
            if run.italic {
                attributes[NSAttributedString.Key("NSObliqueness")] = NSNumber(value: 0.2)
            }
            if let paragraphStyle {
                attributes[NSAttributedString.Key(kCTParagraphStyleAttributeName as String)] = paragraphStyle
            }
            result.append(NSAttributedString(string: run.text, attributes: attributes))
        }
        return result
    }

    public static func lineHeight(fontSize: CGFloat, name: String? = nil) -> CGFloat {
        let font = makeFont(size: fontSize, bold: false, italic: false, name: name)
        return CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)
    }

    static func preservingTrailingLine(in text: NSAttributedString) -> NSAttributedString {
        guard text.length > 0, text.string.last?.isNewline == true else { return text }
        // Core Text drops a trailing empty line unless it contains a character.
        let mutable = NSMutableAttributedString(attributedString: text)
        let attributes = text.attributes(at: text.length - 1, effectiveRange: nil)
        mutable.append(NSAttributedString(string: " ", attributes: attributes))
        return mutable
    }

    private struct FontCacheKey: Hashable {
        let size: CGFloat
        let bold: Bool
        let italic: Bool
        let name: String?
    }

    private static let fontCacheLock = NSLock()
    private static var fontCache: [FontCacheKey: CTFont] = [:]

    public static func makeFont(size: CGFloat, bold: Bool, italic: Bool, name: String?) -> CTFont {
        let key = FontCacheKey(size: size, bold: bold, italic: italic, name: name)
        fontCacheLock.lock()
        if let cached = fontCache[key] {
            fontCacheLock.unlock()
            return cached
        }
        fontCacheLock.unlock()

        let base: CTFont
        if let name, !name.isEmpty {
            base = CTFontCreateWithName(name as CFString, size, nil)
        } else if let system = CTFontCreateUIFontForLanguage(.system, size, nil) {
            base = system
        } else {
            base = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        }

        var traits: CTFontSymbolicTraits = []
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }

        var styled: CTFont
        if !traits.isEmpty, let copy = CTFontCreateCopyWithSymbolicTraits(base, size, nil, traits, traits) {
            styled = copy
        } else {
            styled = base
        }

        let resultFont: CTFont
        if italic {
            var matrix = CGAffineTransform(a: 1, b: 0, c: tan(12.5 * .pi / 180.0), d: 1, tx: 0, ty: 0)

            if !CTFontGetSymbolicTraits(styled).contains(.traitItalic) {
                styled = withUnsafePointer(to: &matrix) { ptr in
                    CTFontCreateCopyWithAttributes(styled, size, ptr, nil)
                }
            }

            let fallbackNames: [String] = bold ? [
                "PingFangSC-Semibold",
                "PingFangTC-Semibold",
                "PingFangHK-Semibold",
                "HiraginoSans-W6",
                "AppleSDGothicNeo-Bold",
                "Thonburi-Bold"
            ] : [
                "PingFangSC-Regular",
                "PingFangTC-Regular",
                "PingFangHK-Regular",
                "HiraginoSans-W3",
                "AppleSDGothicNeo-Regular",
                "Thonburi"
            ]

            var fallbackDescriptors: [CTFontDescriptor] = []
            for fallbackName in fallbackNames {
                if let fallback = CTFontCreateWithName(fallbackName as CFString, size, &matrix) as CTFont? {
                    fallbackDescriptors.append(CTFontCopyFontDescriptor(fallback))
                }
            }

            if let defaultCascade = CTFontCopyDefaultCascadeListForLanguages(styled, nil) as? [CTFontDescriptor] {
                fallbackDescriptors.append(contentsOf: defaultCascade)
            }

            let attributes = [
                kCTFontCascadeListAttribute: fallbackDescriptors as CFArray
            ] as CFDictionary
            let descriptor = CTFontDescriptorCreateWithAttributes(attributes)
            resultFont = CTFontCreateCopyWithAttributes(styled, size, nil, descriptor)
        } else {
            resultFont = styled
        }

        fontCacheLock.lock()
        fontCache[key] = resultFont
        fontCacheLock.unlock()

        return resultFont
    }
}

/// Default measurement backed by Core Text, with a small cache because the same text is
/// measured on every layout pass while typing.
public final class CoreTextMeasurer: TextMeasuring {
    private struct Key: Hashable {
        enum Content: Hashable {
            case plain(String)
            case styled(RichText)
        }

        let content: Content
        let fontSize: CGFloat
        let maxWidth: CGFloat
    }

    // The attributes contain only an immutable CTFont, which can be shared across threads.
    private struct PlainFont: @unchecked Sendable {
        let attributes: [NSAttributedString.Key: Any]
        let lineHeight: CGFloat
        let emptyHeight: CGFloat
    }

    // Workers publish completed measurements under the lock; the cache stays on the caller's thread.
    private final class PreparedValues: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [(Key, CGSize)] = []

        func append(_ values: [(Key, CGSize)]) {
            lock.lock()
            storage.append(contentsOf: values)
            lock.unlock()
        }

        func take() -> [(Key, CGSize)] {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
    }

    private struct TitleBatch: Hashable {
        let fontSize: CGFloat
        let maxWidth: CGFloat
    }

    private struct CachedNotePreview {
        let text: String?
    }

    private var cache: [Key: CGSize] = [:]
    private var notePreviewCache: [Key: CachedNotePreview] = [:]
    private var fonts: [CGFloat: PlainFont] = [:]
    private let cacheLimit: Int
    private let fontName: String?

    public init(fontName: String? = nil, cacheLimit: Int = 16_384) {
        self.fontName = fontName
        self.cacheLimit = cacheLimit
    }

    /// Keeps the ellipsis on the second rendered line, including for CJK and emoji.
    public func twoLineNotePreview(_ text: String, fontSize: CGFloat, maxWidth: CGFloat) -> String? {
        let key = Key(content: .plain(text), fontSize: fontSize, maxWidth: maxWidth)
        if let cached = notePreviewCache[key] { return cached.text }
        let preview = makeTwoLineNotePreview(text, fontSize: fontSize, maxWidth: maxWidth)
        if notePreviewCache.count >= cacheLimit { notePreviewCache.removeAll(keepingCapacity: true) }
        notePreviewCache[key] = CachedNotePreview(text: preview)
        return preview
    }

    private func makeTwoLineNotePreview(_ text: String, fontSize: CGFloat, maxWidth: CGFloat) -> String? {
        let attributes = plainFont(at: fontSize).attributes
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        let firstEnd = CTTypesetterSuggestLineBreak(typesetter, 0, maxWidth)
        guard firstEnd > 0, firstEnd < attributed.length else { return nil }
        let secondLength = CTTypesetterSuggestLineBreak(typesetter, firstEnd, maxWidth)
        guard firstEnd + secondLength < attributed.length else { return nil }

        let ellipsis = "…"
        let token = CTLineCreateWithAttributedString(NSAttributedString(string: ellipsis, attributes: attributes))
        let ellipsisWidth = CTLineGetTypographicBounds(token, nil, nil, nil)
        let shortened = CTTypesetterSuggestClusterBreak(typesetter, firstEnd, max(0, maxWidth - ellipsisWidth))
        let source = text as NSString
        func withoutTrailingWhitespace(_ string: String) -> String {
            String(string.reversed().drop(while: \.isWhitespace).reversed())
        }
        let first = withoutTrailingWhitespace(source.substring(to: firstEnd))
        let second = source.substring(with: NSRange(location: firstEnd, length: min(secondLength, shortened)))
        return first + "\n" + withoutTrailingWhitespace(second) + ellipsis
    }

    public func measure(_ text: RichText, fontSize: CGFloat, maxWidth: CGFloat) -> CGSize {
        let content: Key.Content
        if text.isSingleUnstyledRun, let run = text.runs.first {
            content = .plain(run.text)
        } else if text.runs.allSatisfy({ $0.text.isEmpty }) {
            content = .plain("")
        } else {
            content = .styled(text)
        }

        let key = Key(content: content, fontSize: fontSize, maxWidth: maxWidth)
        if let hit = cache[key] { return hit }

        let size: CGSize
        switch content {
        case .plain(let title):
            let font = plainFont(at: fontSize)
            size = title.isEmpty
                ? CGSize(width: ceil(fontSize * 0.6), height: font.emptyHeight)
                : measurePlain(title, font: font, maxWidth: maxWidth)
        case .styled:
            let attributed = AttributedText.make(
                text,
                fontSize: fontSize,
                defaultColor: CGColor(gray: 0, alpha: 1),
                fontName: fontName
            )
            size = wrappedSize(of: attributed, maxWidth: maxWidth)
        }

        if cache.count >= cacheLimit { cache.removeAll(keepingCapacity: true) }
        cache[key] = size
        return size
    }

    public func clearCache() {
        cache.removeAll(keepingCapacity: true)
        notePreviewCache.removeAll(keepingCapacity: true)
        fonts.removeAll(keepingCapacity: true)
    }

    // One typesetter can reuse font fallback across independent paragraphs on a large first layout.
    func prepareFirstLayout(of root: Topic, fontSizes: TopicFontSizes, maxWidth: CGFloat) {
        guard cache.isEmpty, cacheLimit >= 128 else { return }

        var titles: [TitleBatch: [String]] = [:]
        var uniqueTitles: Set<Key> = []
        func collect(_ topic: Topic, depth: Int) {
            guard uniqueTitles.count <= cacheLimit else { return }
            if topic.markers.isEmpty, topic.style?.fontSize == nil, topic.styledTitle.isSingleUnstyledRun,
               let text = topic.title.runs.first?.text, !text.isEmpty,
               text.rangeOfCharacter(from: .newlines) == nil {
                let size = CGFloat(fontSizes.size(at: depth))
                let width = max(16, ceil(size), maxWidth)
                let key = Key(content: .plain(text), fontSize: size, maxWidth: width)
                if uniqueTitles.insert(key).inserted {
                    titles[TitleBatch(fontSize: size, maxWidth: width), default: []].append(text)
                }
            }
            if !topic.collapsed {
                for child in topic.children { collect(child, depth: depth + 1) }
            }
        }
        collect(root, depth: 0)
        guard uniqueTitles.count <= cacheLimit else { return }
        for (batch, titles) in titles where titles.count >= 128 {
            prepare(titles, fontSize: batch.fontSize, maxWidth: batch.maxWidth)
        }
    }

    private func prepare(_ titles: [String], fontSize: CGFloat, maxWidth: CGFloat) {
        let font = plainFont(at: fontSize)
        let groups = min(4, ProcessInfo.processInfo.activeProcessorCount, max(1, titles.count / 200))
        if groups == 1 {
            for (key, size) in Self.measureBatch(titles[...], font: font, fontSize: fontSize, maxWidth: maxWidth) {
                cache[key] = size
            }
            return
        }

        let values = PreparedValues()
        DispatchQueue.concurrentPerform(iterations: groups) { index in
            let begin = titles.count * index / groups
            let end = titles.count * (index + 1) / groups
            values.append(Self.measureBatch(titles[begin..<end], font: font, fontSize: fontSize, maxWidth: maxWidth))
        }
        for (key, size) in values.take() { cache[key] = size }
    }

    private static func measureBatch(
        _ titles: ArraySlice<String>, font: PlainFont, fontSize: CGFloat, maxWidth: CGFloat
    ) -> [(Key, CGSize)] {
        let paragraphs = NSAttributedString(string: titles.joined(separator: "\n"), attributes: font.attributes)
        let typesetter = CTTypesetterCreateWithAttributedString(paragraphs)
        var location = 0
        var result: [(Key, CGSize)] = []
        result.reserveCapacity(titles.count)
        for title in titles {
            let count = title.utf16.count
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: location, length: count))
            if let size = singleLineSize(line, font: font, maxWidth: maxWidth) {
                result.append((Key(content: .plain(title), fontSize: fontSize, maxWidth: maxWidth), size))
            }
            location += count + 1
        }
        return result
    }

    private func plainFont(at size: CGFloat) -> PlainFont {
        if let cached = fonts[size] { return cached }
        let font = AttributedText.makeFont(size: size, bold: false, italic: false, name: fontName)
        let attributes = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        let typicalLine = NSAttributedString(string: "M", attributes: attributes)
        let metrics = PlainFont(
            attributes: attributes,
            lineHeight: wrappedSize(of: typicalLine, maxWidth: .greatestFiniteMagnitude).height,
            emptyHeight: ceil(CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font))
        )
        if fonts.count >= 32 { fonts.removeAll(keepingCapacity: true) }
        fonts[size] = metrics
        return metrics
    }

    private func measurePlain(_ title: String, font: PlainFont, maxWidth: CGFloat) -> CGSize {
        let text = NSAttributedString(string: title, attributes: font.attributes)
        guard title.rangeOfCharacter(from: .newlines) == nil else {
            return wrappedSize(of: text, maxWidth: maxWidth)
        }

        // Shape once for titles that fit on one line. Let the framesetter handle wrapping.
        let line = CTLineCreateWithAttributedString(text)
        return Self.singleLineSize(line, font: font, maxWidth: maxWidth) ?? wrappedSize(of: text, maxWidth: maxWidth)
    }

    private static func singleLineSize(_ line: CTLine, font: PlainFont, maxWidth: CGFloat) -> CGSize? {
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
        guard width <= maxWidth else { return nil }

        let visibleWidth = max(0, width - CTLineGetTrailingWhitespaceWidth(line))
        return CGSize(
            width: min(maxWidth, ceil(visibleWidth) + 1),
            height: max(font.lineHeight, ceil(ascent + descent + leading))
        )
    }

    private func wrappedSize(of text: NSAttributedString, maxWidth: CGFloat) -> CGSize {
        let effectiveText = AttributedText.preservingTrailingLine(in: text)
        let framesetter = CTFramesetterCreateWithAttributedString(effectiveText)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: 0),
            nil,
            CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
            nil
        )
        return CGSize(width: min(maxWidth, ceil(suggested.width) + 1), height: ceil(suggested.height))
    }
}

/// Deterministic measurer for layout tests: every character is `charWidth` wide and
/// every line is `lineHeight` tall.
public struct FixedWidthMeasurer: TextMeasuring {
    public var charWidth: CGFloat
    public var lineHeight: CGFloat

    public init(charWidth: CGFloat = 8, lineHeight: CGFloat = 18) {
        self.charWidth = charWidth
        self.lineHeight = lineHeight
    }

    public func measure(_ text: RichText, fontSize: CGFloat, maxWidth: CGFloat) -> CGSize {
        let plain = text.plain
        guard !plain.isEmpty else { return CGSize(width: charWidth, height: lineHeight) }
        let lines = plain.split(separator: "\n", omittingEmptySubsequences: false)
        let maxLineChars = lines.map { $0.count }.max() ?? 0
        let width = min(maxWidth, CGFloat(max(1, maxLineChars)) * charWidth)
        let totalLines = lines.reduce(0) { total, line in
            let count = line.count
            return total + max(1, Int(ceil(CGFloat(count) * charWidth / maxWidth)))
        }
        return CGSize(width: width, height: CGFloat(max(1, totalLines)) * lineHeight)
    }
}
