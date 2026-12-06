import AppKit

/// Shows a spectrum above the native well, which owns color picking and drag-and-drop.
final class SpectrumColorPicker: NSView {
    static let diameter: CGFloat = 18

    let well = NSColorWell(style: .minimal)
    private let swatch = SpectrumSwatch()

    var isEnabled: Bool {
        get { well.isEnabled }
        set {
            well.isEnabled = newValue
            swatch.alphaValue = newValue ? 1 : 0.45
        }
    }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        well.translatesAutoresizingMaskIntoConstraints = false
        well.alphaValue = 0.015
        swatch.translatesAutoresizingMaskIntoConstraints = false
        addSubview(well)
        addSubview(swatch, positioned: .above, relativeTo: well)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.diameter),
            heightAnchor.constraint(equalToConstant: Self.diameter),
            well.leadingAnchor.constraint(equalTo: leadingAnchor),
            well.trailingAnchor.constraint(equalTo: trailingAnchor),
            well.topAnchor.constraint(equalTo: topAnchor),
            well.bottomAnchor.constraint(equalTo: bottomAnchor),
            swatch.leadingAnchor.constraint(equalTo: leadingAnchor),
            swatch.trailingAnchor.constraint(equalTo: trailingAnchor),
            swatch.topAnchor.constraint(equalTo: topAnchor),
            swatch.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func applyChrome(_ chrome: CanvasChrome) {
        swatch.chrome = chrome
        swatch.needsDisplay = true
    }

    func setSelected(_ selected: Bool) {
        guard swatch.isSelected != selected else { return }
        swatch.isSelected = selected
        swatch.needsDisplay = true
    }
}

private final class SpectrumSwatch: NSView {
    private static let spectrum = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: (0...6).map { step in
            NSColor(hue: CGFloat(step) / 6, saturation: 0.78, brightness: 0.95, alpha: 1).cgColor
        } as CFArray,
        locations: nil
    )

    var chrome: CanvasChrome?
    var isSelected = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let gradient = Self.spectrum else { return }
        if isSelected {
            let ringRect = bounds.insetBy(dx: 0.75, dy: 0.75)
            let ringPath = NSBezierPath(ovalIn: ringRect)
            ringPath.lineWidth = 1.5
            (chrome?.accent ?? .controlAccentColor).setStroke()
            ringPath.stroke()
        }

        let discInset: CGFloat = isSelected ? 3.25 : 0.5
        let discRect = bounds.insetBy(dx: discInset, dy: discInset)
        context.saveGState()
        context.addEllipse(in: discRect)
        context.clip()
        CGContextDrawConicGradient(context, gradient, CGPoint(x: bounds.midX, y: bounds.midY), 0)
        context.restoreGState()

        let rimPath = NSBezierPath(ovalIn: discRect)
        rimPath.lineWidth = isSelected ? 0.75 : 1.0
        (chrome?.separator ?? .separatorColor).setStroke()
        rimPath.stroke()
    }
}
