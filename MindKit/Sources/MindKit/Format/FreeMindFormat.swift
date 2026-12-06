import Foundation

enum FreeMindFormat {
    static func read(_ data: Data) throws -> MindMapDocument {
        let map = try MindMapImportXML.root(in: data, named: "map")
        guard let node = map.importChild("node") else { throw ForeignMindMapFormat.ImportError.invalidMap }
        var topicIDs: [String: UUID] = [:]
        var arrows: [(from: UUID, to: String, label: String?)] = []
        let root = try topic(from: node, depth: 0, topicIDs: &topicIDs, arrows: &arrows)
        let relationships = arrows.compactMap { arrow -> Relationship? in
            guard let target = topicIDs[arrow.to], arrow.from != target else { return nil }
            return Relationship(from: arrow.from, to: target, label: arrow.label.map { RichText($0) })
        }
        let title = root.title.plain
        let balanced = node.importChildren("node").contains { ($0.importAttribute("POSITION") ?? $0.importAttribute("SIDE")) == "left" }
        let sheet = Sheet(title: title, structure: balanced ? .logicBalanced : .logicRight, root: root, relationships: relationships)
        return MindMapDocument(sheets: [sheet])
    }

    private static func topic(
        from node: XMLElement,
        depth: Int,
        topicIDs: inout [String: UUID],
        arrows: inout [(from: UUID, to: String, label: String?)]
    ) throws -> Topic {
        guard depth < ForeignMindMapFormat.maximumDepth else { throw ForeignMindMapFormat.ImportError.invalidMap }
        let id = UUID()
        if let sourceID = node.importAttribute("ID"), topicIDs[sourceID] == nil {
            topicIDs[sourceID] = id
        }
        for arrow in node.importChildren("arrowlink") {
            if let target = arrow.importAttribute("DESTINATION") {
                arrows.append((id, target, arrow.importAttribute("MIDDLE_LABEL")))
            }
        }

        let richContent = node.importChildren("richcontent")
        func richText(_ kind: String) -> String? {
            richContent.first { $0.importAttribute("TYPE") == kind }.flatMap(MindMapImportXML.text)
        }
        let title = node.importAttribute("TEXT") ?? richText("NODE") ?? ""
        let note = [richText("NOTE"), richText("DETAILS")].compactMap { $0 }.joined(separator: "\n\n")
        let priority = node.importChildren("icon").lazy
            .compactMap { $0.importAttribute("BUILTIN") }
            .compactMap { $0.hasPrefix("full-") ? Int($0.dropFirst(5)) : nil }
            .first { (1...9).contains($0) }
        let children = try node.importChildren("node").map {
            try topic(from: $0, depth: depth + 1, topicIDs: &topicIDs, arrows: &arrows)
        }
        return Topic(
            id: id, title: RichText(title), collapsed: node.importAttribute("FOLDED") == "true",
            children: children, markers: priority.map { [.priority($0)] } ?? [],
            note: note.isEmpty ? nil : note, link: ForeignMindMapFormat.webLink(node.importAttribute("LINK")),
            createdAt: nil
        )
    }
}
