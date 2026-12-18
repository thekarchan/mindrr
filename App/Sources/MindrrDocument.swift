import AppKit
import MindKit
import UniformTypeIdentifiers

/// Document model backing `.mindrr` (and legacy `.mindx`) files on macOS.
///
/// Inheriting from `NSDocument` unlocks AppKit's battle-tested document features:
/// atomic writes, safe file coordinators, automatic save in place, transient window
/// restoration on crash, and version browser integration.
/// AppKit resolves this document by its existing Objective-C name.
@objc(MapletDocument)
final class MindrrDocument: NSDocument {
    var mindDocument: MindMapDocument
    var previewPNG: Data?
    var resources: [String: Data]
    var xmindImportNotice: (skippedImages: Int, skippedDetachedBranches: Int)?
    static let nativeFileType = "com.maplet.mindx"
    static let saveKeyEquivalent = "s"
    static let preferredFileExtension = "mindrr"
    static let nativeFileExtensions: Set<String> = ["mindrr", "mindx"]
    private static let xmindFileType = "org.xmind.openformat.xmind"
    private static let xmindFileTypes: Set<String> = [xmindFileType, "org.xmind.open-concept-map"]
    private static let lastSaveFolderKey = "MindrrLastManualSaveFolder"
    private var manualSavePanel: NSSavePanel?
    private var legacySaveFormat: LegacySaveFormat?
    private var autosaveFolderAccess: MindrrAutosaveFolder?
    private var customFolderAccess: SecurityScopedFolder?
    private var firstSaveCompletions: [(Error?) -> Void] = []
    private var openingLayout: (sheetID: UUID, result: LayoutResult)?
    private var lastPreviewSheet: Sheet?
    private(set) var isFreshUntitledCanvas = false
    private(set) var hasUserModifications = false
    private var isApplyingTitleLocationSave = false
    private var isApplyingAutomaticRename = false
    var usesAutomaticTitle = false
    var fallbackUntitledName: String?
    private var lastAutomaticCentralStem: String?

    override init() {
        // Background document construction is followed by a read that replaces this model.
        let sheets = Thread.isMainThread ? [AppDefaultStyle.createDefaultSheet()] : []
        self.mindDocument = MindMapDocument(sheets: sheets)
        self.previewPNG = nil
        self.resources = [:]
        super.init()
    }

    override class var autosavesInPlace: Bool { true }

    override func canAsynchronouslyWrite(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType) -> Bool {
        true
    }

    override var displayName: String! {
        get {
            if !isDraft, let fileURL {
                return fileURL.deletingPathExtension().lastPathComponent
            }
            return super.displayName
        }
        set { super.displayName = newValue }
    }

    override class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool {
        typeName == nativeFileType
    }

    func takeOpeningLayout(for sheetID: UUID) -> LayoutResult? {
        defer { openingLayout = nil }
        return openingLayout?.sheetID == sheetID ? openingLayout?.result : nil
    }

    override class var autosavesDrafts: Bool { true }

    override func makeWindowControllers() {
        let controller = MindrrWindowController(document: self)
        addWindowController(controller)
        indexInSpotlightIfNeeded()
    }

    func indexInSpotlightIfNeeded() {
        if let fileURL, !isDraft {
            SpotlightIndexer.shared.index(document: mindDocument, at: fileURL)
        }
    }

    func markAsFreshUntitledCanvas() {
        isFreshUntitledCanvas = true
        hasUserModifications = false
    }

    func markAsUserContent() {
        isFreshUntitledCanvas = false
        hasUserModifications = true
    }

    func activeWindowState(isReservedForOpening: Bool = false) -> ActiveDocumentWindowState {
        ActiveDocumentWindowState(
            isFreshUntitledCanvas: isFreshUntitledCanvas,
            hasFileURL: fileURL != nil,
            isDraft: isDraft,
            isDocumentEdited: isDocumentEdited,
            hasUnautosavedChanges: hasUnautosavedChanges,
            hasUserModifications: hasUserModifications
                || manualSavePanel != nil
                || isApplyingTitleLocationSave
                || isApplyingAutomaticRename
                || !firstSaveCompletions.isEmpty,
            isReservedForOpening: isReservedForOpening
        )
    }

    override func updateChangeCount(_ change: NSDocument.ChangeType) {
        if change != .changeCleared {
            hasUserModifications = true
        }
        super.updateChangeCount(change)
    }

    override func showWindows() {
        super.showWindows()
        guard let notice = xmindImportNotice, let window = windowControllers.first?.window else { return }
        xmindImportNotice = nil
        let alert = NSAlert()
        alert.messageText = String(localized: "XMind Imported")
        var details = [String(localized: "The XMind file was imported as a new Mindrr document. Some formatting may not be retained. Your original file is unchanged.")]
        if notice.skippedDetachedBranches > 0 {
            details.append(String(localized: "Floating branches skipped: \(notice.skippedDetachedBranches)"))
        }
        if notice.skippedImages > 0 {
            details.append(String(localized: "Images skipped: \(notice.skippedImages)"))
        }
        alert.informativeText = details.joined(separator: "\n")
        alert.beginSheetModal(for: window)
    }

    // MARK: - Autosaving

    private var needsFirstSave: Bool {
        isDraft || (fileURL == nil && isDocumentEdited)
    }

    override func autosave(withImplicitCancellability cancellable: Bool, completionHandler: @escaping (Error?) -> Void) {
        if needsFirstSave {
            guard manualSavePanel == nil else {
                completionHandler(nil)
                return
            }
            saveNewDocument(completion: completionHandler)
        } else if fileURL != nil {
            super.autosave(withImplicitCancellability: cancellable, completionHandler: completionHandler)
        } else {
            completionHandler(nil)
        }
    }

    override func save(_ sender: Any?) {
        commitInlineEdits()
        guard manualSavePanel == nil else { return }
        if fileURL == nil || isDraft {
            showManualSavePanel(title: String(localized: "Save"))
        } else {
            super.save(sender)
        }
    }

    override func saveAs(_ sender: Any?) {
        commitInlineEdits()
        showManualSavePanel(title: String(localized: "Save As"))
    }

    private func showManualSavePanel(title: String) {
        guard manualSavePanel == nil else { return }
        let native = UTType(exportedAs: Self.nativeFileType)
        let xmind = UTType(importedAs: Self.xmindFileType)
        let panel = NSSavePanel()
        panel.title = title
        panel.canCreateDirectories = true
        panel.canSelectHiddenExtension = false
        panel.isExtensionHidden = false
        panel.directoryURL = UserDefaults.standard.url(forKey: Self.lastSaveFolderKey)
            ?? fileURL?.deletingLastPathComponent()
        let stem = editableTitleStem
        panel.nameFieldStringValue = stem + ".\(Self.preferredFileExtension)"
        if #available(macOS 15.0, *) {
            panel.allowedContentTypes = [native, xmind]
            panel.currentContentType = native
            panel.showsContentTypes = true
        } else {
            legacySaveFormat = LegacySaveFormat(panel: panel, native: native, xmind: xmind)
        }
        manualSavePanel = panel

        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, let panel = self.manualSavePanel else { return }
            self.legacySaveFormat = nil
            guard response == .OK, let url = panel.url else {
                self.manualSavePanel = nil
                return
            }
            let type = url.pathExtension.lowercased() == "xmind" ? Self.xmindFileType : Self.nativeFileType
            self.commitInlineEdits()
            self.save(to: url, ofType: type, for: .saveAsOperation) { error in
                self.manualSavePanel = nil
                if let error {
                    self.presentError(error)
                } else {
                    self.isDraft = false
                    self.isFreshUntitledCanvas = false
                    self.usesAutomaticTitle = false
                    self.displayName = url.deletingPathExtension().lastPathComponent
                    self.autosaveFolderAccess = nil
                    Self.rememberManualSaveFolder(for: url)
                    Task { @MainActor in self.refreshWindowTitles() }
                    NSDocumentController.shared.noteNewRecentDocumentURL(url)
                }
            }
        }
        if let window = windowForSheet {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }

    private static func rememberManualSaveFolder(for url: URL) {
        let folderURL = url.deletingLastPathComponent()
        UserDefaults.standard.set(folderURL, forKey: lastSaveFolderKey)
        RecentSaveFolders.remember(folderURL)
    }

    override func close() {
        super.close()
        autosaveFolderAccess = nil
        customFolderAccess = nil
    }

    // MARK: - Title & Save Location Popover Support

    var centralTopicFilenameStem: String? {
        guard let sheet = mindDocument.firstSheet else { return nil }
        let defaults: Set<String> = ["Central Topic", String(localized: "Central Topic")]
        for topic in sheet.centralTopics {
            if let stem = DocumentNaming.defaultFilenameStem(
                fromCentralTopicTitle: topic.title.plain,
                defaultTitles: defaults
            ) {
                return stem
            }
        }
        return nil
    }

    @MainActor
    func syncAutomaticTitleIfNeeded() {
        if fileURL == nil || isDraft {
            guard usesAutomaticTitle else { return }
            let centralStem = centralTopicFilenameStem
            let resolved = centralStem ?? fallbackUntitledName ?? MindrrAutosaveFolder.untitledName
            lastAutomaticCentralStem = centralStem
            if displayName != resolved {
                displayName = resolved
                refreshWindowTitles()
            }
            return
        }

        guard !isApplyingAutomaticRename,
              !isApplyingTitleLocationSave,
              let currentURL = fileURL,
              let centralStem = centralTopicFilenameStem else { return }

        let currentStem = currentFileTitleStem
        let isUntitledFile = DocumentNaming.isUntitledStem(currentStem, untitledBase: MindrrAutosaveFolder.untitledName)
        guard usesAutomaticTitle || isUntitledFile else { return }
        guard isUntitledFile || centralStem != lastAutomaticCentralStem else { return }
        guard let folder = matchingAutosaveFolder(for: currentURL) else { return }

        let ext = currentURL.pathExtension.isEmpty ? Self.preferredFileExtension : currentURL.pathExtension
        let directoryURL = currentURL.deletingLastPathComponent()
        let targetStem = MindrrAutosaveFolder.availableName(startingAt: centralStem) { candidate in
            let candidateURL = directoryURL
                .appendingPathComponent(candidate)
                .appendingPathExtension(ext)
            if candidateURL.standardizedFileURL.path.lowercased() == currentURL.standardizedFileURL.path.lowercased() {
                return true
            }
            return !folder.hasExistingDocument(named: candidate)
        }
        let destinationURL = directoryURL
            .appendingPathComponent(targetStem)
            .appendingPathExtension(ext)

        lastAutomaticCentralStem = centralStem
        if destinationURL.standardizedFileURL.path == currentURL.standardizedFileURL.path {
            return
        }

        isApplyingAutomaticRename = true
        move(to: destinationURL) { error in
            Task { @MainActor in
                self.isApplyingAutomaticRename = false
                if error == nil {
                    self.autosaveFolderAccess = folder
                    self.displayName = destinationURL.deletingPathExtension().lastPathComponent
                    Self.unhideFileExtension(at: destinationURL)
                    SpotlightIndexer.shared.remove(at: currentURL)
                    SpotlightIndexer.shared.index(document: self.mindDocument, at: destinationURL)
                    self.refreshWindowTitles()
                    NSDocumentController.shared.noteNewRecentDocumentURL(destinationURL)
                    if self.centralTopicFilenameStem != self.lastAutomaticCentralStem {
                        self.syncAutomaticTitleIfNeeded()
                    }
                }
            }
        }
    }

    private func matchingAutosaveFolder(for url: URL) -> MindrrAutosaveFolder? {
        let parentPath = url.deletingLastPathComponent().standardizedFileURL.path
        if let custom = try? MindrrAutosaveFolder.open(),
           custom.url.standardizedFileURL.path == parentPath {
            return custom
        }
        if parentPath == MindrrAutosaveFolder.defaultURL.standardizedFileURL.path,
           let effective = try? MindrrAutosaveFolder.effective(),
           effective.url.standardizedFileURL.path == parentPath {
            return effective
        }
        return nil
    }

    var currentFileTitleStem: String {
        if !isDraft, let fileURL {
            return fileURL.deletingPathExtension().lastPathComponent
        }
        let raw = displayName ?? defaultDraftName()
        let ns = raw as NSString
        return Self.nativeFileExtensions.contains(ns.pathExtension.lowercased()) ? ns.deletingPathExtension : raw
    }

    var editableTitleStem: String {
        let current = currentFileTitleStem
        if !isDraft, fileURL != nil {
            if DocumentNaming.isUntitledStem(current, untitledBase: MindrrAutosaveFolder.untitledName),
               let centralStem = centralTopicFilenameStem {
                return centralStem
            }
            return current
        }
        if usesAutomaticTitle, let centralStem = centralTopicFilenameStem {
            return centralStem
        }
        return current
    }

    func currentSaveLocation() -> DocumentSaveLocation {
        let defaultAutosavePath = MindrrAutosaveFolder.defaultURL.standardizedFileURL.path
        if !isDraft, let fileURL {
            let parent = fileURL.deletingLastPathComponent().standardizedFileURL
            if parent.path == defaultAutosavePath {
                return .defaultAutosave
            }
            if let customAutosave = try? MindrrAutosaveFolder.open(),
               customAutosave.url.standardizedFileURL.path == parent.path {
                return .customAutosave(customAutosave)
            }
            let matching = customFolderAccess?.url.path == parent.path
                ? customFolderAccess
                : RecentSaveFolders.matchingFolder(for: parent)
            return .directory(parent, matching)
        }
        if let customAutosave = try? MindrrAutosaveFolder.open() {
            return .customAutosave(customAutosave)
        }
        return .defaultAutosave
    }

    @MainActor
    func applyTitleAndLocation(newTitle: String, targetLocation: DocumentSaveLocation, in window: NSWindow?) {
        commitInlineEdits()

        let targetDirectoryURL: URL
        var newAutosaveAccess: MindrrAutosaveFolder?
        var newCustomAccess: SecurityScopedFolder?

        switch targetLocation {
        case .defaultAutosave:
            do {
                try FileManager.default.createDirectory(at: MindrrAutosaveFolder.defaultURL, withIntermediateDirectories: true)
            } catch {
                presentError(error)
                return
            }
            targetDirectoryURL = MindrrAutosaveFolder.defaultURL.standardizedFileURL
        case .customAutosave(let folder):
            newAutosaveAccess = folder
            targetDirectoryURL = folder.url.standardizedFileURL
        case .directory(let url, let scoped):
            newCustomAccess = scoped ?? RecentSaveFolders.matchingFolder(for: url)
            targetDirectoryURL = url.standardizedFileURL
        }

        // Case 1: Document has not yet been written as a permanent file
        if fileURL == nil || isDraft {
            let destinationURL = targetDirectoryURL
                .appendingPathComponent(newTitle)
                .appendingPathExtension(Self.preferredFileExtension)
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                presentExistingFileAlert(filename: destinationURL.lastPathComponent, in: window)
                return
            }
            isApplyingTitleLocationSave = true
            save(to: destinationURL, ofType: Self.nativeFileType, for: .saveAsOperation) { error in
                self.isApplyingTitleLocationSave = false
                if let error {
                    if Self.isPermissionDenied(error) {
                        self.requestFolderAccessAndApply(
                            newTitle: newTitle,
                            ext: Self.preferredFileExtension,
                            suggestedDirectory: targetDirectoryURL,
                            existingFileURL: nil,
                            in: window
                        )
                    } else {
                        self.presentError(error)
                    }
                    return
                }
                self.autosaveFolderAccess = newAutosaveAccess
                self.customFolderAccess = newCustomAccess
                self.isDraft = false
                self.isFreshUntitledCanvas = false
                self.usesAutomaticTitle = false
                self.displayName = destinationURL.deletingPathExtension().lastPathComponent
                if case .directory = targetLocation {
                    Self.rememberManualSaveFolder(for: destinationURL)
                }
                self.refreshWindowTitles()
                NSDocumentController.shared.noteNewRecentDocumentURL(destinationURL)
            }
            return
        }

        // Case 2: Document already has a backing file URL on disk
        guard let currentURL = fileURL else { return }
        let ext = currentURL.pathExtension.isEmpty ? Self.preferredFileExtension : currentURL.pathExtension
        let destinationURL = targetDirectoryURL
            .appendingPathComponent(newTitle)
            .appendingPathExtension(ext)

        if destinationURL.standardizedFileURL.path == currentURL.standardizedFileURL.path {
            return
        }

        let isCaseOnlyRename = destinationURL.standardizedFileURL.path.lowercased() == currentURL.standardizedFileURL.path.lowercased()
        if !isCaseOnlyRename && FileManager.default.fileExists(atPath: destinationURL.path) {
            presentExistingFileAlert(filename: destinationURL.lastPathComponent, in: window)
            return
        }

        performMove(
            from: currentURL,
            to: destinationURL,
            autosaveAccess: newAutosaveAccess,
            customAccess: newCustomAccess,
            rememberManualFolder: {
                if case .directory = targetLocation { return true }
                return false
            }(),
            onPermissionDenied: {
                self.requestFolderAccessAndApply(
                    newTitle: newTitle,
                    ext: ext,
                    suggestedDirectory: targetDirectoryURL,
                    existingFileURL: currentURL,
                    in: window
                )
            }
        )
    }

    @MainActor
    private func performMove(
        from oldURL: URL,
        to destinationURL: URL,
        autosaveAccess: MindrrAutosaveFolder?,
        customAccess: SecurityScopedFolder?,
        rememberManualFolder: Bool,
        onPermissionDenied: (() -> Void)?
    ) {
        move(to: destinationURL) { error in
            Task { @MainActor in
                if let error {
                    if Self.isPermissionDenied(error), let onPermissionDenied {
                        onPermissionDenied()
                    } else {
                        self.presentError(error)
                    }
                    return
                }
                self.autosaveFolderAccess = autosaveAccess
                self.usesAutomaticTitle = false
                self.customAccessCleanup(destinationURL: destinationURL, customAccess: customAccess, rememberManualFolder: rememberManualFolder)
                SpotlightIndexer.shared.remove(at: oldURL)
                SpotlightIndexer.shared.index(document: self.mindDocument, at: destinationURL)
                self.refreshWindowTitles()
                NSDocumentController.shared.noteNewRecentDocumentURL(destinationURL)
                if self.isDocumentEdited {
                    super.autosave(withImplicitCancellability: false) { _ in }
                }
            }
        }
    }

    @MainActor
    private func requestFolderAccessAndApply(
        newTitle: String,
        ext: String,
        suggestedDirectory: URL,
        existingFileURL: URL?,
        in window: NSWindow?
    ) {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Allow Access to Folder")
        panel.message = String(localized: "Grant access to this folder so Mindrr can rename or move the document.")
        panel.prompt = String(localized: "Allow")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = suggestedDirectory

        let complete: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .OK, let grantedDirectory = panel.url else { return }
            RecentSaveFolders.remember(grantedDirectory)
            let scoped = SecurityScopedFolder(url: grantedDirectory, securityScoped: false)
            let finalURL = grantedDirectory
                .appendingPathComponent(newTitle)
                .appendingPathExtension(ext)

            if let existingFileURL {
                let isCaseOnly = finalURL.standardizedFileURL.path.lowercased() == existingFileURL.standardizedFileURL.path.lowercased()
                if !isCaseOnly && FileManager.default.fileExists(atPath: finalURL.path) {
                    self.presentExistingFileAlert(filename: finalURL.lastPathComponent, in: window)
                    return
                }
                self.performMove(
                    from: existingFileURL,
                    to: finalURL,
                    autosaveAccess: nil,
                    customAccess: scoped,
                    rememberManualFolder: true,
                    onPermissionDenied: nil
                )
            } else {
                if FileManager.default.fileExists(atPath: finalURL.path) {
                    self.presentExistingFileAlert(filename: finalURL.lastPathComponent, in: window)
                    return
                }
                let type = ext.lowercased() == "xmind" ? Self.xmindFileType : Self.nativeFileType
                self.isApplyingTitleLocationSave = true
                self.save(to: finalURL, ofType: type, for: .saveAsOperation) { error in
                    self.isApplyingTitleLocationSave = false
                    if let error {
                        self.presentError(error)
                        return
                    }
                    self.autosaveFolderAccess = nil
                    self.customFolderAccess = scoped
                    self.isDraft = false
                    self.isFreshUntitledCanvas = false
                    self.usesAutomaticTitle = false
                    self.displayName = finalURL.deletingPathExtension().lastPathComponent
                    Self.rememberManualSaveFolder(for: finalURL)
                    self.refreshWindowTitles()
                    NSDocumentController.shared.noteNewRecentDocumentURL(finalURL)
                }
            }
        }

        if let host = window ?? windowForSheet {
            panel.beginSheetModal(for: host, completionHandler: complete)
        } else {
            panel.begin(completionHandler: complete)
        }
    }

    @MainActor
    private func refreshWindowTitles() {
        for controller in windowControllers {
            controller.synchronizeWindowTitleWithDocumentName()
            (controller as? MindrrWindowController)?.refreshDocumentTitle()
        }
    }

    @MainActor
    private func presentExistingFileAlert(filename: String, in window: NSWindow?) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "File Already Exists")
        alert.informativeText = String(
            format: String(localized: "A document named “%@” already exists in this location. Please choose a different name or folder."),
            filename
        )
        if let host = window ?? windowForSheet {
            alert.beginSheetModal(for: host)
        } else {
            alert.runModal()
        }
    }

    private static func isPermissionDenied(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileWriteNoPermissionError {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain && (nsError.code == Int(EPERM) || nsError.code == Int(EACCES)) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isPermissionDenied(underlying)
        }
        return false
    }

    override func canClose(withDelegate delegate: Any, shouldClose selector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        commitInlineEdits()
        guard needsFirstSave else {
            super.canClose(withDelegate: delegate, shouldClose: selector, contextInfo: contextInfo)
            return
        }

        saveNewDocument { error in
            if let error {
                self.presentError(error)
                self.deliverCloseCancellation(to: delegate, selector: selector, contextInfo: contextInfo)
            } else {
                self.finishClosing(delegate: delegate, selector: selector, contextInfo: contextInfo)
            }
        }
    }

    func commitInlineEdits() {
        for controller in windowControllers {
            (controller as? MindrrWindowController)?.canvasView?.commitPendingEdits()
        }
    }

    private func saveNewDocument(completion: @escaping (Error?) -> Void) {
        firstSaveCompletions.append(completion)
        guard firstSaveCompletions.count == 1 else { return }

        let usedCentralStem = usesAutomaticTitle ? centralTopicFilenameStem : nil
        let preferredName = usedCentralStem ?? displayName ?? MindrrAutosaveFolder.untitledName
        let name = preferredName as NSString
        let stem = Self.nativeFileExtensions.contains(name.pathExtension.lowercased()) ? name.deletingPathExtension : name as String
        let filename = stem.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let folder = try MindrrAutosaveFolder.effective()
            let reservation = try folder.reserveDocument(named: filename.isEmpty ? MindrrAutosaveFolder.untitledName : filename)
            save(to: reservation.url, ofType: Self.nativeFileType, for: .saveAsOperation) { error in
                if error == nil {
                    self.autosaveFolderAccess = folder
                    self.isDraft = false
                    self.isFreshUntitledCanvas = false
                    self.lastAutomaticCentralStem = usedCentralStem
                    self.displayName = reservation.url.deletingPathExtension().lastPathComponent
                    Task { @MainActor in self.refreshWindowTitles() }
                    NSDocumentController.shared.noteNewRecentDocumentURL(reservation.url)
                } else {
                    reservation.discardIfEmpty()
                }
                self.finishFirstSave(error)
            }
        } catch {
            finishFirstSave(error)
        }
    }

    private func finishFirstSave(_ error: Error?) {
        let completions = firstSaveCompletions
        firstSaveCompletions.removeAll()
        for complete in completions { complete(error) }
    }

    private func finishClosing(delegate: Any, selector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        super.canClose(withDelegate: delegate, shouldClose: selector, contextInfo: contextInfo)
    }

    private func deliverCloseCancellation(to delegate: Any, selector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        // NSDocument's close callback carries both a BOOL and an opaque context.
        guard let selector, let receiver = delegate as? NSObject,
              receiver.responds(to: selector), let implementation = receiver.method(for: selector) else { return }
        typealias Callback = @convention(c) (AnyObject, Selector, NSDocument, ObjCBool, UnsafeMutableRawPointer?) -> Void
        let callback = unsafeBitCast(implementation, to: Callback.self)
        callback(receiver, selector, self, false, contextInfo)
    }

    // MARK: - Serialization

    override func read(from url: URL, ofType typeName: String) throws {
        isFreshUntitledCanvas = false
        let isXMind = Self.xmindFileTypes.contains(typeName) || url.pathExtension.lowercased() == "xmind"
        try DiagnosticLogStore.shared.track(isXMind ? "Open XMind" : "Open Mindrr Document") {
            try super.read(from: url, ofType: typeName)
        }
        if !isXMind && Self.nativeFileExtensions.contains(url.pathExtension.lowercased()) {
            Self.unhideFileExtension(at: url)
        }
    }

    override func data(ofType typeName: String) throws -> Data {
        // Snapshot immutable model values on the main thread, then unblock UI so layout, PNG preview, and ZIP run off-main.
        let documentSnapshot = mindDocument
        let resourcesSnapshot = resources
        let existingPreview = previewPNG
        let cachedPreviewSheet = lastPreviewSheet
        unblockUserInteraction()

        var preview = existingPreview
        if let sheet = documentSnapshot.firstSheet, sheet != cachedPreviewSheet || preview == nil {
            let measurer = CoreTextMeasurer(fontName: sheet.theme.fontName)
            let layout = TreeLayout().layout(sheet: sheet, measurer: measurer)
            let maxDimension = max(layout.bounds.width, layout.bounds.height)
            if maxDimension > 0 {
                let targetScale = min(2.0, 480.0 / maxDimension)
                if let png = BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: targetScale, resources: resourcesSnapshot) {
                    preview = png
                    DispatchQueue.main.async { [weak self] in
                        self?.previewPNG = png
                        self?.lastPreviewSheet = sheet
                    }
                }
            }
        }

        if Self.xmindFileTypes.contains(typeName) {
            return try XMindFormat.write(document: documentSnapshot, previewPNG: preview, resources: resourcesSnapshot)
        }

        return try DocumentStore.makeArchive(
            document: documentSnapshot,
            previewPNG: preview,
            resources: resourcesSnapshot
        )
    }

    override func read(from data: Data, ofType typeName: String) throws {
        isFreshUntitledCanvas = false
        if Self.xmindFileTypes.contains(typeName) || fileURL?.pathExtension.lowercased() == "xmind" {
            let imported = try XMindFormat.readWithReport(archiveData: data)
            self.mindDocument = imported.document
            self.previewPNG = nil
            self.resources = imported.resources
        } else {
            do {
                let package = try DocumentStore.readArchive(from: data)
                self.mindDocument = package.document
                self.previewPNG = package.previewPNG
                self.resources = package.resources
            } catch {
                if let imported = try? XMindFormat.readWithReport(archiveData: data) {
                    self.mindDocument = imported.document
                    self.previewPNG = nil
                    self.resources = imported.resources
                } else {
                    throw error
                }
            }
        }

        if !Thread.isMainThread {
            // AppKit publishes a newly read document to the main thread after this returns.
            if let sheet = mindDocument.firstSheet {
                let measurer = CoreTextMeasurer(fontName: sheet.theme.fontName)
                let layout = TreeLayout().layout(sheet: sheet, measurer: measurer, expandedNoteIDs: [])
                openingLayout = (sheet.id, layout)
            }
            return
        }

        for controller in windowControllers {
            if let windowCtrl = controller as? MindrrWindowController {
                windowCtrl.reloadCanvas()
            }
        }

        if let fileURL, !isDraft {
            SpotlightIndexer.shared.index(document: mindDocument, at: fileURL)
        }
    }

    // MARK: - Printing

    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        let controller = windowControllers.first as? MindrrWindowController
        guard let sheet = controller?.activeSheet ?? mindDocument.firstSheet else {
            throw NSError(domain: "MapletErrorDomain", code: -1, userInfo: [NSLocalizedDescriptionKey: "No mind map sheet to print"])
        }

        let printInfo = self.printInfo
        let measurer = CoreTextMeasurer(fontName: sheet.theme.fontName)
        let layout = TreeLayout().layout(sheet: sheet, measurer: measurer)

        let printView = MindrrPrintView(sheet: sheet, layout: layout, printInfo: printInfo, resources: resources)
        let op = NSPrintOperation(view: printView, printInfo: printInfo)
        op.showsPrintPanel = true
        op.showsProgressPanel = true
        return op
    }

    // MARK: - File Writing & Spotlight

    @MainActor
    private func customAccessCleanup(destinationURL: URL, customAccess: SecurityScopedFolder?, rememberManualFolder: Bool) {
        self.customFolderAccess = customAccess
        self.displayName = destinationURL.deletingPathExtension().lastPathComponent
        Self.unhideFileExtension(at: destinationURL)
        if rememberManualFolder {
            Self.rememberManualSaveFolder(for: destinationURL)
        }
    }

    private static func unhideFileExtension(at url: URL) {
        var values = URLResourceValues()
        values.hasHiddenExtension = false
        var target = url
        try? target.setResourceValues(values)
    }

    override func fileAttributesToWrite(
        to url: URL,
        ofType typeName: String,
        for saveOperation: NSDocument.SaveOperationType,
        originalContentsURL absoluteOriginalContentsURL: URL?
    ) throws -> [String: Any] {
        var attributes = try super.fileAttributesToWrite(
            to: url,
            ofType: typeName,
            for: saveOperation,
            originalContentsURL: absoluteOriginalContentsURL
        )
        attributes[FileAttributeKey.extensionHidden.rawValue] = false
        return attributes
    }

    override func writeSafely(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType) throws {
        let isAutosave = saveOperation == .autosaveAsOperation || saveOperation == .autosaveElsewhereOperation
            || saveOperation == .autosaveInPlaceOperation
        try DiagnosticLogStore.shared.track(isAutosave ? "Autosave Document" : "Save Document") {
            try super.writeSafely(to: url, ofType: typeName, for: saveOperation)
        }
        Self.unhideFileExtension(at: url)
        if saveOperation == .saveOperation { Self.rememberManualSaveFolder(for: url) }
        if saveOperation != .autosaveAsOperation && saveOperation != .autosaveElsewhereOperation {
            SpotlightIndexer.shared.index(document: mindDocument, at: url)
        }
    }
}

/// macOS 14 does not expose the save panel's built-in format picker.
private final class LegacySaveFormat: NSObject {
    private weak var panel: NSSavePanel?
    private let types: [UTType]

    init(panel: NSSavePanel, native: UTType, xmind: UTType) {
        self.panel = panel
        types = [native, xmind]
        super.init()
        let picker = NSPopUpButton()
        picker.addItems(withTitles: ["Mindrr (.mindrr)", String(localized: "XMind (.xmind)")])
        picker.target = self
        picker.action = #selector(changeFormat(_:))
        let label = NSTextField(labelWithString: String(localized: "Format"))
        let row = NSStackView(views: [label, picker])
        row.alignment = .centerY
        row.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        row.setFrameSize(row.fittingSize)
        panel.accessoryView = row
        panel.allowedContentTypes = [native]
    }

    @objc private func changeFormat(_ picker: NSPopUpButton) {
        guard let panel, types.indices.contains(picker.indexOfSelectedItem) else { return }
        let type = types[picker.indexOfSelectedItem]
        let name = panel.nameFieldStringValue as NSString
        let hasKnownExtension = ["mindrr", "mindx", "xmind"].contains(name.pathExtension.lowercased())
        let stem = hasKnownExtension ? name.deletingPathExtension : name as String
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = stem + (picker.indexOfSelectedItem == 0 ? ".\(MindrrDocument.preferredFileExtension)" : ".xmind")
    }
}
