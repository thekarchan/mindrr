import AppKit
import MindKit

/// Draws the click and selection states around the marker artwork.
final class MarkerButton: NSButton {
    static let side: CGFloat = 22
    static let spacing: CGFloat = 4

    let marker: Marker
    let importedIcon: ImportedMarkerIcon?
    private var chrome: CanvasChrome?
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    init(marker: Marker, icon: ImportedMarkerIcon? = nil, side: CGFloat = MarkerButton.side,
         target: AnyObject?, action: Selector) {
        self.marker = marker
        self.importedIcon = icon
        super.init(frame: .zero)
        self.target = target
        self.action = action
        setButtonType(.pushOnPushOff)
        isBordered = false
        if let cell = cell as? NSButtonCell {
            cell.highlightsBy = []
            cell.showsStateBy = [.contentsCellMask]
        }

        let name = icon?.name ?? TopicMarkerGroup.name(for: marker)
        title = ""
        toolTip = name
        setAccessibilityLabel(name)
        imagePosition = .imageOnly
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: side),
            heightAnchor.constraint(equalToConstant: side)
        ])
        updateArtwork()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyChrome(_ chrome: CanvasChrome) {
        self.chrome = chrome
        updateArtwork()
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateArtwork()
        needsDisplay = true
    }

    func setSelected(_ selected: Bool) {
        state = selected ? .on : .off
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let pressed = isEnabled && isHighlighted
        let selected = state == .on
        if pressed || selected || importedIcon != nil {
            let accent = chrome?.accent ?? .controlAccentColor
            let surface = chrome?.control ?? .controlBackgroundColor
            let rect = bounds.insetBy(dx: 0.75, dy: 0.75)
            let path = NSBezierPath(ovalIn: rect)
            surface.setFill()
            path.fill()
            if pressed {
                accent.withAlphaComponent(0.26).setFill()
                path.fill()
            }
            if selected {
                accent.setStroke()
                path.lineWidth = 1.5
                path.stroke()
            }
        }
        super.draw(dirtyRect)
    }

    private func updateArtwork() {
        if let importedIcon {
            let size = NSSize(width: 15, height: 15)
            image = importedIcon.image().map { NSImage(cgImage: $0, size: size) }
            alternateImage = image
            return
        }

        let marker = self.marker
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let foreground = (chrome?.text ?? .labelColor).cgColor
            let background = (chrome?.panel ?? .controlBackgroundColor).cgColor
            let accent = (chrome?.accent ?? .controlAccentColor).cgColor
            image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { rect in
                guard let context = NSGraphicsContext.current?.cgContext else { return false }
                MarkerArtwork.draw(marker, in: rect, foreground: foreground, background: background, themeColor: accent, context: context)
                return true
            }
            alternateImage = image
        }
    }
}
