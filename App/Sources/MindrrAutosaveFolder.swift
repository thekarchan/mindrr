import AppKit
import Darwin

/// The folder in which new documents receive their first saved URL.
final class MindrrAutosaveFolder {
    private static let bookmarkKey = "MapletAutosaveFolderBookmark"
    static let defaultURL = URL.applicationSupportDirectory
        .appending(path: "Maplet/Autosaved Documents", directoryHint: .isDirectory)
    static let untitledName = "Untitled"
    let url: URL
    private let isSecurityScoped: Bool

    private init(url: URL, isSecurityScoped: Bool) throws {
        guard !isSecurityScoped || url.startAccessingSecurityScopedResource() else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [NSURLErrorKey: url])
        }
        self.url = url
        self.isSecurityScoped = isSecurityScoped
    }

    deinit {
        if isSecurityScoped { url.stopAccessingSecurityScopedResource() }
    }

    static func open() throws -> MindrrAutosaveFolder? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        let url = try URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope, .withoutUI, .withoutMounting],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        )
        let folder = try MindrrAutosaveFolder(url: url, isSecurityScoped: true)
        guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSURLErrorKey: url])
        }
        if stale { try remember(url) }
        return folder
    }

    static func effective() throws -> MindrrAutosaveFolder {
        if let chosen = try? open() { return chosen }
        try FileManager.default.createDirectory(at: defaultURL, withIntermediateDirectories: true)
        return try MindrrAutosaveFolder(url: defaultURL, isSecurityScoped: false)
    }

    func documentURL(named name: String) -> URL {
        url.appendingPathComponent(name).appendingPathExtension(MindrrDocument.preferredFileExtension)
    }

    func hasExistingDocument(named name: String) -> Bool {
        MindrrDocument.nativeFileExtensions.contains { ext in
            FileManager.default.fileExists(atPath: url.appendingPathComponent(name).appendingPathExtension(ext).path)
        }
    }

    static func availableName(startingAt preferred: String, accepts: (String) throws -> Bool) rethrows -> String {
        if try accepts(preferred) { return preferred }
        let prefix = untitledName + "-"
        let suffix = preferred.hasPrefix(prefix) ? Int(preferred.dropFirst(prefix.count)) : nil
        let existingIndex = suffix.flatMap { (0..<Int.max - 1).contains($0) ? $0 : nil }
        let base = existingIndex == nil ? preferred : untitledName
        var index = (existingIndex ?? 0) + 1
        while true {
            let name = "\(base)-\(index)"
            if try accepts(name) { return name }
            index += 1
        }
    }

    func reserveDocument(named preferred: String) throws -> Reservation {
        var reservation: Reservation?
        _ = try Self.availableName(startingAt: preferred) { name in
            reservation = try Reservation(url: documentURL(named: name))
            return reservation != nil
        }
        guard let reservation else { throw CocoaError(.fileWriteUnknown) }
        return reservation
    }

    /// An exclusive placeholder prevents multiple instances from saving to the same name.
    final class Reservation {
        let url: URL
        private let descriptor: Int32

        fileprivate init?(url: URL) throws {
            let descriptor = Darwin.open(url.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, S_IRUSR | S_IWUSR)
            guard descriptor >= 0 else {
                let error = errno
                if error == EEXIST { return nil }
                throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO)
            }
            self.url = url
            self.descriptor = descriptor
        }

        deinit { Darwin.close(descriptor) }

        func discardIfEmpty() {
            var reserved = stat()
            var current = stat()
            guard fstat(descriptor, &reserved) == 0,
                  lstat(url.path, &current) == 0,
                  current.st_dev == reserved.st_dev, current.st_ino == reserved.st_ino,
                  current.st_size == 0 else { return }
            try? FileManager.default.removeItem(at: url)
        }
    }

    static func reset() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
    }

    static func choose(in window: NSWindow?, completion: @escaping (Result<Bool, Error>) -> Void) {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Autosave Location")
        panel.prompt = String(localized: "Use Folder")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = (try? MindrrAutosaveFolder.open())?.url
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first

        let selected: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else {
                completion(.success(false))
                return
            }
            do {
                try remember(url)
                completion(.success(true))
            } catch {
                completion(.failure(error))
            }
        }
        if let window {
            panel.beginSheetModal(for: window, completionHandler: selected)
        } else {
            panel.begin(completionHandler: selected)
        }
    }

    private static func remember(_ url: URL) throws {
        let data = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }
}
