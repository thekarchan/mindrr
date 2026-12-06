import Foundation

/// Reads third-party maps into the native model so editing never writes a lossy copy over the source.
public enum ForeignMindMapFormat: String, CaseIterable, Sendable {
    case freeMind = "mm"
    case mindManager = "mmap"
    case mindNode = "mindnode"
    case opml = "opml"

    enum ImportError: LocalizedError {
        case invalidMap
        case unsupportedMindNodeVersion

        var errorDescription: String? {
            switch self {
            case .invalidMap:
                String(localized: "The file does not contain a readable mind map.")
            case .unsupportedMindNodeVersion:
                String(localized: "This MindNode format version is unsupported. Export the map as FreeMind or OPML and try again.")
            }
        }
    }

    // The native model, layout, and serialization all traverse topic trees recursively.
    static let maximumDepth = 256
    static let maximumMapBytes = 32 * 1024 * 1024

    /// Accepts both file and package URLs because MindNode can store the same map in either form.
    public func read(from url: URL) throws -> MindMapDocument {
        guard url.isFileURL else { throw ImportError.invalidMap }
        let title = url.deletingPathExtension().lastPathComponent
        if self == .mindNode, try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
            let contents = url.appendingPathComponent("contents.xml", isDirectory: false)
            return try MindNodeClassicFormat.read(Data(contentsOf: contents, options: .mappedIfSafe))
        }

        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        switch self {
        case .freeMind:
            return try FreeMindFormat.read(data)
        case .mindManager:
            let entries = try ZipArchive.readEntries(
                from: data, maximumEntryBytes: Self.maximumMapBytes, maximumTotalBytes: Self.maximumMapBytes
            ) { $0.caseInsensitiveCompare("Document.xml") == .orderedSame }
            guard let xml = entries.values.first, entries.count == 1 else { throw ImportError.invalidMap }
            return try MindManagerFormat.read(xml)
        case .mindNode:
            return try Self.readMindNodeArchive(data, fallbackTitle: title)
        case .opml:
            return try OPMLFormat.read(data, fallbackTitle: title)
        }
    }

    static func webLink(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), let scheme = url.scheme?.lowercased() else { return nil }
        switch scheme {
        case "http", "https":
            return url.host == nil ? nil : url
        case "mailto":
            return url
        default:
            return nil
        }
    }

    private static func readMindNodeArchive(_ data: Data, fallbackTitle: String) throws -> MindMapDocument {
        let entries = try ZipArchive.readEntries(
            from: data, maximumEntryBytes: maximumMapBytes, maximumTotalBytes: maximumMapBytes
        ) { ["contents.xml", "Contents.data", "Metadata.json"].contains($0) }
        if let classic = entries["contents.xml"] {
            return try MindNodeClassicFormat.read(classic)
        }
        if let contents = entries["Contents.data"], let metadata = entries["Metadata.json"] {
            return try MindNodeNextFormat.read(contents, metadata: metadata, fallbackTitle: fallbackTitle)
        }
        throw ImportError.invalidMap
    }
}
