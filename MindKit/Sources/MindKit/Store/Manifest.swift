import Foundation

/// Container metadata embedded in the `.mindx` archive as `manifest.json`.
///
/// This separates format evolution and application identity from the internal
/// document schema, allowing Quick Look and third-party inspectors to quickly
/// determine compatibility without parsing the full graph.
public struct Manifest: Codable, Hashable, Sendable {
    public var formatVersion: Int
    public var app: String
    public var createdAt: Date

    public init(
        formatVersion: Int = MindMapDocument.currentFormatVersion,
        app: String = "Mindrr",
        createdAt: Date = Date()
    ) {
        self.formatVersion = formatVersion
        self.app = app
        self.createdAt = createdAt
    }

    /// Keep archive compatibility checks aligned with the document schema.
    public static let currentFormatVersion = MindMapDocument.currentFormatVersion

    public func encodedJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    public static func decodeJSON(_ data: Data) throws -> Manifest {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Manifest.self, from: data)
    }
}
