import Foundation

enum MindMapImportXML {
    static func root(in data: Data, named name: String) throws -> XMLElement {
        guard data.count <= ForeignMindMapFormat.maximumMapBytes else {
            throw ForeignMindMapFormat.ImportError.invalidMap
        }
        let document = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        guard let root = document.rootElement(), root.localName == name else {
            throw ForeignMindMapFormat.ImportError.invalidMap
        }
        return root
    }

    static func html(_ source: String) -> (text: String, link: URL?) {
        // Parsing the markup as data keeps image, style and link references offline.
        guard source.contains("<") || source.contains("&") else { return (source, nil) }
        guard let document = try? XMLDocument(
            xmlString: "<html><body>\(source)</body></html>",
            options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]
        ), let body = document.rootElement()?.importChild("body") else { return (source, nil) }
        var text = ""
        var link: URL?
        appendText(from: body, to: &text, link: &link)
        return (text.trimmingCharacters(in: .whitespacesAndNewlines), link)
    }

    static func text(in element: XMLElement) -> String? {
        var text = ""
        var link: URL?
        appendText(from: element.importChild("html")?.importChild("body") ?? element, to: &text, link: &link)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func appendText(from node: XMLNode, to text: inout String, link: inout URL?) {
        if node.kind == .text {
            text += node.stringValue ?? ""
            return
        }
        guard let element = node as? XMLElement else { return }
        switch element.localName?.lowercased() {
        case "head", "style", "script":
            return
        case "br":
            text += "\n"
            return
        case "a":
            if link == nil { link = ForeignMindMapFormat.webLink(element.importAttribute("href")) }
        default:
            break
        }
        let isBlock = ["p", "li", "div", "tr"].contains(element.localName?.lowercased() ?? "")
        if isBlock, !text.isEmpty, !text.hasSuffix("\n") { text += "\n" }
        for child in element.children ?? [] {
            appendText(from: child, to: &text, link: &link)
        }
        if isBlock, !text.hasSuffix("\n") { text += "\n" }
    }
}

extension XMLElement {
    func importChildren(_ name: String) -> [XMLElement] {
        (children ?? []).compactMap { $0 as? XMLElement }.filter { $0.localName == name }
    }

    func importChild(_ name: String) -> XMLElement? {
        children?.lazy.compactMap { $0 as? XMLElement }.first { $0.localName == name }
    }

    func importAttribute(_ name: String) -> String? {
        attribute(forName: name)?.stringValue
    }
}
