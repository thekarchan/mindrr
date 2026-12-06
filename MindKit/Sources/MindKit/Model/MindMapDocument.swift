import Foundation

/// The root of a `.mindx` document.
///
/// A document is a plain value graph plus an out-of-line resource directory inside
/// the archive. There is no database and no server: this struct *is* the source of truth.
public struct MindMapDocument: Codable, Hashable, Sendable {
    public var formatVersion: Int
    public var sheets: [Sheet]

    public init(formatVersion: Int = MindMapDocument.currentFormatVersion, sheets: [Sheet]) {
        self.formatVersion = formatVersion
        self.sheets = sheets
    }

    public var firstSheet: Sheet? { sheets.first }
}

public enum DocumentCodingError: Error, CustomStringConvertible {
    case unsupportedVersion(Int)

    public var description: String {
        switch self {
        case .unsupportedVersion(let version):
            return "Unsupported document format version: \(version)"
        }
    }
}

public extension MindMapDocument {
    /// Deterministic JSON: sorted keys + pretty printing keeps git diffs readable and
    /// makes golden tests stable.
    func encodedJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    static func decodeJSON(_ data: Data) throws -> MindMapDocument {
        var document = try JSONDecoder().decode(MindMapDocument.self, from: data)
        guard (1...MindMapDocument.currentFormatVersion).contains(document.formatVersion) else {
            throw DocumentCodingError.unsupportedVersion(document.formatVersion)
        }
        // Older files may omit imported icons, typography defaults, or topic alignment.
        document.formatVersion = MindMapDocument.currentFormatVersion
        return document
    }

    /// Readers can reject files containing styles or markers from a newer schema.
    static let currentFormatVersion = 7
}
