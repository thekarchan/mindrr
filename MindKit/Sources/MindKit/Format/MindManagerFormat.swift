import Foundation

enum MindManagerFormat {
    static func read(_ data: Data) throws -> MindMapDocument {
        let map = try MindMapImportXML.root(in: data, named: "Map")
        guard let main = map.importChild("OneTopic")?.importChild("Topic") else {
            throw ForeignMindMapFormat.ImportError.invalidMap
        }
        var root = try topic(from: main, depth: 0)
        // Mindrr has one root per sheet, so independent topics stay editable as top-level branches.
        let floating = try (map.importChild("FloatingTopics")?.importChildren("Topic") ?? []).map {
            try topic(from: $0, depth: 1)
        }
        root.children.append(contentsOf: floating)
        return MindMapDocument(sheets: [Sheet(title: root.title.plain, root: root)])
    }

    private static func topic(from node: XMLElement, depth: Int) throws -> Topic {
        guard depth < ForeignMindMapFormat.maximumDepth else { throw ForeignMindMapFormat.ImportError.invalidMap }
        let titleNode = node.importChild("Text")
        let title = titleNode?.importAttribute("PlainText") ?? titleNode.flatMap(MindMapImportXML.text) ?? ""
        let note = node.importChild("NotesGroup")?.importChild("NotesXhtmlData").flatMap(MindMapImportXML.text)
        let links = node.importChildren("Hyperlink") + (node.importChild("Hyperlinks")?.importChildren("Hyperlink") ?? [])
        let link = links.lazy.compactMap { ForeignMindMapFormat.webLink($0.importAttribute("Url")) }.first
        let task = node.importChild("Task")
        var markers: [Marker] = []
        if let priority = task?.importAttribute("TaskPriority").flatMap(Int.init), (1...9).contains(priority) {
            markers.append(.priority(priority))
        }
        if let percentage = task?.importAttribute("TaskPercentage").flatMap(Int.init), (0...100).contains(percentage) {
            markers.append(.progress(Int((Double(percentage) * 8 / 100).rounded())))
        }
        let children = try (node.importChild("SubTopics")?.importChildren("Topic") ?? []).map {
            try topic(from: $0, depth: depth + 1)
        }
        return Topic(title: RichText(title), children: children, markers: markers, note: note, link: link, createdAt: nil)
    }
}
