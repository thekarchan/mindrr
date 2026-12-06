import Foundation

enum MindNodeNextFormat {
    private struct Metadata: Decodable {
        let fileFormatVersion: Int
        let minFileFormatVersionForReading: Int
    }

    private struct OrderComponent: Comparable {
        let position: UInt64
        let peer: Data

        static func < (lhs: Self, rhs: Self) -> Bool {
            if lhs.position != rhs.position { return lhs.position < rhs.position }
            return lhs.peer.lexicographicallyPrecedes(rhs.peer)
        }
    }

    private struct Branch {
        let children: [Data]
        let order: [OrderComponent]

        init(_ record: Message) throws {
            children = record.bytes[3] ?? []
            if let orderData = record.first(4) {
                let position = try Message(orderData)
                order = try (position.bytes[1] ?? []).map {
                    let component = try Message($0)
                    return OrderComponent(position: component.integers[2] ?? 0, peer: component.first(1) ?? Data())
                }
            } else {
                order = []
            }
        }
    }

    static func read(_ data: Data, metadata: Data, fallbackTitle: String) throws -> MindMapDocument {
        let version = try JSONDecoder().decode(Metadata.self, from: metadata)
        guard version.fileFormatVersion == 1, version.minFileFormatVersionForReading <= 1 else {
            throw ForeignMindMapFormat.ImportError.unsupportedMindNodeVersion
        }

        // Version 1 stores topic content separately from the document's tree and branch positions.
        let content = try Message(data).child(1).child(2).child(1)
        let tree = try content.child(3)
        let rootID = try tree.identifier()
        var branches: [Data: Branch] = [:]
        for entry in tree.bytes[2] ?? [] {
            let record = try Message(entry)
            let id = try record.identifier()
            guard branches[id] == nil else { throw ForeignMindMapFormat.ImportError.invalidMap }
            branches[id] = try Branch(record)
        }

        var topics: [Data: Topic] = [:]
        for entry in content.bytes[2] ?? [] {
            let record = try Message(entry)
            let id = try record.identifier()
            guard topics[id] == nil else { throw ForeignMindMapFormat.ImportError.invalidMap }
            let payload = try record.child(2)
            let title = try text(payload.first(11))
            let note = try text(payload.first(12))
            topics[id] = Topic(title: RichText(title), note: note.isEmpty ? nil : note, createdAt: nil)
        }

        guard let rootBranch = branches[rootID], !rootBranch.children.isEmpty else {
            throw ForeignMindMapFormat.ImportError.invalidMap
        }
        var visited: Set<Data> = [rootID]
        func build(_ id: Data, depth: Int) throws -> Topic {
            guard depth < ForeignMindMapFormat.maximumDepth, visited.insert(id).inserted,
                  var topic = topics[id], let branch = branches[id] else {
                throw ForeignMindMapFormat.ImportError.invalidMap
            }
            topic.children = try ordered(branch.children, in: branches).map { try build($0, depth: depth + 1) }
            return topic
        }
        let sheets = try ordered(rootBranch.children, in: branches).map { id in
            let topic = try build(id, depth: 0)
            let title = topic.title.plain
            return Sheet(title: title.isEmpty ? fallbackTitle : title, root: topic)
        }
        return MindMapDocument(sheets: sheets)
    }

    private static func ordered(_ ids: [Data], in branches: [Data: Branch]) -> [Data] {
        ids.sorted { left, right in
            let lhs = branches[left]?.order ?? []
            let rhs = branches[right]?.order ?? []
            return lhs.lexicographicallyPrecedes(rhs)
        }
    }

    private static func text(_ data: Data?) throws -> String {
        guard let data else { return "" }
        let text = try Message(data)
        // Visible runs can be split by deleted ranges. Only live string payloads contribute text.
        var result = ""
        for region in text.bytes[1] ?? [] {
            let run = try Message(region)
            for entry in run.bytes[4] ?? [] {
                guard let piece = try Message(entry).first(1) else { continue }
                guard let string = String(data: piece, encoding: .utf8) else {
                    throw ForeignMindMapFormat.ImportError.invalidMap
                }
                result += string
            }
        }
        return result
    }

    private struct Message {
        var bytes: [Int: [Data]] = [:]
        var integers: [Int: UInt64] = [:]

        init(_ data: Data) throws {
            var cursor = data.startIndex
            func readVarint() throws -> UInt64 {
                var value: UInt64 = 0
                for shift in stride(from: 0, through: 63, by: 7) {
                    guard cursor < data.endIndex else { break }
                    let byte = data[cursor]
                    cursor += 1
                    guard shift < 63 || byte <= 1 else { break }
                    value |= UInt64(byte & 0x7f) << shift
                    if byte < 0x80 { return value }
                }
                throw ForeignMindMapFormat.ImportError.invalidMap
            }

            while cursor < data.endIndex {
                let tag = try readVarint()
                guard tag >= 8, tag <= UInt64(UInt32.max) else {
                    throw ForeignMindMapFormat.ImportError.invalidMap
                }
                let field = Int(tag >> 3)
                let length: UInt64
                switch tag & 7 {
                case 0:
                    integers[field] = try readVarint()
                    continue
                case 1:
                    length = 8
                case 2:
                    length = try readVarint()
                case 5:
                    length = 4
                default:
                    throw ForeignMindMapFormat.ImportError.invalidMap
                }
                guard length <= UInt64(data.endIndex - cursor) else {
                    throw ForeignMindMapFormat.ImportError.invalidMap
                }
                let end = cursor + Int(length)
                if tag & 7 == 2 {
                    bytes[field, default: []].append(data[cursor..<end])
                }
                cursor = end
            }
        }

        func first(_ field: Int) -> Data? { bytes[field]?.first }

        func child(_ field: Int) throws -> Message {
            guard let data = first(field) else { throw ForeignMindMapFormat.ImportError.invalidMap }
            return try Message(data)
        }

        func identifier() throws -> Data {
            guard let id = first(1), id.count == 16 else { throw ForeignMindMapFormat.ImportError.invalidMap }
            return id
        }
    }
}
