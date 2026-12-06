import XCTest
@testable import MindKit

final class XMindImportTests: XCTestCase {

    // MARK: - Helper to build in-memory ZIP

    private func makeZip(entries: [(path: String, content: String)]) throws -> Data {
        let zipEntries = entries.map { entry in
            ZipArchive.Entry(
                path: entry.path,
                data: entry.content.data(using: .utf8)!,
                compressionMethod: .deflate
            )
        }
        return try ZipArchive.create(entries: zipEntries)
    }

    // MARK: - Test 1: Modern content.json Array with 4-level deep hierarchy and Chinese titles

    func testSummaryAndRelationshipPreserveTopicReferencesAcrossRoundTrip() throws {
        let json = """
        [{"title":"Map","relationships":[{"end1Id":"a","end2Id":"b","title":"Connect"}],
          "rootTopic":{"id":"root","title":"Root","children":{
            "attached":[{"id":"a","title":"A","branch":"folded"},{"id":"b","title":"B"}],
            "detached":[{"id":"d","title":"Floating"}],
            "summary":[{"id":"s","title":"Summary","notes":{"plain":{"content":"Note"}}}]
          },"summaries":[{"topicId":"s","range":"(0,1)"},{"topicId":"s","range":"(0,30)"}]}}]
        """
        let archive = try makeZip(entries: [("content.json", json)])
        let imported = try XMindFormat.readWithReport(archiveData: archive)
        XCTAssertEqual(imported.skippedDetachedBranches, 1)
        XCTAssertEqual(imported.skippedImages, 0)
        let original = imported.document
        let roundTrip = try XMindFormat.read(archiveData: XMindFormat.write(document: original))
        for document in [original, roundTrip] {
            let sheet = try XCTUnwrap(document.firstSheet)
            let children = sheet.root.children
            XCTAssertEqual(sheet.summaries.count, 1)
            let summary = try XCTUnwrap(sheet.summaries.first)
            XCTAssertEqual(summary.topicIDs, children.map(\.id))
            XCTAssertEqual(summary.summaryTopic.title.plain, "Summary")
            XCTAssertEqual(summary.summaryTopic.note, "Note")
            let relationship = try XCTUnwrap(sheet.relationships.first)
            XCTAssertEqual(relationship.from, children.first?.id)
            XCTAssertEqual(relationship.to, children.last?.id)
            XCTAssertEqual(relationship.label?.plain, "Connect")
            XCTAssertEqual(children.first?.collapsed, true)
        }
    }

    func testReportsImagesSkippedFromImportedModernTopics() throws {
        let json = """
        [{"title":"Map","rootTopic":{"id":"root","title":"Root","image":{"src":"xap:resources/root.png"},
          "children":{"attached":[{"id":"a","title":"A","image":{"src":"xap:resources/a.svg"}},
                                    {"id":"b","title":"B"}],
          "detached":[{"id":"d","title":"Floating","image":{"src":"xap:resources/d.png"}}],
          "summary":[{"id":"s","title":"Summary","image":{"src":"xap:resources/s.png"}}]},
          "summaries":[{"topicId":"s","range":"(0,1)"}]}}]
        """
        let result = try XMindFormat.readWithReport(archiveData: makeZip(entries: [("content.json", json)]))
        XCTAssertEqual(result.skippedImages, 3)
        XCTAssertEqual(result.skippedDetachedBranches, 1)
        XCTAssertEqual(result.document.firstSheet?.root.children.count, 2)
        XCTAssertEqual(result.document.firstSheet?.summaries.count, 1)
    }

    func testReportsImagesSkippedFromLegacyTopics() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <xmap-content xmlns="urn:xmind:xmap:xmlns:content:2.0" xmlns:xhtml="http://www.w3.org/1999/xhtml">
          <sheet><title>Legacy</title><topic><title>Root</title>
            <xhtml:img src="xap:resources/photo.png"/>
          </topic></sheet>
        </xmap-content>
        """
        let result = try XMindFormat.readWithReport(archiveData: makeZip(entries: [("content.xml", xml)]))
        XCTAssertEqual(result.skippedImages, 1)
        XCTAssertEqual(result.document.firstSheet?.root.title.plain, "Root")
    }

    func testImportModernContentJSONArray() throws {
        let json = """
        [
          {
            "id": "sheet_1",
            "title": "项目规划",
            "rootTopic": {
              "id": "root_0",
              "title": "Maplet 架构",
              "structureClass": "org.xmind.ui.logic.right",
              "children": {
                "attached": [
                  {
                    "id": "c1",
                    "title": "MindKit 内核",
                    "children": {
                      "attached": [
                        {
                          "id": "c1_1",
                          "title": "Layout 布局引擎",
                          "children": {
                            "attached": [
                              {
                                "id": "c1_1_1",
                                "title": "TreeLayout 算法"
                              }
                            ]
                          }
                        }
                      ]
                    }
                  },
                  {
                    "id": "c2",
                    "title": "App 壳层"
                  }
                ]
              }
            }
          }
        ]
        """

        let zipData = try makeZip(entries: [("content.json", json)])
        let doc = try XMindFormat.read(archiveData: zipData)

        XCTAssertEqual(doc.sheets.count, 1)
        let sheet = doc.sheets[0]
        XCTAssertEqual(sheet.title, "项目规划")
        XCTAssertEqual(sheet.structure, .logicRight)
        XCTAssertEqual(sheet.root.title.plain, "Maplet 架构")
        XCTAssertEqual(sheet.root.children.count, 2)

        let child1 = sheet.root.children[0]
        XCTAssertEqual(child1.title.plain, "MindKit 内核")
        XCTAssertEqual(child1.children.count, 1)

        let subchild1 = child1.children[0]
        XCTAssertEqual(subchild1.title.plain, "Layout 布局引擎")
        XCTAssertEqual(subchild1.children.count, 1)

        let leaf = subchild1.children[0]
        XCTAssertEqual(leaf.title.plain, "TreeLayout 算法")
        XCTAssertTrue(leaf.children.isEmpty)
    }

    // MARK: - Test 2: Modern content.json with { "sheets": [...] } dictionary wrapper

    func testImportModernContentJSONSheetsDict() throws {
        let json = """
        {
          "sheets": [
            {
              "id": "sheet_dict_1",
              "title": "Wrapped Sheet",
              "rootTopic": {
                "id": "root_dict",
                "title": "Root Topic",
                "children": {
                  "attached": [
                    { "id": "sub_1", "title": "Sub 1" }
                  ]
                }
              }
            }
          ]
        }
        """

        let zipData = try makeZip(entries: [("content.json", json)])
        let doc = try XMindFormat.read(archiveData: zipData)

        XCTAssertEqual(doc.sheets.count, 1)
        XCTAssertEqual(doc.sheets[0].title, "Wrapped Sheet")
        XCTAssertEqual(doc.sheets[0].root.title.plain, "Root Topic")
        XCTAssertEqual(doc.sheets[0].root.children.count, 1)
        XCTAssertEqual(doc.sheets[0].root.children[0].title.plain, "Sub 1")
    }

    // MARK: - Test 3: Legacy XMind 8 content.xml fallback

    func testImportLegacyContentXML() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="no"?>
        <xmap-content xmlns="urn:xmind:xmap:xmlns:content:2.0" version="2.0">
          <sheet id="sheet_xml_1">
            <title>Legacy XML Sheet</title>
            <topic id="root_xml">
              <title>Legacy Root</title>
              <children>
                <topics type="attached">
                  <topic id="child_1" branch="folded">
                    <title>Folded Child</title>
                    <notes>
                      <plain>A note from XML</plain>
                    </notes>
                    <marker-refs>
                      <marker-ref marker-id="priority-1"/>
                    </marker-refs>
                  </topic>
                  <topic id="child_2">
                    <title>Child 2</title>
                  </topic>
                </topics>
              </children>
            </topic>
          </sheet>
        </xmap-content>
        """

        let zipData = try makeZip(entries: [("content.xml", xml)])
        let doc = try XMindFormat.read(archiveData: zipData)

        XCTAssertEqual(doc.sheets.count, 1)
        let sheet = doc.sheets[0]
        XCTAssertEqual(sheet.title, "Legacy XML Sheet")
        XCTAssertEqual(sheet.root.title.plain, "Legacy Root")
        XCTAssertEqual(sheet.root.children.count, 2)

        let child1 = sheet.root.children[0]
        XCTAssertEqual(child1.title.plain, "Folded Child")
        XCTAssertTrue(child1.collapsed)
        XCTAssertEqual(child1.note, "A note from XML")
        XCTAssertEqual(child1.markers, [.priority(1)])

        let child2 = sheet.root.children[1]
        XCTAssertEqual(child2.title.plain, "Child 2")
        XCTAssertFalse(child2.collapsed)
    }

    // MARK: - Test 4: Markers Mapping

    func testImportMarkersMapping() throws {
        let json = """
        [
          {
            "id": "s1",
            "title": "Markers Sheet",
            "rootTopic": {
              "id": "r1",
              "title": "All Markers",
              "markers": [
                { "markerId": "priority-1" },
                { "markerId": "priority-5" },
                { "markerId": "task-half" },
                { "markerId": "task-done" },
                { "markerId": "star-yellow" },
                { "markerId": "flag-red" },
                { "markerId": "c_symbol_question" }
              ]
            }
          }
        ]
        """

        let zipData = try makeZip(entries: [("content.json", json)])
        let doc = try XMindFormat.read(archiveData: zipData)

        let markers = doc.sheets[0].root.markers
        XCTAssertEqual(markers.count, 7)
        XCTAssertEqual(markers[0], .priority(1))
        XCTAssertEqual(markers[1], .priority(5))
        XCTAssertEqual(markers[2], .progress(4))
        XCTAssertEqual(markers[3], .progress(8))
        XCTAssertEqual(markers[4], .star)
        XCTAssertEqual(markers[5], .flag)
        XCTAssertEqual(markers[6], .question)
    }

    // MARK: - Test 5: Notes and Hyperlinks

    func testXMindStatusMarkersRoundTripWithBuiltInIDs() throws {
        let file = try makeZip(entries: [("content.json", """
        [{"id":"sheet","title":"Status","rootTopic":{"id":"root","title":"Release","markers":[
            {"markerId":"priority-9"}, {"markerId":"task-3quar"}, {"markerId":"symbol-right"},
            {"markerId":"symbol-hourglass"}, {"markerId":"symbol-attention"}, {"markerId":"symbol-idea"},
            {"markerId":"smiley-smile"}, {"markerId":"symbol-question"}
        ]}}]
        """)])
        let document = try XMindFormat.read(archiveData: file)
        let markers: [Marker] = [
            .priority(9), .progress(6), .symbol(.check), .symbol(.waiting),
            .symbol(.attention), .symbol(.idea), .symbol(.smile), .question
        ]
        XCTAssertEqual(document.firstSheet?.root.markers, markers)

        let exported = try XMindFormat.write(document: document)
        let content = try XCTUnwrap(ZipArchive.readEntries(from: exported)["content.json"])
        let json = String(decoding: content, as: UTF8.self)
        XCTAssertTrue(json.contains("\"task-3quar\""))
        XCTAssertTrue(json.contains("\"symbol-hourglass\""))
        XCTAssertEqual(try XMindFormat.read(archiveData: exported).firstSheet?.root.markers, markers)
    }

    func testImportNotesAndHyperlinks() throws {
        let json = """
        [
          {
            "id": "s1",
            "title": "Notes & Links",
            "rootTopic": {
              "id": "r1",
              "title": "Node with Metadata",
              "notes": {
                "plain": {
                  "content": "This is a detailed markdown note.\\nLine 2 of note."
                }
              },
              "href": "https://github.com"
            }
          }
        ]
        """

        let zipData = try makeZip(entries: [("content.json", json)])
        let doc = try XMindFormat.read(archiveData: zipData)

        let root = doc.sheets[0].root
        XCTAssertEqual(root.note, "This is a detailed markdown note.\nLine 2 of note.")
        XCTAssertEqual(root.link?.absoluteString, "https://github.com")
    }

    // MARK: - Test 6: Branch Folding (both collapsed bool and branch="folded")

    func testImportBranchFolding() throws {
        let json = """
        [
          {
            "id": "s1",
            "title": "Folding Sheet",
            "rootTopic": {
              "id": "r1",
              "title": "Root",
              "children": {
                "attached": [
                  { "id": "c1", "title": "Folded via branch", "branch": "folded" },
                  { "id": "c2", "title": "Folded via collapsed", "collapsed": true },
                  { "id": "c3", "title": "Normal unfolded", "collapsed": false }
                ]
              }
            }
          }
        ]
        """

        let zipData = try makeZip(entries: [("content.json", json)])
        let doc = try XMindFormat.read(archiveData: zipData)

        let children = doc.sheets[0].root.children
        XCTAssertTrue(children[0].collapsed)
        XCTAssertTrue(children[1].collapsed)
        XCTAssertFalse(children[2].collapsed)
    }

    // MARK: - Test 7: Rich Text Runs in attributedTitle

    func testImportRichTextAttributedTitle() throws {
        let json = """
        [
          {
            "id": "s1",
            "title": "Rich Text Sheet",
            "rootTopic": {
              "id": "r1",
              "title": "Fallback Plain Title",
              "attributedTitle": [
                { "text": "Maplet " },
                { "text": "Fast " },
                { "text": "Mind Mapping" }
              ]
            }
          }
        ]
        """

        let zipData = try makeZip(entries: [("content.json", json)])
        let doc = try XMindFormat.read(archiveData: zipData)

        let root = doc.sheets[0].root
        XCTAssertEqual(root.title.runs.count, 3)
        XCTAssertEqual(root.title.plain, "Maplet Fast Mind Mapping")
    }

    // MARK: - Test 8: Multiple Sheets

    func testImportMultipleSheets() throws {
        let json = """
        [
          {
            "id": "sheet_1",
            "title": "Sheet 1",
            "rootTopic": { "id": "r1", "title": "Root 1" }
          },
          {
            "id": "sheet_2",
            "title": "Sheet 2",
            "rootTopic": { "id": "r2", "title": "Root 2" }
          }
        ]
        """

        let zipData = try makeZip(entries: [("content.json", json)])
        let doc = try XMindFormat.read(archiveData: zipData)

        XCTAssertEqual(doc.sheets.count, 2)
        XCTAssertEqual(doc.sheets[0].title, "Sheet 1")
        XCTAssertEqual(doc.sheets[0].root.title.plain, "Root 1")
        XCTAssertEqual(doc.sheets[1].title, "Sheet 2")
        XCTAssertEqual(doc.sheets[1].root.title.plain, "Root 2")
    }

    // MARK: - Test 9: Structure Class Mappings & Fallback

    func testImportStructureClassMappings() throws {
        let structures: [(String, Structure)] = [
            ("org.xmind.ui.logic.right", .logicRight),
            ("org.xmind.ui.brace.right", .logicRight),
            ("org.xmind.ui.logic.balanced", .logicBalanced),
            ("org.xmind.ui.map.unbalanced", .logicBalanced),
            ("org.xmind.ui.org-chart.down", .orgChart),
            ("org.xmind.ui.tree.right", .orgChart),
            ("org.xmind.ui.fishbone.leftHeaded", .fishbone),
            ("org.xmind.ui.unknown.fancy.layout", .logicRight) // Graceful fallback
        ]

        for (xmindClass, expectedStructure) in structures {
            let json = """
            [
              {
                "id": "s",
                "title": "Test",
                "rootTopic": {
                  "id": "r",
                  "title": "Root",
                  "structureClass": "\(xmindClass)"
                }
              }
            ]
            """
            let zipData = try makeZip(entries: [("content.json", json)])
            let doc = try XMindFormat.read(archiveData: zipData)
            XCTAssertEqual(doc.sheets[0].structure, expectedStructure, "Failed for structure class: \(xmindClass)")
        }
    }

    // MARK: - Test 10: Corrupted Archive Throws Descriptive Error

    func testCorruptedArchiveThrowsDescriptiveError() {
        let garbageData = "This is definitely not a PKZIP archive".data(using: .utf8)!
        XCTAssertThrowsError(try XMindFormat.read(archiveData: garbageData)) { error in
            guard case XMindFormat.Error.corruptedArchive = error else {
                XCTFail("Expected corruptedArchive error, got \(error)")
                return
            }
        }
    }

    // MARK: - Test 11: Missing Content Throws Descriptive Error

    func testMissingContentThrowsDescriptiveError() throws {
        let zipData = try makeZip(entries: [("unrelated.txt", "Some text")])
        XCTAssertThrowsError(try XMindFormat.read(archiveData: zipData)) { error in
            guard case XMindFormat.Error.missingContent = error else {
                XCTFail("Expected missingContent error, got \(error)")
                return
            }
        }
    }

    // MARK: - Test 12: Malformed JSON Throws Descriptive Error

    func testMalformedJSONThrowsDescriptiveError() throws {
        let badJSON = "{ this is not valid json : [ } "
        let zipData = try makeZip(entries: [("content.json", badJSON)])
        XCTAssertThrowsError(try XMindFormat.read(archiveData: zipData)) { error in
            guard case XMindFormat.Error.malformedData = error else {
                XCTFail("Expected malformedData error, got \(error)")
                return
            }
        }
    }

    // MARK: - Test 13: Round-trip Export and Re-import

    func testRoundtripExportAndReimport() throws {
        let child1 = Topic(
            title: RichText("子节点 1"),
            collapsed: true,
            markers: [.priority(1), .star],
            note: "备注内容 1",
            link: URL(string: "https://apple.com")
        )
        let child2 = Topic(
            title: RichText("子节点 2"),
            collapsed: false,
            children: [
              Topic("孙节点 2.1")
            ],
            markers: [.progress(4), .flag]
        )
        let root = Topic(
            title: RichText("Maplet 核心"),
            collapsed: false,
            children: [child1, child2],
            markers: [.question]
        )
        let sheet = Sheet(
            title: "核心架构",
            structure: .logicRight,
            theme: .light,
            root: root
        )
        let originalDoc = MindMapDocument(sheets: [sheet])

        // 1-pixel fake preview PNG
        let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        // Write
        let exportedArchive = try XMindFormat.write(document: originalDoc, previewPNG: fakePNG)
        XCTAssertFalse(exportedArchive.isEmpty)

        // Verify ZIP contents directly
        let entries = try ZipArchive.readEntries(from: exportedArchive)
        XCTAssertNotNil(entries["content.json"])
        let metadata = try JSONSerialization.jsonObject(with: XCTUnwrap(entries["metadata.json"])) as? [String: Any]
        let creator = metadata?["creator"] as? [String: String]
        XCTAssertEqual(creator?["name"], "Mindrr")
        XCTAssertNotNil(entries["manifest.json"])
        XCTAssertNotNil(entries["Thumbnails/thumbnail.png"])

        // Re-read with XMindFormat
        let importedDoc = try XMindFormat.read(archiveData: exportedArchive)
        XCTAssertEqual(importedDoc.sheets.count, 1)

        let impSheet = importedDoc.sheets[0]
        XCTAssertEqual(impSheet.title, "核心架构")
        XCTAssertEqual(impSheet.structure, .logicRight)
        XCTAssertEqual(impSheet.root.title.plain, "Maplet 核心")
        XCTAssertEqual(impSheet.root.markers, [.question])
        XCTAssertEqual(impSheet.root.children.count, 2)

        let impChild1 = impSheet.root.children[0]
        XCTAssertEqual(impChild1.title.plain, "子节点 1")
        XCTAssertTrue(impChild1.collapsed)
        XCTAssertEqual(impChild1.markers, [.priority(1), .star])
        XCTAssertEqual(impChild1.note, "备注内容 1")
        XCTAssertEqual(impChild1.link?.absoluteString, "https://apple.com")

        let impChild2 = impSheet.root.children[1]
        XCTAssertEqual(impChild2.title.plain, "子节点 2")
        XCTAssertFalse(impChild2.collapsed)
        XCTAssertEqual(impChild2.markers, [.progress(4), .flag])
        XCTAssertEqual(impChild2.children.count, 1)
        XCTAssertEqual(impChild2.children[0].title.plain, "孙节点 2.1")

        // Save exported archive to artifacts/exports/sample.xmind
        let testDir = URL(fileURLWithPath: #file)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let artifactsDir = testDir.appendingPathComponent("artifacts/exports", isDirectory: true)
        try FileManager.default.createDirectory(at: artifactsDir, withIntermediateDirectories: true)
        let sampleURL = artifactsDir.appendingPathComponent("sample.xmind")
        try exportedArchive.write(to: sampleURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sampleURL.path))
    }
}
