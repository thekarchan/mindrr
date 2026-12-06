import Foundation
import MindKit
import XCTest
@testable import MindrrAutomation

final class MindrrMCPTests: XCTestCase {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testMapToolsThroughMCPLifecycle() throws {
        let folder = try folder()
        var server = MindrrMCPServer(version: "test") {
            try MindrrMCPDocuments(folder: folder, securityScoped: false)
        }
        func receive(_ json: String) -> [String: Any]? {
            server.receive(Data(json.utf8))
        }
        let list = #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#
        XCTAssertNotNil(receive(list)?["error"])
        XCTAssertEqual((receive("{")?["error"] as? [String: Any])?["code"] as? Int, -32700)
        let initialized = receive(#"{"jsonrpc":"2.0","id":"handshake","method":"initialize","params":{"protocolVersion":"2025-11-25"}}"#)
        XCTAssertEqual(initialized?["id"] as? String, "handshake")
        XCTAssertEqual((initialized?["result"] as? [String: Any])?["protocolVersion"] as? String, "2025-11-25")
        XCTAssertNil(receive(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))
        let tools = (receive(list)?["result"] as? [String: Any])?["tools"] as? [[String: Any]]
        XCTAssertEqual(tools?.compactMap { $0["name"] as? String },
                       ["list_mind_maps", "read_mind_map", "create_mind_map", "append_mind_map_topic"])

        func call(_ tool: String, _ arguments: [String: String]) throws -> [String: Any] {
            let data = try JSONSerialization.data(withJSONObject: [
                "jsonrpc": "2.0", "id": 3, "method": "tools/call",
                "params": ["name": tool, "arguments": arguments]
            ])
            return try XCTUnwrap(server.receive(data)?["result"] as? [String: Any])
        }
        let file = "研究.mindrr"
        let created = try call("create_mind_map", ["file": file, "title": "研究", "outline": "# 核心\n## 主題"])
        let newIDs = try XCTUnwrap(created["structuredContent"] as? [String: String])
        XCTAssertEqual(newIDs["file"], file)
        XCTAssertEqual(try call("create_mind_map", ["file": file, "title": "重複"])["isError"] as? Bool, true)

        let read = try call("read_mind_map", ["file": file])
        let snapshot = try XCTUnwrap(read["structuredContent"] as? [String: Any])
        let sheets = try XCTUnwrap(snapshot["sheets"] as? [[String: Any]])
        let topics = try XCTUnwrap(sheets.first?["topics"] as? [[String: String]])
        XCTAssertEqual(topics.compactMap { $0["title"] }, ["核心", "主題"])
        XCTAssertEqual(topics.last?["parentID"], newIDs["rootID"])
        let arguments = [
            "file": file, "revision": try XCTUnwrap(snapshot["revision"] as? String),
            "sheetID": try XCTUnwrap(sheets.first?["id"] as? String),
            "parentID": try XCTUnwrap(topics.last?["id"]), "title": "經 AI 新增"
        ]
        XCTAssertNotNil(try call("append_mind_map_topic", arguments)["structuredContent"])
        XCTAssertEqual(try call("append_mind_map_topic", arguments)["isError"] as? Bool, true)
        let saved = try DocumentStore.load(from: folder.appendingPathComponent(file))
        XCTAssertEqual(saved.document.firstSheet?.root.children.first?.children.map(\.title.plain), ["經 AI 新增"])
    }

    func testFileScopeLegacyCompatibilityAndArchiveResources() throws {
        let folder = try folder()
        let outside = try self.folder()
        let external = outside.appendingPathComponent("private.mindrr")
        let root = Topic("Legacy")
        let sheet = Sheet(title: "Legacy", structure: .logicRight, theme: .light, root: root)
        let contents = try DocumentStore.makeArchive(
            document: MindMapDocument(sheets: [sheet]), resources: ["icon.png": Data([1, 2, 3])]
        )
        try contents.write(to: external)
        let local = folder.appendingPathComponent("map.mindx")
        try contents.write(to: local)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("symlink.mindrr"), withDestinationURL: external)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("folder.mindrr"), withIntermediateDirectories: false)

        let documents = try MindrrMCPDocuments(folder: folder, securityScoped: false)
        XCTAssertEqual(try documents.list(), ["map.mindx"])
        XCTAssertThrowsError(try documents.read(file: "symlink.mindrr"))
        XCTAssertThrowsError(try documents.read(file: external.path))
        XCTAssertThrowsError(try documents.read(file: "../private.mindrr"))
        let result = try documents.read(file: "map.mindx")
        let revision = try XCTUnwrap(result["revision"] as? String)
        XCTAssertThrowsError(try documents.append(file: "map.mindx", expectedRevision: revision,
                                                   sheetID: sheet.id, parentID: UUID(), title: "Invalid"))
        XCTAssertEqual(try Data(contentsOf: local), contents)
        _ = try documents.append(file: "map.mindx", expectedRevision: revision,
                                 sheetID: sheet.id, parentID: root.id, title: "Child")
        let saved = try DocumentStore.load(from: local)
        XCTAssertEqual(saved.resources["icon.png"], Data([1, 2, 3]))
        XCTAssertEqual(saved.document.firstSheet?.root.children.first?.title.plain, "Child")
        XCTAssertEqual(try Data(contentsOf: external), contents)
    }

    func testAccessIsCheckedOnEachCallAndOlderClientsGetTextContent() throws {
        let folder = try folder()
        var authorized = false
        var server = MindrrMCPServer(version: "test") {
            guard authorized else { throw MCPDocumentError("Access disabled") }
            return try MindrrMCPDocuments(folder: folder, securityScoped: false)
        }
        func send(_ json: String) -> [String: Any]? {
            server.receive(Data(json.utf8))
        }
        let initReply = send(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05"}}"#)
        XCTAssertEqual((initReply?["result"] as? [String: Any])?["protocolVersion"] as? String, "2024-11-05")
        XCTAssertNil(send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))
        let call = #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_mind_maps"}}"#
        XCTAssertEqual((send(call)?["result"] as? [String: Any])?["isError"] as? Bool, true)
        authorized = true
        let reply = try XCTUnwrap(send(call)?["result"] as? [String: Any])
        XCTAssertEqual((reply["content"] as? [[String: String]])?.first?["text"], #"{"files":[]}"#)
        XCTAssertNil(reply["structuredContent"])
        authorized = false
        XCTAssertEqual((send(call)?["result"] as? [String: Any])?["isError"] as? Bool, true)
    }
}
