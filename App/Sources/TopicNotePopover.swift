import AppKit
import MindKit

/// Custom text view for topic note editing with keyboard shortcut and placeholder support.
private final class NoteTextView: NSTextView {
    private let draftUndoManager = UndoManager()

    var placeholderString: String = "" {
        didSet { needsDisplay = true }
    }
    var placeholderColor: NSColor = .placeholderTextColor {
        didSet { needsDisplay = true }
    }

    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?
    var onTextChange: ((String) -> Void)?

    override var undoManager: UndoManager? { draftUndoManager }

    func loadDraft(_ note: String) {
        string = note
        draftUndoManager.removeAllActions()
        needsDisplay = true
    }

    override func didChangeText() {
        super.didChangeText()
        onTextChange?(string)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholderString.isEmpty else { return }
        let inset = textContainerInset
        let padding = textContainer?.lineFragmentPadding ?? 5
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font ?? .systemFont(ofSize: 13),
            .foregroundColor: placeholderColor
        ]
        let rect = NSRect(
            x: inset.width + padding,
            y: inset.height,
            width: max(0, bounds.width - (inset.width + padding) * 2),
            height: max(0, bounds.height - inset.height * 2)
        )
        (placeholderString as NSString).draw(in: rect, withAttributes: attrs)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if hasMarkedText() {
            return false
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command && event.keyCode == 36 { // ⌘Return
            onCommit?()
            return true
        }
        if flags.isEmpty && event.keyCode == 53 { // Esc
            onCancel?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

/// Primary accent capsule button for committing note edits.
private final class NotePrimaryButton: NSButton {
    var fillColor: NSColor = .controlAccentColor {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        bezelStyle = .regularSquare
        controlSize = .small
        font = .systemFont(ofSize: 11, weight: .semibold)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        let titleFont = font ?? .systemFont(ofSize: 11, weight: .semibold)
        let titleWidth = (title as NSString).size(withAttributes: [.font: titleFont]).width
        return NSSize(width: max(56, ceil(titleWidth) + 24), height: CanvasSegmentedControl.minimumHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        let path = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        let activeFill = isHighlighted ? fillColor.blended(withFraction: 0.15, of: .black) ?? fillColor : fillColor
        activeFill.setFill()
        path.fill()

        let titleFont = font ?? .systemFont(ofSize: 11, weight: .semibold)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributed = NSAttributedString(string: title, attributes: [
            .font: titleFont,
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph
        ])
        let size = attributed.size()
        let rect = NSRect(
            x: bounds.minX + 6,
            y: round(bounds.midY - size.height / 2),
            width: max(0, bounds.width - 12),
            height: size.height
        )
        attributed.draw(in: rect)
    }
}

/// Lightweight in-canvas popover for quickly viewing and typing topic notes.
///
/// Anchored directly to the topic node or its note badge on the canvas, providing
/// an instantaneous, distraction-free editing experience with Command+Return to save.
final class TopicNotePopover: NSObject, NSPopoverDelegate {
    private static let horizontalInset: CGFloat = 14
    private static let verticalInset: CGFloat = 12
    private static let contentWidth: CGFloat = 310
    private static let contentHeight: CGFloat = 220

    private let popover = NSPopover()
    private let container = NSView(frame: NSRect(x: 0, y: 0, width: contentWidth, height: contentHeight))
    private let headerIcon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let editorCard = NSBox()
    private let textView = NoteTextView()
    private let scroll = NSScrollView()
    private let deleteButton = ChromeCapsuleButton()
    private let shortcutHintLabel = NSTextField(labelWithString: "⌘↵")
    private let doneButton = NotePrimaryButton()

    private weak var canvas: MindrrCanvasView?
    private var chrome: CanvasChrome?
    private var topicID: UUID?
    private var initialNote: String = ""
    private var isCancelled = false

    override init() {
        super.init()
        setupPopover()
        reloadLanguage()
    }

    private func setupPopover() {
        popover.behavior = .transient
        popover.animates = true
        popover.hasFullSizeContent = true
        popover.delegate = self

        let contentVC = NSViewController()
        container.wantsLayer = true

        // 1. Header (Note icon + Topic title preview)
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        headerIcon.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: nil)?
            .withSymbolConfiguration(symbolConfig)
        headerIcon.contentTintColor = .secondaryLabelColor
        headerIcon.setContentHuggingPriority(.required, for: .horizontal)

        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let headerStack = NSStackView(views: [headerIcon, titleLabel])
        headerStack.orientation = .horizontal
        headerStack.alignment = .centerY
        headerStack.spacing = 6
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(headerStack)

        // 2. Editor Card View (NSBox prevents NSScrollView.updateLayer from clearing the border)
        editorCard.boxType = .custom
        editorCard.titlePosition = .noTitle
        editorCard.cornerRadius = 8
        editorCard.borderWidth = 1
        editorCard.borderColor = .separatorColor
        editorCard.fillColor = .textBackgroundColor
        editorCard.contentViewMargins = .zero
        editorCard.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(editorCard)

        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false

        textView.font = .systemFont(ofSize: 13)
        textView.textColor = .textColor
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.onCommit = { [weak self] in
            self?.commitChanges()
            self?.popover.close()
        }
        textView.onCancel = { [weak self] in
            self?.isCancelled = true
            self?.popover.close()
        }
        textView.onTextChange = { [weak self] current in
            self?.updateClearButtonVisibility(currentText: current)
        }

        scroll.documentView = textView
        scroll.focusRingType = .none
        textView.focusRingType = .none
        editorCard.contentView = scroll

        // 3. Bottom Action Bar
        let bottomBar = NSStackView()
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.orientation = .horizontal
        bottomBar.alignment = .centerY
        bottomBar.distribution = .fill
        bottomBar.spacing = 8

        deleteButton.target = self
        deleteButton.action = #selector(deleteNoteClicked(_:))

        shortcutHintLabel.font = .systemFont(ofSize: 12, weight: .regular)
        shortcutHintLabel.textColor = .secondaryLabelColor

        doneButton.keyEquivalent = "\r"
        doneButton.keyEquivalentModifierMask = [.command]
        doneButton.target = self
        doneButton.action = #selector(doneClicked(_:))

        bottomBar.addArrangedSubview(deleteButton)
        bottomBar.addArrangedSubview(NSView())
        bottomBar.addArrangedSubview(shortcutHintLabel)
        bottomBar.addArrangedSubview(doneButton)
        container.addSubview(bottomBar)

        let safeArea = container.safeAreaLayoutGuide
        let hInset = Self.horizontalInset
        let vInset = Self.verticalInset
        NSLayoutConstraint.activate([
            safeArea.widthAnchor.constraint(equalToConstant: Self.contentWidth),
            safeArea.heightAnchor.constraint(equalToConstant: Self.contentHeight),

            headerStack.topAnchor.constraint(equalTo: safeArea.topAnchor, constant: vInset),
            headerStack.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: hInset),
            headerStack.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -hInset),

            editorCard.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 8),
            editorCard.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: hInset),
            editorCard.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -hInset),
            editorCard.bottomAnchor.constraint(equalTo: bottomBar.topAnchor, constant: -10),

            scroll.topAnchor.constraint(equalTo: editorCard.topAnchor, constant: 1),
            scroll.leadingAnchor.constraint(equalTo: editorCard.leadingAnchor, constant: 1),
            scroll.trailingAnchor.constraint(equalTo: editorCard.trailingAnchor, constant: -1),
            scroll.bottomAnchor.constraint(equalTo: editorCard.bottomAnchor, constant: -1),

            bottomBar.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: hInset),
            bottomBar.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -hInset),
            bottomBar.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -vInset),
            bottomBar.heightAnchor.constraint(equalToConstant: CanvasSegmentedControl.minimumHeight)
        ])

        contentVC.view = container
        popover.contentViewController = contentVC
    }

    func reloadLanguage() {
        deleteButton.title = String(localized: "Clear")
        doneButton.title = String(localized: "Done")
        shortcutHintLabel.stringValue = "⌘Return"
        doneButton.toolTip = String(localized: "⌘Return Save")
        textView.placeholderString = String(localized: "Add Note…")
    }

    func applyChrome(_ chrome: CanvasChrome) {
        self.chrome = chrome
        container.layer?.backgroundColor = chrome.panel.cgColor
        headerIcon.contentTintColor = chrome.secondaryText
        titleLabel.textColor = chrome.text
        editorCard.fillColor = chrome.control.withAlphaComponent(0.55)
        editorCard.borderColor = chrome.separator
        textView.textColor = chrome.text
        textView.insertionPointColor = chrome.accent
        textView.placeholderColor = chrome.secondaryText.withAlphaComponent(0.55)
        deleteButton.applyChrome(chrome)
        shortcutHintLabel.textColor = chrome.secondaryText.withAlphaComponent(0.75)
        doneButton.fillColor = chrome.selectedControl
    }

    private func updateClearButtonVisibility(currentText: String) {
        let hasCurrent = !currentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasInitial = !initialNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        deleteButton.isHidden = !hasCurrent && !hasInitial
    }

    func show(
        for topic: Topic,
        relativeTo positioningRect: NSRect,
        of view: NSView,
        in canvas: MindrrCanvasView,
        preferredEdge: NSRectEdge = .maxX
    ) {
        if popover.isShown {
            if topicID == topic.id {
                focusEditor()
                return
            }
            commitChanges()
            popover.close()
        }

        self.canvas = canvas
        self.topicID = topic.id
        self.initialNote = topic.note ?? ""
        self.isCancelled = false

        titleLabel.stringValue = topic.title.plain.isEmpty ? String(localized: "Untitled Topic") : topic.title.plain
        textView.loadDraft(initialNote)
        updateClearButtonVisibility(currentText: initialNote)

        popover.appearance = view.effectiveAppearance
        popover.show(relativeTo: positioningRect, of: view, preferredEdge: preferredEdge)

        focusEditor()
        DispatchQueue.main.async { [weak self] in
            self?.focusEditor()
        }
    }

    func popoverDidShow(_ notification: Notification) {
        focusEditor()
    }

    private func focusEditor() {
        guard let window = popover.contentViewController?.view.window else { return }
        window.makeKey()
        window.makeFirstResponder(textView)
        if textView.string.isEmpty {
            textView.setSelectedRange(NSRange(location: 0, length: 0))
        } else {
            textView.selectAll(nil)
        }
    }

    func close(commit: Bool = true) {
        guard popover.isShown else { return }
        if commit { commitChanges() } else { isCancelled = true }
        popover.close()
    }

    @objc private func doneClicked(_ sender: Any?) {
        close()
    }

    @objc private func deleteNoteClicked(_ sender: Any?) {
        textView.string = ""
        commitChanges()
        popover.close()
    }

    private func commitChanges() {
        guard !isCancelled, let canvas, let topicID else { return }
        let currentText = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        if currentText == initialNote.trimmingCharacters(in: .whitespacesAndNewlines) {
            return
        }

        initialNote = currentText
        let newNote = currentText.isEmpty ? nil : currentText
        canvas.performMutation(name: String(localized: "Edit Note")) { sheet in
            sheet.updateTopic(withID: topicID) { topic in
                topic.note = newNote
            }
        }
        canvas.needsDisplay = true
    }

    func popoverDidClose(_ notification: Notification) {
        commitChanges()
    }
}
