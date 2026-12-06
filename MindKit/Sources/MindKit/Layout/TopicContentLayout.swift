import CoreGraphics
import Foundation

/// Keeps the marker row and text area in agreement across layout, editing, and export.
struct TopicContentLayout {
    static let imageGap: CGFloat = 6
    static let noteGap: CGFloat = 4
    static let noteDisclosureSize: CGFloat = 14
    static let noteBadgeWidth: CGFloat = 12
    static let noteBadgeHeight: CGFloat = 12
    static let noteBadgeGlyphInset: CGFloat = 1
    static let noteBadgeClearance: CGFloat = 2
    static let noteBadgeTrailingMargin: CGFloat = 8
    static let noteBadgeTextGap: CGFloat = 4
    static let trailingBadgeInset: CGFloat = noteBadgeTrailingMargin + noteBadgeWidth + noteBadgeTextGap
    static let unwrappedTitleWidth = CGFloat.greatestFiniteMagnitude

    let fontSize: CGFloat
    let markerSize: CGFloat
    let markerSpacing: CGFloat
    let markerOffset: CGFloat
    let note: String?
    let noteFontSize: CGFloat

    init(topic: Topic, fontSize: CGFloat) {
        self.fontSize = fontSize
        let count = topic.markers.count
        let size = count == 0 ? 0 : max(1, fontSize + 2)
        let spacing = size / 4
        markerSize = size
        markerSpacing = spacing
        markerOffset = count == 0 ? 0 : CGFloat(count) * (size + spacing) + size / 8
        note = Self.noteText(for: topic)
        noteFontSize = MindMapRenderer.noteFontSize(forTitleSize: fontSize)
    }

    static func noteText(for topic: Topic) -> String? {
        guard let note = topic.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty else { return nil }
        return note
    }

    func markerOrigin(at index: Int, before title: CGRect, centeredAt centerY: CGFloat) -> CGPoint {
        CGPoint(
            x: title.minX - markerOffset + CGFloat(index) * (markerSize + markerSpacing),
            y: centerY - markerSize / 2
        )
    }

    func textWidth(in nodeWidth: CGFloat, config: LayoutConfig) -> CGFloat {
        max(1, nodeWidth - horizontalPadding(config: config) - markerOffset)
    }

    func horizontalPadding(config: LayoutConfig) -> CGFloat {
        Self.horizontalPadding(nodePadding: config.nodePaddingX, hasNote: note != nil)
    }

    static func horizontalPadding(nodePadding: CGFloat, hasNote: Bool) -> CGFloat {
        nodePadding + trailingPadding(nodePadding: nodePadding, hasNote: hasNote)
    }

    static func trailingPadding(nodePadding: CGFloat, hasNote: Bool) -> CGFloat {
        hasNote ? max(nodePadding, trailingBadgeInset) : nodePadding
    }

    func preferredNoteWidth(config: LayoutConfig) -> CGFloat {
        max(16, ceil(fontSize), textWidth(in: config.maxNodeWidth, config: config))
    }

    func textRects(
        for topic: Topic,
        in frame: CGRect,
        config: LayoutConfig,
        measurer: @autoclosure () -> TextMeasuring
    ) -> (title: CGRect, note: CGRect?) {
        let textX = frame.minX + config.nodePaddingX + markerOffset
        var text = CGRect(
            x: textX,
            y: frame.minY + config.nodePaddingY,
            width: textWidth(in: frame.width, config: config),
            height: max(1, frame.height - 2 * config.nodePaddingY)
        )
        if let image = topic.image {
            let imageSpace = CGFloat(image.height) + Self.imageGap
            text.origin.y += imageSpace
            text.size.height = max(0, text.height - imageSpace)
        }
        guard note != nil else { return (text, nil) }

        var title = text
        let measured = measurer().measure(topic.styledTitle, fontSize: fontSize, maxWidth: max(16, text.width))
        title.size.height = min(text.height, max(markerSize, ceil(measured.height)))
        let noteY = title.maxY + Self.noteGap
        let noteRect = CGRect(x: text.minX, y: noteY, width: text.width,
                              height: max(0, text.maxY - noteY))
        return (title, noteRect)
    }
}
