import AppKit
import UniformTypeIdentifiers

/// Lets users review and select diagnostics in Settings with the standard Mac text commands.
final class DiagnosticLogView: NSView {
    private let dayPicker = NSPopUpButton()
    private let exportButton = NSButton()
    private let text = NSTextView()
    private let store: DiagnosticLogStore
    private var days: [Int] = []
    private var preferredDay: Int?
    private var revision: DiagnosticLogStore.HistoryRevision?
    private var refreshTimer: Timer?
    private var refreshTask: Task<Void, Never>?
    private var isExporting = false

    init(store: DiagnosticLogStore = .shared) {
        self.store = store
        super.init(frame: .zero)

        let description = NSTextField(wrappingLabelWithString: String(localized: "Logs stay on this Mac and are automatically cleared after 30 days. Times are shown in UTC."))
        description.font = .systemFont(ofSize: 12)
        description.textColor = .secondaryLabelColor

        dayPicker.setAccessibilityLabel(String(localized: "Log Date"))
        dayPicker.target = self
        dayPicker.action = #selector(selectDay)
        dayPicker.isEnabled = false
        dayPicker.translatesAutoresizingMaskIntoConstraints = false
        dayPicker.widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true

        exportButton.title = String(localized: "Export Logs")
        exportButton.target = self
        exportButton.action = #selector(exportLogs)
        exportButton.bezelStyle = .rounded
        exportButton.isEnabled = false

        let controls = NSStackView(views: [dayPicker, NSView(), exportButton])
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.distribution = .fill

        let logCard = NSBox()
        logCard.boxType = .custom
        logCard.titlePosition = .noTitle
        logCard.cornerRadius = 10
        logCard.borderWidth = 1
        logCard.borderColor = .separatorColor
        logCard.fillColor = .textBackgroundColor
        logCard.contentViewMargins = .zero
        logCard.translatesAutoresizingMaskIntoConstraints = false

        let scroll = DiagnosticLogScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = text

        let cardContent = NSView()
        cardContent.translatesAutoresizingMaskIntoConstraints = false
        cardContent.addSubview(scroll)
        logCard.contentView = cardContent

        text.isEditable = false
        text.isSelectable = true
        text.isRichText = false
        text.drawsBackground = false
        text.usesFindBar = true
        text.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        text.textContainerInset = NSSize(width: 10, height: 10)
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.setAccessibilityLabel(String(localized: "Diagnostic Logs"))

        let stack = NSStackView(views: [description, controls, logCard])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let inset = PageLayout.spacing
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
            description.widthAnchor.constraint(equalTo: stack.widthAnchor),
            controls.widthAnchor.constraint(equalTo: stack.widthAnchor),
            logCard.widthAnchor.constraint(equalTo: stack.widthAnchor),
            logCard.heightAnchor.constraint(greaterThanOrEqualToConstant: 230),
            scroll.topAnchor.constraint(equalTo: cardContent.topAnchor, constant: 2),
            scroll.leadingAnchor.constraint(equalTo: cardContent.leadingAnchor, constant: 2),
            scroll.trailingAnchor.constraint(equalTo: cardContent.trailingAnchor, constant: -2),
            scroll.bottomAnchor.constraint(equalTo: cardContent.bottomAnchor, constant: -2)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshTimer?.invalidate()
        refreshTimer = nil
        refreshTask?.cancel()
        refreshTask = nil
        guard window != nil else { return }
        reload()
        // Poll the journal metadata while visible so writes from other Mindrr instances appear too.
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else {
                    timer.invalidate()
                    return
                }
                if self.window?.isVisible == true { self.reload() }
            }
        }
    }

    @objc private func selectDay() {
        let index = dayPicker.indexOfSelectedItem
        guard days.indices.contains(index) else { return }
        preferredDay = index == 0 ? nil : days[index]
        reload(immediately: true)
    }

    private func reload(immediately: Bool = false) {
        if let refreshTask {
            guard immediately else { return }
            refreshTask.cancel()
        }
        let day = preferredDay
        let previous = revision
        refreshTask = Task { [weak self, store] in
            let result = await Task.detached(priority: .utility) {
                Result { try store.history(preferredDay: day, after: previous) }
            }.value
            guard !Task.isCancelled, let self else { return }
            self.refreshTask = nil
            switch result {
            case .success(let update):
                self.apply(update)
            case .failure:
                self.updateDays([], selectedDay: nil)
                self.revision = nil
                self.text.string = String(localized: "Diagnostic logs could not be read.")
            }
        }
    }

    private func updateDays(_ available: [Int], selectedDay: Int?) {
        if available != days {
            days = available
            dayPicker.removeAllItems()
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            for day in days {
                dayPicker.addItem(withTitle: formatter.string(from: Date(timeIntervalSince1970: Double(day) * DiagnosticLogStore.dayLength)))
            }
        }
        if let selectedDay, let index = days.firstIndex(of: selectedDay), index != dayPicker.indexOfSelectedItem {
            dayPicker.selectItem(at: index)
        }
        dayPicker.isEnabled = !days.isEmpty
        exportButton.isEnabled = !days.isEmpty && !isExporting
    }

    private func apply(_ update: DiagnosticLogStore.HistoryUpdate) {
        let dayChanged = revision?.day != update.revision?.day
        revision = update.revision
        if let preferredDay, !update.days.contains(preferredDay) { self.preferredDay = nil }
        updateDays(update.days, selectedDay: update.revision?.day)
        guard let content = update.text else { return }
        let displayText = content.isEmpty ? String(localized: "No diagnostic logs yet.") : content
        guard dayChanged || text.string != displayText else { return }

        let selection = text.selectedRange()
        let previousText = text.string
        text.string = displayText
        if dayChanged {
            text.scrollRangeToVisible(NSRange(location: 0, length: 0))
        } else if selection.length > 0, displayText.hasSuffix(previousText) {
            let added = displayText.utf16.count - previousText.utf16.count
            text.setSelectedRange(NSRange(location: selection.location + added, length: selection.length))
        }
    }

    @objc private func exportLogs() {
        guard let window, !days.isEmpty, !isExporting else { return }
        let panel = NSSavePanel()
        panel.title = String(localized: "Export Logs")
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Mindrr-Logs.txt"
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { [weak self, weak window] response in
            guard response == .OK, let url = panel.url, let self else { return }
            isExporting = true
            exportButton.isEnabled = false
            let store = self.store
            Task {
                defer {
                    self.isExporting = false
                    self.exportButton.isEnabled = !self.days.isEmpty
                }
                do {
                    let exported = try await Task.detached(priority: .userInitiated) { try store.export(to: url) }.value
                    if !exported {
                        self.reload(immediately: true)
                        let alert = NSAlert()
                        alert.messageText = String(localized: "No diagnostic logs yet.")
                        if let window { _ = await alert.beginSheetModal(for: window) }
                    }
                } catch {
                    let alert = NSAlert(error: error)
                    alert.informativeText = alert.messageText
                    alert.messageText = String(localized: "Diagnostic logs could not be exported.")
                    if let window { _ = await alert.beginSheetModal(for: window) }
                }
            }
        }
    }
}

private final class DiagnosticLogScrollView: NSScrollView {
    override var findBarView: NSView? {
        didSet {
            if let findBarView { suppressTextFieldFocusRings(in: findBarView) }
        }
    }

    private func suppressTextFieldFocusRings(in view: NSView) {
        if let field = view as? NSTextField { field.focusRingType = .none }
        for subview in view.subviews { suppressTextFieldFocusRings(in: subview) }
    }
}
