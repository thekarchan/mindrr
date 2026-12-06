import Foundation

/// Tracks import provenance in the shared library without adding it to saved maps.
public struct MarkerIconLibrary: Codable, Sendable {
    /// Each imported pack has its own identity, even when display names match.
    public struct Pack: Codable, Hashable, Sendable {
        public let id: UUID
        public let name: String
    }

    /// Keeps the archive's icon fields readable by earlier versions of the library.
    public struct Entry: Codable, Sendable {
        public var icon: ImportedMarkerIcon
        public let pack: Pack?
        public let addedAt: Date?

        private enum CodingKeys: String, CodingKey {
            case pack
            case addedAt
        }

        fileprivate init(icon: ImportedMarkerIcon, pack: Pack?, addedAt: Date?) {
            self.icon = icon
            self.pack = pack
            self.addedAt = addedAt
        }

        public init(from decoder: Decoder) throws {
            icon = try ImportedMarkerIcon(from: decoder)
            let container = try decoder.container(keyedBy: CodingKeys.self)
            pack = try container.decodeIfPresent(Pack.self, forKey: .pack)
            addedAt = try container.decodeIfPresent(Date.self, forKey: .addedAt)
        }

        public func encode(to encoder: Encoder) throws {
            try icon.encode(to: encoder)
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(pack, forKey: .pack)
            try container.encodeIfPresent(addedAt, forKey: .addedAt)
        }
    }

    public enum MoveTarget: Sendable {
        case before(UUID)
        case after(UUID)
    }

    public private(set) var entries: [Entry]

    /// An empty folder accepts imports before it has a library file.
    public init() { entries = [] }

    public init(from decoder: Decoder) throws {
        let decoded = try decoder.singleValueContainer().decode([Entry].self)
        if !decoded.isEmpty, decoded.allSatisfy({ $0.addedAt == nil }) {
            entries = Self.migratingLegacyEntries(decoded)
        } else {
            entries = decoded
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(entries)
    }

    /// Deduplicates identical reimports while placing newly added icons at the top by default.
    @discardableResult
    public mutating func add(_ icons: [ImportedMarkerIcon], packName: String? = nil, addedAt: Date = Date()) -> Int {
        let pack: Pack?
        var existing: Set<Data>
        if let packName {
            let signature = Set(icons.map(\.pngData))
            let candidates = entries.filter { $0.pack?.name == packName }
            let packs = Dictionary(grouping: candidates) { $0.pack?.id }
            guard !packs.values.contains(where: { Set($0.map(\.icon.pngData)) == signature }) else { return 0 }
            pack = Pack(id: UUID(), name: packName)
            existing = []
        } else {
            pack = nil
            existing = Set(entries.lazy.filter { $0.pack == nil }.map(\.icon.pngData))
        }

        let additions = icons.filter { existing.insert($0.pngData).inserted }
        guard !additions.isEmpty else { return 0 }
        entries.insert(contentsOf: additions.map { Entry(icon: $0, pack: pack, addedAt: addedAt) }, at: 0)
        return additions.count
    }

    /// Reorders selected entries relative to an anchor entry while preserving their relative order.
    @discardableResult
    public mutating func moveIcons(_ ids: [UUID], to target: MoveTarget) -> Bool {
        let idSet = Set(ids)
        let moving = entries.filter { idSet.contains($0.icon.id) }
        guard !moving.isEmpty else { return false }
        var remaining = entries.filter { !idSet.contains($0.icon.id) }
        let insertionIndex: Int
        switch target {
        case .before(let anchorID):
            guard let index = remaining.firstIndex(where: { $0.icon.id == anchorID }) else { return false }
            insertionIndex = index
        case .after(let anchorID):
            guard let index = remaining.firstIndex(where: { $0.icon.id == anchorID }) else { return false }
            insertionIndex = index + 1
        }
        remaining.insert(contentsOf: moving, at: insertionIndex)
        guard remaining.map(\.icon.id) != entries.map(\.icon.id) else { return false }
        entries = remaining
        return true
    }

    /// Converts legacy oldest-first archives to newest-first while keeping icons within a pack together.
    private static func migratingLegacyEntries(_ legacy: [Entry]) -> [Entry] {
        var groups: [[Entry]] = []
        for entry in legacy {
            if let packID = entry.pack?.id, groups.last?.first?.pack?.id == packID {
                groups[groups.count - 1].append(entry)
            } else {
                groups.append([entry])
            }
        }
        let total = groups.count
        return groups.reversed().enumerated().flatMap { offset, group in
            let timestamp = Date(timeIntervalSince1970: TimeInterval(total - 1 - offset))
            return group.map { Entry(icon: $0.icon, pack: $0.pack, addedAt: timestamp) }
        }
    }

    /// Updates the current entry without touching the separate copy embedded in maps.
    public mutating func setTint(_ hex: String?, for id: UUID) {
        guard let index = entries.firstIndex(where: { $0.icon.id == id }) else { return }
        entries[index].icon.tintHex = hex
    }

    /// Renames only the library entry, preserving its identity and pack.
    public mutating func renameIcon(id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = entries.firstIndex(where: { $0.icon.id == id }) else { return }
        entries[index].icon.name = name
    }

    /// Removes an individual library entry even when it belongs to a pack.
    public mutating func removeIcon(id: UUID) { entries.removeAll { $0.icon.id == id } }

    /// Removes entries from exactly one pack, leaving matching artwork in other groups.
    public mutating func removePack(id: UUID) { entries.removeAll { $0.pack?.id == id } }
}
