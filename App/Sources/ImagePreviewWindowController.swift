import AppKit

private final class ImagePreviewWindow: NSWindow {
    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        close()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53 {
            close()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            close()
            return
        }
        super.keyDown(with: event)
    }
}

/// Floating preview window for viewing topic image attachments at full resolution.
final class ImagePreviewWindowController: NSWindowController, NSWindowDelegate {
    static let shared = ImagePreviewWindowController()

    private var imageView: NSImageView!
    private var scrollView: NSScrollView!
    private var currentImage: NSImage?
    private var currentZoom: CGFloat = 1.0

    convenience init() {
        let window = ImagePreviewWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "Image Preview")
        window.center()
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("MapletImagePreviewWindow")

        self.init(window: window)
        window.delegate = self
        setupUI()
    }

    private func setupUI() {
        guard let window = self.window else { return }

        let container = NSView(frame: window.contentLayoutRect)
        container.autoresizingMask = [.width, .height]
        window.contentView = container

        let scroll = NSScrollView(frame: container.bounds)
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.25
        scroll.maxMagnification = 5.0
        scroll.backgroundColor = NSColor.underPageBackgroundColor

        let iv = NSImageView()
        iv.imageScaling = .scaleProportionallyUpOrDown
        iv.animates = true
        scroll.documentView = iv

        container.addSubview(scroll)
        self.scrollView = scroll
        self.imageView = iv
    }

    func show(image: NSImage, title: String) {
        self.currentImage = image
        self.currentZoom = 1.0
        guard let window = self.window else { return }

        let pixelWidth = Int(image.representations.first?.pixelsWide ?? Int(image.size.width))
        let pixelHeight = Int(image.representations.first?.pixelsHigh ?? Int(image.size.height))
        let displayTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = displayTitle.isEmpty ? String(localized: "Image Preview") : displayTitle
        window.title = "\(prefix) — \(pixelWidth) × \(pixelHeight)"

        // Size image view
        let screenRect = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let maxW = screenRect.width * 0.8
        let maxH = screenRect.height * 0.8

        let origW = max(32, image.size.width)
        let origH = max(32, image.size.height)
        let targetW = min(maxW, max(400, origW))
        let targetH = min(maxH, max(300, origH))

        imageView.image = image
        imageView.frame = NSRect(x: 0, y: 0, width: origW, height: origH)
        scrollView.magnification = 1.0

        // Center on screen if not already visible
        if !window.isVisible {
            let winX = screenRect.midX - targetW / 2
            let winY = screenRect.midY - targetH / 2
            window.setFrame(NSRect(x: winX, y: winY, width: targetW, height: targetH), display: true)
        }

        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(window)
        NSApp.activate(ignoringOtherApps: true)
    }

    override func cancelOperation(_ sender: Any?) {
        close()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            close()
            return
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command {
            switch event.charactersIgnoringModifiers {
            case "+", "=":
                scrollView.magnification = min(5.0, scrollView.magnification * 1.25)
                return
            case "-", "_":
                scrollView.magnification = max(0.25, scrollView.magnification / 1.25)
                return
            case "0":
                scrollView.magnification = 1.0
                return
            default:
                break
            }
        }

        super.keyDown(with: event)
    }
}
