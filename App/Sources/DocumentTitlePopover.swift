import AppKit
import MindKit

/// Holds an optional security-scoped folder access token while a folder is in use.
final class SecurityScopedFolder {
    let url: URL
    private let didStartAccessing: Bool

    init(url: URL, securityScoped: Bool) {
        self.url = url.standardizedFileURL
        self.didStartAccessing = securityScoped ? url.startAccessingSecurityScopedResource() : false
    }

    deinit {
        if didStartAccessing {
            url.stopAccessingSecurityScopedResource()
        }
    }
}

/// Persists security-scoped bookmarks for folders recently chosen by the user.
enum RecentSaveFolders {
    private static let bookmarksKey = "MindrrRecentSaveFolderBookmarks"
    private static let maxCount = 5

    static func remember(_ url: URL) {
        let standardized = url.standardizedFileURL
        let defaultAutosave = MindrrAutosaveFolder.defaultURL.standardizedFileURL
        guard standardized.path != defaultAutosave.path else { return }

        let newBookmark: Data? = (try? url.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )) ?? (try? url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ))
        guard let newBookmark else { return }

        var existingData = UserDefaults.standard.array(forKey: bookmarksKey) as? [Data] ?? []
        existingData.removeAll { data in
            guard let resolved = resolveURL(from: data) else { return true }
            return resolved.url.standardizedFileURL.path == standardized.path
        }
        existingData.insert(newBookmark, at: 0)
        if existingData.count > maxCount {
            existingData = Array(existingData.prefix(maxCount))
        }
        UserDefaults.standard.set(existingData, forKey: bookmarksKey)
    }

    static func resolvedFolders() -> [SecurityScopedFolder] {
        guard let rawList = UserDefaults.standard.array(forKey: bookmarksKey) as? [Data] else { return [] }
        var result: [SecurityScopedFolder] = []
        var seenPaths = Set<String>()
        for data in rawList {
            guard let resolved = resolveURL(from: data) else { continue }
            let folder = SecurityScopedFolder(url: resolved.url, securityScoped: resolved.isSecurityScoped)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder.url.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            if seenPaths.insert(folder.url.path).inserted {
                result.append(folder)
            }
        }
        return result
    }

    static func matchingFolder(for directoryURL: URL) -> SecurityScopedFolder? {
        let targetPath = directoryURL.standardizedFileURL.path
        return resolvedFolders().first { $0.url.path == targetPath }
    }

    private static func resolveURL(from data: Data) -> (url: URL, isSecurityScoped: Bool)? {
        var stale = false
        if let scoped = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope, .withoutUI, .withoutMounting],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) {
            return (scoped, true)
        }
        stale = false
        if let plain = try? URL(
            resolvingBookmarkData: data,
            options: [.withoutUI, .withoutMounting],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) {
            return (plain, false)
        }
        return nil
    }
}

/// Represents a destination folder choice inside the document title & save-location popover.
enum DocumentSaveLocation {
    case defaultAutosave
    case customAutosave(MindrrAutosaveFolder)
    case directory(URL, SecurityScopedFolder?)

    var standardizedPath: String {
        switch self {
        case .defaultAutosave:
            return MindrrAutosaveFolder.defaultURL.standardizedFileURL.path
        case .customAutosave(let folder):
            return folder.url.standardizedFileURL.path
        case .directory(let url, _):
            return url.standardizedFileURL.path
        }
    }

    var displayTitle: String {
        switch self {
        case .defaultAutosave:
            return String(localized: "Autosave Location")
        case .customAutosave(let folder):
            return FileManager.default.displayName(atPath: folder.url.path)
        case .directory(let url, _):
            return FileManager.default.displayName(atPath: url.path)
        }
    }

    var icon: NSImage {
        let img: NSImage
        switch self {
        case .defaultAutosave:
            img = NSWorkspace.shared.icon(for: .folder)
        case .customAutosave(let folder):
            img = NSWorkspace.shared.icon(forFile: folder.url.path)
        case .directory(let url, _):
            if FileManager.default.fileExists(atPath: url.path) {
                img = NSWorkspace.shared.icon(forFile: url.path)
            } else {
                img = NSWorkspace.shared.icon(for: .folder)
            }
        }
        let copy = img.copy() as? NSImage ?? img
        copy.size = NSSize(width: 16, height: 16)
        return copy
    }
}

/// Native macOS titlebar popover allowing quick editing of a document's name and save location.
@MainActor
final class DocumentTitlePopover: NSObject, NSPopoverDelegate, NSTextFieldDelegate {
    private let popover = NSPopover()
    private let nameLabel = NSTextField(labelWithString: "")
    private let whereLabel = NSTextField(labelWithString: "")
    private let nameField = NSTextField()
    private let locationPopup = NSPopUpButton(frame: .zero, pullsDown: false)

    private weak var activeDocument: MindrrDocument?
    private weak var hostWindow: NSWindow?
    private var availableLocations: [DocumentSaveLocation] = []
    private var initialTitle: String = ""
    private var initialLocationPath: String = ""
    private var selectedIndex: Int = 0
    private var isChoosingFolder = false
    private var isCancelled = false
    private var didCommit = false

    var isShown: Bool { popover.isShown }

    override init() {
        super.init()

        nameLabel.font = .systemFont(ofSize: 12, weight: .regular)
        nameLabel.textColor = .secondaryLabelColor
        nameLabel.alignment = .right
        nameLabel.setContentHuggingPriority(.required, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        whereLabel.font = .systemFont(ofSize: 12, weight: .regular)
        whereLabel.textColor = .secondaryLabelColor
        whereLabel.alignment = .right
        whereLabel.setContentHuggingPriority(.required, for: .horizontal)
        whereLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        nameField.font = .systemFont(ofSize: 13, weight: .regular)
        nameField.bezelStyle = .roundedBezel
        nameField.isEditable = true
        nameField.isSelectable = true
        nameField.lineBreakMode = .byTruncatingTail
        nameField.usesSingleLineMode = true
        nameField.delegate = self
        nameField.translatesAutoresizingMaskIntoConstraints = false

        locationPopup.font = .systemFont(ofSize: 13, weight: .regular)
        locationPopup.target = self
        locationPopup.action = #selector(locationSelectionChanged(_:))
        locationPopup.translatesAutoresizingMaskIntoConstraints = false

        let grid = NSGridView(views: [
            [nameLabel, nameField],
            [whereLabel, locationPopup]
        ])
        grid.rowSpacing = 10
        grid.columnSpacing = 8
        grid.yPlacement = .center
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .fill
        grid.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(grid)

        NSLayoutConstraint.activate([
            nameField.widthAnchor.constraint(equalToConstant: 220),
            locationPopup.widthAnchor.constraint(equalTo: nameField.widthAnchor),
            grid.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            grid.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14),
            grid.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            grid.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14)
        ])

        let viewController = NSViewController()
        viewController.view = container
        popover.contentViewController = viewController
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        reloadLanguage()
    }

    func reloadLanguage() {
        nameLabel.stringValue = String(localized: "Name:")
        whereLabel.stringValue = String(localized: "Where:")
    }

    func toggle(for document: MindrrDocument, relativeTo positioningView: NSView, in window: NSWindow) {
        if popover.isShown {
            commitAndClose()
            return
        }
        show(for: document, relativeTo: positioningView, in: window)
    }

    func show(for document: MindrrDocument, relativeTo positioningView: NSView, in window: NSWindow) {
        reloadLanguage()
        activeDocument = document
        hostWindow = window
        isCancelled = false
        didCommit = false
        isChoosingFolder = false

        initialTitle = document.currentFileTitleStem
        nameField.stringValue = document.editableTitleStem
        nameField.placeholderString = MindrrAutosaveFolder.untitledName

        rebuildLocations(for: document, preferredSelection: nil)
        initialLocationPath = availableLocations.indices.contains(selectedIndex)
            ? availableLocations[selectedIndex].standardizedPath
            : ""

        popover.contentViewController?.view.layoutSubtreeIfNeeded()
        popover.appearance = window.effectiveAppearance
        popover.behavior = .transient
        popover.show(relativeTo: positioningView.bounds, of: positioningView, preferredEdge: .minY)

        if let popoverWindow = popover.contentViewController?.view.window {
            popoverWindow.makeFirstResponder(nameField)
            nameField.selectText(nil)
        }
    }

    func close() {
        popover.close()
    }

    // MARK: - Locations Menu

    private func rebuildLocations(for document: MindrrDocument, preferredSelection: DocumentSaveLocation?) {
        var locations: [DocumentSaveLocation] = []
        var seenPaths = Set<String>()

        func appendUnique(_ loc: DocumentSaveLocation) {
            if seenPaths.insert(loc.standardizedPath).inserted {
                locations.append(loc)
            }
        }

        if let preferredSelection {
            appendUnique(preferredSelection)
        }

        // Current document location
        let currentLocation = document.currentSaveLocation()
        appendUnique(currentLocation)

        // Configured autosave folder or default autosave container
        if let customAutosave = try? MindrrAutosaveFolder.open() {
            appendUnique(.customAutosave(customAutosave))
        }
        appendUnique(.defaultAutosave)

        // Recently chosen user folders
        for folder in RecentSaveFolders.resolvedFolders() {
            appendUnique(.directory(folder.url, folder))
        }

        availableLocations = locations

        let menu = NSMenu()
        for (idx, loc) in locations.enumerated() {
            let item = NSMenuItem(title: loc.displayTitle, action: nil, keyEquivalent: "")
            item.image = loc.icon
            item.tag = idx
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let otherItem = NSMenuItem(title: String(localized: "Other…"), action: nil, keyEquivalent: "")
        otherItem.tag = -1
        menu.addItem(otherItem)

        locationPopup.menu = menu
        selectedIndex = 0
        locationPopup.selectItem(withTag: 0)
    }

    @objc private func locationSelectionChanged(_ sender: NSPopUpButton) {
        guard let item = sender.selectedItem else { return }
        if item.tag == -1 {
            chooseOtherFolder()
        } else if availableLocations.indices.contains(item.tag) {
            selectedIndex = item.tag
        }
    }

    private func chooseOtherFolder() {
        guard let document = activeDocument else { return }
        isChoosingFolder = true
        popover.behavior = .applicationDefined

        let panel = NSOpenPanel()
        panel.title = String(localized: "Choose Save Location")
        panel.prompt = String(localized: "Select")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if availableLocations.indices.contains(selectedIndex) {
            let currentPath = availableLocations[selectedIndex].standardizedPath
            let defaultPath = MindrrAutosaveFolder.defaultURL.standardizedFileURL.path
            if currentPath != defaultPath {
                panel.directoryURL = URL(fileURLWithPath: currentPath)
            } else {
                panel.directoryURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            }
        }

        let handleResponse: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            self.isChoosingFolder = false
            self.popover.behavior = .transient

            if response == .OK, let url = panel.url {
                RecentSaveFolders.remember(url)
                let scoped = SecurityScopedFolder(url: url, securityScoped: false)
                self.rebuildLocations(for: document, preferredSelection: .directory(url, scoped))
            } else {
                self.locationPopup.selectItem(withTag: self.selectedIndex)
            }
            if self.popover.isShown {
                self.popover.contentViewController?.view.window?.makeKey()
                self.popover.contentViewController?.view.window?.makeFirstResponder(self.nameField)
            }
        }

        if let hostWindow {
            panel.beginSheetModal(for: hostWindow, completionHandler: handleResponse)
        } else {
            panel.begin(completionHandler: handleResponse)
        }
    }

    // MARK: - NSTextFieldDelegate & Commit

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitAndClose()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelAndClose()
            return true
        }
        return false
    }

    private func commitAndClose() {
        commitIfNeeded()
        popover.close()
    }

    private func cancelAndClose() {
        isCancelled = true
        popover.close()
    }

    func popoverWillClose(_ notification: Notification) {
        guard !isCancelled, !isChoosingFolder else { return }
        commitIfNeeded()
    }

    private func commitIfNeeded() {
        guard !didCommit, !isCancelled,
              let document = activeDocument,
              availableLocations.indices.contains(selectedIndex) else { return }
        didCommit = true

        let targetLocation = availableLocations[selectedIndex]
        let rawInput = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle = rawInput.isEmpty ? initialTitle : rawInput
        let cleanedTitle = Self.sanitizeTitleStem(effectiveTitle, fallback: initialTitle)

        let titleChanged = cleanedTitle != initialTitle
        let locationChanged = targetLocation.standardizedPath != initialLocationPath
        guard titleChanged || locationChanged else { return }

        document.applyTitleAndLocation(
            newTitle: cleanedTitle,
            targetLocation: targetLocation,
            in: hostWindow
        )
    }

    static func sanitizeTitleStem(_ raw: String, fallback: String) -> String {
        let ns = raw as NSString
        let withoutExt = MindrrDocument.nativeFileExtensions.contains(ns.pathExtension.lowercased()) ? ns.deletingPathExtension : raw
        let cleaned = withoutExt
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? fallback : cleaned
    }
}
