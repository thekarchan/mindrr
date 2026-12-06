import CryptoKit
import Foundation
import MindKit

/// Access to the native files directly inside a user-approved folder.
final class MindrrMCPDocuments {
    static let extensions: Set<String> = ["mindrr", "mindx"]

    private let folder: URL
    private let scoped: Bool

    init(folder: URL, securityScoped: Bool) throws {
        guard !securityScoped || folder.startAccessingSecurityScopedResource() else {
            throw CocoaError(.fileReadNoPermission)
        }
        self.folder = folder
        self.scoped = securityScoped
    }

    deinit {
        if scoped { folder.stopAccessingSecurityScopedResource() }
    }

    func list() throws -> [String] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        return try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
        ).filter { url in
            guard Self.extensions.contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: keys) else { return false }
            return values.isRegularFile == true && values.isSymbolicLink == false
        }.map(\.lastPathComponent).sorted()
    }

    func read(file: String) throws -> [String: Any] {
        let url = try documentURL(file)
        return try coordinate(url) { [self] url in
            let data = try readNativeFile(at: url)
            let document = try DocumentStore.readArchive(from: data).document
            return [
                "file": file,
                "revision": revision(of: data),
                "sheets": document.sheets.map { sheet in
                    [
                        "id": sheet.id.uuidString,
                        "title": sheet.title,
                        "topics": topicRows(in: sheet)
                    ] as [String: Any]
                }
            ]
        }
    }

    func create(file: String, title: String, outline: String?) throws -> [String: Any] {
        let url = try documentURL(file, creating: true)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw MCPDocumentError("A map with this filename already exists.")
        }
        let root: Topic
        if let outline {
            guard let parsed = MarkdownFormat.importText(outline),
                  !parsed.title.plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw MCPDocumentError("Use a Markdown heading or bullet outline with a root topic.")
            }
            root = parsed
        } else {
            root = Topic(title)
        }
        let sheet = Sheet(title: title, structure: .logicRight, theme: .light, root: root)
        let data = try DocumentStore.makeArchive(document: MindMapDocument(sheets: [sheet]))
        return try coordinate(url, writeOptions: []) { [self] url in
            let staging = folder.appendingPathComponent(".mindrr-mcp-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: staging) }
            try data.write(to: staging, options: .withoutOverwriting)
            // The move publishes a complete archive and fails if the name is already taken.
            try FileManager.default.moveItem(at: staging, to: url)
            return ["file": file, "sheetID": sheet.id.uuidString, "rootID": root.id.uuidString, "revision": revision(of: data)]
        }
    }

    func append(file: String, expectedRevision: String, sheetID: UUID, parentID: UUID, title: String) throws -> [String: Any] {
        let url = try documentURL(file)
        // Let any open document save its pending edits before checking the revision.
        return try coordinate(url, writeOptions: .forMerging) { [self] url in
            let data = try readNativeFile(at: url)
            guard revision(of: data) == expectedRevision else {
                throw MCPDocumentError("The map changed. Read it again before editing.")
            }
            var package = try DocumentStore.readArchive(from: data)
            let child = Topic(title)
            guard let index = package.document.sheets.firstIndex(where: { $0.id == sheetID }) else {
                throw MCPDocumentError("The sheet ID was not found in this map.")
            }
            try package.document.sheets[index].editTopicTree(containing: parentID) { tree in
                tree.updatingTopic(withID: parentID) { $0.children.append(child) }
            }
            // Quick Look can render the updated document when the old preview is omitted.
            let updated = try DocumentStore.makeArchive(
                document: package.document, manifest: package.manifest, resources: package.resources
            )
            try updated.write(to: url, options: .atomic)
            return ["file": file, "topicID": child.id.uuidString, "revision": revision(of: updated)]
        }
    }

    private func documentURL(_ filename: String, creating: Bool = false) throws -> URL {
        guard !filename.isEmpty, !filename.hasPrefix("."), !filename.contains("/"), !filename.contains("\0") else {
            throw MCPDocumentError("Pass a filename from the authorized folder without a directory path.")
        }
        let url = folder.appendingPathComponent(filename, isDirectory: false)
        let ext = url.pathExtension.lowercased()
        guard creating ? ext == "mindrr" : Self.extensions.contains(ext) else {
            throw MCPDocumentError(creating ? "Use a .mindrr filename." : "Use a .mindrr or .mindx filename.")
        }
        return url
    }

    private func readNativeFile(at url: URL) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink == false else {
            throw MCPDocumentError("Select a regular Mindrr file in the authorized folder.")
        }
        return try Data(contentsOf: url)
    }

    private func coordinate<T>(
        _ url: URL, writeOptions: NSFileCoordinator.WritingOptions? = nil,
        operation: @escaping (URL) throws -> T
    ) throws -> T {
        // Check before coordination because a coordinator may resolve a symbolic link itself.
        guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else {
            throw MCPDocumentError("Symbolic links are outside the allowed file scope.")
        }
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var result: Result<T, Error>?
        let accessor: (URL) -> Void = { coordinatedURL in
            result = Result {
                guard coordinatedURL.deletingLastPathComponent().resolvingSymlinksInPath().path ==
                    self.folder.resolvingSymlinksInPath().path else {
                    throw MCPDocumentError("The file is outside the authorized folder.")
                }
                return try operation(coordinatedURL)
            }
        }
        if let writeOptions {
            coordinator.coordinate(writingItemAt: url, options: writeOptions, error: &coordinationError, byAccessor: accessor)
        } else {
            coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError, byAccessor: accessor)
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    private func revision(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func topicRows(in sheet: Sheet) -> [[String: Any]] {
        typealias Entry = (topic: Topic, parent: UUID?, summary: Bool)
        let roots: [Entry] = sheet.centralTopics.map { ($0, nil, false) }
        let summaries: [Entry] = sheet.summaries.map { ($0.summaryTopic, nil, true) }
        var pending = Array((roots + summaries).reversed())
        var rows: [[String: Any]] = []
        while let entry = pending.popLast() {
            let topic = entry.topic
            var row: [String: Any] = ["id": topic.id.uuidString, "title": topic.title.plain]
            if let parent = entry.parent { row["parentID"] = parent.uuidString }
            if entry.summary { row["kind"] = "summary" }
            if let note = topic.note { row["note"] = note }
            if let link = topic.link { row["link"] = link.absoluteString }
            rows.append(row)
            pending.append(contentsOf: topic.children.reversed().map { ($0, topic.id, false) })
        }
        return rows
    }
}

struct MCPDocumentError: LocalizedError {
    let message: String

    init(_ message: String) { self.message = message }

    var errorDescription: String? { message }
}
