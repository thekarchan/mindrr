import Foundation

/// Handles disk serialization and deserialization of `.mindx` packages.
///
/// MindKit documents are saved as atomic ZIP packages. This store guarantees
/// that crashes during write never corrupt the user's document, format versioning
/// is strictly enforced, and optional assets (such as thumbnail previews) never
/// prevent saving core user data.
public enum DocumentStore {
    /// Errors that can occur when reading or writing `.mindx` documents.
    public enum Error: Swift.Error, LocalizedError, CustomStringConvertible, Sendable {
        case missingContent
        case unsupportedVersion(Int)
        case corruptedPackage(String)
        case writeFailed(String)

        public var description: String {
            switch self {
            case .missingContent:
                return "The document archive is missing 'content.json'."
            case .unsupportedVersion(let version):
                return "Unsupported document format version: \(version). Please update Mindrr to open this file."
            case .corruptedPackage(let message):
                return "Failed to open document: \(message)"
            case .writeFailed(let message):
                return "Failed to save document: \(message)"
            }
        }

        public var errorDescription: String? { description }
    }

    /// Complete content unpacked from a `.mindx` archive.
    public struct Package: Sendable {
        public var document: MindMapDocument
        public var manifest: Manifest
        public var previewPNG: Data?
        public var resources: [String: Data]

        public init(
            document: MindMapDocument,
            manifest: Manifest = Manifest(),
            previewPNG: Data? = nil,
            resources: [String: Data] = [:]
        ) {
            self.document = document
            self.manifest = manifest
            self.previewPNG = previewPNG
            self.resources = resources
        }
    }

    // MARK: - In-Memory Archive Packing & Unpacking

    /// Serializes a document package into `.mindx` raw ZIP bytes.
    public static func makeArchive(
        document: MindMapDocument,
        manifest: Manifest = Manifest(),
        previewPNG: Data? = nil,
        resources: [String: Data] = [:]
    ) throws -> Data {
        var entries: [ZipArchive.Entry] = []

        // 1. content.json
        let contentData = try document.encodedJSON()
        entries.append(ZipArchive.Entry(path: "content.json", data: contentData, compressionMethod: .deflate))

        // 2. manifest.json
        let manifestData = try manifest.encodedJSON()
        entries.append(ZipArchive.Entry(path: "manifest.json", data: manifestData, compressionMethod: .deflate))

        // 3. preview.png (failures or nil must not block saving)
        if let previewPNG, !previewPNG.isEmpty {
            entries.append(ZipArchive.Entry(path: "preview.png", data: previewPNG, compressionMethod: .store))
        }

        // 4. resources/* (store already-compressed image formats directly to avoid wasted DEFLATE CPU)
        let precompressedExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "gif"]
        for (name, data) in resources {
            let path = name.hasPrefix("resources/") ? name : "resources/\(name)"
            let ext = (name as NSString).pathExtension.lowercased()
            let method: ZipArchive.CompressionMethod = precompressedExtensions.contains(ext) ? .store : .deflate
            entries.append(ZipArchive.Entry(path: path, data: data, compressionMethod: method))
        }

        do {
            return try ZipArchive.create(entries: entries)
        } catch {
            throw Error.corruptedPackage(error.localizedDescription)
        }
    }

    /// Unpacks a document package from `.mindx` raw ZIP bytes.
    public static func readArchive(from data: Data) throws -> Package {
        let entries: [String: Data]
        do {
            entries = try ZipArchive.readEntries(from: data)
        } catch {
            throw Error.corruptedPackage(error.localizedDescription)
        }

        // Verify format version in manifest if present
        var manifest = Manifest()
        if let manifestData = entries["manifest.json"] {
            do {
                manifest = try Manifest.decodeJSON(manifestData)
                guard manifest.formatVersion <= Manifest.currentFormatVersion else {
                    throw Error.unsupportedVersion(manifest.formatVersion)
                }
            } catch let err as Error {
                throw err
            } catch {
                // If manifest is present but malformed, check if content has version
            }
        }

        // Extract and decode content.json
        guard let contentData = entries["content.json"] else {
            throw Error.missingContent
        }

        let document: MindMapDocument
        do {
            document = try MindMapDocument.decodeJSON(contentData)
        } catch let err as DocumentCodingError {
            switch err {
            case .unsupportedVersion(let v):
                throw Error.unsupportedVersion(v)
            }
        } catch {
            throw Error.corruptedPackage("Invalid document content: \(error.localizedDescription)")
        }

        // Extract preview and resources
        let previewPNG = entries["preview.png"]
        var resources: [String: Data] = [:]
        for (path, resData) in entries where path.hasPrefix("resources/") {
            let relativeName = String(path.dropFirst("resources/".count))
            if !relativeName.isEmpty {
                resources[relativeName] = resData
            }
        }

        return Package(
            document: document,
            manifest: manifest,
            previewPNG: previewPNG,
            resources: resources
        )
    }

    // MARK: - File I/O

    /// Atomically saves a document to a `.mindx` file URL.
    ///
    /// Writes to a temporary sibling file first and replaces the target file atomically
    /// to prevent file corruption during sudden system termination or power loss.
    public static func save(
        document: MindMapDocument,
        to destinationURL: URL,
        manifest: Manifest = Manifest(),
        previewPNG: Data? = nil,
        resources: [String: Data] = [:]
    ) throws {
        let archiveData = try makeArchive(
            document: document,
            manifest: manifest,
            previewPNG: previewPNG,
            resources: resources
        )

        let fileManager = FileManager.default
        let parentDir = destinationURL.deletingLastPathComponent()

        // Create parent directory if needed
        try fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let tempURL = parentDir.appendingPathComponent(".tmp.\(UUID().uuidString).mindx")

        do {
            try archiveData.write(to: tempURL, options: .atomic)
            if fileManager.fileExists(atPath: destinationURL.path) {
                _ = try fileManager.replaceItemAt(destinationURL, withItemAt: tempURL, backupItemName: nil, options: [])
            } else {
                try fileManager.moveItem(at: tempURL, to: destinationURL)
            }
        } catch {
            try? fileManager.removeItem(at: tempURL)
            throw Error.writeFailed(error.localizedDescription)
        }
    }

    /// Reads a `.mindx` file from disk.
    public static func load(from url: URL) throws -> Package {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw Error.corruptedPackage("Cannot read file at \(url.path): \(error.localizedDescription)")
        }
        return try readArchive(from: data)
    }
}
