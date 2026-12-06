import Foundation

/// Accepts local vector shapes while excluding scripts, references and executable SVG features.
public enum StaticMarkerSVG {
    /// Rebuilds the document from an allowlisted subset before passing it to a system renderer.
    public static func normalizedData(_ data: Data) -> Data? {
        guard data.count <= 256 * 1024, let text = String(data: data, encoding: .utf8),
              !text.localizedCaseInsensitiveContains("<!DOCTYPE"),
              !text.localizedCaseInsensitiveContains("<!ENTITY") else { return nil }
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        let receiver = ShapeReceiver()
        parser.delegate = receiver
        guard parser.parse(), receiver.valid, receiver.depth == 0, !receiver.output.isEmpty else { return nil }
        return Data(receiver.output.utf8)
    }
}

private final class ShapeReceiver: NSObject, XMLParserDelegate {
    private static let shapes: Set<String> = [
        "g", "path", "rect", "circle", "ellipse", "line", "polyline", "polygon",
        "defs", "linearGradient", "radialGradient", "stop"
    ]
    private static let geometry: Set<String> = [
        "d", "transform", "points", "width", "height", "x", "y", "x1", "y1", "x2", "y2",
        "cx", "cy", "r", "rx", "ry", "fx", "fy", "id", "offset",
        "gradientUnits", "gradientTransform", "spreadMethod"
    ]
    private static let paint: Set<String> = [
        "fill", "fill-rule", "fill-opacity", "stroke", "stroke-opacity", "stroke-width", "stroke-linecap",
        "stroke-linejoin", "stroke-miterlimit", "stroke-dasharray", "stroke-dashoffset", "opacity", "color",
        "stop-color", "stop-opacity"
    ]
    var output = ""
    var valid = true
    var depth = 0
    private var elementCount = 0
    private var metadataDepth: Int?

    func parser(_ parser: XMLParser, foundProcessingInstructionWithTarget target: String, data: String?) {
        reject(parser)
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        elementCount += 1
        guard depth < 24, elementCount <= 512 else { reject(parser); return }
        depth += 1
        if metadataDepth != nil { return }
        if depth > 1 && (name == "title" || name == "desc") {
            metadataDepth = depth
            return
        }
        if depth == 1 {
            guard name == "svg", let viewport = Self.viewport(attributes) else { reject(parser); return }
            output += "<svg xmlns=\"http://www.w3.org/2000/svg\" \(viewport)"
        } else {
            guard Self.shapes.contains(name) else { reject(parser); return }
            output += "<\(name)"
        }

        let allowed = depth == 1 ? Self.paint : Self.geometry.union(Self.paint)
        var values = attributes.filter { allowed.contains($0.key) }
        if let styles = attributes["style"] {
            for declaration in styles.split(separator: ";") {
                let parts = declaration.split(separator: ":", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let key = parts[0].trimmingCharacters(in: .whitespaces)
                guard Self.paint.contains(key) else { continue }
                values[key] = parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        for (key, value) in values.sorted(by: { $0.key < $1.key }) {
            guard !value.contains("\\"), !value.contains("<"), !value.contains(">") else { reject(parser); return }
            if value.localizedCaseInsensitiveContains("url") {
                let trimmed = value.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("url(#") && trimmed.hasSuffix(")") else { reject(parser); return }
                let id = String(trimmed.dropFirst(5).dropLast(1)).trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
                guard !id.isEmpty, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
                    reject(parser)
                    return
                }
            }
            if key == "id" {
                let id = value.trimmingCharacters(in: .whitespaces)
                guard !id.isEmpty, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
                    reject(parser)
                    return
                }
            }
            let escaped = value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
            output += " \(key)=\"\(escaped)\""
        }
        output += ">"
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if let ignored = metadataDepth {
            if depth == ignored { metadataDepth = nil }
        } else {
            output += "</\(name)>"
        }
        depth -= 1
    }

    private func reject(_ parser: XMLParser) {
        valid = false
        parser.abortParsing()
    }

    private static func viewport(_ attributes: [String: String]) -> String? {
        let values: [Double]
        if let viewBox = attributes["viewBox"] {
            let components = viewBox.split { $0.isWhitespace || $0 == "," }
            values = components.compactMap { Double($0) }
            guard components.count == 4 else { return nil }
        } else {
            func size(_ key: String) -> Double? {
                guard let value = attributes[key] else { return nil }
                return Double(value.hasSuffix("px") ? String(value.dropLast(2)) : value)
            }
            guard let width = size("width"), let height = size("height") else { return nil }
            values = [0, 0, width, height]
        }
        guard values.count == 4, values.allSatisfy({ $0.isFinite && abs($0) <= 1_000_000 }),
              values[2] > 0, values[3] > 0 else { return nil }
        let scale = 128 / max(values[2], values[3])
        let width = max(1, values[2] * scale)
        let height = max(1, values[3] * scale)
        let viewBox = values.map { String($0) }.joined(separator: " ")
        return "width=\"\(width)\" height=\"\(height)\" viewBox=\"\(viewBox)\""
    }
}
