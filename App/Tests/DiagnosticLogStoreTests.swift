import Foundation
import XCTest
@testable import MapletDiagnostics

final class DiagnosticLogStoreTests: XCTestCase {
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Date

        init(day: Int) { value = Self.date(day) }
        func now() -> Date { lock.withLock { value } }
        func set(day: Int) { lock.withLock { value = Self.date(day) } }

        private static func date(_ day: Int) -> Date {
            Date(timeIntervalSince1970: Double(day) * DiagnosticLogStore.dayLength)
        }
    }

    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) } }
        return url
    }

    func testPrunesOnDayBoundaryAndLeavesOtherFilesAlone() throws {
        let directory = folder()
        let clock = Clock(day: 1_000)
        let store = DiagnosticLogStore(directory: directory, now: { clock.now() })
        store.record(.action, "Expired")
        clock.set(day: 1_001)
        store.record(.action, "Oldest retained")
        let other = directory.appending(path: "unrelated.txt")
        try Data().write(to: other)

        clock.set(day: 1_030)
        store.prune()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appending(path: "events-1000.jsonl").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
        XCTAssertEqual(try store.days(), [1_001])
        XCTAssertEqual(try store.entries(for: 1_001).first?.action, "Oldest retained")
        XCTAssertTrue(try store.entries(for: 1_000).isEmpty)
    }

    func testAbandonedSessionIsDetectedOnceAndRunningSessionIsPreserved() throws {
        let directory = folder()
        let clock = Clock(day: 2_000)
        let makeStore = { DiagnosticLogStore(directory: directory, now: { clock.now() }) }
        var interrupted: DiagnosticLogStore? = makeStore()
        interrupted?.startSession(version: "1.2 / 3")
        interrupted?.record(.action, "Edit Topic")
        let live = makeStore()
        live.startSession(version: nil)
        XCTAssertFalse(try live.entries(for: 2_000).contains { $0.kind == .interrupted })

        interrupted = nil
        let reopened = makeStore()
        reopened.startSession(version: nil)
        let entries = try reopened.entries(for: 2_000)
        let action = try XCTUnwrap(entries.first { $0.action == "Edit Topic" })
        XCTAssertEqual(entries.filter { $0.kind == .interrupted }.map(\.session), [action.session])
        live.finishSession()
        reopened.finishSession()

        let nextLaunch = makeStore()
        nextLaunch.startSession(version: nil)
        let later = try nextLaunch.entries(for: 2_000)
        XCTAssertEqual(later.filter { $0.kind == .interrupted }.count, 1)
        XCTAssertEqual(later.filter { $0.kind == .quit }.count, 2)
        nextLaunch.finishSession()
    }

    func testOperationsLogOnlyFixedLabelsAndErrorCodes() throws {
        let clock = Clock(day: 3_000)
        let store = DiagnosticLogStore(directory: folder(), now: { clock.now() })
        let error = NSError(domain: NSCocoaErrorDomain, code: 260, userInfo: [
            NSLocalizedDescriptionKey: "Draft text",
            NSFilePathErrorKey: "/Users/private/Notes.mindx"
        ])
        XCTAssertThrowsError(try store.track("Open Document") { throw error })
        XCTAssertEqual(store.track("Save Document") { 42 }, 42)
        let entries = try store.entries(for: 3_000)
        XCTAssertEqual(entries.map(\.kind), [.completed, .action, .failure, .action])
        XCTAssertEqual(entries.map(\.action), ["Save Document", "Save Document", "Open Document", "Open Document"])
        XCTAssertEqual(entries[2].error, "NSCocoaErrorDomain 260")
    }

    func testBoundedJournalRecoversAfterIncompleteRecord() throws {
        let directory = folder()
        let clock = Clock(day: 4_000)
        let store = DiagnosticLogStore(directory: directory, now: { clock.now() }, dailyByteLimit: 2_048)
        for number in 0..<50 { store.record(.action, "Action \(number)") }
        let file = directory.appending(path: "events-4000.jsonl")
        let log = try FileHandle(forWritingTo: file)
        try log.seekToEnd()
        try log.write(contentsOf: Data("{\"interrupted\": ".utf8))
        try log.close()

        store.record(.action, "Final action")
        let entries = try store.entries(for: 4_000)
        XCTAssertEqual(entries.first?.action, "Final action")
        XCTAssertTrue(entries.contains { $0.action == "Action 49" })
        XCTAssertLessThan(entries.count, 51)
        XCTAssertLessThanOrEqual(try Data(contentsOf: file).count, 2_048)
    }

    func testExportIncludesRetainedDaysAndSafeErrorDetails() throws {
        let directory = folder()
        let clock = Clock(day: 0)
        let store = DiagnosticLogStore(directory: directory, now: { clock.now() })
        store.record(.action, "Expired operation")
        clock.set(day: 1)
        store.record(.action, "新建主题")
        clock.set(day: 30)
        store.record(.failure, "Open Document", error: NSError(domain: NSCocoaErrorDomain, code: 260,
            userInfo: [NSFilePathErrorKey: "/private/example.mindx"]))

        let output = directory.appending(path: "Mindrr-Logs.txt")
        XCTAssertTrue(try store.export(to: output))
        let lines = try String(contentsOf: output, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(try XCTUnwrap(lines.first).hasPrefix("1970-01-02 00:00:00.000 UTC"))
        XCTAssertTrue(try XCTUnwrap(lines.first).contains("新建主题"))
        XCTAssertTrue(try XCTUnwrap(lines.last).hasPrefix("1970-01-31 00:00:00.000 UTC"))
        XCTAssertTrue(try XCTUnwrap(lines.last).contains("NSCocoaErrorDomain 260"))
        XCTAssertFalse(try XCTUnwrap(lines.last).contains("/private/example.mindx"))
    }

    func testEmptyExportDoesNotOverwriteDestination() throws {
        let directory = folder()
        let store = DiagnosticLogStore(directory: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let output = directory.appending(path: "Mindrr-Logs.txt")
        let existing = Data("Previous export".utf8)
        try existing.write(to: output)

        XCTAssertFalse(try store.export(to: output))
        XCTAssertEqual(try Data(contentsOf: output), existing)
    }

    func testHistoryFollowsNewRecordsAndKeepsASelectedDate() throws {
        let directory = folder()
        let clock = Clock(day: 5_000)
        let reader = DiagnosticLogStore(directory: directory, now: { clock.now() })
        let writer = DiagnosticLogStore(directory: directory, now: { clock.now() })
        writer.record(.action, "First operation")
        let first = try reader.history(preferredDay: nil, after: nil)
        XCTAssertEqual(first.days, [5_000])
        XCTAssertTrue(try XCTUnwrap(first.text).contains("First operation"))
        XCTAssertNil(try reader.history(preferredDay: nil, after: first.revision).text)

        writer.record(.action, "New operation")
        let appended = try reader.history(preferredDay: nil, after: first.revision)
        XCTAssertTrue(try XCTUnwrap(appended.text).contains("New operation"))

        clock.set(day: 5_001)
        writer.record(.action, "Next morning")
        let latest = try reader.history(preferredDay: nil, after: appended.revision)
        XCTAssertEqual(latest.days, [5_001, 5_000])
        XCTAssertEqual(latest.revision?.day, 5_001)
        XCTAssertTrue(try XCTUnwrap(latest.text).contains("Next morning"))

        let selected = try reader.history(preferredDay: 5_000, after: latest.revision)
        XCTAssertEqual(selected.revision?.day, 5_000)
        XCTAssertTrue(try XCTUnwrap(selected.text).contains("First operation"))
        XCTAssertNil(try reader.history(preferredDay: 5_000, after: selected.revision).text)

        clock.set(day: 5_030)
        let expired = try reader.history(preferredDay: 5_000, after: selected.revision)
        XCTAssertEqual(expired.days, [5_001])
        XCTAssertEqual(expired.revision?.day, 5_001)
    }
}
