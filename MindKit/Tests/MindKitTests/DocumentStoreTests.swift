import Foundation
import MindKit
import XCTest

final class DocumentStoreTests: XCTestCase {
    func testDocumentStoreRoundTrip() throws {
        let root = Topic(
            title: RichText(runs: [
                TextRun(text: "产品路线图", bold: true, colorHex: "#333333"),
                TextRun(text: " 2026", italic: true, colorHex: "#666666"),
            ]),
            collapsed: false,
            children: [
                Topic(
                    title: RichText("核心架构"),
                    collapsed: true,
                    children: [
                        Topic(title: RichText("原生渲染引擎")),
                        Topic(title: RichText("无锁布局算法")),
                    ],
                    style: TopicStyle(fillHex: "#F0F4FF", borderHex: "#3B82F6"),
                    markers: [Marker.priority(1), Marker.star],
                    note: "必须遵守 zero dependency 约束",
                    link: URL(string: "https://example.com/spec")
                ),
                Topic(
                    title: RichText("交互体验"),
                    children: [
                        Topic("手势缩放"),
                        Topic("IME 候选框定位"),
                    ],
                    markers: [.progress(4), .flag, .symbol(.check), .symbol(.idea)]
                ),
            ]
        )

        let sheet1 = Sheet(
            title: "主画板",
            structure: .logicRight,
            theme: .light,
            root: root
        )

        let sheet2 = Sheet(
            title: "暗黑画板",
            structure: .logicRight,
            theme: .dark,
            root: Topic("备选方案")
        )

        let originalDoc = MindMapDocument(sheets: [sheet1, sheet2])
        let fakePreviewData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) // PNG header bytes
        let testResource = Data("dummy image data".utf8)

        // Test in-memory archive
        let archiveData = try DocumentStore.makeArchive(
            document: originalDoc,
            previewPNG: fakePreviewData,
            resources: ["img1.png": testResource]
        )

        let loaded = try DocumentStore.readArchive(from: archiveData)
        XCTAssertEqual(loaded.document, originalDoc)
        XCTAssertEqual(loaded.previewPNG, fakePreviewData)
        XCTAssertEqual(loaded.resources["img1.png"], testResource)
        XCTAssertEqual(loaded.manifest.app, "Mindrr")
        XCTAssertEqual(loaded.manifest.formatVersion, MindMapDocument.currentFormatVersion)

        // Verify Chinese content and deep tree properties
        let loadedRoot = loaded.document.sheets[0].root
        XCTAssertEqual(loadedRoot.title.plain, "产品路线图 2026")
        XCTAssertTrue(loadedRoot.children[0].collapsed)
        XCTAssertEqual(loadedRoot.children[0].note, "必须遵守 zero dependency 约束")
        XCTAssertEqual(loadedRoot.children[0].markers, [Marker.priority(1), Marker.star])
        XCTAssertEqual(loadedRoot.children[0].style?.fillHex, "#F0F4FF")
        XCTAssertEqual(loadedRoot.children[1].markers, [.progress(4), .flag, .symbol(.check), .symbol(.idea)])
    }

    func testVersionOneArchiveCanAddSymbolsAndSaveAsCurrentVersion() throws {
        let root = Topic(title: RichText("Legacy map"), markers: [.priority(1), .progress(4), .question])
        let legacy = MindMapDocument(formatVersion: 1, sheets: [Sheet(root: root)])
        let bytes = try DocumentStore.makeArchive(document: legacy, manifest: Manifest(formatVersion: 1, app: "Maplet"))

        let loaded = try DocumentStore.readArchive(from: bytes)
        XCTAssertEqual(loaded.manifest.app, "Maplet")
        var upgraded = loaded.document
        XCTAssertEqual(upgraded.firstSheet?.root, root)
        XCTAssertEqual(upgraded.formatVersion, MindMapDocument.currentFormatVersion)
        upgraded.sheets[0].toggleMarker(.symbol(.waiting), on: [root.id])

        let updatedBytes = try DocumentStore.makeArchive(document: upgraded)
        let reopened = try DocumentStore.readArchive(from: updatedBytes)
        XCTAssertEqual(reopened.document, upgraded)
        XCTAssertEqual(reopened.manifest.app, "Mindrr")
        XCTAssertEqual(reopened.manifest.formatVersion, MindMapDocument.currentFormatVersion)
    }

    func testVersionTwoKeepsFontHierarchyAndRoundTripsNewTypography() throws {
        let root = Topic("Legacy map", children: [Topic("Topic", children: [Topic("Subtopic")])])
        let legacy = MindMapDocument(formatVersion: 2, sheets: [Sheet(root: root)])
        let bytes = try DocumentStore.makeArchive(document: legacy, manifest: Manifest(formatVersion: 2))
        var document = try DocumentStore.readArchive(from: bytes).document
        XCTAssertEqual(document.formatVersion, MindMapDocument.currentFormatVersion)
        XCTAssertEqual(document.sheets[0].theme.resolvedTopicFontSizes, .init(root: 20, topic: 16, subtopic: 12))

        let sizes = TopicFontSizes(root: 26, topic: 17.5, subtopic: 14)
        document.sheets[0].theme.topicFontSizes = sizes
        document.sheets[0].root.style = TopicStyle(fontSize: 28, bold: true, italic: true)
        document.sheets[0].applyTheme(.dark)
        let reopened = try DocumentStore.readArchive(from: DocumentStore.makeArchive(document: document))
        let sheet = try XCTUnwrap(reopened.document.firstSheet)
        XCTAssertEqual(sheet.theme.resolvedTopicFontSizes, sizes)
        XCTAssertEqual(sheet.root.style, TopicStyle(fontSize: 28, bold: true, italic: true))
    }

    func testSaveAndLoadFromDisk() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("TestDocument.mindx")
        let doc = SampleDocument.productPlan()

        try DocumentStore.save(document: doc, to: fileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))

        let loaded = try DocumentStore.load(from: fileURL)
        XCTAssertEqual(loaded.document, doc)
        XCTAssertNil(loaded.previewPNG)

        // Resave with preview
        let preview = Data("fake preview".utf8)
        try DocumentStore.save(document: doc, to: fileURL, previewPNG: preview)
        let loadedWithPreview = try DocumentStore.load(from: fileURL)
        XCTAssertEqual(loadedWithPreview.previewPNG, preview)
    }

    func testUnsupportedVersionThrowsReadableError() throws {
        let futureManifest = Manifest(formatVersion: 99, app: "FutureApp", createdAt: Date())
        let dummyContent = try MindMapDocument(sheets: [Sheet(root: Topic("Root"))]).encodedJSON()

        let entries = [
            ZipArchive.Entry(path: "manifest.json", data: try futureManifest.encodedJSON()),
            ZipArchive.Entry(path: "content.json", data: dummyContent),
        ]
        let archiveData = try ZipArchive.create(entries: entries)

        XCTAssertThrowsError(try DocumentStore.readArchive(from: archiveData)) { error in
            guard case DocumentStore.Error.unsupportedVersion(let v) = error else {
                XCTFail("Expected unsupportedVersion error, got: \(error)")
                return
            }
            XCTAssertEqual(v, 99)
            XCTAssertTrue(error.localizedDescription.contains("99"))
        }
    }

    func testCorruptedArchiveThrowsReadableError() {
        let truncatedData = Data([0x50, 0x4B, 0x03, 0x04, 0x14, 0x00])

        XCTAssertThrowsError(try DocumentStore.readArchive(from: truncatedData)) { error in
            guard case DocumentStore.Error.corruptedPackage = error else {
                XCTFail("Expected corruptedPackage error, got: \(error)")
                return
            }
            XCTAssertFalse(error.localizedDescription.isEmpty)
        }
    }

    func testMissingContentThrowsError() throws {
        let entries = [
            ZipArchive.Entry(path: "manifest.json", data: try Manifest().encodedJSON()),
            ZipArchive.Entry(path: "readme.txt", data: Data("hello".utf8)),
        ]
        let archiveData = try ZipArchive.create(entries: entries)

        XCTAssertThrowsError(try DocumentStore.readArchive(from: archiveData)) { error in
            guard case DocumentStore.Error.missingContent = error else {
                XCTFail("Expected missingContent error, got: \(error)")
                return
            }
            XCTAssertTrue(error.localizedDescription.contains("content.json"))
        }
    }

    func testZipArchiveInteroperabilityWithSystemUnzip() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let zipPath = tempDir.appendingPathComponent("test.zip").path
        let entries = [
            ZipArchive.Entry(path: "manifest.json", data: try Manifest().encodedJSON()),
            ZipArchive.Entry(path: "text.txt", data: Data("Hello, macOS unzip!".utf8)),
        ]
        let archiveData = try ZipArchive.create(entries: entries)
        try archiveData.write(to: URL(fileURLWithPath: zipPath))

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-t", zipPath]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()

        XCTAssertEqual(process.terminationStatus, 0, "System unzip must validate the generated ZIP archive")
    }
}
