import AppKit

/// Preserves the native popup menu and paints its capsule surface and title against the document's chrome.
final class CanvasThemePopup: NSPopUpButton {
    var drawsTrack: Bool = false {
        didSet {
            (cell as? CanvasThemePopupCell)?.drawsTrack = drawsTrack
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    override class var cellClass: AnyClass? {
        get { CanvasThemePopupCell.self }
        set {}
    }

    convenience init(drawsTrack: Bool) {
        self.init(frame: .zero, pullsDown: false)
        self.drawsTrack = drawsTrack
        (cell as? CanvasThemePopupCell)?.drawsTrack = drawsTrack
    }

    override var alignmentRectInsets: NSEdgeInsets {
        drawsTrack ? NSEdgeInsetsZero : super.alignmentRectInsets
    }

    override var intrinsicContentSize: NSSize {
        let nativeSize = super.intrinsicContentSize
        let font = self.font ?? NSFont.systemFont(ofSize: drawsTrack ? 11 : NSFont.systemFontSize(for: controlSize))
        // The cell draws the arrow, so AppKit's title measurement omits its space.
        let titleWidth = itemTitles.map {
            ($0 as NSString).size(withAttributes: [.font: font]).width
        }.max() ?? 0
        let height: CGFloat = drawsTrack ? CanvasSegmentedControl.minimumHeight : nativeSize.height
        return NSSize(
            width: max(nativeSize.width, ceil(titleWidth) + (drawsTrack ? 32 : 38)),
            height: height
        )
    }

    func applyChrome(_ chrome: CanvasChrome) {
        bezelColor = chrome.control
        if let cell = cell as? CanvasThemePopupCell {
            cell.arrowPosition = .noArrow
            cell.drawsTrack = drawsTrack
            cell.chrome = chrome
        }
        needsDisplay = true
    }
}

private final class CanvasThemePopupCell: NSPopUpButtonCell {
    var chrome: CanvasChrome?
    var drawsTrack = false

    override func drawBezel(withFrame cellFrame: NSRect, in controlView: NSView) {
        guard let chrome else {
            super.drawBezel(withFrame: cellFrame, in: controlView)
            return
        }
        guard drawsTrack else {
            if isHighlighted {
                let insetFrame = cellFrame.insetBy(dx: 2, dy: 2)
                let radius = insetFrame.height / 2
                chrome.separator.withAlphaComponent(0.35).setFill()
                NSBezierPath(roundedRect: insetFrame, xRadius: radius, yRadius: radius).fill()
            }
            return
        }
        let radius = cellFrame.height / 2
        let trackPath = NSBezierPath(roundedRect: cellFrame, xRadius: radius, yRadius: radius)
        (isHighlighted ? chrome.separator : chrome.control).setFill()
        trackPath.fill()

        let borderRect = cellFrame.insetBy(dx: 0.25, dy: 0.25)
        let borderPath = NSBezierPath(roundedRect: borderRect, xRadius: borderRect.height / 2, yRadius: borderRect.height / 2)
        borderPath.lineWidth = 0.5
        chrome.separator.setStroke()
        borderPath.stroke()
    }

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        guard let chrome, let label = titleOfSelectedItem else {
            super.drawInterior(withFrame: cellFrame, in: controlView)
            return
        }

        let color = isEnabled ? chrome.text : chrome.secondaryText
        let baseSize = controlSize == .small ? 11 : (font?.pointSize ?? NSFont.systemFontSize(for: controlSize))
        let titleFont = drawsTrack
            ? NSFont.systemFont(ofSize: min(baseSize, 11), weight: .regular)
            : NSFont.systemFont(ofSize: baseSize, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let title = NSAttributedString(string: label, attributes: [
            .font: titleFont, .foregroundColor: color, .paragraphStyle: paragraph
        ])

        let inset = cellFrame.insetBy(dx: drawsTrack ? 10 : 12, dy: 0)
        let availableWidth = max(0, inset.width - 14)
        let height = title.size().height
        title.draw(in: NSRect(x: inset.minX, y: round(inset.midY - height / 2), width: availableWidth, height: height))

        let x = inset.maxX - 4
        let y = inset.midY
        let indicator = NSBezierPath()
        indicator.lineWidth = 1.25
        indicator.lineJoinStyle = .round
        indicator.lineCapStyle = .round
        indicator.move(to: NSPoint(x: x - 2.75, y: y - 1.5))
        indicator.line(to: NSPoint(x: x, y: y - 4.25))
        indicator.line(to: NSPoint(x: x + 2.75, y: y - 1.5))
        indicator.move(to: NSPoint(x: x - 2.75, y: y + 1.5))
        indicator.line(to: NSPoint(x: x, y: y + 4.25))
        indicator.line(to: NSPoint(x: x + 2.75, y: y + 1.5))
        (drawsTrack ? chrome.secondaryText : color).setStroke()
        indicator.stroke()
    }
}
