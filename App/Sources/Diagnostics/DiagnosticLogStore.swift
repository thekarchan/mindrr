import Darwin
import Foundation

/// Keeps a small local journal that survives an app process crash.
final class DiagnosticLogStore: @unchecked Sendable {
    static let shared = DiagnosticLogStore(directory: URL.applicationSupportDirectory
        .appending(path: "Maplet/Diagnostic Logs", directoryHint: .isDirectory))

    static let retentionDays = 30
    static let dayLength: TimeInterval = 86_400

    enum Kind: String, Codable {
        case launch, quit, interrupted, action, completed, failure
    }

    struct Entry: Codable {
        let time: Date
        let session: UUID
        let kind: Kind
        let action: String?
        let error: String?
    }

    struct HistoryRevision: Equatable, Sendable {
        let day: Int
        fileprivate let modified: Date?
        fileprivate let size: UInt64?
        fileprivate let fileNumber: UInt64?
    }

    struct HistoryUpdate: Sendable {
        let days: [Int]
        let revision: HistoryRevision?
        /// A missing value keeps the existing text when the selected journal is unchanged.
        let text: String?
    }

    private let directory: URL
    private let now: @Sendable () -> Date
    private let dailyByteLimit: Int
    // The in-process lock protects session state, and the file lock coordinates separate app instances.
    private let lock = NSLock()
    private let session = UUID()
    private var activeSession: FileHandle?
    private var lastPrunedDay: Int?

    init(directory: URL, now: @escaping @Sendable () -> Date = { Date() }, dailyByteLimit: Int = 512 * 1024) {
        self.directory = directory
        self.now = now
        self.dailyByteLimit = dailyByteLimit
    }

    /// An advisory lock identifies a live session even if the PID is reused or two copies run at once.
    func startSession(version: String?) {
        try? withDirectory { time in
            guard activeSession == nil else { return }
            let marker = sessionMarker(session)
            let fd = open(marker.path, O_CREAT | O_EXCL | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
            guard fd >= 0 else { throw posixError() }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
                let error = posixError()
                try? FileManager.default.removeItem(at: marker)
                throw error
            }
            activeSession = handle

            for file in try directoryContents() where file.pathExtension == "active" {
                guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent), id != session else { continue }
                let fd = open(file.path, O_RDWR | O_CLOEXEC)
                guard fd >= 0 else { continue }
                defer { close(fd) }
                guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { continue }
                try append(.init(time: time, session: id, kind: .interrupted, action: nil, error: nil))
                try FileManager.default.removeItem(at: file)
            }
            try append(.init(time: time, session: session, kind: .launch, action: version, error: nil))
        }
    }

    func finishSession() {
        try? withDirectory { time in
            guard activeSession != nil else { return }
            defer { activeSession = nil }
            try FileManager.default.removeItem(at: sessionMarker(session))
            try append(.init(time: time, session: session, kind: .quit, action: nil, error: nil))
        }
    }

    /// Accepts fixed operation names or built-in undo labels. Never pass a user value or error description.
    func record(_ kind: Kind = .action, _ action: String, error: Error? = nil) {
        let errorCode = error.map(Self.errorCode)
        try? withDirectory { time in
            try append(.init(time: time, session: session, kind: kind,
                             action: String(action.prefix(140)), error: errorCode))
        }
    }

    func track<Result>(_ action: StaticString, _ work: () throws -> Result) rethrows -> Result {
        let label = action.description
        record(.action, label)
        do {
            let result = try work()
            record(.completed, label)
            return result
        } catch {
            record(.failure, label, error: error)
            throw error
        }
    }

    func prune() {
        try? withDirectory { _ in }
    }

    func days() throws -> [Int] {
        try withDirectory { time in
            try retainedDays(at: time).sorted(by: >)
        }
    }

    func entries(for day: Int) throws -> [Entry] {
        let data: Data = try withDirectory { time in
            guard Self.retentionWindow(at: time).contains(day) else { return Data() }
            let file = logFile(day)
            guard FileManager.default.fileExists(atPath: file.path) else { return Data() }
            return try Data(contentsOf: file)
        }
        return Self.decodeEntries(from: data).reversed()
    }

    /// Refreshes the available dates and reads the selected journal only when its contents may have changed.
    func history(preferredDay: Int?, after previous: HistoryRevision?) throws -> HistoryUpdate {
        let snapshot: (days: [Int], revision: HistoryRevision?, data: Data?) = try withDirectory { time in
            let days = try retainedDays(at: time).sorted(by: >)
            guard let day = preferredDay.flatMap({ days.contains($0) ? $0 : nil }) ?? days.first else {
                return (days, nil, Data())
            }
            let file = logFile(day)
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            let revision = HistoryRevision(day: day, modified: attributes[.modificationDate] as? Date,
                                           size: attributes[.size] as? UInt64,
                                           fileNumber: attributes[.systemFileNumber] as? UInt64)
            return (days, revision, revision == previous ? nil : try Data(contentsOf: file))
        }
        let text = snapshot.data.map { data in
            data.isEmpty ? "" : DiagnosticLogText.render(Self.decodeEntries(from: data).reversed())
        }
        return HistoryUpdate(days: snapshot.days, revision: snapshot.revision, text: text)
    }

    /// Captures the retained journals together so rollover or rotation cannot split an export.
    func export(to url: URL) throws -> Bool {
        let journals = try withDirectory { time in
            try retainedDays(at: time).sorted().map { try Data(contentsOf: logFile($0)) }
        }
        let entries = journals.flatMap(Self.decodeEntries(from:))
        guard !entries.isEmpty else { return false }

        let text = DiagnosticLogText.render(entries, includesDate: true) + "\n"
        try text.write(to: url, atomically: true, encoding: .utf8)
        return true
    }

    static func day(containing time: Date) -> Int {
        Int(floor(time.timeIntervalSince1970 / dayLength))
    }

    // MARK: - File storage

    private static func retentionWindow(at time: Date) -> ClosedRange<Int> {
        let today = day(containing: time)
        return (today - retentionDays + 1)...today
    }

    private func retainedDays(at time: Date) throws -> [Int] {
        let window = Self.retentionWindow(at: time)
        return try directoryContents().compactMap(logDay).filter { window.contains($0) }
    }

    private static func decodeEntries(from data: Data) -> [Entry] {
        let decoder = JSONDecoder()
        return data.split(separator: 0x0a).compactMap { try? decoder.decode(Entry.self, from: $0) }
    }

    private func withDirectory<Result>(_ work: (Date) throws -> Result) throws -> Result {
        try lock.withLock {
            if !FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            }
            let fd = open(directory.appending(path: ".lock").path, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
            guard fd >= 0 else { throw posixError() }
            defer { close(fd) }
            guard flock(fd, LOCK_EX) == 0 else { throw posixError() }

            let time = now()
            let today = Self.day(containing: time)
            if today != lastPrunedDay {
                let cutoff = Self.retentionWindow(at: time).lowerBound
                for file in try directoryContents() {
                    if let day = logDay(file), day < cutoff { try FileManager.default.removeItem(at: file) }
                }
                lastPrunedDay = today
            }
            return try work(time)
        }
    }

    private func append(_ entry: Entry) throws {
        let file = logFile(Self.day(containing: entry.time))
        // Leading newline lets the next event survive an interrupted, partially written record.
        var record = Data([0x0a])
        record.append(try JSONEncoder().encode(entry))
        record.append(0x0a)
        let fd = open(file.path, O_CREAT | O_WRONLY | O_APPEND | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw posixError() }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let size = try handle.seekToEnd()
        if size + UInt64(record.count) > dailyByteLimit {
            let tail = try Data(contentsOf: file).suffix(dailyByteLimit / 2)
            let retained = tail.drop(while: { $0 != 0x0a })
            var compacted = Data(retained)
            compacted.append(record)
            try compacted.write(to: file, options: .atomic)
        } else {
            try handle.write(contentsOf: record)
        }
        try handle.close()
    }

    private func directoryContents() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
    }

    private func logFile(_ day: Int) -> URL {
        directory.appending(path: "events-\(day).jsonl")
    }

    private func logDay(_ file: URL) -> Int? {
        let name = file.deletingPathExtension().lastPathComponent
        guard file.pathExtension == "jsonl", name.hasPrefix("events-") else { return nil }
        return Int(name.dropFirst("events-".count))
    }

    private func sessionMarker(_ id: UUID) -> URL {
        directory.appending(path: "\(id.uuidString).active")
    }

    private func posixError() -> NSError { NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }

    private static func errorCode(_ error: Error) -> String {
        let nsError = error as NSError
        let systemDomains = [NSCocoaErrorDomain, NSPOSIXErrorDomain, NSOSStatusErrorDomain]
        let domain = systemDomains.contains(nsError.domain) ? nsError.domain : String(reflecting: type(of: error))
        return "\(domain) \(nsError.code)"
    }
}
