import CoreFoundation
import Foundation

/// MCP over standard I/O. The client owns the process and closes stdin to stop it.
struct MindrrMCPServer {
    private static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    private let version: String
    private let openDocuments: () throws -> MindrrMCPDocuments
    private var protocolVersion: String?
    private var ready = false

    init(version: String, openDocuments: @escaping () throws -> MindrrMCPDocuments) {
        self.version = version
        self.openDocuments = openDocuments
    }

    mutating func run() {
        let output = FileHandle.standardOutput
        while let line = readLine() {
            let data = line.utf8.count <= 1_048_576 ? Data(line.utf8) : Data()
            guard let reply = receive(data) else { continue }
            do {
                var encoded = try JSONSerialization.data(withJSONObject: reply, options: [.sortedKeys])
                encoded.append(0x0A)
                try output.write(contentsOf: encoded)
            } catch {
                return
            }
        }
    }

    mutating func receive(_ data: Data) -> [String: Any]? {
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        } catch {
            return Self.error(NSNull(), code: -32700, message: "Parse error")
        }
        guard let request = parsed as? [String: Any],
              request["jsonrpc"] as? String == "2.0", let method = request["method"] as? String else {
            return Self.error(NSNull(), code: -32600, message: "Invalid request")
        }

        guard let id = request["id"] else {
            if method == "notifications/initialized", protocolVersion != nil { ready = true }
            return nil
        }
        guard Self.isRequestID(id) else {
            return Self.error(NSNull(), code: -32600, message: "Invalid request ID")
        }
        let params = request["params"] as? [String: Any]
        guard request["params"] == nil || params != nil else {
            return Self.error(id, code: -32602, message: "Expected a params object")
        }
        let result: [String: Any]
        switch method {
        case "initialize":
            guard protocolVersion == nil else {
                return Self.error(id, code: -32600, message: "Session already initialized")
            }
            guard let offered = params?["protocolVersion"] as? String,
                  let latest = Self.versions.first else {
                return Self.error(id, code: -32602, message: "Expected a protocol version")
            }
            let negotiated = Self.versions.contains(offered) ? offered : latest
            protocolVersion = negotiated
            result = [
                "protocolVersion": negotiated,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "Mindrr", "version": version],
                "instructions": "Work with saved Mindrr files in the folder chosen in Mindrr Settings. Read a map before editing it."
            ]
        case "ping":
            result = [:]
        case "tools/list", "tools/call":
            guard ready else { return Self.error(id, code: -32000, message: "Session is not initialized") }
            if method == "tools/list" {
                result = ["tools": Tool.allCases.map(\.definition)]
            } else {
                guard let name = params?["name"] as? String, let tool = Tool(rawValue: name) else {
                    return Self.error(id, code: -32602, message: "Expected a known tool name")
                }
                let arguments = params?["arguments"] as? [String: Any]
                guard params?["arguments"] == nil || arguments != nil else {
                    return Self.error(id, code: -32602, message: "Expected an arguments object")
                }
                do {
                    let value = try tool.call(arguments ?? [:], documents: openDocuments())
                    let encoded = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
                    let text = String(decoding: encoded, as: UTF8.self)
                    var output: [String: Any] = ["content": [["type": "text", "text": text]]]
                    if protocolVersion == "2025-11-25" || protocolVersion == "2025-06-18" {
                        output["structuredContent"] = value
                    }
                    result = output
                } catch {
                    result = ["isError": true, "content": [["type": "text", "text": error.localizedDescription]]]
                }
            }
        default:
            return Self.error(id, code: -32601, message: "Method not found")
        }
        return ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private static func isRequestID(_ value: Any) -> Bool {
        if value is String { return true }
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) != CFBooleanGetTypeID()
    }

    private static func error(_ id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }
}

private enum Tool: String, CaseIterable {
    case list = "list_mind_maps"
    case read = "read_mind_map"
    case create = "create_mind_map"
    case append = "append_mind_map_topic"

    private var required: [String] {
        switch self {
        case .list: []
        case .read: ["file"]
        case .create: ["file", "title"]
        case .append: ["file", "revision", "sheetID", "parentID", "title"]
        }
    }

    var definition: [String: Any] {
        let description: String
        let properties: [String: String]
        let fileDescription = "Filename as returned by list_mind_maps, including .mindrr or .mindx."
        switch self {
        case .list:
            description = "List saved native mind maps directly inside the authorized folder."
            properties = [:]
        case .read:
            description = "Read the saved map's sheets and ordered topics, including their IDs, parents, notes, links and file revision."
            properties = ["file": fileDescription]
        case .create:
            description = "Create a new Mindrr file. An existing file with the same name is preserved."
            properties = [
                "file": "A new filename with the .mindrr extension.",
                "title": "Sheet title and default root topic title.",
                "outline": "Optional Markdown headings or an indented bullet list, starting with one root topic."
            ]
        case .append:
            description = "Append a child topic to a saved map using the IDs and revision returned by read_mind_map."
            properties = [
                "file": fileDescription, "revision": "Revision from read_mind_map.",
                "sheetID": "ID of the parent topic's sheet.", "parentID": "ID of the parent topic.",
                "title": "Text of the new topic."
            ]
        }
        return [
            "name": rawValue,
            "description": description,
            "inputSchema": [
                "type": "object",
                "properties": properties.mapValues { ["type": "string", "description": $0] },
                "required": required,
                "additionalProperties": false
            ],
            "annotations": ["readOnlyHint": self == .list || self == .read, "destructiveHint": false, "openWorldHint": false]
        ]
    }

    func call(_ arguments: [String: Any], documents: MindrrMCPDocuments) throws -> [String: Any] {
        let allowed = Set(required + (self == .create ? ["outline"] : []))
        guard Set(arguments.keys).isSubset(of: allowed) else {
            throw MCPDocumentError("The tool received an unexpected argument.")
        }
        func string(_ key: String) throws -> String {
            guard let value = arguments[key] as? String,
                  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw MCPDocumentError("Provide a non-empty string for \(key).")
            }
            return value
        }
        func uuid(_ key: String) throws -> UUID {
            guard let id = UUID(uuidString: try string(key)) else {
                throw MCPDocumentError("Provide a valid UUID for \(key).")
            }
            return id
        }
        switch self {
        case .list:
            return ["files": try documents.list()]
        case .read:
            return try documents.read(file: string("file"))
        case .create:
            let outline = try arguments["outline"].map { _ in try string("outline") }
            return try documents.create(file: string("file"), title: string("title"), outline: outline)
        case .append:
            return try documents.append(
                file: string("file"), expectedRevision: string("revision"),
                sheetID: uuid("sheetID"), parentID: uuid("parentID"), title: string("title")
            )
        }
    }
}
