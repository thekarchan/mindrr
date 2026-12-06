import AppKit

/// Shows the canvas scale transiently while zooming and lets the user return to actual size in place.
final class CanvasZoomIndicator: NSButton {
    private static let visibleDuration: TimeInterval = 1.2
    private static let fadeDuration: TimeInterval = 0.2
    private var displayedPercent: Int?
    private var hideWorkItem: DispatchWorkItem?
    private var fadeGeneration = 0

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        controlSize = .small
        font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        reloadLanguage()
        isHidden = true
        alphaValue = 0
        display(scale: 1)
    }

    func reloadLanguage() {
        toolTip = String(localized: "Double-click to reset zoom to 100%")
        setAccessibilityLabel(String(localized: "Zoom"))
        setAccessibilityHelp(toolTip)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not implemented")
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            performClick(nil)
        }
    }

    func applyChrome(_ chrome: CanvasChrome) {
        isBordered = false
        contentTintColor = chrome.text
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = chrome.control.cgColor
    }

    func display(scale: CGFloat) {
        let percent = Int((scale * 100).rounded())
        guard displayedPercent != percent else { return }
        displayedPercent = percent
        let text = (Double(percent) / 100).formatted(.percent.precision(.fractionLength(0)))
        title = text
        setAccessibilityValue(text)
    }

    func flash(scale: CGFloat) {
        display(scale: scale)
        hideWorkItem?.cancel()
        fadeGeneration += 1
        let generation = fadeGeneration
        isHidden = false
        alphaValue = 1

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.fadeGeneration == generation else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Self.fadeDuration
                self.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                guard let self, self.fadeGeneration == generation else { return }
                self.isHidden = true
            }
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.visibleDuration, execute: work)
    }
}
