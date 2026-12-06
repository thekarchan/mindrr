import Foundation

enum MindNodeClassicFormat {
    private struct Document: Decodable {
        let canvas: Canvas
    }

    private struct Canvas: Decodable {
        let mindMaps: [Map]
    }

    private struct Map: Decodable {
        let mainNode: Node
    }

    private struct Node: Decodable {
        let title: Text?
        let note: Text?
        let hasFoldedSubnodes: Bool?
        let task: Task?
        let subnodes: [Node]?
    }

    private struct Text: Decodable {
        let text: String?
    }

    private struct Task: Decodable {
        let state: Int?
    }

    static func read(_ data: Data) throws -> MindMapDocument {
        guard data.count <= ForeignMindMapFormat.maximumMapBytes else {
            throw ForeignMindMapFormat.ImportError.invalidMap
        }
        let document = try PropertyListDecoder().decode(Document.self, from: data)
        guard !document.canvas.mindMaps.isEmpty else { throw ForeignMindMapFormat.ImportError.invalidMap }
        let sheets = try document.canvas.mindMaps.map { map in
            let root = try topic(from: map.mainNode, depth: 0)
            return Sheet(title: root.title.plain, root: root)
        }
        return MindMapDocument(sheets: sheets)
    }

    private static func topic(from node: Node, depth: Int) throws -> Topic {
        guard depth < ForeignMindMapFormat.maximumDepth else { throw ForeignMindMapFormat.ImportError.invalidMap }
        let title = MindMapImportXML.html(node.title?.text ?? "")
        let note = node.note?.text.map { MindMapImportXML.html($0).text }
        let children = try (node.subnodes ?? []).map { try topic(from: $0, depth: depth + 1) }
        let markers: [Marker]
        switch node.task?.state {
        case 1: markers = [.progress(0)]
        case 2: markers = [.progress(8)]
        default: markers = []
        }
        return Topic(
            title: RichText(title.text), collapsed: node.hasFoldedSubnodes ?? false, children: children,
            markers: markers, note: note?.isEmpty == false ? note : nil, link: title.link, createdAt: nil
        )
    }
}
