import AppKit

final class InspectorDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// Hosts the active panel beside the canvas.
final class MindrrInspectorView: NSView {
    enum Panel {
        case style
        case markers
    }

    private static let minimumCornerRadius: CGFloat = 14
    private var panel: Panel = .style
    private var styleView: StyleInspectorView?
    private var markerView: MarkerInspectorView?
    private var chrome: CanvasChrome?

    init() {
        super.init(frame: .zero)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @available(macOS 27.0, *)
    override var cornerConfiguration: NSViewCornerConfiguration? {
        .uniformCorners(radius: .containerConcentric(Self.minimumCornerRadius))
    }

    @available(macOS 27.0, *)
    override func viewDidChangeEffectiveCornerRadii() {
        super.viewDidChangeEffectiveCornerRadii()
        layer?.cornerRadius = effectiveCornerRadii?.topRight ?? Self.minimumCornerRadius
        updateShadow()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateShadow()
    }

    override func layout() {
        super.layout()
        if bounds.width > 0 && bounds.height > 0 {
            layer?.shadowPath = CGPath(
                roundedRect: bounds,
                cornerWidth: layer?.cornerRadius ?? Self.minimumCornerRadius,
                cornerHeight: layer?.cornerRadius ?? Self.minimumCornerRadius,
                transform: nil
            )
        }
    }

    private func setupViews() {
        wantsLayer = true
        layer?.cornerRadius = Self.minimumCornerRadius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1.0
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.masksToBounds = false
        updateShadow()
    }

    private func updateShadow() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = isDark ? 0.35 : 0.12
        layer?.shadowRadius = 8
        layer?.shadowOffset = CGSize(width: -2, height: -2)
    }

    private func attach(_ view: NSView) {
        view.wantsLayer = true
        view.layer?.cornerRadius = Self.minimumCornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
    }

    func isShowing(_ panel: Panel) -> Bool {
        !isHidden && self.panel == panel
    }

    func prepare(_ panel: Panel, canvas: MindrrCanvasView?) {
        self.panel = panel
        switch panel {
        case .style:
            if styleView == nil {
                let view = StyleInspectorView()
                attach(view)
                if let chrome { view.applyChrome(chrome) }
                styleView = view
            }
        case .markers:
            if markerView == nil {
                let view = MarkerInspectorView()
                attach(view)
                if let chrome { view.applyChrome(chrome) }
                markerView = view
            }
        }
        styleView?.isHidden = panel != .style
        markerView?.isHidden = panel != .markers
        updateActivePanel(canvas: canvas)
    }

    func reloadLanguage(canvas: MindrrCanvasView?) {
        styleView?.removeFromSuperview()
        markerView?.removeFromSuperview()
        styleView = nil
        markerView = nil
        if !isHidden { prepare(panel, canvas: canvas) }
    }

    func applyChrome(_ chrome: CanvasChrome) {
        self.chrome = chrome
        layer?.backgroundColor = chrome.panel.cgColor
        layer?.borderColor = chrome.separator.cgColor
        updateShadow()
        styleView?.applyChrome(chrome)
        markerView?.applyChrome(chrome)
    }

    func update(canvas: MindrrCanvasView?) {
        if !isHidden { updateActivePanel(canvas: canvas) }
    }

    private func updateActivePanel(canvas: MindrrCanvasView?) {
        switch panel {
        case .style: styleView?.update(canvas: canvas)
        case .markers: markerView?.update(canvas: canvas)
        }
    }

    func scrollToCanvasSettings() {
        styleView?.scrollToCanvasSettings()
    }
}
