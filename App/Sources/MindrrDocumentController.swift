import AppKit
import MindKit
import UniformTypeIdentifiers
import os

final class MindrrDocumentController: NSDocumentController {
    // AppKit uses the first document controller created as its shared controller.
    static let mindrr = MindrrDocumentController()
    private let openingSignpost = OSSignposter(subsystem: Bundle.main.bundleIdentifier ?? "com.maplet.app", category: "DocumentOpening")
    private var pendingDisplayOpens = 0
    private var openingFeedback: DispatchWorkItem?
    private weak var feedbackWindow: MindrrWindowController?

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
        if displayDocument { beginOpeningFeedback() }
        super.openDocument(withContentsOf: url, display: displayDocument) { document, alreadyOpen, error in
            self.openingSignpost.endInterval("Open Document", timing)
            if displayDocument { self.endOpeningFeedback() }
            completionHandler(document, alreadyOpen, error)
        }
    }

    private func beginOpeningFeedback() {
        pendingDisplayOpens += 1
        guard pendingDisplayOpens == 1 else { return }
        feedbackWindow = NSApp.mainWindow?.windowController as? MindrrWindowController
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
        mindrr.updateChangeCount(.changeDone)
        return mindrr
    }
}
