import Foundation
import XCTest
@testable import MindKit

final class MarkerIconLibraryTests: XCTestCase {
    func testExistingLibraryLoadsAndPackMetadataPreservesIconFields() throws {
        let icon = artwork("Existing", byte: 1)
        let olderLibrary = try JSONEncoder().encode([icon])
        var library = try JSONDecoder().decode(MarkerIconLibrary.self, from: olderLibrary)
        XCTAssertEqual(library.entries.map(\.icon), [icon])
        XCTAssertNil(library.entries.first?.pack)
        XCTAssertNotNil(library.entries.first?.addedAt)

        let imported = artwork("Imported", byte: 2)
        XCTAssertEqual(library.add([imported], packName: "Pack"), 1)
        let saved = try JSONEncoder().encode(library)
        XCTAssertEqual(try JSONDecoder().decode([ImportedMarkerIcon].self, from: saved), [imported, icon])
        let reopened = try JSONDecoder().decode(MarkerIconLibrary.self, from: saved)
        XCTAssertEqual(reopened.entries.map(\.icon), [imported, icon])
        XCTAssertEqual(reopened.entries.first?.pack?.name, "Pack")
        XCTAssertEqual(reopened.entries.first?.pack?.id, library.entries.first?.pack?.id)
    }

    func testLegacyArchiveMigratesToNewestFirstOnceWhileKeepingPacksTogether() throws {
        struct LegacyEntry: Codable {
            let id: UUID
            let name: String
            let pngData: Data
            let pack: MarkerIconLibrary.Pack?
        }

        let oldest = artwork("Oldest", byte: 1)
        let packID = UUID()
        let pack = MarkerIconLibrary.Pack(id: packID, name: "Fruits")
        let packFirst = artwork("Apple", byte: 2)
        let packSecond = artwork("Pear", byte: 3)
        let newest = artwork("Newest", byte: 4)

        let legacyJSON = try JSONEncoder().encode([
            LegacyEntry(id: oldest.id, name: oldest.name, pngData: oldest.pngData, pack: nil),
            LegacyEntry(id: packFirst.id, name: packFirst.name, pngData: packFirst.pngData, pack: pack),
            LegacyEntry(id: packSecond.id, name: packSecond.name, pngData: packSecond.pngData, pack: pack),
            LegacyEntry(id: newest.id, name: newest.name, pngData: newest.pngData, pack: nil)
        ])

        let migrated = try JSONDecoder().decode(MarkerIconLibrary.self, from: legacyJSON)
        XCTAssertEqual(migrated.entries.map(\.icon), [newest, packFirst, packSecond, oldest])

        let saved = try JSONEncoder().encode(migrated)
        let reopened = try JSONDecoder().decode(MarkerIconLibrary.self, from: saved)
        XCTAssertEqual(reopened.entries.map(\.icon), [newest, packFirst, packSecond, oldest])
    }

    func testRemovingOneIconAndItsPackKeepsIndependentEntries() throws {
        var library = MarkerIconLibrary()
        let standalone = artwork("Standalone", byte: 1)
        let first = artwork("First", byte: 1)
        let second = artwork("Second", byte: 2)
        let other = artwork("Other", byte: 3)
        XCTAssertEqual(library.add([standalone]), 1)
        XCTAssertEqual(library.add([first, second], packName: "Icons"), 2)
        let pack = try XCTUnwrap(library.entries.first?.pack)
        XCTAssertEqual(library.add([first, second], packName: "Icons"), 0)
        XCTAssertEqual(library.add([other], packName: "Icons"), 1)
        XCTAssertNotEqual(library.entries.first?.pack?.id, pack.id)
        XCTAssertEqual(library.entries.map(\.icon), [other, first, second, standalone])

        library.removeIcon(id: first.id)
        XCTAssertEqual(library.entries.map(\.icon), [other, second, standalone])
        library.removePack(id: pack.id)
        XCTAssertEqual(library.entries.map(\.icon), [other, standalone])
    }

    func testManualReorderPersistsAndNewImportsStillPrepend() throws {
        var library = MarkerIconLibrary()
        let a = artwork("A", byte: 1)
        let b = artwork("B", byte: 2)
        let c = artwork("C", byte: 3)
        let d = artwork("D", byte: 4)
        library.add([a])
        library.add([b])
        library.add([c])
        XCTAssertEqual(library.entries.map(\.icon), [c, b, a])

        XCTAssertFalse(library.moveIcons([c.id], to: .before(b.id)))
        XCTAssertTrue(library.moveIcons([a.id], to: .before(c.id)))
        XCTAssertEqual(library.entries.map(\.icon), [a, c, b])

        XCTAssertTrue(library.moveIcons([a.id, b.id], to: .after(c.id)))
        XCTAssertEqual(library.entries.map(\.icon), [c, a, b])

        let saved = try JSONEncoder().encode(library)
        var reopened = try JSONDecoder().decode(MarkerIconLibrary.self, from: saved)
        XCTAssertEqual(reopened.entries.map(\.icon), [c, a, b])

        reopened.add([d])
        XCTAssertEqual(reopened.entries.map(\.icon), [d, c, a, b])
    }

    private func artwork(_ name: String, byte: UInt8) -> ImportedMarkerIcon {
        ImportedMarkerIcon(name: name, pngData: Data([byte]))
    }
}
