import Foundation
import XCTest
@testable import MindKit

final class ForeignMindMapFormatTests: XCTestCase {
    func testFreeMindPreservesTreeAndNotes() throws {
        let root = try read(.freeMind, data: Data("""
        <map version="1.0.1"><node TEXT="计划" ID="root">
          <node TEXT="Research" ID="research" POSITION="left" FOLDED="true" LINK="https://example.org/">
            <icon BUILTIN="full-2"/><arrowlink DESTINATION="review" MIDDLE_LABEL="Review next"/>
            <richcontent TYPE="NOTE"><html><body><p>Read &amp; check</p><p>Follow up</p></body></html></richcontent>
            <node TEXT="Interview"/>
          </node>
          <node TEXT="Review" ID="review"><arrowlink DESTINATION="missing"/></node>
        </node></map>
        """.utf8))
        let sheet = try XCTUnwrap(root.firstSheet)
        XCTAssertEqual(sheet.root.title.plain, "计划")
        XCTAssertEqual(sheet.structure, .logicBalanced)
        let research = sheet.root.children[0]
        XCTAssertEqual(research.children.map(\.title.plain), ["Interview"])
        XCTAssertTrue(research.collapsed)
        XCTAssertEqual(research.markers, [.priority(2)])
        XCTAssertEqual(research.note, "Read & check\nFollow up")
        XCTAssertEqual(research.link?.absoluteString, "https://example.org/")
        XCTAssertEqual(sheet.relationships.map(\.from), [research.id])
        XCTAssertEqual(sheet.relationships.map(\.to), [sheet.root.children[1].id])
        XCTAssertEqual(sheet.relationships.first?.label?.plain, "Review next")
    }

    func testFreeplaneUsesRichNodeTextAndSkipsStyleNodes() throws {
        let map = try read(.freeMind, data: Data("""
        <map version="freeplane 1.12.15"><node>
          <hook><map_styles><stylenode TEXT="Formatting"><node TEXT="Template"/></stylenode></map_styles></hook>
          <richcontent TYPE="NODE"><html><body><p>Rich <b>root</b><br/>続く</p></body></html></richcontent>
          <node TEXT="Actual child"><richcontent TYPE="DETAILS"><html><body><p>Details</p></body></html></richcontent></node>
        </node></map>
        """.utf8))
        let root = try XCTUnwrap(map.firstSheet?.root)
        XCTAssertEqual(root.title.plain, "Rich root\n続く")
        XCTAssertEqual(root.children.map(\.title.plain), ["Actual child"])
        XCTAssertEqual(root.children.first?.note, "Details")
    }

    func testMindManagerReadsNamespacedTreeFromArchive() throws {
        let data = try archive(["Document.xml": Data("""
        <ap:Map xmlns:ap="http://schemas.mindjet.com/MindManager/Application/2003">
          <ap:OneTopic><ap:Topic><ap:Text PlainText="Launch plan"/><ap:SubTopics>
            <ap:Topic><ap:Text PlainText="检查"/><ap:Task TaskPriority="2" TaskPercentage="50"/>
              <ap:Hyperlink Url="mmarch://bin/attachment.txt"/>
              <ap:Hyperlink Url="https://example.org/check"/>
              <ap:NotesGroup><ap:NotesXhtmlData><html xmlns="http://www.w3.org/1999/xhtml"><body>
                <p>First <em>note</em></p><p>Second note</p>
              </body></html></ap:NotesXhtmlData></ap:NotesGroup>
            </ap:Topic>
          </ap:SubTopics></ap:Topic></ap:OneTopic>
          <ap:FloatingTopics><ap:Topic><ap:Text PlainText="Reminder"/></ap:Topic></ap:FloatingTopics>
        </ap:Map>
        """.utf8)])
        let map = try read(.mindManager, data: data)
        let root = try XCTUnwrap(map.firstSheet?.root)
        XCTAssertEqual(root.title.plain, "Launch plan")
        XCTAssertEqual(root.children.map(\.title.plain), ["检查", "Reminder"])
        XCTAssertEqual(root.children.first?.note, "First note\nSecond note")
        XCTAssertEqual(root.children.first?.markers, [.priority(2), .progress(4)])
        XCTAssertEqual(root.children.first?.link?.absoluteString, "https://example.org/check")
        XCTAssertEqual(try DocumentStore.readArchive(from: DocumentStore.makeArchive(document: map)).document, map)
    }

    func testMindNodeClassicSupportsPackageAndSingleFile() throws {
        let first: [String: Any] = [
            "title": ["text": "<p><a href='https://example.org/'>A &amp; B</a></p>"],
            "hasFoldedSubnodes": true,
            "subnodes": [[
                "title": ["text": "<p>日本語&nbsp;テスト</p>"],
                "note": ["text": "<p>Line 1<br>Line 2</p>"],
                "task": ["state": 2]
            ]]
        ]
        let second = ["title": ["text": "Second map"]]
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["canvas": ["mindMaps": [["mainNode": first], ["mainNode": second]]]],
            format: .binary, options: 0
        )
        let package = try read(.mindNode, data: data, asPackage: true)
        let singleFile = try read(.mindNode, data: archive(["contents.xml": data]))
        for document in [package, singleFile] {
            XCTAssertEqual(document.sheets.map(\.title), ["A & B", "Second map"])
            let root = try XCTUnwrap(document.firstSheet?.root)
            XCTAssertTrue(root.collapsed)
            XCTAssertEqual(root.link?.absoluteString, "https://example.org/")
            XCTAssertEqual(root.children.first?.title.plain, "日本語\u{a0}テスト")
            XCTAssertEqual(root.children.first?.note, "Line 1\nLine 2")
            XCTAssertEqual(root.children.first?.markers, [.progress(8)])
        }
    }

    func testMindNodeNextReadsLiveTextAndBranchOrder() throws {
        let map = try read(.mindNode, data: nextArchive())
        let root = try XCTUnwrap(map.firstSheet?.root)
        XCTAssertEqual(root.title.plain, "接続 test")
        XCTAssertEqual(root.note, "Project notes")
        XCTAssertEqual(root.children.map(\.title.plain), ["First", "Second"])
        XCTAssertEqual(root.children.first?.children.map(\.title.plain), ["Nested"])
    }

    func testOPMLReadsSingleAndMultipleTopLevelOutlines() throws {
        let single = try read(.opml, data: Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head><title>阅读笔记</title></head>
          <body>
            <outline text="核心主题" _note="第一行&#10;第二行" url="https://example.org/opml">
              <outline title="Fallback Title" note="Plain note" htmlUrl="mailto:hello@example.org"/>
            </outline>
          </body>
        </opml>
        """.utf8))
        let singleSheet = try XCTUnwrap(single.firstSheet)
        XCTAssertEqual(singleSheet.title, "阅读笔记")
        XCTAssertEqual(singleSheet.root.title.plain, "核心主题")
        XCTAssertEqual(singleSheet.root.note, "第一行\n第二行")
        XCTAssertEqual(singleSheet.root.link?.absoluteString, "https://example.org/opml")
        XCTAssertEqual(singleSheet.root.children.first?.title.plain, "Fallback Title")
        XCTAssertEqual(singleSheet.root.children.first?.note, "Plain note")
        XCTAssertEqual(singleSheet.root.children.first?.link?.absoluteString, "mailto:hello@example.org")
        XCTAssertEqual(try DocumentStore.readArchive(from: DocumentStore.makeArchive(document: single)).document, single)

        let multipleWithoutHead = try read(.opml, data: Data("""
        <opml version="2.0">
          <body>
            <outline text="Branch A"><outline text="Leaf A1"/></outline>
            <outline text="Branch B"/>
          </body>
        </opml>
        """.utf8))
        let multiSheet = try XCTUnwrap(multipleWithoutHead.firstSheet)
        XCTAssertEqual(multiSheet.title, "Project")
        XCTAssertEqual(multiSheet.root.title.plain, "Project")
        XCTAssertEqual(multiSheet.root.children.map(\.title.plain), ["Branch A", "Branch B"])
        XCTAssertEqual(multiSheet.root.children.first?.children.map(\.title.plain), ["Leaf A1"])
    }

    func testForeignReadersFailOnEmptySourcesAndIncompatibleNextVersions() throws {
        XCTAssertThrowsError(try read(.freeMind, data: Data("<map/>".utf8)))
        XCTAssertThrowsError(try read(.freeMind, data: Data("<map><node>".utf8)))
        XCTAssertThrowsError(try read(.opml, data: Data("<opml version=\"2.0\"><body/></opml>".utf8)))
        XCTAssertThrowsError(try read(.opml, data: Data("<notopml/>".utf8)))
        XCTAssertThrowsError(try read(.mindManager, data: archive(["notes.txt": Data()])))
        XCTAssertThrowsError(try read(.mindNode, data: nextArchive(version: 2))) { error in
            XCTAssertEqual(error as? ForeignMindMapFormat.ImportError, .unsupportedMindNodeVersion)
        }
        XCTAssertThrowsError(try read(.mindNode, data: nextArchive(backEdge: true)))
    }

    private func read(_ format: ForeignMindMapFormat, data: Data, asPackage: Bool = false) throws -> MindMapDocument {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("Project").appendingPathExtension(format.rawValue)
        if asPackage {
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
            try data.write(to: source.appendingPathComponent("contents.xml"))
        } else {
            try data.write(to: source)
        }
        return try format.read(from: source)
    }

    private func archive(_ contents: [String: Data]) throws -> Data {
        try ZipArchive.create(entries: contents.map { ZipArchive.Entry(path: $0.key, data: $0.value) })
    }

    private func nextArchive(version: Int = 1, backEdge: Bool = false) throws -> Data {
        let documentID = Data(repeating: 0, count: 16)
        let root = Data(repeating: 1, count: 16)
        let first = Data(repeating: 2, count: 16)
        let second = Data(repeating: 3, count: 16)
        let nested = Data(repeating: 4, count: 16)
        let tree = field(1, documentID)
            + branch(documentID, children: [root], position: 0)
            + branch(root, children: [second, first], position: 1)
            + branch(first, children: [nested], position: 1)
            + branch(second, children: [], position: 2)
            + branch(nested, children: backEdge ? [root] : [], position: 1)
        let content = field(3, tree)
            + record(root, runs: ["接続", nil, " test"], note: "Project notes")
            + record(first, runs: ["First"])
            + record(second, runs: ["Second"])
            + record(nested, runs: ["Nested"])
        let metadata = Data("""
        {"fileFormatVersion":\(version),"minFileFormatVersionForReading":\(version)}
        """.utf8)
        return try archive(["Contents.data": field(1, field(2, field(1, content))), "Metadata.json": metadata])
    }

    private func branch(_ id: Data, children: [Data], position: UInt8) -> Data {
        let order = field(4, field(1, Data([16, position])))
        return field(2, field(1, id) + children.reduce(into: Data()) { $0 += field(3, $1) } + order)
    }

    private func record(_ id: Data, runs: [String?], note: String? = nil) -> Data {
        var content = field(11, text(runs))
        if let note { content += field(12, text([note])) }
        return field(2, field(1, id) + field(2, content))
    }

    private func text(_ runs: [String?]) -> Data {
        runs.reduce(into: Data()) { bytes, run in
            let piece = run.map { field(1, Data($0.utf8)) } ?? Data([16, 4])
            bytes += field(1, field(4, piece))
        }
    }

    private func field(_ number: UInt8, _ bytes: Data) -> Data {
        var length = bytes.count
        var header = Data([(number << 3) | 2])
        while length >= 128 {
            header.append(UInt8(length & 0x7f) | 0x80)
            length >>= 7
        }
        header.append(UInt8(length))
        return header + bytes
    }
}
