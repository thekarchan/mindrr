import AppKit
import MindKit

/// Inline text editor layered directly over a topic node.
///
/// Implements `NSTextInputClient` via native `NSTextView` so that Chinese/Japanese IME
/// candidate windows, dictation, and system text gestures align accurately with the
/// text cursor regardless of canvas zoom level.
final class NodeEditorTextView: NSTextView, NSTextViewDelegate {
    weak var canvasView: NSView?

    var placeholderString: String = "" {
        didSet { needsDisplay = true }
    }
    var placeholderColor: NSColor = .placeholderTextColor {
        didSet { needsDisplay = true }
    }

    var onCommit: (() -> Void)?
    var onCommitChild: (() -> Void)?
    var onCancel: (() -> Void)?
    var onTextChange: ((String) -> Void)?
    var onNavigate: ((MindrrCanvasView.NavigationDirection) -> Void)?

    init(frame: NSRect, font: NSFont, textColor: NSColor) {
        let container = NSTextContainer(containerSize: NSSize(width: frame.width, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        container.lineFragmentPadding = 0

        let layoutManager = NSLayoutManager()
        layoutManager.addTextContainer(container)

        let textStorage = NSTextStorage()
        textStorage.addLayoutManager(layoutManager)

        super.init(frame: frame, textContainer: container)

        self.focusRingType = .none
        self.font = font
        self.textColor = textColor
        self.insertionPointColor = textColor
        self.drawsBackground = false
        self.backgroundColor = .clear
        self.isRichText = false
        self.allowsUndo = false // Undo is semantic at the Document level
        self.isHorizontallyResizable = false
        self.isVerticallyResizable = false
        self.autoresizingMask = []
        self.textContainerInset = .zero
        self.clipsToBounds = false
        self.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }

    func positionTitle(in rect: CGRect, baseline: CGFloat?, lineCount: Int, minX: CGFloat, maxX: CGFloat) {
        guard let manager = layoutManager, let container = textContainer else { return }

        func useWidth(_ width: CGFloat) {
            if container.containerSize.width != width {
                container.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
            }
        }

        func nativeLineCount() -> Int {
            var count = 0
            manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) { _, _, _, _, _ in
                count += 1
            }
            return count
        }

        var fitted = rect
        var textWidth = rect.width
        useWidth(rect.width)
        let availableWidth = max(rect.width, maxX - minX)
        // Core Text and TextKit can choose different fallback metrics for mixed scripts.
        // Prefer the available padding, then fit the unwrapped editor to the painted title's width.
        if lineCount > 0, nativeLineCount() > lineCount {
            var lower = rect.width
            var upper = availableWidth
            useWidth(upper)
            while upper < 10_000_000, nativeLineCount() > lineCount {
                lower = upper
                upper = min(10_000_000, ceil(upper * 1.25))
                useWidth(upper)
            }
            if nativeLineCount() <= lineCount {
                while upper - lower > 1 {
                    let trial = floor((lower + upper) / 2)
                    guard trial > lower else { break }
                    useWidth(trial)
                    if nativeLineCount() > lineCount { lower = trial } else { upper = trial }
                }
            }
            textWidth = upper
            fitted.size.width = min(upper, availableWidth)
            let extra = fitted.width - rect.width
            let adjustment: CGFloat = switch alignment {
            case .right: extra
            case .center: extra / 2
            default: 0
            }
            fitted.origin.x = max(minX, min(rect.minX - adjustment, maxX - fitted.width))
            useWidth(textWidth)
        }

        manager.ensureLayout(for: container)
        let glyphs = manager.glyphRange(for: container)
        if let baseline, glyphs.length > 0 {
            let first = glyphs.location
            let line = manager.lineFragmentRect(forGlyphAt: first, effectiveRange: nil)
            fitted.origin.y = baseline - textContainerOrigin.y - line.minY - manager.location(forGlyphAt: first).y
        }
        fitted.size.height = max(rect.height, ceil(manager.usedRect(for: container).maxY))
        // Reserve 2pt trailing room in view bounds (without altering containerSize.width)
        // so the insertion-point caret at the end of text is never clipped.
        let caretAllowance: CGFloat = 2
        fitted.size.width += caretAllowance
        frame = fitted
        bounds = CGRect(x: 0, y: 0, width: textWidth + caretAllowance, height: fitted.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !hasMarkedText(), !placeholderString.isEmpty else { return }
        let inset = textContainerInset
        let padding = textContainer?.lineFragmentPadding ?? 0
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font ?? .systemFont(ofSize: 13),
            .foregroundColor: placeholderColor,
            .paragraphStyle: paragraph
        ]
        let rect = NSRect(
            x: inset.width + padding,
            y: inset.height,
            width: max(0, bounds.width - (inset.width + padding) * 2),
            height: max(0, bounds.height - inset.height * 2)
        )
        (placeholderString as NSString).draw(in: rect, withAttributes: attrs)
    }

    // MARK: - Text Change Handling

    private var lastReportedText: String?

    override var font: NSFont? {
        didSet {
            guard let font else { return }
            typingAttributes[.font] = font
            let len = (string as NSString).length
            if len > 0 {
                textStorage?.addAttribute(.font, value: font, range: NSRange(location: 0, length: len))
            }
        }
    }

    override var string: String {
        get { super.string }
        set {
            super.string = newValue
            lastReportedText = newValue
            if let font = self.font {
                let len = (newValue as NSString).length
                if len > 0 {
                    textStorage?.addAttribute(.font, value: font, range: NSRange(location: 0, length: len))
                }
                typingAttributes[.font] = font
            }
        }
    }

    override func didChangeText() {
        super.didChangeText()
        notifyTextChangeIfNeeded()
        needsDisplay = true
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        notifyTextChangeIfNeeded()
        needsDisplay = true
    }

    override func unmarkText() {
        super.unmarkText()
        notifyTextChangeIfNeeded()
        needsDisplay = true
    }

    // MARK: - NSTextViewDelegate

    func textDidChange(_ notification: Notification) {
        notifyTextChangeIfNeeded()
    }

    func textDidEndEditing(_ notification: Notification) {
        onCommit?()
    }

    private func notifyTextChangeIfNeeded() {
        let current = self.string
        guard current != lastReportedText else { return }
        lastReportedText = current
        onTextChange?(current)
    }

    // MARK: - Clipboard

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(NSText.paste(_:)) {
            let pasteboard = NSPasteboard.general
            if pasteboard.availableType(from: [MindrrCanvasView.topicsPasteboardType]) != nil
                || (canvasView as? MindrrCanvasView)?.canPasteImage(from: pasteboard) == true {
                return true
            }
        }
        return super.validateUserInterfaceItem(item)
    }

    override func paste(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        let canvas = canvasView as? MindrrCanvasView
        if pasteboard.availableType(from: [MindrrCanvasView.topicsPasteboardType]) != nil
            || canvas?.canPasteImage(from: pasteboard) == true {
            canvas?.commitEditing()
            canvas?.paste(sender)
            return
        }

        if let str = pasteboard.string(forType: .string) {
            let lines = str.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            if lines.count > 1 {
                canvas?.commitEditing()
                canvas?.paste(sender)
                return
            }
        }

        super.paste(sender)
    }

    @objc func undo(_ sender: Any?) {
        (canvasView as? MindrrCanvasView)?.undo(sender)
    }

    @objc func redo(_ sender: Any?) {
        (canvasView as? MindrrCanvasView)?.redo(sender)
    }

    // MARK: - Key Handling

    override func keyDown(with event: NSEvent) {
        // Allow Chinese/Japanese IME composition without intercepting Return/Space/Tab
        if hasMarkedText() {
            super.keyDown(with: event)
            return
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == [.command, .shift] && event.charactersIgnoringModifiers?.lowercased() == "z" {
            (canvasView as? MindrrCanvasView)?.redo(nil)
            return
        }
        if flags == .command {
            if event.charactersIgnoringModifiers == "z" {
                (canvasView as? MindrrCanvasView)?.undo(nil)
                return
            } else if event.charactersIgnoringModifiers == "y" {
                (canvasView as? MindrrCanvasView)?.redo(nil)
                return
            }
        }

        if event.keyCode == 53 { // Esc
            onCancel?()
            return
        }

        if event.keyCode == 48 { // Tab: commit & create child subtopic
            onCommitChild?()
            return
        }

        if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter (Main or Numpad)
            if flags.contains(.shift) || flags.contains(.option) || flags.contains(.control) {
                // Shift+Enter / Option+Enter / Control+Enter: line break inside topic
                insertNewline(nil)
            } else if !event.isARepeat {
                onCommit?()
            }
            return
        }

        if flags.intersection([.command, .option, .control, .shift]).isEmpty {
            let totalLength = (string as NSString).length
            let isAllSelected = totalLength > 0 && selectedRange() == NSRange(location: 0, length: totalLength)

            if string.isEmpty, let onNavigate {
                switch event.charactersIgnoringModifiers {
                case "\u{F700}":
                    onNavigate(.up)
                    return
                case "\u{F701}":
                    onNavigate(.down)
                    return
                case "\u{F702}":
                    onNavigate(.left)
                    return
                case "\u{F703}":
                    onNavigate(.right)
                    return
                default:
                    break
                }
            } else if isAllSelected {
                switch event.charactersIgnoringModifiers {
                case "\u{F700}":
                    onNavigate?(.up)
                    return
                case "\u{F701}":
                    onNavigate?(.down)
                    return
                case "\u{F702}":
                    let startRange = NSRange(location: 0, length: 0)
                    setSelectedRange(startRange)
                    scrollRangeToVisible(startRange)
                    updateInsertionPointStateAndRestartTimer(true)
                    needsDisplay = true
                    return
                case "\u{F703}":
                    let endRange = NSRange(location: totalLength, length: 0)
                    setSelectedRange(endRange)
                    scrollRangeToVisible(endRange)
                    updateInsertionPointStateAndRestartTimer(true)
                    needsDisplay = true
                    return
                default:
                    break
                }
            }
        }

        super.keyDown(with: event)
    }
}
