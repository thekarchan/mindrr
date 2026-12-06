import AppKit
import MindKit

/// Bordered badge container positioned over the relationship line midpoint for in-place label editing.
final class RelationshipLabelContainerView: NSView {
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.borderWidth = 1.0
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateAppearance(backgroundHex: String, borderHex: String) {
        if let bg = HexColor.cgColor(backgroundHex) {
            layer?.backgroundColor = bg
        }
        if let border = HexColor.cgColor(borderHex) {
            layer?.borderColor = border
        }
    }
}

/// In-canvas text view for editing relationship labels directly on the connecting line without modal dialogs.
final class RelationshipEditorTextView: NSTextView, NSTextViewDelegate {
    weak var canvasView: NSView?

    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?
    var onTextChange: ((String) -> Void)?

    init(frame: NSRect, font: NSFont, textColor: NSColor) {
        let container = NSTextContainer(containerSize: NSSize(width: frame.width, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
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
        self.drawsBackground = false
        self.backgroundColor = .clear
        self.isRichText = false
        self.allowsUndo = false
        self.isHorizontallyResizable = false
        self.isVerticallyResizable = false
        self.autoresizingMask = []
        self.textContainerInset = NSSize(width: 4, height: 2)
        self.alignment = .center
        self.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }

    // MARK: - Text Change Handling

    private var lastReportedText: String?

    override var string: String {
        get { super.string }
        set {
            super.string = newValue
            lastReportedText = newValue
        }
    }

    override func didChangeText() {
        super.didChangeText()
        notifyTextChangeIfNeeded()
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        notifyTextChangeIfNeeded()
    }

    override func unmarkText() {
        super.unmarkText()
        notifyTextChangeIfNeeded()
    }

    // MARK: - NSTextViewDelegate

    func textDidChange(_ notification: Notification) {
        notifyTextChangeIfNeeded()
    }

    private func notifyTextChangeIfNeeded() {
        let current = self.string
        guard current != lastReportedText else { return }
        lastReportedText = current
        onTextChange?(current)
    }

    // MARK: - Key Handling

    @objc func undo(_ sender: Any?) {
        (canvasView as? MindrrCanvasView)?.undo(sender)
    }

    @objc func redo(_ sender: Any?) {
        (canvasView as? MindrrCanvasView)?.redo(sender)
    }

    override func keyDown(with event: NSEvent) {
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

        if event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 48 { // Return / Enter / Tab
            onCommit?()
            return
        }

        super.keyDown(with: event)
    }
}
