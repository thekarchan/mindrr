import AppKit
import MindKit
import UniformTypeIdentifiers
import os

final class MindrrDocumentController: NSDocumentController {
    // AppKit uses the first document controller created as its shared controller.
    static let mindrr = MindrrDocumentController()
    private struct ReplacementTarget {
        let document: MindrrDocument
        let windowController: MindrrWindowController
    }

    private let openingSignpost = OSSignposter(subsystem: Bundle.main.bundleIdentifier ?? "com.maplet.app", category: "DocumentOpening")
    private var pendingDisplayOpens = 0
    private var openingFeedback: DispatchWorkItem?
    private weak var feedbackWindow: MindrrWindowController?
    private var reservedReplacementDocumentIDs: Set<ObjectIdentifier> = []

    static var foreignContentTypes: [UTType] {
        ForeignMindMapFormat.allCases.flatMap {
            UTType.types(tag: $0.rawValue, tagClass: .filenameExtension, conformingTo: nil)
        }
    }

    override func makeUntitledDocument(ofType typeName: String) throws -> NSDocument {
        let document = try super.makeUntitledDocument(ofType: typeName)
        if let map = document as? MindrrDocument { assignUntitledName(to: map) }
        return document
    }

    func assignUntitledName(to document: MindrrDocument) {
        let displayedNames = Set(documents.compactMap { $0.displayName?.lowercased() })
        let folder = try? MindrrAutosaveFolder.effective()
        let untitled = MindrrAutosaveFolder.availableName(startingAt: MindrrAutosaveFolder.untitledName) { name in
            guard !displayedNames.contains(name.lowercased()) else { return false }
            guard let folder else { return true }
            return !folder.hasExistingDocument(named: name)
        }
        document.usesAutomaticTitle = true
        document.fallbackUntitledName = untitled
        document.displayName = untitled
        document.markAsFreshUntitledCanvas()
    }

    override func beginOpenPanel(
        _ openPanel: NSOpenPanel,
        forTypes types: [String]?,
        completionHandler: @escaping (Int) -> Void
    ) {
        // macOS also assigns .mm to Objective-C++ source. The reader validates the selected XML.
        let names = types.map { $0 + Self.foreignContentTypes.map(\.identifier) }
        super.beginOpenPanel(openPanel, forTypes: names, completionHandler: completionHandler)
    }

    override func openDocument(withContentsOf url: URL, display displayDocument: Bool,
                               completionHandler: @escaping (NSDocument?, Bool, Error?) -> Void) {
        let timing = openingSignpost.beginInterval("Open Document", id: openingSignpost.makeSignpostID())
        guard displayDocument else {
            super.openDocument(withContentsOf: url, display: false) { document, alreadyOpen, error in
                self.openingSignpost.endInterval("Open Document", timing)
                completionHandler(document, alreadyOpen, error)
            }
            return
        }

        let replacement = reserveReplacementTargetIfEligible()
        let anchorWindow = replacement == nil ? activeDocumentWindowController()?.window : nil
        beginOpeningFeedback()

        super.openDocument(withContentsOf: url, display: false) { document, alreadyOpen, error in
            let finish: @MainActor () -> Void = {
                defer {
                    if let replacement {
                        self.reservedReplacementDocumentIDs.remove(ObjectIdentifier(replacement.document))
                    }
                }
                self.openingSignpost.endInterval("Open Document", timing)
                self.endOpeningFeedback()

                guard error == nil, let document else {
                    completionHandler(document, alreadyOpen, error)
                    return
                }

                self.presentOpenedDocument(
                    document,
                    sourceURL: url,
                    alreadyOpen: alreadyOpen,
                    replacement: replacement,
                    anchorWindow: anchorWindow
                )
                completionHandler(document, alreadyOpen, error)
            }

            if Thread.isMainThread {
                MainActor.assumeIsolated(finish)
            } else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated(finish)
                }
            }
        }
    }

    private func activeDocumentWindowController() -> MindrrWindowController? {
        if let main = NSApp.mainWindow?.windowController as? MindrrWindowController,
           main.window?.isVisible == true {
            return main
        }
        for window in NSApp.orderedWindows where window.isVisible && !window.isMiniaturized {
            if let controller = window.windowController as? MindrrWindowController {
                return controller
            }
        }
        return nil
    }

    private func reserveReplacementTargetIfEligible() -> ReplacementTarget? {
        guard let controller = activeDocumentWindowController(),
              let document = controller.document as? MindrrDocument else {
            return nil
        }
        document.commitInlineEdits()
        let identifier = ObjectIdentifier(document)
        let state = document.activeWindowState(
            isReservedForOpening: reservedReplacementDocumentIDs.contains(identifier)
        )
        guard DocumentOpenPolicy.target(for: state) == .replaceCurrentWindow else {
            return nil
        }
        reservedReplacementDocumentIDs.insert(identifier)
        return ReplacementTarget(document: document, windowController: controller)
    }

    private func canStillReplace(_ replacement: ReplacementTarget) -> Bool {
        let document = replacement.document
        let controller = replacement.windowController
        guard documents.contains(where: { $0 === document }),
              controller.document === document,
              controller.window != nil else {
            return false
        }
        document.commitInlineEdits()
        return DocumentOpenPolicy.target(for: document.activeWindowState(isReservedForOpening: false)) == .replaceCurrentWindow
    }

    @MainActor
    private func presentOpenedDocument(
        _ document: NSDocument,
        sourceURL: URL,
        alreadyOpen: Bool,
        replacement: ReplacementTarget?,
        anchorWindow: NSWindow?
    ) {
        if alreadyOpen && !document.windowControllers.isEmpty {
            if let mindrr = document as? MindrrDocument {
                mindrr.indexInSpotlightIfNeeded()
            }
            document.showWindows()
            if let replacement,
               replacement.document !== document,
               canStillReplace(replacement) {
                replacement.document.close()
                document.showWindows()
            }
            recordRecentDocument(document, sourceURL: sourceURL)
            return
        }

        if let replacement,
           let mindrr = document as? MindrrDocument,
           canStillReplace(replacement) {
            let oldDocument = replacement.document
            let windowController = replacement.windowController
            oldDocument.removeWindowController(windowController)
            mindrr.addWindowController(windowController)
            windowController.setDocumentEdited(mindrr.isDocumentEdited)
            oldDocument.close()
            windowController.loadDocumentContent(mindrr)
            mindrr.showWindows()
            recordRecentDocument(mindrr, sourceURL: sourceURL)
            return
        }

        let effectiveAnchor = activeDocumentWindowController()?.window ?? anchorWindow
        document.makeWindowControllers()
        let newControllers = document.windowControllers.compactMap { $0 as? MindrrWindowController }
        for controller in newControllers {
            controller.prepareForStandalonePresentation(cascadingFrom: effectiveAnchor)
        }
        document.showWindows()
        DispatchQueue.main.async {
            for controller in newControllers {
                controller.restoreDefaultTabbingMode()
            }
        }
        recordRecentDocument(document, sourceURL: sourceURL)
    }

    private func recordRecentDocument(_ document: NSDocument, sourceURL: URL) {
        if document.fileURL != nil {
            noteNewRecentDocument(document)
        } else {
            noteNewRecentDocumentURL(sourceURL)
        }
    }

    private func beginOpeningFeedback() {
        pendingDisplayOpens += 1
        guard pendingDisplayOpens == 1 else { return }
        feedbackWindow = activeDocumentWindowController()
        let work = DispatchWorkItem { [weak self] in self?.feedbackWindow?.setOpeningDocument(true) }
        openingFeedback = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(180), execute: work)
    }

    private func endOpeningFeedback() {
        pendingDisplayOpens -= 1
        guard pendingDisplayOpens == 0 else { return }
        openingFeedback?.cancel()
        openingFeedback = nil
        feedbackWindow?.setOpeningDocument(false)
        feedbackWindow = nil
    }

    override func typeForContents(of url: URL) throws -> String {
        guard let format = ForeignMindMapFormat(rawValue: url.pathExtension.lowercased()) else {
            return try super.typeForContents(of: url)
        }
        switch format {
        case .freeMind: return "net.sourceforge.freemind.mm"
        case .mindManager: return "com.mindjet.mindmanager.mmap"
        case .mindNode: return "com.maplet.imported.mindnode"
        case .opml: return "org.opml.opml"
        }
    }

    override func makeDocument(withContentsOf url: URL, ofType typeName: String) throws -> NSDocument {
        if url.pathExtension.lowercased() == "xmind" {
            // XMind conversion is lossy; never let autosave rewrite the original archive.
            let imported = try DiagnosticLogStore.shared.track("Open XMind") {
                try XMindFormat.readWithReport(archiveData: Data(contentsOf: url))
            }
            let document = try makeUntitledDocument(ofType: MindrrDocument.nativeFileType)
            guard let mindrr = document as? MindrrDocument else { throw CocoaError(.fileReadUnknown) }
            mindrr.mindDocument = imported.document
            mindrr.resources = imported.resources
            mindrr.usesAutomaticTitle = false
            mindrr.displayName = url.deletingPathExtension().lastPathComponent
            mindrr.xmindImportNotice = (imported.skippedImages, imported.skippedDetachedBranches)
            mindrr.markAsUserContent()
            mindrr.updateChangeCount(.changeDone)
            SpotlightIndexer.shared.index(document: imported.document, at: url)
            return mindrr
        }
        guard let format = ForeignMindMapFormat(rawValue: url.pathExtension.lowercased()) else {
            return try super.makeDocument(withContentsOf: url, ofType: typeName)
        }

        // The conversion is lossy. Giving the new document no file URL keeps autosave off the source file.
        let document = try makeUntitledDocument(ofType: MindrrDocument.nativeFileType)
        guard let mindrr = document as? MindrrDocument else {
            throw CocoaError(.fileReadUnknown)
        }
        mindrr.mindDocument = try DiagnosticLogStore.shared.track("Open Imported Mind Map") {
            try format.read(from: url)
        }
        mindrr.usesAutomaticTitle = false
        mindrr.displayName = url.deletingPathExtension().lastPathComponent
        mindrr.markAsUserContent()
        mindrr.updateChangeCount(.changeDone)
        return mindrr
    }
}
