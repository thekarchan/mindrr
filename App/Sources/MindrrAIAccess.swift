import Foundation

enum MindrrAIAccess {
    static let launchArgument = "--mcp"
    private static let bookmark = URL.applicationSupportDirectory
        .appending(path: "Maplet/AI Access.bookmark", directoryHint: .notDirectory)

    static var isConfigured: Bool { FileManager.default.fileExists(atPath: bookmark.path) }

    static func folder() throws -> URL {
        let data: Data
        do {
            data = try Data(contentsOf: bookmark)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            throw MCPDocumentError("Choose a folder in Mindrr Settings → General → AI Access.")
        }
        var stale = false
        let url = try URL(
            resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting],
            relativeTo: nil, bookmarkDataIsStale: &stale
        )
        guard !stale else {
            throw MCPDocumentError("Choose the AI Access folder again in Mindrr Settings.")
        }
        return url
    }

    static func openDocuments() throws -> MindrrMCPDocuments {
        try MindrrMCPDocuments(folder: folder(), securityScoped: true)
    }

    static func authorize(_ url: URL) throws {
        let data = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        try FileManager.default.createDirectory(at: bookmark.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: bookmark, options: .atomic)
    }

    static func disable() throws {
        do {
            try FileManager.default.removeItem(at: bookmark)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        }
    }

    static func configuration(executable: URL) throws -> String {
        let config = ["mcpServers": ["mindrr": ["command": executable.path, "args": [launchArgument]]]]
        let data = try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }
}
