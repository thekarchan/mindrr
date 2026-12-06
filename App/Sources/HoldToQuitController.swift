import AppKit

/// Controller that intercepts ⌘Q key combinations and requires holding to quit,
/// preventing accidental application termination.
///
/// Displays a centered translucent dark HUD pill ("Hold ⌘Q to Quit") when ⌘Q is pressed.
/// Holding ⌘Q for `holdDuration` terminates the app; releasing early keeps the prompt
/// briefly readable before smoothly fading it out.
@MainActor
final class HoldToQuitController: NSObject {
    static let shared = HoldToQuitController()

    private let holdDuration: TimeInterval = 1.0
    private let minimumVisibleDuration: TimeInterval = 1.2
    private let fadeOutDuration: TimeInterval = 0.25

    private var holdStartTime: Date?
    private var holdTimer: Timer?
    private var dismissTimer: Timer?
    private var isHolding = false
    private var activeKeyCode: UInt16?
    private var fadeGeneration: UInt64 = 0

    private var localEventMonitor: Any?
    private var resignActiveObserver: Any?

    #if DEBUG
    var terminationHandler: (() -> Void)?
    #endif

    private lazy var hudView = HoldToQuitHUDView(frame: NSRect(x: 0, y: 0, width: 350, height: 70))

    private lazy var panel: NSPanel = {
        let p = NSPanel(
            contentRect: hudView.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        p.isFloatingPanel = true
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.contentView = hudView
        return p
    }()

    private override init() {
        super.init()
    }

    /// Starts monitoring local key events for ⌘Q.
    func startMonitoring() {
        guard localEventMonitor == nil else { return }

        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            return self.handleEvent(event)
        }

        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cancelHold()
            }
        }
    }

    /// Stops monitoring local events.
    func stopMonitoring() {
        if let monitor = localEventMonitor {
            NSEvent.removeMonitor(monitor)
            localEventMonitor = nil
        }
        if let observer = resignActiveObserver {
            NotificationCenter.default.removeObserver(observer)
            resignActiveObserver = nil
        }
        cancelHold()
    }

    private func handleEvent(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .keyDown:
            let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let isQ = event.charactersIgnoringModifiers?.lowercased() == "q" || event.keyCode == 12

            if modifiers == [.command] && isQ {
                if !isHolding {
                    activeKeyCode = event.keyCode
                    startHold()
                }
                // Consume keyDown so default menu item keyEquivalent is not triggered immediately
                return nil
            }

        case .keyUp:
            guard isHolding else { break }
            let matchesKeyCode = activeKeyCode.map { event.keyCode == $0 } ?? false
            let isQ = matchesKeyCode || event.charactersIgnoringModifiers?.lowercased() == "q"
            if isQ {
                releaseHold()
            }

        case .flagsChanged:
            if isHolding && !event.modifierFlags.contains(.command) {
                releaseHold()
            }

        default:
            break
        }

        return event
    }

    /// Starts the hold-to-quit sequence and displays the HUD prompt.
    private func startHold() {
        guard !isHolding else { return }
        isHolding = true
        holdStartTime = Date()
        fadeGeneration &+= 1

        holdTimer?.invalidate()
        dismissTimer?.invalidate()
        dismissTimer = nil

        let message = String(localized: "Hold ⌘Q to Quit")
        let size = hudView.preferredSize(for: message)
        hudView.message = message
        panel.setContentSize(size)
        updatePanelPosition()

        let wasVisible = panel.isVisible && panel.alphaValue > 0.05
        if !wasVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.08
                self.panel.animator().alphaValue = 1.0
            }
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.05
                self.panel.animator().alphaValue = 1.0
            }
            panel.orderFrontRegardless()
        }

        let timer = Timer(timeInterval: holdDuration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.completeHold()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        holdTimer = timer
    }

    /// Cancels the hold timer when the user releases ⌘Q early, keeping the prompt
    /// visible long enough to be read before fading out.
    private func releaseHold() {
        guard isHolding else { return }
        isHolding = false
        activeKeyCode = nil
        holdTimer?.invalidate()
        holdTimer = nil

        let elapsed = holdStartTime.map { Date().timeIntervalSince($0) } ?? 0
        holdStartTime = nil
        let remainingVisible = max(0.15, minimumVisibleDuration - elapsed)

        dismissTimer?.invalidate()
        let timer = Timer(timeInterval: remainingVisible, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.fadeOutPanel()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        dismissTimer = timer
    }

    /// Immediately cancels active hold and hides the HUD (used on app deactivation / teardown).
    func cancelHold() {
        isHolding = false
        activeKeyCode = nil
        holdStartTime = nil
        holdTimer?.invalidate()
        holdTimer = nil
        dismissTimer?.invalidate()
        dismissTimer = nil
        fadeGeneration &+= 1

        if panel.isVisible {
            panel.alphaValue = 0
            panel.orderOut(nil)
        }
    }

    private func fadeOutPanel() {
        guard !isHolding else { return }
        dismissTimer?.invalidate()
        dismissTimer = nil
        fadeGeneration &+= 1
        let generation = fadeGeneration

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = fadeOutDuration
            self.panel.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isHolding, self.fadeGeneration == generation else { return }
                self.panel.orderOut(nil)
            }
        })
    }

    /// Completes the hold sequence and terminates the application.
    private func completeHold() {
        guard isHolding else { return }
        isHolding = false
        activeKeyCode = nil
        holdStartTime = nil
        holdTimer?.invalidate()
        holdTimer = nil
        dismissTimer?.invalidate()
        dismissTimer = nil

        #if DEBUG
        if let handler = terminationHandler {
            handler()
            return
        }
        #endif

        NSApp.terminate(nil)
    }

    private func updatePanelPosition() {
        let panelSize = panel.frame.size
        let targetWindow = [NSApp.mainWindow, NSApp.keyWindow]
            .compactMap { $0 }
            .first { $0.isVisible && $0.frame.width >= panelSize.width && $0.frame.height >= panelSize.height }

        if let window = targetWindow {
            let windowRect = window.frame
            var origin = NSPoint(
                x: round(windowRect.midX - panelSize.width / 2),
                y: round(windowRect.midY - panelSize.height / 2)
            )
            if let visible = window.screen?.visibleFrame {
                origin.x = min(max(origin.x, visible.minX + 12), visible.maxX - panelSize.width - 12)
                origin.y = min(max(origin.y, visible.minY + 12), visible.maxY - panelSize.height - 12)
            }
            panel.setFrameOrigin(origin)
        } else if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(
                x: round(visible.midX - panelSize.width / 2),
                y: round(visible.midY - panelSize.height / 2)
            ))
        } else {
            panel.center()
        }
    }
}

/// Chrome-style translucent dark rounded rectangle HUD displaying "Hold ⌘Q to Quit".
private final class HoldToQuitHUDView: NSView {
    private static let minWidth: CGFloat = 350
    private static let height: CGFloat = 70
    private static let horizontalPadding: CGFloat = 36
    private static let cornerRadius: CGFloat = 16
    private static let messageFont = NSFont.boldSystemFont(ofSize: 24)

    var message: String = "" {
        didSet {
            if message != oldValue {
                needsDisplay = true
            }
        }
    }

    func preferredSize(for text: String) -> NSSize {
        let textWidth = (text as NSString).size(withAttributes: Self.textAttributes).width
        return NSSize(
            width: max(Self.minWidth, ceil(textWidth) + Self.horizontalPadding * 2),
            height: Self.height
        )
    }

    private static let textAttributes: [NSAttributedString.Key: Any] = {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 2

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail

        return [
            .font: messageFont,
            .foregroundColor: NSColor.white,
            .shadow: shadow,
            .paragraphStyle: paragraph
        ]
    }()

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.2, alpha: 0.75).setFill()
        NSBezierPath(
            roundedRect: bounds,
            xRadius: Self.cornerRadius,
            yRadius: Self.cornerRadius
        ).fill()

        guard !message.isEmpty else { return }
        let nsMessage = message as NSString
        let size = nsMessage.size(withAttributes: Self.textAttributes)
        let font = Self.messageFont
        // Vertically center the cap-height optical box within bounds.
        let baselineOffset = (bounds.height - font.capHeight) / 2 + font.descender
        let textRect = NSRect(
            x: round((bounds.width - size.width) / 2),
            y: round(baselineOffset),
            width: ceil(size.width),
            height: ceil(size.height)
        )
        nsMessage.draw(in: textRect, withAttributes: Self.textAttributes)
    }
}
