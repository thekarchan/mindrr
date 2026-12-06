import AppKit

/// AppKit lays out and tracks segments; the cell colors their labels, icons, and selected pill.
final class CanvasSegmentedControl: NSSegmentedControl {
    static let minimumHeight: CGFloat = 22

    var drawsTrack: Bool = true {
        didSet {
            (cell as? CanvasSegmentedCell)?.drawsTrack = drawsTrack
            needsDisplay = true
        }
    }

    override class var cellClass: AnyClass? {
        get { CanvasSegmentedCell.self }
        set {}
    }

    override var intrinsicContentSize: NSSize {
        let size = super.intrinsicContentSize
        return NSSize(width: size.width, height: Self.minimumHeight)
    }

    override var alignmentRectInsets: NSEdgeInsets {
        NSEdgeInsetsZero
    }

    func applyChrome(_ chrome: CanvasChrome) {
        if let cell = cell as? CanvasSegmentedCell {
            cell.drawsTrack = drawsTrack
            cell.chrome = chrome
        }
        needsDisplay = true
    }
}

private final class CanvasSegmentedCell: NSSegmentedCell {
    var chrome: CanvasChrome?
    var drawsTrack = true
    private var measuringSegments = false
    private var segmentFrames: [(segment: Int, frame: NSRect)] = []

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        guard let chrome else {
            super.draw(withFrame: cellFrame, in: controlView)
            return
        }

        segmentFrames.removeAll(keepingCapacity: true)
        measuringSegments = true
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath.clip(.zero)
        super.draw(withFrame: cellFrame, in: controlView)
        NSGraphicsContext.restoreGraphicsState()
        measuringSegments = false

        let normalized = normalizedSegmentFrames(in: cellFrame, controlView: controlView)

        if drawsTrack {
            let trackRadius = cellFrame.height / 2
            let trackPath = NSBezierPath(roundedRect: cellFrame, xRadius: trackRadius, yRadius: trackRadius)
            chrome.control.setFill()
            trackPath.fill()

            let borderRect = cellFrame.insetBy(dx: 0.25, dy: 0.25)
            let borderPath = NSBezierPath(roundedRect: borderRect, xRadius: borderRect.height / 2, yRadius: borderRect.height / 2)
            borderPath.lineWidth = 0.5
            chrome.separator.setStroke()
            borderPath.stroke()
        }

        let dividerInset = max(4, round(cellFrame.height * 0.24))
        chrome.separator.setFill()
        for index in 0..<max(0, normalized.count - 1) {
            let left = normalized[index]
            let right = normalized[index + 1]
            if isSelected(forSegment: left.segment) || isSelected(forSegment: right.segment) {
                continue
            }
            let dividerX = round(left.frame.maxX) - 0.5
            let dividerRect = NSRect(
                x: dividerX,
                y: cellFrame.minY + dividerInset,
                width: 1,
                height: max(0, cellFrame.height - dividerInset * 2)
            )
            dividerRect.fill()
        }

        for entry in normalized {
            drawChromeSegment(entry.segment, inFrame: entry.frame, chrome: chrome)
        }
    }

    private func normalizedSegmentFrames(in cellFrame: NSRect, controlView: NSView) -> [(segment: Int, frame: NSRect)] {
        let count = segmentFrames.count
        guard count > 0 else { return [] }
        let usesEqualDistribution = (controlView as? NSSegmentedControl)?.segmentDistribution == .fillEqually
        if usesEqualDistribution {
            return segmentFrames.enumerated().map { index, entry in
                let minX = cellFrame.minX + round(CGFloat(index) * cellFrame.width / CGFloat(count))
                let maxX = index == count - 1
                    ? cellFrame.maxX
                    : cellFrame.minX + round(CGFloat(index + 1) * cellFrame.width / CGFloat(count))
                return (entry.segment, NSRect(x: minX, y: cellFrame.minY, width: max(0, maxX - minX), height: cellFrame.height))
            }
        }
        return segmentFrames.enumerated().map { index, entry in
            let minX = index == 0
                ? cellFrame.minX
                : round((segmentFrames[index - 1].frame.maxX + entry.frame.minX) / 2)
            let maxX = index == count - 1
                ? cellFrame.maxX
                : round((entry.frame.maxX + segmentFrames[index + 1].frame.minX) / 2)
            return (entry.segment, NSRect(x: minX, y: cellFrame.minY, width: max(0, maxX - minX), height: cellFrame.height))
        }
    }

    override func drawSegment(_ segment: Int, inFrame frame: NSRect, with controlView: NSView) {
        if measuringSegments {
            segmentFrames.append((segment, frame))
            return
        }
        guard let chrome else {
            super.drawSegment(segment, inFrame: frame, with: controlView)
            return
        }
        drawChromeSegment(segment, inFrame: frame, chrome: chrome)
    }

    private func drawChromeSegment(_ segment: Int, inFrame frame: NSRect, chrome: CanvasChrome) {
        let enabled = isEnabled && isEnabled(forSegment: segment)
        let selected = isSelected(forSegment: segment)
        if selected {
            let inset: CGFloat = drawsTrack ? 1.5 : 2.0
            let pill = frame.insetBy(dx: inset, dy: inset)
            let radius = pill.height / 2
            (enabled ? chrome.selectedControl : chrome.separator).setFill()
            NSBezierPath(roundedRect: pill, xRadius: radius, yRadius: radius).fill()
        }

        let baseColor = selected && enabled ? NSColor.white : chrome.text
        let color = enabled ? baseColor : chrome.secondaryText

        if let image = image(forSegment: segment), (label(forSegment: segment) ?? "").isEmpty {
            let size = image.size
            let iconRect = NSRect(
                x: round(frame.midX - size.width / 2),
                y: round(frame.midY - size.height / 2),
                width: size.width,
                height: size.height
            )
            if let ctx = NSGraphicsContext.current?.cgContext {
                ctx.saveGState()
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                image.draw(in: iconRect)
                color.setFill()
                iconRect.fill(using: .sourceAtop)
                ctx.endTransparencyLayer()
                ctx.restoreGState()
            }
            return
        }

        guard let label = label(forSegment: segment), !label.isEmpty else { return }
        let fontSize: CGFloat = (controlSize == .small || drawsTrack)
            ? 11
            : (font?.pointSize ?? NSFont.systemFontSize(for: controlSize))
        let segmentFont = NSFont.systemFont(ofSize: fontSize, weight: selected ? .medium : .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let title = NSAttributedString(string: label, attributes: [
            .font: segmentFont, .foregroundColor: color, .paragraphStyle: paragraph
        ])
        let size = title.size()
        let rect = NSRect(x: frame.minX + 3, y: round(frame.midY - size.height / 2),
                          width: max(0, frame.width - 6), height: size.height)
        title.draw(in: rect)
    }
}
