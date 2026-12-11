import CoreGraphics
import CoreText
import Foundation

/// Positions wrapped glyphs inside a text rectangle using their visible vertical bounds.
struct CoreTextBlock {
    struct LineSegment: Equatable {
        let text: String
        let italic: Bool
    }

    let firstLineCenterY: CGFloat
    let firstLineTypographicCenterY: CGFloat
    let firstLineBaselineY: CGFloat
    var lineCount: Int { lines.count }

    private let frame: CTFrame
    private let rect: CGRect
    private let originY: CGFloat
    private let visibleTop: CGFloat
    private let visibleBottom: CGFloat
    private let string: NSString
    private let originalLength: Int
    private let lines: [CTLine]
    private let lineOrigins: [CGPoint]

    init?(_ attributed: NSAttributedString, in rect: CGRect) {
        guard attributed.length > 0, rect.width > 1, rect.height > 1 else { return nil }
        let text = AttributedText.preservingTrailingLine(in: attributed)
        let framesetter = CTFramesetterCreateWithAttributedString(text)
        // Allow for fractional font metrics at the frame edge. Drawing is clipped to the actual rectangle.
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: rect.width, height: rect.height + 4), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        guard let lines = CTFrameGetLines(frame) as? [CTLine], let firstLine = lines.first else { return nil }

        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        let nsString = text.string as NSString
        let firstBounds = Self.verticalBounds(of: firstLine, in: nsString)
        var bottom = origins[0].y + firstBounds.minY
        var top = origins[0].y + firstBounds.maxY
        for (line, origin) in zip(lines.dropFirst(), origins.dropFirst()) {
            let bounds = Self.verticalBounds(of: line, in: nsString)
            bottom = min(bottom, origin.y + bounds.minY)
            top = max(top, origin.y + bounds.maxY)
        }

        self.frame = frame
        self.rect = rect
        self.lines = lines
        self.lineOrigins = origins
        self.string = nsString
        self.originalLength = attributed.length
        let originY = rect.midY + (bottom + top) / 2
        self.originY = originY
        visibleTop = max(rect.minY, originY - top)
        visibleBottom = min(rect.maxY, originY - bottom)
        firstLineBaselineY = originY - origins[0].y
        firstLineCenterY = firstLineBaselineY - (firstBounds.minY + firstBounds.maxY) / 2
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        CTLineGetTypographicBounds(firstLine, &ascent, &descent, nil)
        firstLineTypographicCenterY = firstLineBaselineY - (ascent - descent) / 2
    }

    /// Treats a title and its note as one block when balancing their outer margins.
    func centeringOffset(endingWith note: CoreTextBlock) -> CGFloat {
        (rect.minY + note.rect.maxY - visibleTop - note.visibleBottom) / 2
    }

    func draw(in context: CGContext, verticalOffset: CGFloat = 0) {
        context.saveGState()
        context.translateBy(x: 0, y: verticalOffset)
        context.clip(to: rect)
        context.translateBy(x: rect.minX, y: originY)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        CTFrameDraw(frame, context)
        context.restoreGState()
    }

    /// Gives the SVG exporter the same line breaks and baseline coordinates as the canvas.
    func forEachLine(verticalOffset: CGFloat, _ body: (String, CGPoint) -> Void) {
        for (line, origin) in zip(lines, lineOrigins) {
            let range = CTLineGetStringRange(line)
            let value = string.substring(with: NSRange(location: range.location, length: range.length))
            let contents = value.trimmingCharacters(in: .newlines)
            body(contents, CGPoint(x: rect.minX + origin.x, y: originY - origin.y + verticalOffset))
        }
    }

    /// Supplies per-run italic state resolved by Core Text so non-italic scripts (e.g. CJK) stay upright in SVG.
    func forEachStyledLine(verticalOffset: CGFloat, _ body: ([LineSegment], CGPoint) -> Void) {
        for (line, origin) in zip(lines, lineOrigins) {
            let runs = (CTLineGetGlyphRuns(line) as? [CTRun] ?? []).sorted {
                CTRunGetStringRange($0).location < CTRunGetStringRange($1).location
            }
            var segments: [LineSegment] = []
            for run in runs {
                let rawRange = CTRunGetStringRange(run)
                let start = max(0, min(rawRange.location, originalLength))
                let end = max(start, min(rawRange.location + rawRange.length, originalLength))
                guard end > start else { continue }
                let text = string
                    .substring(with: NSRange(location: start, length: end - start))
                    .replacingOccurrences(of: "\r", with: "")
                    .replacingOccurrences(of: "\n", with: "")
                guard !text.isEmpty else { continue }
                let attrs = CTRunGetAttributes(run) as NSDictionary
                let italic: Bool
                if let fontObj = attrs[kCTFontAttributeName as String] {
                    let ctFont = fontObj as! CTFont
                    italic = CTFontGetSymbolicTraits(ctFont).contains(.traitItalic)
                } else {
                    italic = false
                }
                if let last = segments.last, last.italic == italic {
                    segments[segments.count - 1] = LineSegment(text: last.text + text, italic: italic)
                } else {
                    segments.append(LineSegment(text: text, italic: italic))
                }
            }
            body(segments, CGPoint(x: rect.minX + origin.x, y: originY - origin.y + verticalOffset))
        }
    }

    static func inkBounds(of line: CTLine) -> CGRect {
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        // Blank lines and fonts without an outline still occupy a line in the text block.
        return ink.isEmpty ? CTLineGetBoundsWithOptions(line, .excludeTypographicLeading) : ink
    }

    private static func verticalBounds(of line: CTLine, in string: NSString) -> (minY: CGFloat, maxY: CGFloat) {
        let bounds = inkBounds(of: line)
        let range = CTLineGetStringRange(line)
        let lineString = string.substring(with: NSRange(location: range.location, length: range.length))
        let hasCJK = lineString.unicodeScalars.contains { scalar in
            (0x2E80...0x9FFF).contains(scalar.value)
                || (0xAC00...0xD7AF).contains(scalar.value)
                || (0xF900...0xFAFF).contains(scalar.value)
                || (0xFF00...0xFFEF).contains(scalar.value)
        }
        let minY = (!hasCJK && bounds.maxY > 0) ? max(0, bounds.minY) : bounds.minY
        return (minY, bounds.maxY)
    }
}
