import AppKit
import MindKit
import UniformTypeIdentifiers

/// Window controller hosting the mind map canvas view.
///
/// Integrates with AppKit's document architecture so the window title, dirty proxy
/// icon, fullscreen mode, and tabbed windows work out of the box.
final class MindrrWindowController: NSWindowController {
    private(set) var canvasView: MindrrCanvasView?
    private var contentContainerView: WindowContentContainerView?
    private var inspectorView: MindrrInspectorView?
    private var canvasTopToContainerConstraint: NSLayoutConstraint?
    private var canvasTopToSafeAreaConstraint: NSLayoutConstraint?
    private var canvasTrailingToContainerConstraint: NSLayoutConstraint?
    private var canvasTrailingToInspectorConstraint: NSLayoutConstraint?
    private var inspectorTopConstraint: NSLayoutConstraint?
    private var minimumSizeBeforeInspector: NSSize?
    private var chromeTheme: Theme?
    private var canvasChrome: CanvasChrome?
    private weak var titleToolbarView: DocumentTitleToolbarView?
    private var documentTitlePopover: DocumentTitlePopover?
    private var titleObservation: NSKeyValueObservation?
    private var editedObservation: NSKeyValueObservation?
    private var contentLayoutRectObservation: NSKeyValueObservation?
    private var tabGroupObservation: NSKeyValueObservation?
    private var tabGroupWindowsObservation: NSKeyValueObservation?
    private var tabBarVisibilityObservation: NSKeyValueObservation?
    private var isUsingMultiTabCanvasInset = false
    private var lastCanvasTopInsetFromWindowTop: CGFloat = 0
    private var openingIndicator: NSView?

    var sheets: [Sheet] { (document as? MindrrDocument)?.mindDocument.sheets ?? [] }
    var activeSheet: Sheet? { canvasView?.sheet }

    convenience init(document: MindrrDocument) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.tabbingMode = .preferred
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.tabbingIdentifier = "MapletDocumentWindowGroup"
        window.center()
        window.setFrameAutosaveName("MapletDocumentWindow")

        self.init(window: window)
        window.isReleasedWhenClosed = false

        let sheet = document.mindDocument.firstSheet ?? Sheet(root: Topic("Central Topic"))
        let canvas = MindrrCanvasView(sheet: sheet, openingLayout: document.takeOpeningLayout(for: sheet.id))
        canvas.resources = document.resources
        self.canvasView = canvas

        canvas.onActivateSheet = { [weak self] id in self?.showSheet(id: id) == true }
        canvas.onResourceAdded = { [weak self] name, data in
            guard let self, let doc = self.document as? MindrrDocument else { return }
            doc.resources[name] = data
            doc.updateChangeCount(.changeDone)
        }

        let inspector = MindrrInspectorView()
        inspector.translatesAutoresizingMaskIntoConstraints = false
        inspector.isHidden = true
        self.inspectorView = inspector

        canvas.onSheetModified = { [weak self] updatedSheet in
            guard let self, let doc = self.document as? MindrrDocument else { return }
            if let idx = doc.mindDocument.sheets.firstIndex(where: { $0.id == updatedSheet.id }) {
                doc.mindDocument.sheets[idx] = updatedSheet
                doc.updateChangeCount(.changeDone)
                doc.syncAutomaticTitleIfNeeded()
            }
            self.updateWindowAppearance(for: updatedSheet.theme)
            self.inspectorView?.update(canvas: self.canvasView)
        }
        canvas.onSelectionChanged = { [weak self] in
            guard let self else { return }
            self.inspectorView?.update(canvas: self.canvasView)
        }

        let initialBackground = Self.resolvedThemeBackgroundColor(for: sheet.theme)
        let container = WindowContentContainerView(frame: window.contentLayoutRect, themeBackgroundColor: initialBackground)
        container.autoresizingMask = [.width, .height]
        window.contentView = container
        self.contentContainerView = container

        canvas.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(canvas)
        container.addSubview(inspector)

        setupToolbar(for: window)
        updateWindowAppearance(for: sheet.theme)

        let avoidsOverlap = Self.avoidsHeaderOverlap(for: window)
        self.isUsingMultiTabCanvasInset = avoidsOverlap
        let topToContainer = canvas.topAnchor.constraint(equalTo: container.topAnchor)
        let topToSafeArea = canvas.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor)
        self.canvasTopToContainerConstraint = topToContainer
        self.canvasTopToSafeAreaConstraint = topToSafeArea

        let trailingToContainer = canvas.trailingAnchor.constraint(equalTo: container.trailingAnchor)
        let inset = PageLayout.inspectorInset
        let trailingToInspector = canvas.trailingAnchor.constraint(equalTo: inspector.leadingAnchor, constant: -inset)
        self.canvasTrailingToContainerConstraint = trailingToContainer
        self.canvasTrailingToInspectorConstraint = trailingToInspector

        if avoidsOverlap {
            topToSafeArea.isActive = true
        } else {
            topToContainer.isActive = true
        }
        trailingToContainer.isActive = true

        let inspectorTop = inspector.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor, constant: PageLayout.inspectorInset)
        self.inspectorTopConstraint = inspectorTop

        NSLayoutConstraint.activate([
            canvas.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            canvas.leadingAnchor.constraint(equalTo: container.leadingAnchor),

            inspectorTop,
            inspector.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -inset),
            inspector.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -inset),
            inspector.widthAnchor.constraint(equalToConstant: PageLayout.inspectorWidth)
        ])

        window.initialFirstResponder = canvas
        canvas.selectTopic(id: sheet.root.id)
        observeWindowTabState(window)
        NotificationCenter.default.addObserver(self, selector: #selector(reloadLanguage), name: AppLanguage.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(windowFullScreenStateChanged), name: NSWindow.didEnterFullScreenNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(windowFullScreenStateChanged), name: NSWindow.didExitFullScreenNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidBecomeMain), name: NSWindow.didBecomeMainNotification, object: window)
    }

    static func avoidsHeaderOverlap(for window: NSWindow?) -> Bool {
        (window?.tabGroup?.windows.count ?? 1) >= 2
    }

    private func topInspectorInset(for window: NSWindow, in container: NSView) -> CGFloat {
        guard let toolbar = window.toolbar, toolbar.isVisible,
              !window.styleMask.contains(.fullScreen),
              !Self.avoidsHeaderOverlap(for: window), window.tabGroup?.isTabBarVisible != true else {
            return PageLayout.inspectorInset
        }
        guard #available(macOS 26.0, *) else { return PageLayout.inspectorInset - 8 }
        guard let button = toolbar.visibleItems?.first(where: { $0.itemIdentifier == Self.styleItem })?.view,
              button.window === window, !button.bounds.isEmpty else {
            return PageLayout.inspectorInset
        }

        let buttonCenter = container.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), from: button)
        return PageLayout.balancedInspectorTopInset(windowTop: container.bounds.maxY,
                                                   safeAreaTopInset: container.safeAreaInsets.top,
                                                   buttonCenter: buttonCenter.y)
    }

    private func observeWindowTabState(_ window: NSWindow) {
        contentLayoutRectObservation = window.observe(\.contentLayoutRect, options: [.new]) { [weak self] _, _ in
            self?.updateWindowHeaderLayout()
        }
        tabGroupObservation = window.observe(\.tabGroup, options: [.initial, .new]) { [weak self] window, _ in
            self?.bindTabGroupObservations(for: window.tabGroup)
            self?.updateWindowHeaderLayout()
        }
    }

    private func bindTabGroupObservations(for tabGroup: NSWindowTabGroup?) {
        tabGroupWindowsObservation = tabGroup?.observe(\.windows, options: [.new]) { [weak self] _, _ in
            self?.updateWindowHeaderLayout()
        }
        tabBarVisibilityObservation = tabGroup?.observe(\.isTabBarVisible, options: [.new]) { [weak self] _, _ in
            self?.updateWindowHeaderLayout()
        }
    }

    func updateWindowHeaderLayout() {
        guard let window, let container = contentContainerView else { return }
        inspectorTopConstraint?.constant = topInspectorInset(for: window, in: container)

        let shouldAvoidOverlap = Self.avoidsHeaderOverlap(for: window)
        if shouldAvoidOverlap != isUsingMultiTabCanvasInset {
            isUsingMultiTabCanvasInset = shouldAvoidOverlap
            if shouldAvoidOverlap {
                canvasTopToContainerConstraint?.isActive = false
                canvasTopToSafeAreaConstraint?.isActive = true
            } else {
                canvasTopToSafeAreaConstraint?.isActive = false
                canvasTopToContainerConstraint?.isActive = true
            }
        }

        container.layoutSubtreeIfNeeded()

        guard let canvas = canvasView, canvas.bounds.width > 1, canvas.bounds.height > 1 else { return }
        let currentTopInset = max(0, container.bounds.maxY - canvas.frame.maxY)
        let deltaTop = currentTopInset - lastCanvasTopInsetFromWindowTop
        if abs(deltaTop) > 0.5 {
            lastCanvasTopInsetFromWindowTop = currentTopInset
            canvas.handleTopInsetChange(deltaTop: deltaTop)
        }
    }

    @objc private func windowFullScreenStateChanged() {
        updateWindowHeaderLayout()
    }

    @objc private func windowDidBecomeMain() {
        updateWindowHeaderLayout()
        if let theme = activeSheet?.theme {
            updateWindowAppearance(for: theme)
        }
    }

    @objc private func reloadLanguage() {
        guard let window else { return }
        setupToolbar(for: window)
        if let canvasView {
            canvasView.reloadLanguage()
        }
        inspectorView?.reloadLanguage(canvas: canvasView)
        commandPaletteController?.reloadLanguage()
        documentTitlePopover?.reloadLanguage()
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        updateWindowHeaderLayout()
        if let canvas = canvasView {
            updateWindowAppearance(for: canvas.sheet.theme)
            window?.makeFirstResponder(canvas)
            if canvas.selectedTopicIDs.isEmpty {
                canvas.selectTopic(id: canvas.sheet.root.id)
            }
        }
    }

    func setOpeningDocument(_ opening: Bool) {
        guard opening else {
            openingIndicator?.removeFromSuperview()
            openingIndicator = nil
            return
        }
        guard openingIndicator == nil, let container = window?.contentView else { return }

        let indicator = DocumentOpeningIndicator()
        indicator.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(indicator, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            indicator.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor, constant: 12),
            indicator.centerXAnchor.constraint(equalTo: container.centerXAnchor)
        ])
        openingIndicator = indicator
    }

    private final class DocumentOpeningIndicator: NSVisualEffectView {
        init() {
            super.init(frame: .zero)
            material = .popover
            blendingMode = .withinWindow
            state = .active
            wantsLayer = true
            layer?.cornerRadius = 10
            clipsToBounds = true

            let spinner = NSProgressIndicator()
            spinner.style = .spinning
            spinner.controlSize = .small
            spinner.startAnimation(nil)
            let label = NSTextField(labelWithString: String(localized: "Opening Document…"))
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            let row = NSStackView(views: [spinner, label])
            row.alignment = .centerY
            row.spacing = 8
            row.translatesAutoresizingMaskIntoConstraints = false
            addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: topAnchor, constant: 7),
                row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
                row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10)
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    @MainActor
    func loadDocumentContent(_ document: MindrrDocument) {
        documentTitlePopover?.close()
        let sheet = document.mindDocument.firstSheet ?? Sheet(root: Topic("Central Topic"))
        let openingLayout = document.takeOpeningLayout(for: sheet.id)
        canvasView?.loadDocument(sheet: sheet, resources: document.resources, openingLayout: openingLayout)
        updateWindowAppearance(for: sheet.theme)
        inspectorView?.update(canvas: canvasView)
        synchronizeWindowTitleWithDocumentName()
        refreshDocumentTitle()
        document.indexInSpotlightIfNeeded()
    }

    func prepareForStandalonePresentation(cascadingFrom anchorWindow: NSWindow?) {
        guard let window else { return }
        window.tabbingMode = .disallowed
        if let anchorWindow, !anchorWindow.styleMask.contains(.fullScreen) {
            shouldCascadeWindows = false
            if let visibleFrame = (anchorWindow.screen ?? window.screen ?? NSScreen.main)?.visibleFrame {
                let target = DocumentOpenPolicy.standaloneWindowFrame(
                    windowSize: anchorWindow.frame.size,
                    cascadingFrom: anchorWindow.frame,
                    in: visibleFrame
                )
                window.setFrame(target, display: false)
            } else {
                let nextTopLeft = anchorWindow.cascadeTopLeft(from: .zero)
                window.cascadeTopLeft(from: nextTopLeft)
            }
        }
    }

    func restoreDefaultTabbingMode() {
        window?.tabbingMode = .preferred
    }

    func reloadCanvas() {
        guard let doc = document as? MindrrDocument,
              let sheet = doc.mindDocument.sheets.first(where: { $0.id == activeSheet?.id })
                ?? doc.mindDocument.firstSheet else { return }
        canvasView?.resources = doc.resources
        displaySheet(sheet)
    }

    @discardableResult
    func showSheet(id: UUID) -> Bool {
        guard let sheet = sheets.first(where: { $0.id == id }), let canvasView else { return false }
        if activeSheet?.id != sheet.id {
            canvasView.commitPendingEdits()
            displaySheet(sheet)
        }
        return true
    }

    @objc func showSheetFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        showSheet(id: id)
    }

    private func displaySheet(_ sheet: Sheet) {
        canvasView?.update(sheet: sheet)
        updateWindowAppearance(for: sheet.theme)
        inspectorView?.update(canvas: canvasView)
    }

    // MARK: - Canvas Side Panels

    private func showInspector(_ panel: MindrrInspectorView.Panel) {
        guard let inspector = inspectorView else { return }
        if let responder = window?.firstResponder as? NSView, responder.isDescendant(of: inspector) {
            window?.makeFirstResponder(canvasView)
        }
        inspector.prepare(panel, canvas: canvasView)
        if inspector.isHidden {
            if let window {
                minimumSizeBeforeInspector = window.contentMinSize
                let minimumWidth = 200 + PageLayout.inspectorWidth + 2 * PageLayout.inspectorInset
                let minimum = NSSize(width: max(minimumWidth, window.contentMinSize.width),
                                     height: max(320, window.contentMinSize.height))
                window.contentMinSize = minimum
                let size = window.contentRect(forFrameRect: window.frame).size
                if size.width < minimum.width || size.height < minimum.height {
                    window.setContentSize(NSSize(width: max(size.width, minimum.width), height: max(size.height, minimum.height)))
                }
            }
            inspector.isHidden = false
            canvasTrailingToContainerConstraint?.isActive = false
            canvasTrailingToInspectorConstraint?.isActive = true
            updateWindowHeaderLayout()
            canvasView?.clampCanvasOptionsPosition()
            canvasView?.needsDisplay = true
        } else {
            canvasView?.clampCanvasOptionsPosition()
        }
        updateInspectorToolbarItems()
    }

    func hideInspector() {
        guard let inspector = inspectorView, !inspector.isHidden else { return }
        if let responder = window?.firstResponder as? NSView, responder.isDescendant(of: inspector) {
            window?.makeFirstResponder(canvasView)
        }
        inspector.isHidden = true
        if let previousMinimum = minimumSizeBeforeInspector {
            window?.contentMinSize = previousMinimum
            minimumSizeBeforeInspector = nil
        }
        canvasTrailingToInspectorConstraint?.isActive = false
        canvasTrailingToContainerConstraint?.isActive = true
        window?.contentView?.layoutSubtreeIfNeeded()
        canvasView?.clampCanvasOptionsPosition()
        canvasView?.needsDisplay = true
        updateInspectorToolbarItems()
    }

    private func updateInspectorToolbarItems() {
        for item in window?.toolbar?.items ?? [] {
            switch item.itemIdentifier {
            case Self.styleItem: (item.view as? NSButton)?.state = inspectorButtonState(.style)
            case Self.markerItem: (item.view as? NSButton)?.state = inspectorButtonState(.markers)
            default: break
            }
        }
    }

    private func inspectorButtonState(_ panel: MindrrInspectorView.Panel) -> NSControl.StateValue {
        inspectorView?.isShowing(panel) == true ? .on : .off
    }

    private func toggleInspectorPanel(_ panel: MindrrInspectorView.Panel) {
        if inspectorView?.isShowing(panel) == true {
            hideInspector()
        } else {
            showInspector(panel)
        }
    }

    @objc func toggleInspector(_ sender: Any?) {
        toggleInspectorPanel(.style)
    }

    @objc func toggleMarkerInspector(_ sender: Any?) {
        toggleInspectorPanel(.markers)
    }

    @objc func toggleCanvasOptions(_ sender: Any?) {
        guard let canvas = canvasView else { return }
        if let inspector = inspectorView, !inspector.isHidden {
            if !inspector.isShowing(.style) { showInspector(.style) }
            inspector.scrollToCanvasSettings()
        } else {
            canvas.toggleCanvasOptions()
        }
    }

    @objc func toggleStyleInspector(_ sender: Any?) {
        toggleInspector(sender)
    }

    @objc func editSelectedTopicNote(_ sender: Any?) {
        canvasView?.editSelectedTopicNote(sender)
    }

    // MARK: - Theme & Style Actions

    private static func resolvedThemeBackgroundColor(for theme: Theme) -> CGColor {
        HexColor.cgColor(theme.backgroundHex) ?? NSColor.windowBackgroundColor.cgColor
    }

    private func updateWindowAppearance(for theme: Theme) {
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let appearanceName: NSAppearance.Name = theme.isDark
            ? (highContrast ? .accessibilityHighContrastDarkAqua : .darkAqua)
            : (highContrast ? .accessibilityHighContrastAqua : .aqua)
        if window?.appearance?.name != appearanceName {
            let appearance = NSAppearance(named: appearanceName)
            window?.appearance = appearance
            window?.contentView?.appearance = appearance
        }

        let backgroundCGColor = Self.resolvedThemeBackgroundColor(for: theme)
        contentContainerView?.themeBackgroundColor = backgroundCGColor
        window?.backgroundColor = NSColor(cgColor: backgroundCGColor) ?? .windowBackgroundColor

        guard chromeTheme?.backgroundHex != theme.backgroundHex
                || chromeTheme?.textHex != theme.textHex
                || chromeTheme?.selectionColorHex != theme.selectionColorHex else { return }
        chromeTheme = theme
        let chrome = CanvasChrome(theme: theme)
        canvasChrome = chrome
        inspectorView?.applyChrome(chrome)
        canvasView?.applyChrome(chrome)
        titleToolbarView?.applyChrome(chrome)
    }

    func applyTheme(_ theme: Theme) {
        canvasView?.performMutation(name: String(localized: "Change Theme")) { sheet in
            sheet.applyTheme(theme)
        }
    }

    func applyBranchStyle(_ style: BranchStyle) {
        canvasView?.performMutation(name: String(localized: "Change Branch Style")) { sheet in
            sheet.theme.branchStyle = style
        }
    }

    @objc func selectThemeFromMenu(_ sender: NSMenuItem) {
        guard let themeName = sender.representedObject as? String,
              let theme = Theme.named(themeName) else { return }
        applyTheme(theme)
    }

    @objc func selectBranchStyleFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let style = BranchStyle(rawValue: raw) else { return }
        applyBranchStyle(style)
    }

    @objc func selectStructureFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let s = Structure(rawValue: raw),
              let canvas = canvasView else { return }
        canvas.performMutation(name: String(localized: "Change Structure")) { sheet in
            sheet.structure = s
        }
    }

    @objc func selectNodeShapeFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let shape = NodeShape(rawValue: raw),
              let canvas = canvasView else { return }
        canvas.applyTopicOutline(.shape(shape), name: String(localized: "Change Node Shape"))
    }

    @objc func selectNodeColorFromMenu(_ sender: NSMenuItem) {
        guard let canvas = canvasView else { return }
        let hex = sender.representedObject as? String
        canvas.performMutation(name: String(localized: "Change Fill Color")) { sheet in
            for targetID in canvas.selectedTopicIDs {
                sheet.updateTopic(withID: targetID) { topic in
                    var st = topic.style ?? TopicStyle()
                    st.fillHex = hex
                    topic.style = st
                }
            }
        }
    }

    @objc func toggleThemeBorderFromMenu(_ sender: NSMenuItem) {
        guard let canvas = canvasView else { return }
        canvas.performMutation(name: String(localized: "Toggle Theme Border")) { sheet in
            sheet.theme.hasNodeBorder.toggle()
            if sheet.theme.hasNodeBorder && sheet.theme.nodeBorderHex == nil {
                sheet.theme.nodeBorderHex = sheet.theme.branchHex(at: 0)
            }
        }
        inspectorView?.update(canvas: canvasView)
    }

    @objc func selectTopicBorderFromMenu(_ sender: NSMenuItem) {
        canvasView?.applyTopicOutline(.border(sender.representedObject as? Bool), name: String(localized: "Change Topic Border"))
    }

    @objc func selectTextAlignmentFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let alignment = TopicTextAlignment(rawValue: raw),
              let canvas = canvasView else { return }
        canvas.setTextAlignment(alignment)
        inspectorView?.update(canvas: canvasView)
    }

    @objc func selectMarkerFromMenu(_ sender: NSMenuItem) {
        canvasView?.selectMarkerFromMenu(sender)
    }

    @objc func clearMarkers(_ sender: Any?) {
        canvasView?.clearMarkers(sender)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleInspector(_:)) {
            menuItem.state = inspectorButtonState(.style)
            return true
        }
        if menuItem.action == #selector(toggleMarkerInspector(_:)) {
            menuItem.state = inspectorButtonState(.markers)
            return true
        }
        if menuItem.action == #selector(selectTextAlignmentFromMenu(_:)) {
            guard let canvas = canvasView, let raw = menuItem.representedObject as? String,
                  let alignment = TopicTextAlignment(rawValue: raw) else { return false }
            let targets = canvas.selectedTopicIDs.compactMap { canvas.sheet.topic(withID: $0) }
            let currentAlignment = targets.first?.textAlignment ?? .left
            menuItem.state = (currentAlignment == alignment) ? .on : .off
            return true
        }
        return true
    }

    // MARK: - Import & Export Actions

    private enum FileConversionError: Int, Error {
        case imageEncodingFailed = 1
        case invalidOutline
    }

    private func exportLayout(for sheet: Sheet) -> LayoutResult {
        TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer(fontName: sheet.theme.fontName))
    }

    @objc func exportPNG(_ sender: Any?) {
        guard let doc = document as? MindrrDocument,
              let sheet = activeSheet,
              let window else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(doc.displayName ?? doc.defaultDraftName()).png"

        panel.beginSheetModal(for: window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            try? DiagnosticLogStore.shared.track("Export PNG") {
                guard let data = PNGExporter.data(sheet: sheet, layout: exportLayout(for: sheet), scale: 2, resources: doc.resources) else {
                    throw FileConversionError.imageEncodingFailed
                }
                try data.write(to: url)
            }
        }
    }

    @objc func exportPDF(_ sender: Any?) {
        guard let doc = document as? MindrrDocument,
              let sheet = activeSheet,
              let window else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "\(doc.displayName ?? doc.defaultDraftName()).pdf"

        panel.beginSheetModal(for: window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            try? DiagnosticLogStore.shared.track("Export PDF") {
                guard let data = PDFExporter.data(sheet: sheet, layout: exportLayout(for: sheet), resources: doc.resources) else {
                    throw FileConversionError.imageEncodingFailed
                }
                try data.write(to: url)
            }
        }
    }

    @objc func exportSVG(_ sender: Any?) {
        guard let doc = document as? MindrrDocument,
              let sheet = activeSheet,
              let window else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.svg]
        panel.nameFieldStringValue = "\(doc.displayName ?? doc.defaultDraftName()).svg"

        panel.beginSheetModal(for: window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            try? DiagnosticLogStore.shared.track("Export SVG") {
                let svg = SVGExporter.export(sheet: sheet, layout: exportLayout(for: sheet), resources: doc.resources)
                try svg.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }

    @objc func exportMarkdown(_ sender: Any?) {
        exportMarkdown(defaultStyle: .headings)
    }

    @objc func exportMarkdownList(_ sender: Any?) {
        exportMarkdown(defaultStyle: .list)
    }

    private func exportMarkdown(defaultStyle: MarkdownFormat.Style) {
        guard let doc = document as? MindrrDocument,
              let sheet = activeSheet, let window else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "\(doc.displayName ?? doc.defaultDraftName()).md"

        let accessoryView = NSView(frame: NSRect(x: 0, y: 0, width: 330, height: 38))
        let formatLabel = NSTextField(labelWithString: String(localized: "Format:"))
        formatLabel.frame = NSRect(x: 0, y: 9, width: 60, height: 20)
        formatLabel.alignment = .right
        accessoryView.addSubview(formatLabel)

        let seg = NSSegmentedControl(
            labels: [String(localized: "Headings Outline (#)"), String(localized: "Bullet List (-)")],
            trackingMode: .selectOne,
            target: nil,
            action: nil
        )
        seg.frame = NSRect(x: 68, y: 7, width: 250, height: 24)
        seg.selectedSegment = (defaultStyle == .list) ? 1 : 0
        accessoryView.addSubview(seg)
        panel.accessoryView = accessoryView

        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            let style: MarkdownFormat.Style = (seg.selectedSegment == 1) ? .list : .headings
            try? DiagnosticLogStore.shared.track("Export Markdown") {
                let md = sheet.centralTopics.map { MarkdownFormat.export(topic: $0, style: style) }.joined(separator: "\n\n")
                try md.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }

    @objc func copyAsMarkdownList(_ sender: Any?) {
        canvasView?.copyAsMarkdownList(sender)
    }

    @objc func copyAsMarkdownOutline(_ sender: Any?) {
        canvasView?.copyAsMarkdownOutline(sender)
    }

    @objc func exportOPML(_ sender: Any?) {
        guard let doc = document as? MindrrDocument,
              let sheet = activeSheet, let window else { return }

        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(doc.displayName ?? doc.defaultDraftName()).opml"

        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            try? DiagnosticLogStore.shared.track("Export OPML") {
                let opml = OPMLFormat.export(sheet: sheet)
                try opml.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }

    @objc func exportXMind(_ sender: Any?) {
        guard let doc = document as? MindrrDocument,
              let sheet = doc.mindDocument.firstSheet,
              let window else { return }

        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(doc.displayName ?? doc.defaultDraftName()).xmind"

        panel.beginSheetModal(for: window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try DiagnosticLogStore.shared.track("Export XMind") {
                    let preview = BitmapRenderer.pngData(sheet: sheet, layout: exportLayout(for: sheet), scale: 1, resources: doc.resources)
                    let data = try XMindFormat.write(document: doc.mindDocument, previewPNG: preview, resources: doc.resources)
                    try data.write(to: url, options: .atomic)
                }
            } catch {
                presentFileConversionError(String(localized: "Could not export “\(url.lastPathComponent)”."), error: error)
            }
        }
    }

    @objc func importMarkdown(_ sender: Any?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.allowsMultipleSelection = false

        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            let importedTopic = try? DiagnosticLogStore.shared.track("Read Markdown Import") {
                let text = try String(contentsOf: url, encoding: .utf8)
                guard let topic = MarkdownFormat.importText(text) else { throw FileConversionError.invalidOutline }
                return topic
            }
            guard let importedTopic else { return }

            self?.canvasView?.performMutation(name: String(localized: "Import Markdown")) { sheet in
                sheet.root = importedTopic
            }
        }
    }

    @objc func importOPML(_ sender: Any?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = UTType.types(tag: ForeignMindMapFormat.opml.rawValue, tagClass: .filenameExtension, conformingTo: nil)
        panel.allowsMultipleSelection = false

        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            let importedTopic = try? DiagnosticLogStore.shared.track("Read OPML Import") {
                let data = try Data(contentsOf: url)
                guard let topic = try OPMLFormat.read(
                    data,
                    fallbackTitle: url.deletingPathExtension().lastPathComponent
                ).firstSheet?.root else {
                    throw FileConversionError.invalidOutline
                }
                return topic
            }
            guard let importedTopic else { return }

            self?.canvasView?.performMutation(name: String(localized: "Import OPML")) { sheet in
                sheet.root = importedTopic
            }
        }
    }

    @objc func importXMind(_ sender: Any?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false

        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do {
                let result = try DiagnosticLogStore.shared.track("Import XMind") {
                    let result = try XMindFormat.readWithReport(archiveData: Data(contentsOf: url))
                    try self.importSheets(result.document.sheets, resources: result.resources, actionName: String(localized: "Import XMind"))
                    return result
                }
                var skipped: [String] = []
                if result.skippedDetachedBranches > 0 {
                    skipped.append(String(localized: "Floating branches skipped: \(result.skippedDetachedBranches)"))
                }
                if result.skippedImages > 0 {
                    skipped.append(String(localized: "Images skipped: \(result.skippedImages)"))
                }
                if !skipped.isEmpty {
                    let alert = NSAlert()
                    alert.messageText = String(localized: "Imported “\(url.lastPathComponent)”.")
                    alert.informativeText = skipped.joined(separator: "\n")
                    alert.beginSheetModal(for: window)
                }
            } catch {
                presentFileConversionError(String(localized: "Could not import “\(url.lastPathComponent)”."), error: error)
            }
        }
    }

    @objc func importForeignMindMap(_ sender: Any?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = MindrrDocumentController.foreignContentTypes
        panel.allowsMultipleSelection = false

        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do {
                let incoming = try DiagnosticLogStore.shared.track("Import Mind Map") {
                    guard let format = ForeignMindMapFormat(rawValue: url.pathExtension.lowercased()) else {
                        throw CocoaError(.fileReadUnknown)
                    }
                    return try format.read(from: url)
                }
                try importSheets(incoming.sheets, actionName: String(localized: "Import Mind Map"))
            } catch {
                presentFileConversionError(String(localized: "Could not import “\(url.lastPathComponent)”."), error: error)
            }
        }
    }

    private func importSheets(_ incoming: [Sheet], resources incomingResources: [String: Data] = [:], actionName: String) throws {
        guard let doc = document as? MindrrDocument, let canvasView,
              let index = doc.mindDocument.sheets.firstIndex(where: { $0.id == canvasView.sheet.id }),
              let first = incoming.first else { return }
        var combinedResources = doc.resources
        for (name, data) in incomingResources {
            if let existing = combinedResources[name], existing != data { throw CocoaError(.fileReadCorruptFile) }
            combinedResources[name] = data
        }
        canvasView.commitPendingEdits()
        var replacement = incoming
        replacement[0].id = canvasView.sheet.id
        replacement[0].theme = canvasView.sheet.theme
        replacement[0].markerIcons = first.markerIcons ?? canvasView.sheet.markerIcons
        var result = doc.mindDocument.sheets
        result.replaceSubrange(index...index, with: replacement)
        replaceSheets(result, selection: canvasView.sheet.id, resources: combinedResources, actionName: actionName)
    }

    private func replaceSheets(_ newSheets: [Sheet], selection: UUID, resources newResources: [String: Data], actionName: String) {
        guard let doc = document as? MindrrDocument, let previousSelection = activeSheet?.id else { return }
        let previousSheets = doc.mindDocument.sheets
        let previousResources = doc.resources
        doc.undoManager?.registerUndo(withTarget: self) { target in
            target.replaceSheets(previousSheets, selection: previousSelection, resources: previousResources, actionName: actionName)
        }
        doc.undoManager?.setActionName(actionName)
        doc.mindDocument.sheets = newSheets
        doc.resources = newResources
        canvasView?.resources = newResources
        if let sheet = newSheets.first(where: { $0.id == selection }) { displaySheet(sheet) }
        doc.updateChangeCount(.changeDone)
    }

    private func presentFileConversionError(_ title: String, error: Error) {
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.beginSheetModal(for: window)
    }

    // MARK: - View Actions

    @objc func zoomIn(_ sender: Any?) {
        canvasView?.zoomIn()
    }

    @objc func zoomOut(_ sender: Any?) {
        canvasView?.zoomOut()
    }

    @objc func actualSize(_ sender: Any?) {
        canvasView?.actualSize()
    }

    @objc func fitToWindow(_ sender: Any?) {
        canvasView?.fitToWindow()
    }

    // MARK: - Command Palette

    private var commandPaletteController: CommandPaletteWindowController?

    @objc func showCommandPalette(_ sender: Any?) {
        if commandPaletteController == nil {
            commandPaletteController = CommandPaletteWindowController()
        }
        commandPaletteController?.show(for: self)
    }

    // MARK: - Toolbar Setup

    private func setupToolbar(for window: NSWindow) {
        let toolbar = NSToolbar(identifier: "MindrrMainWindowToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.showsBaselineSeparator = false
        window.toolbar = toolbar
        updateInspectorToolbarItems()
        observeWindowTitle(window)
    }

    private func observeWindowTitle(_ window: NSWindow) {
        titleObservation = window.observe(\.title, options: [.initial, .new]) { [weak self] _, _ in
            self?.refreshDocumentTitle()
        }
        editedObservation = window.observe(\.isDocumentEdited, options: [.initial, .new]) { [weak self] _, _ in
            self?.refreshDocumentTitle()
        }
    }

    func refreshDocumentTitle() {
        let docTitle = (document as? MindrrDocument)?.displayName ?? window?.title ?? ""
        let resolvedTitle = docTitle.isEmpty ? (window?.title ?? "") : docTitle
        titleToolbarView?.update(title: resolvedTitle, isEdited: window?.isDocumentEdited ?? false)
        window?.toolbar?.validateVisibleItems()
    }

    private func toggleDocumentTitlePopover() {
        guard let doc = document as? MindrrDocument,
              let window,
              let titleView = titleToolbarView else { return }
        canvasView?.commitPendingEdits()
        if documentTitlePopover == nil {
            documentTitlePopover = DocumentTitlePopover()
        }
        documentTitlePopover?.toggle(for: doc, relativeTo: titleView, in: window)
    }

    // MARK: - Toolbar Actions

    @objc func toolbarAddSubtopic(_ sender: Any?) {
        canvasView?.insertChildAndEdit()
    }

    @objc func toolbarAddTopic(_ sender: Any?) {
        canvasView?.insertSiblingAndEdit()
    }

    @objc func toolbarDeleteTopic(_ sender: Any?) {
        canvasView?.deleteSelected()
    }

    @objc func toolbarAddRelationship(_ sender: Any?) {
        canvasView?.triggerRelationshipAction()
    }

    @objc func toolbarAddSummary(_ sender: Any?) {
        canvasView?.addSummary()
    }

    @objc func addPriority1(_ sender: Any?) {
        canvasView?.toggleMarker(.priority(1))
    }

    @objc func addPriority2(_ sender: Any?) {
        canvasView?.toggleMarker(.priority(2))
    }

    @objc func addPriority3(_ sender: Any?) {
        canvasView?.toggleMarker(.priority(3))
    }

    @objc func toggleFlagMarker(_ sender: Any?) {
        canvasView?.toggleMarker(.flag)
    }

    @objc func toggleStarMarker(_ sender: Any?) {
        canvasView?.toggleMarker(.star)
    }

    @objc func addProgress25(_ sender: Any?) {
        canvasView?.toggleMarker(.progress(2))
    }

    @objc func addProgress50(_ sender: Any?) {
        canvasView?.toggleMarker(.progress(4))
    }

    @objc func addProgress100(_ sender: Any?) {
        canvasView?.toggleMarker(.progress(8))
    }

    func applyBranchColorMode(multiColor: Bool, singleHex: String? = nil) {
        canvasView?.performMutation(name: multiColor ? String(localized: "Multicolor Branches") : String(localized: "Solid Color Branches")) { sheet in
            sheet.theme.multiColorBranches = multiColor
            if let singleHex {
                sheet.theme.singleBranchHex = singleHex
            }
        }
        inspectorView?.update(canvas: canvasView)
    }

    @objc func selectBranchColorModeFromMenu(_ sender: NSMenuItem) {
        guard let isMulti = sender.representedObject as? Bool else { return }
        applyBranchColorMode(multiColor: isMulti)
    }
}

// MARK: - NSToolbarDelegate

extension MindrrWindowController: NSToolbarDelegate {
    private static let titleItem = NSToolbarItem.Identifier("documentTitle")
    private static let relationshipItem = NSToolbarItem.Identifier("addRelationship")
    private static let summaryItem = NSToolbarItem.Identifier("addSummary")
    private static let markerItem = NSToolbarItem.Identifier("markerInspector")
    private static let styleItem = NSToolbarItem.Identifier("styleInspector")

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            Self.titleItem,
            .flexibleSpace,
            Self.relationshipItem,
            Self.summaryItem,
            .space,
            Self.markerItem,
            Self.styleItem
        ]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
        switch itemIdentifier {
        case Self.titleItem:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = ""
            item.paletteLabel = String(localized: "Document Title")
            item.toolTip = String(localized: "Rename or Move Document")
            let view = DocumentTitleToolbarView()
            view.onClick = { [weak self] in
                self?.toggleDocumentTitlePopover()
            }
            if let canvasChrome {
                view.applyChrome(canvasChrome)
            }
            let initialTitle = (document as? MindrrDocument)?.displayName ?? window?.title ?? ""
            view.update(title: initialTitle, isEdited: window?.isDocumentEdited ?? false)
            item.view = view
            if flag {
                titleToolbarView = view
            }
            return item

        case Self.relationshipItem:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = ""
            item.paletteLabel = String(localized: "Relationship")
            item.toolTip = String(localized: "Relationship Arrow (⌘⇧H)")
            item.image = NSImage(systemSymbolName: "app.connected.to.app.below.fill", accessibilityDescription: item.paletteLabel)?
                .withSymbolConfiguration(config)
            item.target = self
            item.action = #selector(toolbarAddRelationship(_:))
            return item

        case Self.summaryItem:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = String(localized: "Summary")
            item.paletteLabel = item.label
            item.toolTip = String(localized: "Summary (⌘]})")
            item.target = self
            item.action = #selector(toolbarAddSummary(_:))
            let button = ToolbarIconButton(image: Self.summaryToolbarImage(), target: self,
                                           action: #selector(toolbarAddSummary(_:)), dividerAfter: Self.relationshipItem)
            button.toolTip = item.toolTip
            button.setAccessibilityLabel(item.label)
            item.view = button
            return item

        case Self.markerItem:
            let iconConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            return panelToolbarItem(itemIdentifier, panel: .markers, title: String(localized: "Markers"),
                                    normalImage: NSImage(systemSymbolName: "flag", accessibilityDescription: nil)?
                                        .withSymbolConfiguration(iconConfig),
                                    pressedImage: NSImage(systemSymbolName: "flag.fill", accessibilityDescription: nil)?
                                        .withSymbolConfiguration(iconConfig),
                                    action: #selector(toggleMarkerInspector(_:)))

        case Self.styleItem:
            return panelToolbarItem(itemIdentifier, panel: .style, title: String(localized: "Inspector"),
                                    normalImage: Self.sidebarToolbarImage(filled: false),
                                    pressedImage: Self.sidebarToolbarImage(filled: true),
                                    dividerAfter: Self.markerItem,
                                    action: #selector(toggleInspector(_:)))

        default:
            return nil
        }
    }

    private func panelToolbarItem(_ identifier: NSToolbarItem.Identifier, panel: MindrrInspectorView.Panel,
                                  title: String, normalImage: NSImage?, pressedImage: NSImage?,
                                  dividerAfter: NSToolbarItem.Identifier? = nil,
                                  action: Selector) -> NSToolbarItem {
        let button = ToolbarIconButton(image: normalImage ?? NSImage(), target: self, action: action,
                                       dividerAfter: dividerAfter)
        button.setButtonType(.pushOnPushOff)
        button.alternateImage = pressedImage
        if let cell = button.cell as? NSButtonCell {
            cell.highlightsBy = [.contentsCellMask]
            cell.showsStateBy = [.contentsCellMask]
        }
        button.state = inspectorButtonState(panel)
        button.toolTip = title
        button.setAccessibilityLabel(title)

        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = title
        item.paletteLabel = title
        item.toolTip = title
        item.target = self
        item.action = action
        item.view = button
        return item
    }

    private static func sidebarToolbarImage(filled: Bool) -> NSImage {
        let size = NSSize(width: 17, height: 16)
        let image = NSImage(size: size, flipped: false) { _ in
            let frame = NSRect(x: 1.25, y: 2.5, width: 14.5, height: 11)
            let dividerX: CGFloat = 10.5
            let outline = NSBezierPath(roundedRect: frame, xRadius: 2, yRadius: 2)

            NSColor.black.set()
            if filled {
                NSGraphicsContext.saveGraphicsState()
                outline.addClip()
                NSRect(x: dividerX, y: frame.minY, width: frame.maxX - dividerX, height: frame.height).fill()
                NSGraphicsContext.restoreGraphicsState()
            } else {
                let lines = NSBezierPath()
                lines.move(to: NSPoint(x: dividerX, y: frame.minY))
                lines.line(to: NSPoint(x: dividerX, y: frame.maxY))
                for y: CGFloat in [7, 9.5] {
                    lines.move(to: NSPoint(x: 12.25, y: y))
                    lines.line(to: NSPoint(x: 14, y: y))
                }
                lines.lineWidth = 0.9
                lines.lineCapStyle = .round
                lines.stroke()
            }
            outline.lineWidth = 1.15
            outline.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }

    /// Creates a composite template icon representing a mind map summary: text lines unified by a right brace (`≡ + }`).
    private static func summaryToolbarImage() -> NSImage {
        let size = NSSize(width: 17, height: 16)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }

            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setLineWidth(1.55)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            // 1. Draw three crisp horizontal lines on the left matching toolbar SF Symbol height and weight
            for lineY: CGFloat in [12.6, 8.0, 3.4] {
                ctx.move(to: CGPoint(x: 1.3, y: lineY))
                ctx.addLine(to: CGPoint(x: 8.8, y: lineY))
            }
            ctx.strokePath()

            // 2. Draw brace } on the right matching the vertical span of the relationship icon
            let braceX: CGFloat = 11.2
            let tipX: CGFloat = 15.4
            let topY: CGFloat = 14.4
            let bottomY: CGFloat = 1.6
            let midY: CGFloat = (topY + bottomY) / 2

            let path = CGMutablePath()
            path.move(to: CGPoint(x: braceX, y: topY))
            path.addQuadCurve(to: CGPoint(x: braceX + 1.3, y: topY - 1.8), control: CGPoint(x: braceX + 1.3, y: topY))
            path.addQuadCurve(to: CGPoint(x: tipX, y: midY), control: CGPoint(x: braceX + 1.3, y: midY + 1.1))
            path.addQuadCurve(to: CGPoint(x: braceX + 1.3, y: bottomY + 1.8), control: CGPoint(x: braceX + 1.3, y: midY - 1.1))
            path.addQuadCurve(to: CGPoint(x: braceX, y: bottomY), control: CGPoint(x: braceX + 1.3, y: bottomY))

            ctx.addPath(path)
            ctx.strokePath()

            return true
        }
        image.isTemplate = true
        return image
    }
}

/// Renders the document title and edited state inside a clickable toolbar capsule.
private final class DocumentTitleToolbarView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let chevronImageView = NSImageView()
    private let editedLabel = NSTextField(labelWithString: String(localized: "Edited"))
    private var chrome: CanvasChrome?
    var onClick: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(true)
        setAccessibilityRole(.button)

        let titleFontSize = NSFont.systemFontSize
        titleLabel.font = .systemFont(ofSize: titleFontSize, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)

        let chevronFontSize = max(8, titleFontSize - 4)
        let chevronConfig = NSImage.SymbolConfiguration(pointSize: chevronFontSize, weight: .semibold)
        chevronImageView.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(chevronConfig)
        chevronImageView.contentTintColor = .secondaryLabelColor
        chevronImageView.imageScaling = .scaleProportionallyDown
        chevronImageView.setContentHuggingPriority(.required, for: .horizontal)
        chevronImageView.setContentCompressionResistancePriority(.required, for: .horizontal)

        editedLabel.font = .systemFont(ofSize: 10, weight: .regular)
        editedLabel.textColor = .secondaryLabelColor
        editedLabel.lineBreakMode = .byTruncatingTail
        editedLabel.maximumNumberOfLines = 1
        editedLabel.isHidden = true

        let titleRow = NSStackView(views: [titleLabel, chevronImageView])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 6

        let stack = NSStackView(views: [titleRow, editedLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let hugLeading = stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 17)
        hugLeading.priority = .defaultHigh
        let hugTrailing = stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -15)
        hugTrailing.priority = .defaultHigh

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 17),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -15),
            hugLeading,
            hugTrailing,
            stack.centerXAnchor.constraint(equalTo: centerXAnchor, constant: 1),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 28),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 96),
            widthAnchor.constraint(lessThanOrEqualToConstant: 320)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) != nil ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        alphaValue = 0.65
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let pt = convert(next.locationInWindow, from: nil)
            let inside = bounds.insetBy(dx: -4, dy: -4).contains(pt)
            alphaValue = inside ? 0.65 : 1.0
            if next.type == .leftMouseUp {
                alphaValue = 1.0
                if inside {
                    onClick?()
                }
                return
            }
        }
        alphaValue = 1.0
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }

    func applyChrome(_ chrome: CanvasChrome) {
        self.chrome = chrome
        titleLabel.textColor = chrome.text
        chevronImageView.contentTintColor = chrome.secondaryText
        editedLabel.textColor = chrome.secondaryText
    }

    func update(title: String, isEdited: Bool) {
        titleLabel.stringValue = title
        setAccessibilityLabel(title)
        editedLabel.isHidden = !isEdited
        if let chrome {
            titleLabel.textColor = chrome.text
            chevronImageView.contentTintColor = chrome.secondaryText
            editedLabel.textColor = chrome.secondaryText
        }
        invalidateIntrinsicContentSize()
        needsLayout = true
    }
}

private final class ToolbarIconButton: NSButton {
    private let dividerAfter: NSToolbarItem.Identifier?

    init(image: NSImage, target: AnyObject, action: Selector, dividerAfter: NSToolbarItem.Identifier?) {
        self.dividerAfter = dividerAfter
        super.init(frame: .zero)
        title = ""
        self.image = image
        imagePosition = .imageOnly
        bezelStyle = .texturedRounded
        self.target = target
        self.action = action
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard #available(macOS 26.0, *), let dividerAfter,
              let items = window?.toolbar?.visibleItems,
              let index = items.firstIndex(where: { $0.view === self }), index > 0,
              items[index - 1].itemIdentifier == dividerAfter else { return }

        let x = userInterfaceLayoutDirection == .rightToLeft ? bounds.maxX - 1 : bounds.minX
        NSColor.separatorColor.setFill()
        NSRect(x: x, y: bounds.midY - 6, width: 1, height: 12).fill()
    }
}

/// Full-window root container that renders the active sheet's exact theme background color
/// behind the titlebar, toolbar glass capsules, and native window tab bar.
private final class WindowContentContainerView: NSView {
    var themeBackgroundColor: CGColor {
        didSet {
            guard oldValue != themeBackgroundColor else { return }
            layer?.backgroundColor = themeBackgroundColor
            needsDisplay = true
        }
    }

    init(frame frameRect: NSRect, themeBackgroundColor: CGColor) {
        self.themeBackgroundColor = themeBackgroundColor
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = themeBackgroundColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isOpaque: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = themeBackgroundColor
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(themeBackgroundColor)
        ctx.fill(dirtyRect)
    }
}
