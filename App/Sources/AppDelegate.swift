import AppKit
import CoreSpotlight
import MindKit

/// Application delegate managing the app lifecycle and main menu bar.
///
/// Builds standard Mac menus entirely in code, avoiding XIB/storyboard loading
/// overhead and keeping cold start time well within our < 400ms performance budget.
@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSMenuDelegate {
    private static var sharedDelegate: AppDelegate?
    private weak var documentFileMenu: NSMenu?
    private weak var recentDocumentsMenu: NSMenu?
    private var recentDocumentsLabeler: RecentDocumentsMenuLabeler?
    private weak var sheetsMenuItem: NSMenuItem?
    private var diagnosticCleanup: DispatchSourceTimer?
    private static let quitAfterLastWindowClosesKey = "MindrrQuitAfterLastWindowCloses"
    private static let hasLaunchedKey = "MapletHasLaunchedBefore"
    private static let onboardingFinishedKey = "MindrrOnboardingFinished"

    static var quitsAfterLastWindowCloses: Bool {
        get { UserDefaults.standard.bool(forKey: quitAfterLastWindowClosesKey) }
        set { UserDefaults.standard.set(newValue, forKey: quitAfterLastWindowClosesKey) }
    }

    static func main() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        if CommandLine.arguments.dropFirst().first == MindrrAIAccess.launchArgument {
            var server = MindrrMCPServer(version: version ?? "0", openDocuments: MindrrAIAccess.openDocuments)
            server.run()
            return
        }
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        DiagnosticLogStore.shared.startSession(version: [version, build].compactMap { $0 }.joined(separator: " / "))
        AppLanguage.migrateLanguageOverride()
        let app = NSApplication.shared
        let delegate = AppDelegate()
        sharedDelegate = delegate
        app.delegate = delegate
        _ = MindrrDocumentController.mindrr
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        NotificationCenter.default.addObserver(self, selector: #selector(languageDidChange), name: AppLanguage.didChange, object: nil)
    }

    @MainActor
    @objc private func languageDidChange() {
        setupMainMenu()
    }

    private var onboardingController: OnboardingWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let nextDay = DiagnosticLogStore.day(containing: Date()) + 1
        let deadline = DispatchWallTime(timespec: timespec(tv_sec: nextDay * Int(DiagnosticLogStore.dayLength), tv_nsec: 0))
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(wallDeadline: deadline, repeating: DiagnosticLogStore.dayLength)
        timer.setEventHandler { DiagnosticLogStore.shared.prune() }
        timer.resume()
        diagnosticCleanup = timer
        AppAppearance.current.apply()
        AppAppearance.startObserving()
        NSApplication.shared.servicesProvider = self
        NSApp.activate(ignoringOtherApps: true)

        let defaults = UserDefaults.standard
        let shouldShowOnboarding = !defaults.bool(forKey: Self.hasLaunchedKey)
            && !defaults.bool(forKey: Self.onboardingFinishedKey)
        defaults.set(true, forKey: Self.hasLaunchedKey)
        if shouldShowOnboarding {
            let controller = OnboardingWindowController { [weak self] in
                UserDefaults.standard.set(true, forKey: Self.onboardingFinishedKey)
                self?.onboardingController = nil
                self?.openStartupDocumentIfNeeded()
            }
            onboardingController = controller
            controller.showWindow(nil)
            controller.window?.makeKeyAndOrderFront(nil)
        } else {
            openStartupDocumentIfNeeded()
        }

        HoldToQuitController.shared.startMonitoring()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        onboardingController == nil && Self.quitsAfterLastWindowCloses
    }

    func applicationWillResignActive(_ notification: Notification) {
        HoldToQuitController.shared.cancelHold()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if onboardingController != nil {
            UserDefaults.standard.set(true, forKey: Self.onboardingFinishedKey)
        }
        HoldToQuitController.shared.stopMonitoring()
        diagnosticCleanup?.cancel()
        DiagnosticLogStore.shared.finishSession()
    }

    private func openStartupDocumentIfNeeded() {
        guard NSDocumentController.shared.documents.isEmpty else { return }
        DiagnosticLogStore.shared.record(.action, "New Document")
        openNewDocument()
    }

    private func openNewDocument() {
        do {
            _ = try NSDocumentController.shared.openUntitledDocumentAndDisplay(true)
        } catch {
            DiagnosticLogStore.shared.record(.failure, "New Document", error: error)
            let doc = MindrrDocument()
            MindrrDocumentController.mindrr.assignUntitledName(to: doc)
            NSDocumentController.shared.addDocument(doc)
            doc.makeWindowControllers()
            doc.showWindows()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !flag else { return true }
        openNewDocument()
        return false
    }

    // MARK: - Services Menu Provider

    @objc func createMindMapFromSelection(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>?) {
        guard let text = pboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            error?.pointee = "No valid text provided in selection" as NSString
            return
        }

        let importedTopic = MarkdownFormat.importText(text) ?? Topic(text)
        let sheet = Sheet(title: "New Map", structure: .logicRight, theme: .light, root: importedTopic)
        let doc = MindrrDocument()
        doc.mindDocument = MindMapDocument(sheets: [sheet])

        NSDocumentController.shared.addDocument(doc)
        doc.makeWindowControllers()
        doc.showWindows()
    }

    // MARK: - Spotlight Search Continuation

    func application(_ application: NSApplication, continue userActivity: NSUserActivity, restorationHandler: @escaping ([NSUserActivityRestoring]) -> Void) -> Bool {
        guard let identifier = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
              let location = SpotlightIndexer.Location(identifier: identifier) else { return false }
        NSDocumentController.shared.openDocument(withContentsOf: location.url, display: true) { document, _, error in
            if let error {
                application.presentError(error)
                return
            }
            guard let doc = document as? MindrrDocument,
                  let destination = location.resolve(in: doc.mindDocument),
                  let controller = doc.windowControllers.first as? MindrrWindowController,
                  controller.showSheet(id: destination.sheetID) else { return }
            if let topicID = destination.topicID {
                controller.canvasView?.revealTopic(id: topicID)
            }
        }
        return true
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    @objc private func chooseAutosaveFolder(_ sender: Any?) {
        MindrrAutosaveFolder.choose(in: NSApp.keyWindow) { result in
            if case .failure(let error) = result { NSApp.presentError(error) }
        }
    }

    // MARK: - Settings, About & Shortcuts Dialogs

    @objc func showSettings(_ sender: Any?) {
        SettingsWindowController.shared.show()
    }

    @objc func showAbout(_ sender: Any?) {
        AboutWindowController.shared.show()
    }

    @objc func showKeyboardShortcuts(_ sender: Any?) {
        ShortcutsWindowController.shared.show()
    }

    // MARK: - Appearance Menu Actions

    @objc func setAppearanceFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let appearance = AppAppearance(rawValue: raw) else { return }
        appearance.apply()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(saveMindMapAs(_:)) { return activeMindrrDocument != nil }
        if menuItem.action == #selector(setAppearanceFromMenu(_:)),
           let raw = menuItem.representedObject as? String,
           let appearance = AppAppearance(rawValue: raw) {
            menuItem.state = (AppAppearance.current == appearance) ? .on : .off
            return true
        }
        return true
    }

    private var activeMindrrDocument: MindrrDocument? {
        NSApp.mainWindow?.windowController?.document as? MindrrDocument
    }

    @objc private func saveMindMapAs(_ sender: Any?) {
        activeMindrrDocument?.saveAs(sender)
    }

    func menuHasKeyEquivalent(
        _ menu: NSMenu,
        for event: NSEvent,
        target: AutoreleasingUnsafeMutablePointer<AnyObject?>,
        action: UnsafeMutablePointer<Selector?>
    ) -> Bool {
        // AppKit displays shortcuts on submenu items separately from dispatching them.
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard menu === documentFileMenu, modifiers == [.command, .shift],
              event.charactersIgnoringModifiers?.lowercased() == "o" else { return false }
        target.pointee = self
        action.pointee = #selector(showRecentDocuments(_:))
        return true
    }

    @objc private func showRecentDocuments(_ sender: Any?) {
        guard let menu = recentDocumentsMenu,
              let frame = NSApp.keyWindow?.frame ?? NSScreen.main?.visibleFrame else { return }
        recentDocumentsLabeler?.relabel(menu)
        menu.popUp(positioning: nil, at: NSPoint(x: frame.minX + 20, y: frame.maxY - 48), in: nil)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === documentFileMenu {
            if let recentDocumentsMenu { recentDocumentsLabeler?.relabel(recentDocumentsMenu) }
            menu.updateDocumentActions(saveAsTitle: String(localized: "Save As"))
            return
        }
        guard let item = sheetsMenuItem, item.menu === menu, let submenu = item.submenu else { return }
        let controller = NSApp.mainWindow?.windowController as? MindrrWindowController
        let sheets = controller?.sheets ?? []
        item.isHidden = sheets.count < 2
        submenu.removeAllItems()
        guard let controller, !item.isHidden else { return }
        for (index, sheet) in sheets.enumerated() {
            let title = sheet.title.isEmpty ? String(localized: "Sheet \(index + 1)") : sheet.title
            let sheetItem = submenu.addItem(
                withTitle: title, action: #selector(MindrrWindowController.showSheetFromMenu(_:)), keyEquivalent: ""
            )
            sheetItem.target = controller
            sheetItem.representedObject = sheet.id
            sheetItem.state = controller.activeSheet?.id == sheet.id ? .on : .off
        }
    }

    // MARK: - Menu Setup

    @MainActor
    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // 1. App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        let aboutItem = appMenu.addItem(withTitle: String(localized: "About Mindrr"), action: #selector(showAbout(_:)), keyEquivalent: "")
        aboutItem.target = self
        appMenu.addItem(NSMenuItem.separator())
        let settingsItem = appMenu.addItem(withTitle: String(localized: "Settings"), action: #selector(showSettings(_:)), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: String(localized: "Hide Mindrr"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthersItem = appMenu.addItem(withTitle: String(localized: "Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: String(localized: "Show All"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: String(localized: "Quit Mindrr"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 2. File Menu
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: String(localized: "File"))
        documentFileMenu = fileMenu
        fileMenu.delegate = self
        fileMenu.addItem(withTitle: String(localized: "New"), action: #selector(NSDocumentController.newDocument(_:)), keyEquivalent: "n")
        fileMenu.addItem(withTitle: String(localized: "Open"), action: #selector(NSDocumentController.openDocument(_:)), keyEquivalent: "o")

        let openRecentMenu = NSMenu(title: String(localized: "Open Recent"))
        openRecentMenu.perform(NSSelectorFromString("_setMenuName:"), with: "NSRecentDocumentsMenu")
        recentDocumentsMenu = openRecentMenu
        recentDocumentsLabeler = RecentDocumentsMenuLabeler(menu: openRecentMenu)
        let openRecentItem = fileMenu.addItem(withTitle: String(localized: "Open Recent"), action: nil, keyEquivalent: "O")
        openRecentItem.keyEquivalentModifierMask = [.command, .shift]
        openRecentItem.submenu = openRecentMenu

        fileMenu.addItem(NSMenuItem.separator())
        fileMenu.addItem(withTitle: String(localized: "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenu.addItem(withTitle: String(localized: "Save"), action: #selector(NSDocument.save(_:)), keyEquivalent: MindrrDocument.saveKeyEquivalent)
        let saveAsItem = fileMenu.addItem(withTitle: String(localized: "Save As"), action: #selector(saveMindMapAs(_:)), keyEquivalent: "S")
        saveAsItem.target = self
        saveAsItem.keyEquivalentModifierMask = [.command, .shift]
        let autosaveFolder = fileMenu.addItem(
            withTitle: String(localized: "Autosave Location"),
            action: #selector(chooseAutosaveFolder(_:)),
            keyEquivalent: ""
        )
        autosaveFolder.target = self
        fileMenu.addItem(withTitle: String(localized: "Revert to Saved"), action: #selector(NSDocument.revertToSaved(_:)), keyEquivalent: "r")

        fileMenu.addItem(NSMenuItem.separator())

        // Import Submenu
        let importSubmenu = NSMenu(title: String(localized: "Import"))
        importSubmenu.addItem(withTitle: String(localized: "XMind (.xmind)"), action: #selector(MindrrWindowController.importXMind(_:)), keyEquivalent: "")
        importSubmenu.addItem(withTitle: String(localized: "FreeMind, Freeplane, MindManager, or MindNode"), action: #selector(MindrrWindowController.importForeignMindMap(_:)), keyEquivalent: "")
        importSubmenu.addItem(withTitle: String(localized: "Markdown Outline"), action: #selector(MindrrWindowController.importMarkdown(_:)), keyEquivalent: "")
        importSubmenu.addItem(withTitle: String(localized: "OPML Outline"), action: #selector(MindrrWindowController.importOPML(_:)), keyEquivalent: "")
        let importParentItem = fileMenu.addItem(withTitle: String(localized: "Import"), action: nil, keyEquivalent: "")
        importParentItem.submenu = importSubmenu

        // Export Submenu
        let exportSubmenu = NSMenu(title: String(localized: "Export"))
        exportSubmenu.addItem(withTitle: String(localized: "PNG Image"), action: #selector(MindrrWindowController.exportPNG(_:)), keyEquivalent: "")
        exportSubmenu.addItem(withTitle: String(localized: "PDF Document"), action: #selector(MindrrWindowController.exportPDF(_:)), keyEquivalent: "")
        exportSubmenu.addItem(withTitle: String(localized: "SVG Vector"), action: #selector(MindrrWindowController.exportSVG(_:)), keyEquivalent: "")
        exportSubmenu.addItem(withTitle: String(localized: "Markdown Outline (Headings)"), action: #selector(MindrrWindowController.exportMarkdown(_:)), keyEquivalent: "")
        exportSubmenu.addItem(withTitle: String(localized: "Markdown List (Bullets)"), action: #selector(MindrrWindowController.exportMarkdownList(_:)), keyEquivalent: "")
        exportSubmenu.addItem(withTitle: String(localized: "OPML"), action: #selector(MindrrWindowController.exportOPML(_:)), keyEquivalent: "")
        exportSubmenu.addItem(withTitle: String(localized: "XMind (.xmind)"), action: #selector(MindrrWindowController.exportXMind(_:)), keyEquivalent: "")
        let exportParentItem = fileMenu.addItem(withTitle: String(localized: "Export"), action: nil, keyEquivalent: "")
        exportParentItem.submenu = exportSubmenu

        fileMenu.addItem(NSMenuItem.separator())
        let pageSetupItem = fileMenu.addItem(withTitle: String(localized: "Page Setup"), action: #selector(NSDocument.runPageLayout(_:)), keyEquivalent: "P")
        pageSetupItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(withTitle: String(localized: "Print"), action: #selector(NSDocument.printDocument(_:)), keyEquivalent: "p")

        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // 3. Edit Menu
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: String(localized: "Edit"))
        editMenu.addItem(withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        let copyListItem = editMenu.addItem(
            withTitle: String(localized: "Copy as Markdown List"),
            action: #selector(MindrrCanvasView.copyAsMarkdownList(_:)),
            keyEquivalent: "c"
        )
        copyListItem.keyEquivalentModifierMask = [.command, .option]

        let copyOutlineItem = editMenu.addItem(
            withTitle: String(localized: "Copy as Markdown Outline"),
            action: #selector(MindrrCanvasView.copyAsMarkdownOutline(_:)),
            keyEquivalent: "C"
        )
        copyOutlineItem.keyEquivalentModifierMask = [.command, .option, .shift]
        let copyPNGItem = editMenu.addItem(
            withTitle: String(localized: "Copy Selection as PNG Image"),
            action: #selector(MindrrCanvasView.copySelectionAsPNG(_:)),
            keyEquivalent: "C"
        )
        copyPNGItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let duplicateItem = editMenu.addItem(withTitle: String(localized: "Duplicate"), action: #selector(MindrrCanvasView.duplicateSelected(_:)), keyEquivalent: "d")
        duplicateItem.keyEquivalentModifierMask = [.command]
        let deleteMenuItem = editMenu.addItem(
            withTitle: String(localized: "Delete"),
            action: #selector(MindrrCanvasView.deleteTopicFromMenu(_:)),
            keyEquivalent: "\u{08}"
        )
        deleteMenuItem.keyEquivalentModifierMask = []
        editMenu.addItem(withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        editMenu.addItem(NSMenuItem.separator())
        let moveUpItem = editMenu.addItem(
            withTitle: String(localized: "Move Topic Up"),
            action: #selector(MindrrCanvasView.moveTopicUp(_:)),
            keyEquivalent: "\u{F700}"
        )
        moveUpItem.keyEquivalentModifierMask = [.command, .option]

        let moveDownItem = editMenu.addItem(
            withTitle: String(localized: "Move Topic Down"),
            action: #selector(MindrrCanvasView.moveTopicDown(_:)),
            keyEquivalent: "\u{F701}"
        )
        moveDownItem.keyEquivalentModifierMask = [.command, .option]

        let indentItem = editMenu.addItem(
            withTitle: String(localized: "Indent Topic (Make Subtopic)"),
            action: #selector(MindrrCanvasView.indentTopic(_:)),
            keyEquivalent: "]"
        )
        indentItem.keyEquivalentModifierMask = [.command]

        let outdentItem = editMenu.addItem(
            withTitle: String(localized: "Outdent Topic (Promote)"),
            action: #selector(MindrrCanvasView.outdentTopic(_:)),
            keyEquivalent: "["
        )
        outdentItem.keyEquivalentModifierMask = [.command]

        editMenu.addItem(NSMenuItem.separator())
        let relItem = editMenu.addItem(
            withTitle: String(localized: "Relationship Arrow"),
            action: #selector(MindrrCanvasView.triggerRelationshipAction),
            keyEquivalent: "H"
        )
        relItem.keyEquivalentModifierMask = [.command, .shift]

        let summaryItem = editMenu.addItem(
            withTitle: String(localized: "Summary"),
            action: #selector(MindrrCanvasView.addSummary),
            keyEquivalent: "]"
        )
        summaryItem.keyEquivalentModifierMask = [.command, .shift]

        let noteItem = editMenu.addItem(
            withTitle: String(localized: "Topic Note"),
            action: #selector(MindrrWindowController.editSelectedTopicNote(_:)),
            keyEquivalent: "n"
        )
        noteItem.keyEquivalentModifierMask = [.command, .option]

        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // 4. View Menu
        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: String(localized: "View"))
        viewMenu.delegate = self
        let paletteItem = viewMenu.addItem(withTitle: String(localized: "Command Palette"), action: #selector(MindrrWindowController.showCommandPalette(_:)), keyEquivalent: "k")
        paletteItem.keyEquivalentModifierMask = [.command]
        viewMenu.addItem(NSMenuItem.separator())
        viewMenu.addItem(withTitle: String(localized: "Actual Size (100%)"), action: #selector(MindrrWindowController.actualSize(_:)), keyEquivalent: "0")
        viewMenu.addItem(withTitle: String(localized: "Zoom In"), action: #selector(MindrrWindowController.zoomIn(_:)), keyEquivalent: "+")
        viewMenu.addItem(withTitle: String(localized: "Zoom Out"), action: #selector(MindrrWindowController.zoomOut(_:)), keyEquivalent: "-")
        let fitItem = viewMenu.addItem(withTitle: String(localized: "Fit to Window"), action: #selector(MindrrWindowController.fitToWindow(_:)), keyEquivalent: "F")
        fitItem.keyEquivalentModifierMask = [.command, .shift]
        let canvasOptionsItem = viewMenu.addItem(withTitle: String(localized: "Canvas Options"), action: #selector(MindrrWindowController.toggleCanvasOptions(_:)), keyEquivalent: "j")
        canvasOptionsItem.keyEquivalentModifierMask = [.command]
        viewMenu.addItem(withTitle: String(localized: "Inspector"), action: #selector(MindrrWindowController.toggleInspector(_:)), keyEquivalent: "")
        viewMenu.addItem(withTitle: String(localized: "Markers"), action: #selector(MindrrWindowController.toggleMarkerInspector(_:)), keyEquivalent: "")
        let sheetsTitle = String(localized: "Sheets")
        let sheetsItem = viewMenu.addItem(withTitle: sheetsTitle, action: nil, keyEquivalent: "")
        sheetsItem.isHidden = true
        sheetsItem.submenu = NSMenu(title: sheetsTitle)
        sheetsMenuItem = sheetsItem
        viewMenu.addItem(NSMenuItem.separator())

        // Appearance Submenu
        let appearanceSubmenu = NSMenu(title: String(localized: "Appearance"))
        for mode in AppAppearance.allCases {
            let item = NSMenuItem(title: mode.localizedTitle, action: #selector(setAppearanceFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            appearanceSubmenu.addItem(item)
        }
        let appearanceParentItem = viewMenu.addItem(withTitle: String(localized: "Appearance"), action: nil, keyEquivalent: "")
        appearanceParentItem.submenu = appearanceSubmenu

        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        // 5. Format & Theme Menu
        let formatMenuItem = NSMenuItem()
        let formatMenu = NSMenu(title: String(localized: "Format"))

        let styleItem = formatMenu.addItem(withTitle: String(localized: "Style Inspector"), action: #selector(MindrrWindowController.toggleStyleInspector(_:)), keyEquivalent: "s")
        styleItem.keyEquivalentModifierMask = [.command, .option]

        formatMenu.addItem(NSMenuItem.separator())

        // Themes Submenu
        let themesSubmenu = NSMenu(title: String(localized: "Theme"))
        for theme in Theme.builtInThemes {
            let item = NSMenuItem(title: theme.name, action: #selector(MindrrWindowController.selectThemeFromMenu(_:)), keyEquivalent: "")
            item.representedObject = theme.name
            themesSubmenu.addItem(item)
        }
        let themeParentItem = formatMenu.addItem(withTitle: String(localized: "Theme"), action: nil, keyEquivalent: "")
        themeParentItem.submenu = themesSubmenu

        // Branch Style Submenu
        let branchSubmenu = NSMenu(title: String(localized: "Branch Style"))
        let branchStyles: [(name: String, style: BranchStyle)] = [
            (String(localized: "Curve"), .curve),
            (String(localized: "Straight"), .straight),
            (String(localized: "Right"), .rightAngle)
        ]
        for s in branchStyles {
            let item = NSMenuItem(title: s.name, action: #selector(MindrrWindowController.selectBranchStyleFromMenu(_:)), keyEquivalent: "")
            item.representedObject = s.style.rawValue
            branchSubmenu.addItem(item)
        }
        let branchParentItem = formatMenu.addItem(withTitle: String(localized: "Branch Style"), action: nil, keyEquivalent: "")
        branchParentItem.submenu = branchSubmenu

        // Branch Line Color Submenu
        let branchColorSubmenu = NSMenu(title: String(localized: "Branch Line Color"))
        let multiItem = NSMenuItem(title: String(localized: "Multicolor"), action: #selector(MindrrWindowController.selectBranchColorModeFromMenu(_:)), keyEquivalent: "")
        multiItem.representedObject = true
        branchColorSubmenu.addItem(multiItem)

        let solidItem = NSMenuItem(title: String(localized: "Solid Color"), action: #selector(MindrrWindowController.selectBranchColorModeFromMenu(_:)), keyEquivalent: "")
        solidItem.representedObject = false
        branchColorSubmenu.addItem(solidItem)

        let branchColorParentItem = formatMenu.addItem(withTitle: String(localized: "Branch Line Color"), action: nil, keyEquivalent: "")
        branchColorParentItem.submenu = branchColorSubmenu

        // Theme Border
        formatMenu.addItem(withTitle: String(localized: "Toggle Theme Border"), action: #selector(MindrrWindowController.toggleThemeBorderFromMenu(_:)), keyEquivalent: "")

        // Structure Submenu
        let structureSubmenu = NSMenu(title: String(localized: "Structure"))
        let structures: [(name: String, s: Structure)] = [
            (String(localized: "Logic Chart (Right)"), .logicRight),
            (String(localized: "Balanced Map"), .logicBalanced),
            (String(localized: "Org Chart"), .orgChart),
            (String(localized: "Fishbone"), .fishbone)
        ]
        for s in structures {
            let item = NSMenuItem(title: s.name, action: #selector(MindrrWindowController.selectStructureFromMenu(_:)), keyEquivalent: "")
            item.representedObject = s.s.rawValue
            structureSubmenu.addItem(item)
        }
        let structureParentItem = formatMenu.addItem(withTitle: String(localized: "Structure"), action: nil, keyEquivalent: "")
        structureParentItem.submenu = structureSubmenu

        formatMenu.addItem(NSMenuItem.separator())

        // Node Shape Submenu
        let shapeSubmenu = NSMenu(title: String(localized: "Branch Shape"))
        let shapes: [(name: String, shape: NodeShape)] = [
            (String(localized: "Rounded Rectangle"), .roundedRect),
            (String(localized: "Rectangle"), .rectangle),
            (String(localized: "Capsule"), .capsule),
            (String(localized: "Underline"), .underline)
        ]
        for s in shapes {
            let item = NSMenuItem(title: s.name, action: #selector(MindrrWindowController.selectNodeShapeFromMenu(_:)), keyEquivalent: "")
            item.representedObject = s.shape.rawValue
            shapeSubmenu.addItem(item)
        }
        let shapeParentItem = formatMenu.addItem(withTitle: String(localized: "Branch Shape"), action: nil, keyEquivalent: "")
        shapeParentItem.submenu = shapeSubmenu

        // Topic Border Submenu
        let borderSubmenu = NSMenu(title: String(localized: "Branch Border"))
        let borderOptions: [(name: String, value: Bool?)] = [
            (String(localized: "Inherit"), nil),
            (String(localized: "With Border"), true),
            (String(localized: "No Border"), false)
        ]
        for opt in borderOptions {
            let item = NSMenuItem(title: opt.name, action: #selector(MindrrWindowController.selectTopicBorderFromMenu(_:)), keyEquivalent: "")
            item.representedObject = opt.value
            borderSubmenu.addItem(item)
        }
        let borderParentItem = formatMenu.addItem(withTitle: String(localized: "Branch Border"), action: nil, keyEquivalent: "")
        borderParentItem.submenu = borderSubmenu

        // Alignment Submenu
        let alignSubmenu = NSMenu(title: String(localized: "Alignment"))
        let alignments: [(name: String, alignment: TopicTextAlignment)] = [
            (String(localized: "Align Left"), .left),
            (String(localized: "Center"), .center),
            (String(localized: "Align Right"), .right),
            (String(localized: "Justify"), .justified)
        ]
        for a in alignments {
            let item = NSMenuItem(title: a.name, action: #selector(MindrrWindowController.selectTextAlignmentFromMenu(_:)), keyEquivalent: "")
            item.representedObject = a.alignment.rawValue
            alignSubmenu.addItem(item)
        }
        let alignParentItem = formatMenu.addItem(withTitle: String(localized: "Alignment"), action: nil, keyEquivalent: "")
        alignParentItem.submenu = alignSubmenu

        // Node Fill Color Submenu
        let colorSubmenu = NSMenu(title: String(localized: "Node Fill Color"))
        let colors: [(name: String, hex: String?)] = [
            (String(localized: "Default (None)"), nil),
            (String(localized: "Macaron Pink"), "#FFD8DE"),
            (String(localized: "Macaron Peach"), "#FFE5D9"),
            (String(localized: "Macaron Lemon"), "#FFF3B0"),
            (String(localized: "Macaron Mint"), "#D8F3DC"),
            (String(localized: "Macaron Blue"), "#D7EDFF"),
            (String(localized: "Macaron Purple"), "#EBDDF9"),
            (String(localized: "Macaron Cocoa"), "#EFEBE9")
        ]
        for c in colors {
            let item = NSMenuItem(title: c.name, action: #selector(MindrrWindowController.selectNodeColorFromMenu(_:)), keyEquivalent: "")
            item.representedObject = c.hex
            colorSubmenu.addItem(item)
        }
        let colorParentItem = formatMenu.addItem(withTitle: String(localized: "Node Fill Color"), action: nil, keyEquivalent: "")
        colorParentItem.submenu = colorSubmenu

        // Markers Submenu
        let markerParentItem = formatMenu.addItem(withTitle: String(localized: "Markers"), action: nil, keyEquivalent: "")
        markerParentItem.submenu = TopicMarkerGroup.menu(
            target: nil,
            action: #selector(MindrrWindowController.selectMarkerFromMenu(_:)),
            clearAction: #selector(MindrrWindowController.clearMarkers(_:)),
            usesShortcuts: true
        )

        formatMenuItem.submenu = formatMenu
        mainMenu.addItem(formatMenuItem)

        // 6. Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: String(localized: "Window"))
        windowMenu.addItem(withTitle: String(localized: "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: String(localized: "Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(NSMenuItem.separator())
        windowMenu.addItem(withTitle: String(localized: "Bring All to Front"), action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowMenu.addItem(NSMenuItem.separator())
        windowMenu.addItem(withTitle: String(localized: "Show Next Tab"), action: #selector(NSWindow.selectNextTab(_:)), keyEquivalent: "}")
        windowMenu.addItem(withTitle: String(localized: "Show Previous Tab"), action: #selector(NSWindow.selectPreviousTab(_:)), keyEquivalent: "{")
        windowMenu.addItem(withTitle: String(localized: "Move Tab to New Window"), action: #selector(NSWindow.moveTabToNewWindow(_:)), keyEquivalent: "")
        windowMenu.addItem(withTitle: String(localized: "Merge All Windows"), action: #selector(NSWindow.mergeAllWindows(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)
        NSApplication.shared.windowsMenu = windowMenu

        // 7. Help Menu
        let helpMenuItem = NSMenuItem()
        let helpMenu = NSMenu(title: String(localized: "Help"))
        helpMenu.addItem(withTitle: String(localized: "Mindrr Help"), action: nil, keyEquivalent: "?")
        let shortcutsItem = helpMenu.addItem(withTitle: String(localized: "Keyboard Shortcuts"), action: #selector(showKeyboardShortcuts(_:)), keyEquivalent: "/")
        shortcutsItem.keyEquivalentModifierMask = [.command]
        shortcutsItem.target = self
        helpMenuItem.submenu = helpMenu
        mainMenu.addItem(helpMenuItem)
        NSApplication.shared.helpMenu = helpMenu

        NSApplication.shared.mainMenu = mainMenu
    }
}

/// AppKit fills the Open Recent menu itself; this only strips file extensions from its labels
/// as items are inserted or renamed, so the menu matches the extension-free window titles.
private final class RecentDocumentsMenuLabeler {
    private var observers: [NSObjectProtocol] = []

    init(menu: NSMenu) {
        let center = NotificationCenter.default
        for name in [NSMenu.didAddItemNotification, NSMenu.didChangeItemNotification] {
            observers.append(center.addObserver(forName: name, object: menu, queue: nil) { [weak menu] note in
                guard let menu, let index = note.userInfo?["NSMenuItemIndex"] as? Int,
                      menu.items.indices.contains(index) else { return }
                Self.relabel(menu.items[index])
            })
        }
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    func relabel(_ menu: NSMenu) {
        menu.items.forEach(Self.relabel)
    }

    private static func relabel(_ item: NSMenuItem) {
        guard !item.isSeparatorItem, item.action != #selector(NSDocumentController.clearRecentDocuments(_:)) else { return }
        let urls = (item.representedObject as? URL).map { [$0] } ?? NSDocumentController.shared.recentDocumentURLs
        // AppKit may append a disambiguating suffix (e.g. "Name.mindx — Folder").
        let match = urls.first { !$0.pathExtension.isEmpty && item.title == $0.lastPathComponent }
            ?? urls.first { !$0.pathExtension.isEmpty && item.title.hasPrefix($0.lastPathComponent + " ") }
        guard let url = match else { return }
        let stripped = url.deletingPathExtension().lastPathComponent + item.title.dropFirst(url.lastPathComponent.count)
        if item.title != stripped { item.title = stripped }
    }
}
