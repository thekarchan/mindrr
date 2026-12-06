import Foundation

/// Bidirectional OPML (Outline Processor Markup Language) 2.0 exporter and importer.
///
/// OPML is the standard exchange format supported by outliners and mind mapping apps
/// (OmniOutliner, MindNode, XMind, Workflowy, Scrivener).
public enum OPMLFormat {
    // MARK: - Export

    public static func export(sheet: Sheet) -> String {
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head>
            <title>\(escapeXML(sheet.title))</title>
          </head>
          <body>

        """

        for root in sheet.centralTopics { exportOutline(root, indent: "    ", into: &xml) }

        xml += """
          </body>
        </opml>

        """
        return xml
    }

    private static func exportOutline(_ topic: Topic, indent: String, into xml: inout String) {
        let textAttr = "text=\"\(escapeAttribute(topic.title.plain))\""
        let noteAttr = topic.note.map { " _note=\"\(escapeAttribute($0))\"" } ?? ""

        if topic.children.isEmpty {
            xml += "\(indent)<outline \(textAttr)\(noteAttr) />\n"
        } else {
            xml += "\(indent)<outline \(textAttr)\(noteAttr)>\n"
            for child in topic.children {
                exportOutline(child, indent: indent + "  ", into: &xml)
            }
            xml += "\(indent)</outline>\n"
        }
    }

    private static func escapeXML(_ string: String) -> String {
        string
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func escapeAttribute(_ string: String) -> String {
        escapeXML(string)
            .replacingOccurrences(of: "\r\n", with: "&#10;")
            .replacingOccurrences(of: "\r", with: "&#10;")
            .replacingOccurrences(of: "\n", with: "&#10;")
    }

    // MARK: - Import

    public static func read(_ data: Data, fallbackTitle: String = "") throws -> MindMapDocument {
        let parsed = try parseRoot(from: data, multiRootFallback: fallbackTitle)
        let sheetTitle: String
        if let headTitle = parsed.headTitle {
            sheetTitle = headTitle
        } else if !parsed.root.title.plain.isEmpty {
            sheetTitle = parsed.root.title.plain
        } else if !fallbackTitle.isEmpty {
            sheetTitle = fallbackTitle
        } else {
            sheetTitle = "Canvas 1"
        }
        return MindMapDocument(sheets: [Sheet(title: sheetTitle, root: parsed.root)])
    }

    public static func importText(_ xmlString: String) -> Topic? {
        guard let data = xmlString.data(using: .utf8) else { return nil }
        return try? parseRoot(from: data, multiRootFallback: "Outline").root
    }

    private static func parseRoot(from data: Data, multiRootFallback: String) throws -> (root: Topic, headTitle: String?) {
        guard data.count <= ForeignMindMapFormat.maximumMapBytes else {
            throw ForeignMindMapFormat.ImportError.invalidMap
        }
        let document = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        guard let opml = document.rootElement(),
              opml.localName?.lowercased() == "opml",
              let body = childElement(of: opml, named: "body") else {
            throw ForeignMindMapFormat.ImportError.invalidMap
        }

        let outlineElements = childElements(of: body, named: "outline")
        guard !outlineElements.isEmpty else {
            throw ForeignMindMapFormat.ImportError.invalidMap
        }

        let rawHeadTitle = childElement(of: opml, named: "head")
            .flatMap { childElement(of: $0, named: "title") }?
            .stringValue?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let headTitle = (rawHeadTitle?.isEmpty == false) ? rawHeadTitle : nil

        let maxDepth = outlineElements.count > 1
            ? ForeignMindMapFormat.maximumDepth - 1
            : ForeignMindMapFormat.maximumDepth
        let outlines = try outlineElements.map { try topic(from: $0, depth: 0, maxDepth: maxDepth) }

        if outlines.count == 1, let single = outlines.first {
            return (single, headTitle)
        }
        let rootTitle = headTitle ?? (multiRootFallback.isEmpty ? "Outline" : multiRootFallback)
        let wrapped = Topic(title: RichText(rootTitle), children: outlines, createdAt: nil)
        return (wrapped, headTitle)
    }

    private static func topic(from element: XMLElement, depth: Int, maxDepth: Int) throws -> Topic {
        guard depth < maxDepth else {
            throw ForeignMindMapFormat.ImportError.invalidMap
        }
        let titleText = attributeValue(of: element, names: ["text", "title"]) ?? ""
        let rawNote = attributeValue(of: element, names: ["_note", "note"])
        let note = (rawNote?.isEmpty == false) ? rawNote : nil
        let link = ForeignMindMapFormat.webLink(attributeValue(of: element, names: ["url", "htmlurl"]))
        let children = try childElements(of: element, named: "outline").map {
            try topic(from: $0, depth: depth + 1, maxDepth: maxDepth)
        }
        return Topic(
            title: RichText(titleText),
            children: children,
            note: note,
            link: link,
            createdAt: nil
        )
    }

    private static func childElements(of parent: XMLElement, named lowercaseName: String) -> [XMLElement] {
        (parent.children ?? []).compactMap { $0 as? XMLElement }.filter {
            $0.localName?.lowercased() == lowercaseName
        }
    }

    private static func childElement(of parent: XMLElement, named lowercaseName: String) -> XMLElement? {
        parent.children?.lazy.compactMap { $0 as? XMLElement }.first {
            $0.localName?.lowercased() == lowercaseName
        }
    }

    private static func attributeValue(of element: XMLElement, names lowercaseNames: [String]) -> String? {
        guard let attributes = element.attributes else { return nil }
        for target in lowercaseNames {
            if let match = attributes.first(where: { ($0.localName ?? $0.name)?.lowercased() == target }),
               let value = match.stringValue {
                return value
            }
        }
        return nil
    }
}
