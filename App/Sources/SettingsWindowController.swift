import AppKit
import MindKit

/// Presents the user's app preferences and the keyboard shortcut reference.
final class SettingsWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate {
    static let shared = SettingsWindowController()

    private enum Tab: Int, CaseIterable {
        case general, styles, logs

        var contentHeight: CGFloat? {
            switch self {
            case .general: 600
            case .styles: nil
            case .logs: 520
            }
        }
    }

    private enum AutosaveOption: Int {
        case defaultFolder, currentFolder, chooseFolder, revealFolder
    }

    private let tabSegmented = NSSegmentedControl()
    private let contentContainer = NSView()
    private var currentTab = Tab.general
    private var tabContent: NSView?
    private var shortcuts: ShortcutListView?
    private weak var copyMCPButton: NSButton?
    private weak var watermarkTextField: NSTextField?
    private var copyMCPFeedbackReset: DispatchWorkItem?

    private static let contentWidth: CGFloat = 560
    private static let controlWidth: CGFloat = 280
    private static let formHorizontalInset: CGFloat = 32
    private static let sectionSpacing: CGFloat = 16
    private static let rowSpacing: CGFloat = 10
    private static let themes = ["Default", "Dark", "Nord", "Solarized Light", "Monokai", "Forest", "Oceanic", "Lavender"]
    private static let branchStyles: [BranchStyle] = [.curve, .straight, .rightAngle]
    private static let shapes: [NodeShape] = [.roundedRect, .rectangle, .capsule, .underline]
    private static let fontSizes: [Double] = [12, 14, 16, 20]

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.contentWidth, height: 500),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.contentMinSize = NSSize(width: Self.contentWidth, height: 260)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        setupViews()
        reloadLanguage()
        window.center()
        NotificationCenter.default.addObserver(self, selector: #selector(reloadLanguage), name: AppLanguage.didChange, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func setupViews() {
        guard let contentView = window?.contentView else { return }
        tabSegmented.segmentCount = Tab.allCases.count
        tabSegmented.segmentDistribution = .fillEqually
        tabSegmented.target = self
        tabSegmented.action = #selector(tabChanged(_:))
        tabSegmented.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(tabSegmented)

        let divider = separator()
        contentView.addSubview(divider)
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(contentContainer)

        NSLayoutConstraint.activate([
            contentView.widthAnchor.constraint(equalToConstant: Self.contentWidth),
            tabSegmented.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            tabSegmented.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            tabSegmented.widthAnchor.constraint(equalToConstant: 480),
            divider.topAnchor.constraint(equalTo: tabSegmented.bottomAnchor, constant: 14),
            divider.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            contentContainer.topAnchor.constraint(equalTo: divider.bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
    }

    @objc private func reloadLanguage() {
        window?.title = String(localized: "Settings")
        tabSegmented.setLabel(String(localized: "General"), forSegment: Tab.general.rawValue)
        tabSegmented.setLabel(String(localized: "Custom"), forSegment: Tab.styles.rawValue)
        tabSegmented.setLabel(String(localized: "Logs"), forSegment: Tab.logs.rawValue)
        showTab(currentTab)
    }

    private func showTab(_ tab: Tab) {
        currentTab = tab
        tabSegmented.selectedSegment = tab.rawValue
        copyMCPFeedbackReset?.cancel()
        copyMCPFeedbackReset = nil
        copyMCPButton = nil
        watermarkTextField = nil
        tabContent?.removeFromSuperview()

        let content: NSView
        switch tab {
        case .general:
            content = generalPage()
        case .styles:
            content = stylesForm()
        case .logs:
            content = DiagnosticLogView()
        }

        tabContent = content
        content.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(content)

        let bottom = tab.contentHeight != nil
            ? content.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor)
            : content.bottomAnchor.constraint(lessThanOrEqualTo: contentContainer.bottomAnchor)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            content.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            bottom
        ])

        updateWindowSize(for: tab, content: content)
    }

    func windowDidChangeScreen(_ notification: Notification) {
        guard let tabContent else { return }
        updateWindowSize(for: currentTab, content: tabContent, preservePosition: true)
    }

    private func updateWindowSize(for tab: Tab, content: NSView, preservePosition: Bool = false) {
        guard let window, let windowContent = window.contentView else { return }
        windowContent.layoutSubtreeIfNeeded()
        let headerHeight = ceil(tabSegmented.fittingSize.height) + 29
        let contentHeight = tab.contentHeight ?? ceil(headerHeight + content.fittingSize.height)
        var frame = window.frameRect(forContentRect: NSRect(
            origin: .zero, size: NSSize(width: Self.contentWidth, height: contentHeight)
        ))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        if let screen = window.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            frame.size.height = min(frame.height, visible.height)
            frame.origin.y = max(visible.minY, min(window.frame.maxY, visible.maxY) - frame.height)
        }
        // Crossing a display boundary only changes the frame when its usable height changes the fit.
        if preservePosition, frame.size == window.frame.size { return }
        if frame != window.frame { window.setFrame(frame, display: window.isVisible) }
    }

    @objc private func tabChanged(_ sender: NSSegmentedControl) {
        guard let tab = Tab(rawValue: sender.selectedSegment) else { return }
        showTab(tab)
    }

    // MARK: - General

    private func generalPage() -> NSView {
        let page = ShortcutListView(
            settingsForm: generalForm(), horizontalInset: Self.formHorizontalInset,
            query: shortcuts?.query ?? ""
        )
        shortcuts = page
        return page
    }

    private func generalForm() -> NSStackView {
        let form = makeForm()

        let languages = AppLanguage.allCases
        let language = popup(languages.map(\.title), action: #selector(languageSelected(_:)))
        language.selectItem(at: languages.firstIndex(of: AppLanguage.current) ?? 0)

        let appearances = AppAppearance.allCases
        let appearance = segmented(
            appearances.map(\.localizedTitle),
            action: #selector(appearanceSelected(_:))
        )
        appearance.selectedSegment = appearances.firstIndex(of: AppAppearance.current) ?? 0

        let lastWindow = popup(
            [String(localized: "Keep Mindrr Running"), String(localized: "Quit Mindrr")],
            action: #selector(lastWindowBehaviorSelected(_:))
        )
        lastWindow.selectItem(at: AppDelegate.quitsAfterLastWindowCloses ? 1 : 0)

        addSection(
            title: String(localized: "General Settings"),
            rows: [
                (String(localized: "Language"), language),
                (String(localized: "Appearance"), appearance),
                (String(localized: "When the Last Window Closes"), lastWindow),
                (String(localized: "Autosave Location"), autosaveRowControl())
            ],
            to: form
        )

        var watermarkRows: [(label: String, control: NSView)] = [
            (String(localized: "Enable Watermark"), watermarkSwitchControl())
        ]
        if AppWatermarkSettings.isEnabled {
            watermarkRows.append((String(localized: "Watermark Text"), watermarkTextControl()))
        }
        addSection(
            title: String(localized: "Watermark"),
            helpText: String(localized: "Subtle watermark applied to exported and copied PNG images."),
            rows: watermarkRows,
            to: form
        )

        var aiRows: [(label: String, control: NSView)] = [
            (String(localized: "Enable MCP Server"), aiAccessSwitchControl())
        ]
        if MindrrAIAccess.isConfigured {
            aiRows.append((String(localized: "Shared Folder"), aiAccessFolderControl()))
        }
        aiRows.append((String(localized: "MCP Configuration"), copyMCPConfigurationControl()))

        addSection(
            title: String(localized: "AI Access"),
            rows: aiRows,
            to: form
        )
        return form
    }

    @objc private func lastWindowBehaviorSelected(_ sender: NSPopUpButton) {
        AppDelegate.quitsAfterLastWindowCloses = sender.indexOfSelectedItem == 1
    }

    private func autosaveRowControl() -> NSView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = 6

        let popup = autosavePopup()
        popup.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let resetButton = NSButton()
        let toolTip = String(localized: "Reset to Default")
        if let image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: toolTip)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .regular)) {
            resetButton.image = image
        }
        resetButton.imagePosition = .imageOnly
        resetButton.bezelStyle = .regularSquare
        resetButton.isBordered = false
        resetButton.contentTintColor = .secondaryLabelColor
        resetButton.toolTip = toolTip
        resetButton.setAccessibilityLabel(toolTip)
        resetButton.target = self
        resetButton.action = #selector(resetAutosaveLocationClicked(_:))
        resetButton.setContentHuggingPriority(.required, for: .horizontal)
        resetButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            resetButton.widthAnchor.constraint(equalToConstant: 22),
            resetButton.heightAnchor.constraint(equalToConstant: 22)
        ])

        stack.addArrangedSubview(popup)
        stack.addArrangedSubview(resetButton)
        return stack
    }

    @objc private func resetAutosaveLocationClicked(_ sender: Any?) {
        MindrrAutosaveFolder.reset()
        showTab(.general)
    }

    private func displayPath(for url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if url.path == home {
            return "~"
        } else if url.path.hasPrefix(home + "/") {
            return "~" + url.path.dropFirst(home.count)
        } else {
            return url.path
        }
    }

    private func watermarkSwitchControl() -> NSView {
        let toggle = NSSwitch()
        toggle.state = AppWatermarkSettings.isEnabled ? .on : .off
        toggle.target = self
        toggle.action = #selector(watermarkSwitchChanged(_:))
        toggle.setAccessibilityLabel(String(localized: "Enable Watermark"))

        let stack = NSStackView(views: [NSView(), toggle])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        return stack
    }

    private func watermarkTextControl() -> NSView {
        let field = NSTextField()
        field.stringValue = AppWatermarkSettings.text
        field.placeholderString = String(localized: "Enter watermark text")
        field.delegate = self
        field.target = self
        field.action = #selector(watermarkTextSubmitted(_:))
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        watermarkTextField = field
        return field
    }

    @objc private func watermarkSwitchChanged(_ sender: NSSwitch) {
        let enabled = sender.state == .on
        AppWatermarkSettings.isEnabled = enabled
        showTab(.general)
        if enabled, AppWatermarkSettings.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let field = watermarkTextField {
            window?.makeFirstResponder(field)
        }
    }

    @objc private func watermarkTextSubmitted(_ sender: NSTextField) {
        AppWatermarkSettings.text = sender.stringValue
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field === watermarkTextField else { return }
        AppWatermarkSettings.text = field.stringValue
    }

    private func aiAccessSwitchControl() -> NSView {
        let toggle = NSSwitch()
        toggle.state = MindrrAIAccess.isConfigured ? .on : .off
        toggle.target = self
        toggle.action = #selector(aiAccessSwitchChanged(_:))
        toggle.setAccessibilityLabel(String(localized: "Enable MCP Server"))

        let stack = NSStackView(views: [NSView(), toggle])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        return stack
    }

    private func aiAccessFolderControl() -> NSView {
        let folder = try? MindrrAIAccess.folder()
        let pathText = folder.map(displayPath) ?? String(localized: "Choose Folder Again")

        let pathLabel = NSTextField(labelWithString: pathText)
        pathLabel.font = .systemFont(ofSize: 12)
        pathLabel.textColor = folder == nil ? .systemOrange : .secondaryLabelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.toolTip = folder?.path
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pathLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let chooseButton = button(String(localized: "Choose…"), action: #selector(chooseAIAccessFolderClicked(_:)))
        chooseButton.setContentHuggingPriority(.required, for: .horizontal)
        chooseButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = NSStackView(views: [pathLabel, chooseButton])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = 8
        return stack
    }

    private func copyMCPConfigurationControl() -> NSView {
        let copyButton = button(String(localized: "Copy MCP Configuration"), action: #selector(copyMCPConfigurationClicked(_:)))
        copyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
        copyButton.imagePosition = .imageLeading
        copyButton.setContentHuggingPriority(.required, for: .horizontal)
        copyButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        copyMCPButton = copyButton

        let stack = NSStackView(views: [NSView(), copyButton])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        return stack
    }

    @objc private func aiAccessSwitchChanged(_ sender: NSSwitch) {
        if sender.state == .on {
            chooseAIAccessFolder(revertingSwitchOnCancel: sender)
        } else {
            do {
                try MindrrAIAccess.disable()
                showTab(.general)
            } catch {
                sender.state = .on
                NSApp.presentError(error)
            }
        }
    }

    @objc private func chooseAIAccessFolderClicked(_ sender: Any?) {
        chooseAIAccessFolder(revertingSwitchOnCancel: nil)
    }

    @objc private func copyMCPConfigurationClicked(_ sender: NSButton) {
        do {
            guard let executable = Bundle.main.executableURL else { return }
            let config = try MindrrAIAccess.configuration(executable: executable)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(config, forType: .string)
            showCopyMCPFeedback(on: sender)
        } catch {
            NSApp.presentError(error)
        }
    }

    private func showCopyMCPFeedback(on button: NSButton) {
        copyMCPFeedbackReset?.cancel()
        button.title = String(localized: "Copied")
        button.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        let reset = DispatchWorkItem { [weak self, weak button] in
            guard let self, let button, self.copyMCPButton === button else { return }
            button.title = String(localized: "Copy MCP Configuration")
            button.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
            self.copyMCPFeedbackReset = nil
        }
        copyMCPFeedbackReset = reset
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: reset)
    }

    private func chooseAIAccessFolder(revertingSwitchOnCancel toggle: NSSwitch?) {
        guard let window else {
            toggle?.state = .off
            return
        }
        let panel = NSOpenPanel()
        panel.title = String(localized: "AI Access")
        panel.message = String(localized: "Connected AI clients can read and edit saved Mindrr files in this folder.")
        panel.prompt = String(localized: "Use Folder")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = try? MindrrAIAccess.folder()
        panel.beginSheetModal(for: window) { [weak self, weak toggle] response in
            guard response == .OK, let url = panel.url else {
                toggle?.state = .off
                return
            }
            do {
                try MindrrAIAccess.authorize(url)
                self?.showTab(.general)
            } catch {
                toggle?.state = .off
                NSApp.presentError(error)
            }
        }
    }

    private func autosavePopup() -> NSPopUpButton {
        let defaultLocation = String(localized: "Mindrr Default Folder")
        let chooseTitle = String(localized: "Choose Another Folder")
        let revealTitle = String(localized: "Reveal in Finder")
        let folder = (try? MindrrAutosaveFolder.open())?.url
        let button = popup([defaultLocation], action: #selector(autosaveLocationSelected(_:)))
        button.lastItem?.tag = AutosaveOption.defaultFolder.rawValue
        if let folder {
            let currentPath = displayPath(for: folder)
            if folder.standardizedFileURL != MindrrAutosaveFolder.defaultURL.standardizedFileURL {
                button.addItem(withTitle: currentPath)
                button.lastItem?.tag = AutosaveOption.currentFolder.rawValue
                button.lastItem?.toolTip = folder.path
            }
        }
        button.addItem(withTitle: chooseTitle)
        button.lastItem?.tag = AutosaveOption.chooseFolder.rawValue
        button.menu?.addItem(.separator())
        button.addItem(withTitle: revealTitle)
        button.lastItem?.tag = AutosaveOption.revealFolder.rawValue

        let activeTag = (folder == nil ? AutosaveOption.defaultFolder : .currentFolder).rawValue
        if button.menu?.item(withTag: activeTag) != nil {
            button.selectItem(withTag: activeTag)
        } else {
            button.selectItem(withTag: AutosaveOption.defaultFolder.rawValue)
        }
        button.toolTip = displayPath(for: folder ?? MindrrAutosaveFolder.defaultURL)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return button
    }

    @objc private func languageSelected(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem
        guard AppLanguage.allCases.indices.contains(index) else { return }
        AppLanguage.select(AppLanguage.allCases[index])
    }

    @objc private func appearanceSelected(_ sender: NSSegmentedControl) {
        let index = sender.selectedSegment
        guard AppAppearance.allCases.indices.contains(index) else { return }
        AppAppearance.current = AppAppearance.allCases[index]
    }

    @objc private func autosaveLocationSelected(_ sender: NSPopUpButton) {
        guard let tag = sender.selectedItem?.tag, let option = AutosaveOption(rawValue: tag) else { return }
        let currentFolder = sender.menu?.item(withTag: AutosaveOption.currentFolder.rawValue)
        switch option {
        case .defaultFolder:
            guard currentFolder != nil else { return }
            MindrrAutosaveFolder.reset()
            showTab(.general)
        case .currentFolder:
            break
        case .chooseFolder:
            sender.select(currentFolder ?? sender.menu?.item(withTag: AutosaveOption.defaultFolder.rawValue))
            chooseAutosaveFolder()
        case .revealFolder:
            sender.select(currentFolder ?? sender.menu?.item(withTag: AutosaveOption.defaultFolder.rawValue))
            if let folder = try? MindrrAutosaveFolder.effective() {
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder.url.path)
            }
        }
    }

    private func chooseAutosaveFolder() {
        MindrrAutosaveFolder.choose(in: window) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success(true):
                    if self.currentTab == .general { self.showTab(.general) }
                case .success(false):
                    break
                case .failure(let error):
                    self.presentError(error)
                }
            }
        }
    }

    // MARK: - Default Styles

    private func stylesForm() -> NSStackView {
        let form = makeForm()
        let themeTitles = [String(localized: "Default"), String(localized: "Dark")] + Self.themes.dropFirst(2)
        let theme = popup(themeTitles, action: #selector(defaultThemeSelected(_:)))
        theme.selectItem(at: Self.themes.firstIndex(of: AppDefaultStyle.defaultThemeName) ?? 0)

        let branch = segmented(
            [String(localized: "Curve"), String(localized: "Straight"), String(localized: "Right")],
            action: #selector(defaultBranchSelected(_:))
        )
        branch.selectedSegment = Self.branchStyles.firstIndex(of: AppDefaultStyle.defaultBranchStyle) ?? 0

        let colors = segmented(
            [String(localized: "Multicolor"), String(localized: "Solid Color")],
            action: #selector(defaultBranchColorsSelected(_:))
        )
        colors.selectedSegment = AppDefaultStyle.defaultMultiColorBranches ? 0 : 1

        addSection(
            title: String(localized: "Appearance"),
            rows: [
                (String(localized: "Theme"), theme),
                (String(localized: "Branch"), branch),
                (String(localized: "Branch Colors"), colors)
            ],
            to: form
        )

        let shape = segmented(
            [String(localized: "Round"), String(localized: "Rect"), String(localized: "Capsule"), String(localized: "Line")],
            action: #selector(defaultShapeSelected(_:))
        )
        shape.selectedSegment = Self.shapes.firstIndex(of: AppDefaultStyle.defaultNodeShape) ?? 0

        let border = segmented(
            [String(localized: "Border"), String(localized: "None")],
            action: #selector(defaultBorderSelected(_:))
        )
        border.selectedSegment = AppDefaultStyle.defaultHasNodeBorder ? 0 : 1

        let size = segmented(
            [String(localized: "X-Small"), String(localized: "Small"), String(localized: "Medium"), String(localized: "Large")],
            action: #selector(defaultFontSizeSelected(_:))
        )
        let currentSize = AppDefaultStyle.defaultFontSize
        if currentSize >= 18 {
            size.selectedSegment = 3
        } else if currentSize >= 15 {
            size.selectedSegment = 2
        } else if currentSize >= 13 {
            size.selectedSegment = 1
        } else {
            size.selectedSegment = 0
        }

        addSection(
            title: String(localized: "Topic Style"),
            rows: [
                (String(localized: "Shape"), shape),
                (String(localized: "Border"), border),
                (String(localized: "Font Size"), size)
            ],
            to: form
        )

        let resetButton = button(String(localized: "Reset to Default"), action: #selector(resetStylesClicked))
        let footer = NSStackView(views: [NSView(), resetButton])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        form.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: form.widthAnchor, constant: -2 * Self.formHorizontalInset).isActive = true
        return form
    }

    @objc private func defaultThemeSelected(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem
        guard Self.themes.indices.contains(index) else { return }
        AppDefaultStyle.defaultThemeName = Self.themes[index]
    }

    @objc private func defaultBranchSelected(_ sender: NSSegmentedControl) {
        let index = sender.selectedSegment
        guard Self.branchStyles.indices.contains(index) else { return }
        AppDefaultStyle.defaultBranchStyle = Self.branchStyles[index]
    }

    @objc private func defaultBranchColorsSelected(_ sender: NSSegmentedControl) {
        AppDefaultStyle.defaultMultiColorBranches = sender.selectedSegment == 0
    }

    @objc private func defaultShapeSelected(_ sender: NSSegmentedControl) {
        let index = sender.selectedSegment
        guard Self.shapes.indices.contains(index) else { return }
        AppDefaultStyle.defaultNodeShape = Self.shapes[index]
    }

    @objc private func defaultFontSizeSelected(_ sender: NSSegmentedControl) {
        let index = sender.selectedSegment
        guard Self.fontSizes.indices.contains(index) else { return }
        AppDefaultStyle.defaultFontSize = Self.fontSizes[index]
    }

    @objc private func defaultBorderSelected(_ sender: NSSegmentedControl) {
        AppDefaultStyle.defaultHasNodeBorder = sender.selectedSegment == 0
    }

    @objc private func resetStylesClicked() {
        AppDefaultStyle.resetDefaults()
        showTab(.styles)
    }

    func show() {
        showTab(currentTab)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Form Controls

    private func makeForm() -> NSStackView {
        let form = NSStackView()
        form.orientation = .vertical
        form.alignment = .leading
        form.spacing = Self.sectionSpacing
        form.edgeInsets = NSEdgeInsets(top: PageLayout.spacing, left: Self.formHorizontalInset,
                                       bottom: PageLayout.spacing, right: Self.formHorizontalInset)
        return form
    }

    private func addSection(title: String?, helpText: String? = nil, rows: [(label: String, control: NSView)], to form: NSStackView) {
        if !form.arrangedSubviews.isEmpty {
            let divider = separator()
            form.addArrangedSubview(divider)
            divider.widthAnchor.constraint(equalTo: form.widthAnchor, constant: -2 * Self.formHorizontalInset).isActive = true
        }

        let section = NSStackView()
        section.orientation = .vertical
        section.alignment = .leading
        section.spacing = Self.rowSpacing

        if let title {
            let headingView: NSView
            if let helpText {
                headingView = sectionHeadingWithHelp(title, helpText: helpText)
            } else {
                headingView = sectionHeading(title)
            }
            section.addArrangedSubview(headingView)
            section.setCustomSpacing(10, after: headingView)
        }

        for item in rows {
            let row = makeFormRow(title: item.label, control: item.control)
            section.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        }

        form.addArrangedSubview(section)
        section.widthAnchor.constraint(equalTo: form.widthAnchor, constant: -2 * Self.formHorizontalInset).isActive = true
    }

    private func sectionHeading(_ title: String) -> NSTextField {
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        heading.textColor = .labelColor
        return heading
    }

    private func sectionHeadingWithHelp(_ title: String, helpText: String) -> NSView {
        let heading = sectionHeading(title)
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: helpText)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
        icon.contentTintColor = .secondaryLabelColor
        icon.toolTip = helpText
        icon.setAccessibilityLabel(helpText)
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 14),
            icon.heightAnchor.constraint(equalToConstant: 14)
        ])

        let stack = NSStackView(views: [heading, icon])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 5
        return stack
    }

    private func makeFormRow(title: String, control: NSView) -> NSView {
        let field = NSTextField(labelWithString: title)
        field.font = .systemFont(ofSize: 12.5, weight: .regular)
        field.textColor = .labelColor
        field.lineBreakMode = .byTruncatingTail
        control.setAccessibilityLabel(title)

        control.translatesAutoresizingMaskIntoConstraints = false
        control.widthAnchor.constraint(equalToConstant: Self.controlWidth).isActive = true

        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        field.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(field)
        row.addSubview(control)

        let compactHeight = row.heightAnchor.constraint(equalToConstant: 26)
        compactHeight.priority = NSLayoutConstraint.Priority(249)
        NSLayoutConstraint.activate([
            compactHeight,
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 26),
            field.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            field.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            field.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor),
            field.trailingAnchor.constraint(lessThanOrEqualTo: control.leadingAnchor, constant: -12),
            control.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            control.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            control.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor)
        ])
        return row
    }

    private func popup(_ titles: [String], action: Selector) -> NSPopUpButton {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: titles)
        popup.target = self
        popup.action = action
        return popup
    }

    private func segmented(_ titles: [String], action: Selector) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: titles, trackingMode: .selectOne, target: self, action: action)
        control.segmentDistribution = .fillEqually
        return control
    }

    private func button(_ title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        return button
    }

    private func separator() -> NSBox {
        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return divider
    }
}
