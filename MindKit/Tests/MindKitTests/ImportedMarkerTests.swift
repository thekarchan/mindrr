import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import MindKit

final class ImportedMarkerTests: XCTestCase {
    func testStaticSVGNormalizesViewportAndRejectsReferences() throws {
        let source = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 12" onload="ignored()">
          <title>Marker</title><path d="M0 0 L24 6 L0 12Z" style="fill:#FF8800"/>
        </svg>
        """
        let normalized = try XCTUnwrap(StaticMarkerSVG.normalizedData(Data(source.utf8)))
        let result = String(decoding: normalized, as: UTF8.self)
        XCTAssertTrue(result.contains("width=\"128.0\" height=\"64.0\""))
        XCTAssertTrue(result.contains("fill=\"#FF8800\""))
        XCTAssertFalse(result.contains("onload"))
        XCTAssertFalse(result.contains("<title>"))

        for input in [
            "<!DOCTYPE svg><svg viewBox='0 0 24 24'/>",
            "<svg viewBox='0 0 24 24'><image href='https://example.com/image.png'/></svg>",
            "<svg viewBox='0 0 24 24'><path fill='url(https://example.com/grad)'/></svg>",
            "<svg viewBox='0 0 24 0'/>"
        ] {
            XCTAssertNil(StaticMarkerSVG.normalizedData(Data(input.utf8)))
        }
    }

    func testStaticSVGSupportsGradients() throws {
        let gradientSVG = """
        <svg viewBox="0 0 100 100" xmlns="http://www.w3.org/2000/svg">
          <defs>
            <linearGradient id="g1" x1="0" y1="0" x2="1" y2="1">
              <stop offset="0%" stop-color="#FF5500"/>
              <stop offset="100%" stop-color="#FFDD00"/>
            </linearGradient>
          </defs>
          <circle cx="50" cy="50" r="40" fill="url(#g1)"/>
        </svg>
        """
        let normalized = try XCTUnwrap(StaticMarkerSVG.normalizedData(Data(gradientSVG.utf8)))
        let result = String(decoding: normalized, as: UTF8.self)
        XCTAssertTrue(result.contains("linearGradient"))
        XCTAssertTrue(result.contains("fill=\"url(#g1)\""))
        XCTAssertTrue(result.contains("stop-color=\"#FF5500\""))
    }

    func testArchiveFiltersEntriesBeforeApplyingLimits() throws {
        let icon = Data(repeating: 65, count: 200)
        let data = try ZipArchive.create(entries: [
            .init(path: "icons/check.svg", data: icon),
            .init(path: "other.txt", data: Data(repeating: 0, count: 1024))
        ])
        let filtered = try ZipArchive.readEntries(from: data, maximumEntryBytes: 200, maximumTotalBytes: 200) {
            $0.hasSuffix(".svg")
        }
        XCTAssertEqual(filtered, ["icons/check.svg": icon])
        XCTAssertThrowsError(try ZipArchive.readEntries(from: data, maximumEntryBytes: 199) { $0.hasSuffix(".svg") })
        XCTAssertThrowsError(try ZipArchive.readEntries(from: data, maximumTotalBytes: 199) { $0.hasSuffix(".svg") })
    }

    func testVersionThreeMapEmbedsIndependentMarkerAppearances() throws {
        let legacy = MindMapDocument(formatVersion: 3, sheets: [Sheet(root: Topic("Shared palette"))])
        let oldArchive = try DocumentStore.makeArchive(document: legacy, manifest: Manifest(formatVersion: 3))
        var document = try DocumentStore.readArchive(from: oldArchive).document
        XCTAssertEqual(document.formatVersion, MindMapDocument.currentFormatVersion)
        XCTAssertNil(document.sheets[0].markerIcons)

        var icon = ImportedMarkerIcon(name: "chevron", pngData: try Self.makeIconPNG(), tintHex: "#33CC88")
        let originalMarker = document.sheets[0].embedMarkerIcon(icon)
        XCTAssertEqual(originalMarker, .custom(icon.id))
        XCTAssertEqual(document.sheets[0].embedMarkerIcon(icon), originalMarker)
        icon.tintHex = "#DD66FF"
        let recoloredMarker = document.sheets[0].embedMarkerIcon(icon)
        XCTAssertNotEqual(recoloredMarker, originalMarker)
        XCTAssertEqual(document.sheets[0].embedMarkerIcon(icon), recoloredMarker)
        document.sheets[0].root.markers = [originalMarker, recoloredMarker]

        let archive = try DocumentStore.makeArchive(document: document)
        let reopened = try DocumentStore.readArchive(from: archive)
        XCTAssertEqual(reopened.document, document)
        XCTAssertEqual(reopened.document.sheets[0].markerIcons?[icon.id]?.tintHex, "#33CC88")
    }

    static func makeIconPNG() throws -> Data {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: 48, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                                               space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setStrokeColor(CGColor(red: 0.4, green: 0.65, blue: 1, alpha: 1))
        context.setLineWidth(7)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.move(to: CGPoint(x: 8, y: 23))
        context.addLine(to: CGPoint(x: 20, y: 11))
        context.addLine(to: CGPoint(x: 39, y: 36))
        context.strokePath()
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
