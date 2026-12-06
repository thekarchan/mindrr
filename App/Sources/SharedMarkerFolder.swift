import Foundation
import MindKit

/// Uses an explicitly authorized directory so the same palette can be opened by other local accounts.
enum SharedMarkerFolder {
    private static let bookmarkKey = "MapletSharedMarkerFolder"
    private static let fileName = "Maplet Marker Icons.json"
    private static let maximumLibraryBytes = 128 * 1024 * 1024

    static var isConfigured: Bool { true }

    static var defaultDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let mapletDir = appSupport.appendingPathComponent("Maplet", isDirectory: true)
        try? FileManager.default.createDirectory(at: mapletDir, withIntermediateDirectories: true)
        return mapletDir
    }

    static func select(_ url: URL) throws {
        let bookmark = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
    }

    static func load() throws -> MarkerIconLibrary {
        try withFolder { folder in
            try read(folder.appendingPathComponent(fileName))
        }
    }

    @discardableResult
    static func update<T>(_ change: (inout MarkerIconLibrary) -> T) throws -> T {
        try withFolder { folder in
            let file = folder.appendingPathComponent(fileName)
            let coordinator = NSFileCoordinator()
            var coordinationError: NSError?
            var result: Result<T, Error>?
            coordinator.coordinate(writingItemAt: file, options: .forReplacing, error: &coordinationError) { target in
                do {
                    var library = try read(target)
                    let value = change(&library)
                    let data = try JSONEncoder().encode(library)
                    guard data.count <= maximumLibraryBytes else { throw CocoaError(.fileWriteOutOfSpace) }
                    try data.write(to: target, options: .atomic)
                    result = .success(value)
                } catch {
                    result = .failure(error)
                }
            }
            if let coordinationError { throw coordinationError }
            guard let result else { throw CocoaError(.fileWriteUnknown) }
            return try result.get()
        }
    }

    private static func read(_ file: URL) throws -> MarkerIconLibrary {
        do {
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= maximumLibraryBytes else { throw CocoaError(.fileReadTooLarge) }
            return try JSONDecoder().decode(MarkerIconLibrary.self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return MarkerIconLibrary()
        }
    }

    private static func withFolder<T>(_ work: (URL) throws -> T) throws -> T {
        if let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) {
            var stale = false
            if let folder = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                                     relativeTo: nil, bookmarkDataIsStale: &stale) {
                let access = folder.startAccessingSecurityScopedResource()
                defer { if access { folder.stopAccessingSecurityScopedResource() } }
                if stale { try? select(folder) }
                return try work(folder)
            }
        }
        return try work(defaultDirectory)
    }
}
