import CoreGraphics
import Foundation

/// How a sheet is laid out.
///
/// Keeping the structure separate from the topic tree lets switching layouts preserve content.
public enum Structure: String, Codable, Hashable, Sendable, CaseIterable {
    case logicRight
    case logicBalanced
    case orgChart
    case fishbone
}

/// Style of connectors between topic nodes.
public enum BranchStyle: String, Codable, Hashable, Sendable, CaseIterable {
    case curve
    case straight
    case rightAngle
}

/// A visual theme. Colors are stored as `#RRGGBB` / `#RRGGBBAA` strings so the
/// document stays human-diffable and platform independent.
public struct Theme: Codable, Hashable, Sendable {
    public var name: String
    public var backgroundHex: String
    public var textHex: String
    public var branchHexes: [String]
    public var nodeFillHex: String?
    public var nodeBorderHex: String?
    public var lineWidth: Double
    public var cornerRadius: Double
    public var fontSize: Double
    public var fontName: String?
    /// Document typography can follow the legacy theme ladder or set independent size defaults.
    public var topicFontSizes: TopicFontSizes?
    public var branchStyle: BranchStyle
    public var multiColorBranches: Bool
    public var singleBranchHex: String?
    public var hasNodeBorder: Bool
    public var selectionHex: String?

    public init(
        name: String = "Default",
        backgroundHex: String = "#FFFFFF",
        textHex: String = "#1F2328",
        branchHexes: [String] = ["#4C8DFF", "#F2994A", "#27AE60", "#9B51E0", "#EB5757", "#2D9CDB"],
        nodeFillHex: String? = nil,
        nodeBorderHex: String? = nil,
        lineWidth: Double = 2,
        cornerRadius: Double = 8,
        fontSize: Double = 16,
        fontName: String? = nil,
        branchStyle: BranchStyle = .curve,
        multiColorBranches: Bool = true,
        singleBranchHex: String? = nil,
        hasNodeBorder: Bool? = nil,
        selectionHex: String? = nil,
        topicFontSizes: TopicFontSizes? = nil
    ) {
        self.name = name
        self.backgroundHex = backgroundHex
        self.textHex = textHex
        self.branchHexes = branchHexes
        self.nodeFillHex = nodeFillHex
        self.nodeBorderHex = nodeBorderHex
        self.lineWidth = lineWidth
        self.cornerRadius = cornerRadius
        self.fontSize = fontSize
        self.fontName = fontName
        self.topicFontSizes = topicFontSizes
        self.branchStyle = branchStyle
        self.multiColorBranches = multiColorBranches
        self.singleBranchHex = singleBranchHex
        self.hasNodeBorder = hasNodeBorder ?? (nodeBorderHex != nil)
        self.selectionHex = selectionHex
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        backgroundHex = try container.decode(String.self, forKey: .backgroundHex)
        textHex = try container.decode(String.self, forKey: .textHex)
        branchHexes = try container.decode([String].self, forKey: .branchHexes)
        nodeFillHex = try container.decodeIfPresent(String.self, forKey: .nodeFillHex)
        nodeBorderHex = try container.decodeIfPresent(String.self, forKey: .nodeBorderHex)
        lineWidth = try container.decode(Double.self, forKey: .lineWidth)
        cornerRadius = try container.decode(Double.self, forKey: .cornerRadius)
        fontSize = try container.decode(Double.self, forKey: .fontSize)
        fontName = try container.decodeIfPresent(String.self, forKey: .fontName)
        topicFontSizes = try container.decodeIfPresent(TopicFontSizes.self, forKey: .topicFontSizes)
        branchStyle = try container.decodeIfPresent(BranchStyle.self, forKey: .branchStyle) ?? .curve
        multiColorBranches = try container.decodeIfPresent(Bool.self, forKey: .multiColorBranches) ?? true
        singleBranchHex = try container.decodeIfPresent(String.self, forKey: .singleBranchHex)
        hasNodeBorder = try container.decodeIfPresent(Bool.self, forKey: .hasNodeBorder) ?? (nodeBorderHex != nil)
        selectionHex = try container.decodeIfPresent(String.self, forKey: .selectionHex)
    }

    public static let light = Theme()

    public static let dark = Theme(
        name: "Dark",
        backgroundHex: "#1C1C1E",
        textHex: "#F2F2F7",
        branchHexes: ["#5E9BFF", "#FFA45B", "#5FD08A", "#C08AF0", "#FF7A7A", "#5CC8F0"],
        nodeFillHex: "#2C2C2E",
        nodeBorderHex: "#3A3A3C",
        lineWidth: 2,
        cornerRadius: 8,
        fontSize: 16
    )

    public static let nord = Theme(
        name: "Nord",
        backgroundHex: "#2E3440",
        textHex: "#ECEFF4",
        branchHexes: ["#88C0D0", "#81A1C1", "#5E81AC", "#A3BE8C", "#EBCB8B", "#D08770"],
        nodeFillHex: "#3B4252",
        nodeBorderHex: "#4C566A",
        lineWidth: 2,
        cornerRadius: 6,
        fontSize: 16
    )

    public static let solarizedLight = Theme(
        name: "Solarized Light",
        backgroundHex: "#FDF6E3",
        textHex: "#657B83",
        branchHexes: ["#268BD2", "#2AA198", "#859900", "#B58900", "#CB4B16", "#DC322F"],
        nodeFillHex: "#EEE8D5",
        nodeBorderHex: "#93A1A1",
        lineWidth: 2,
        cornerRadius: 6,
        fontSize: 16
    )

    public static let monokai = Theme(
        name: "Monokai",
        backgroundHex: "#272822",
        textHex: "#F8F8F2",
        branchHexes: ["#F92672", "#A6E22E", "#66D9EF", "#FD971F", "#AE81FF", "#E6DB74"],
        nodeFillHex: "#3E3D32",
        nodeBorderHex: "#75715E",
        lineWidth: 2,
        cornerRadius: 6,
        fontSize: 16
    )

    public static let forest = Theme(
        name: "Forest",
        backgroundHex: "#F4F7F4",
        textHex: "#2D3E2F",
        branchHexes: ["#2D6A4F", "#40916C", "#52B788", "#74C69D", "#95D5B2", "#52B788"],
        nodeFillHex: "#E8EFE9",
        nodeBorderHex: "#74C69D",
        lineWidth: 2,
        cornerRadius: 8,
        fontSize: 16
    )

    public static let oceanic = Theme(
        name: "Oceanic",
        backgroundHex: "#0F172A",
        textHex: "#F1F5F9",
        branchHexes: ["#38BDF8", "#0EA5E9", "#0284C7", "#38BDF8", "#7DD3FC", "#BAE6FD"],
        nodeFillHex: "#1E293B",
        nodeBorderHex: "#334155",
        lineWidth: 2,
        cornerRadius: 8,
        fontSize: 16
    )

    public static let lavender = Theme(
        name: "Lavender",
        backgroundHex: "#FAF8FF",
        textHex: "#342D45",
        branchHexes: ["#8B5CF6", "#A78BFA", "#C084FC", "#E879F9", "#F472B6", "#FB7185"],
        nodeFillHex: "#EDE9FE",
        nodeBorderHex: "#DDD6FE",
        lineWidth: 2,
        cornerRadius: 8,
        fontSize: 16
    )

    /// All 8 built-in themes.
    public static let builtInThemes: [Theme] = [
        .light,
        .dark,
        .nord,
        .solarizedLight,
        .monokai,
        .forest,
        .oceanic,
        .lavender,
    ]

    public static func named(_ name: String) -> Theme? {
        builtInThemes.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    public func branchHex(at index: Int) -> String {
        guard !branchHexes.isEmpty else { return textHex }
        if !multiColorBranches {
            return singleBranchHex ?? branchHexes.first ?? textHex
        }
        return branchHexes[((index % branchHexes.count) + branchHexes.count) % branchHexes.count]
    }

    /// The primary accent / theme color used for selection highlights, focus rings, and accents.
    public var selectionColorHex: String {
        if let selectionHex {
            return selectionHex
        }
        if let singleBranchHex {
            return singleBranchHex
        }
        if name.caseInsensitiveCompare("Default") == .orderedSame || name.caseInsensitiveCompare("Dark") == .orderedSame {
            return "#0FC082"
        }
        return branchHexes.first ?? textHex
    }

    /// Whether the theme background is perceived as dark (relative luminance < 0.5).
    public var isDark: Bool {
        guard let color = HexColor.cgColor(backgroundHex),
              let components = color.components,
              components.count >= 3 else {
            return false
        }
        let luminance = 0.2126 * components[0] + 0.7152 * components[1] + 0.0722 * components[2]
        return luminance < 0.5
    }

    /// Resolves the default font size for a topic at a given tree depth.
    ///
    /// Legacy themes keep their four-point hierarchy until the document specifies independent defaults.
    public func defaultFontSize(at depth: Int) -> Double {
        resolvedTopicFontSizes.size(at: depth)
    }

    /// Resolves all three levels so the inspector can edit them independently.
    public var resolvedTopicFontSizes: TopicFontSizes {
        topicFontSizes ?? TopicFontSizes(base: fontSize)
    }

    /// Resolves the effective font size for a topic, honoring per-topic overrides.
    ///
    /// Per-topic customization takes precedence over the default tree depth sizing
    /// so users can selectively highlight specific milestone topics.
    public func effectiveFontSize(for topic: Topic, at depth: Int) -> Double {
        topic.style?.fontSize ?? defaultFontSize(at: depth)
    }
}

/// Stores independent document defaults for each topic level while keeping legacy themes readable.
public struct TopicFontSizes: Codable, Hashable, Sendable {
    public var root: Double
    public var topic: Double
    public var subtopic: Double

    /// Allows documents to choose each level without changing the other defaults.
    public init(root: Double, topic: Double, subtopic: Double) {
        self.root = root
        self.topic = topic
        self.subtopic = subtopic
    }

    init(base: Double) {
        self.init(root: base + 4, topic: base, subtopic: max(9, base - 4))
    }

    func size(at depth: Int) -> Double {
        if depth == 0 { return root }
        return depth == 1 ? topic : subtopic
    }
}

/// Line curvature style for topic relationship arrows.
public enum RelationshipLineStyle: String, Codable, Hashable, Sendable {
    case curve
    case straight
}

/// Stroke pattern for topic relationship arrows.
public enum RelationshipDashStyle: String, Codable, Hashable, Sendable {
    case dashed
    case solid
}

/// Edge side of a topic rectangle where a relationship connects.
public enum RelationshipSide: String, Codable, Hashable, Sendable {
    case top
    case bottom
    case left
    case right
}

/// A free-form labeled connection between two topics.
public struct Relationship: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var from: UUID
    public var to: UUID
    public var fromSide: RelationshipSide?
    public var toSide: RelationshipSide?
    public var label: RichText?
    public var lineStyle: RelationshipLineStyle
    public var dashStyle: RelationshipDashStyle
    public var colorHex: String?
    /// Fractions keep manually placed anchors attached when a topic is resized.
    public var fromEdgeFraction: CGFloat?
    public var toEdgeFraction: CGFloat?
    /// Each end can be shaped independently from its automatic control point.
    public var fromControlOffset: CGSize?
    public var toControlOffset: CGSize?
    /// Used by older documents as the default offset for both ends.
    public var controlOffset: CGSize?

    public init(
        id: UUID = UUID(),
        from: UUID,
        to: UUID,
        label: RichText? = nil,
        lineStyle: RelationshipLineStyle = .curve,
        dashStyle: RelationshipDashStyle = .dashed,
        colorHex: String? = nil,
        controlOffset: CGSize? = nil,
        fromSide: RelationshipSide? = nil,
        toSide: RelationshipSide? = nil,
        fromEdgeFraction: CGFloat? = nil,
        toEdgeFraction: CGFloat? = nil,
        fromControlOffset: CGSize? = nil,
        toControlOffset: CGSize? = nil
    ) {
        self.id = id
        self.from = from
        self.to = to
        self.label = label
        self.lineStyle = lineStyle
        self.dashStyle = dashStyle
        self.colorHex = colorHex
        self.controlOffset = controlOffset
        self.fromSide = fromSide
        self.toSide = toSide
        self.fromEdgeFraction = fromEdgeFraction
        self.toEdgeFraction = toEdgeFraction
        self.fromControlOffset = fromControlOffset
        self.toControlOffset = toControlOffset
    }

    private enum CodingKeys: String, CodingKey {
        case id, from, to, fromSide, toSide, label, lineStyle, dashStyle, colorHex, controlOffset
        case fromEdgeFraction, toEdgeFraction, fromControlOffset, toControlOffset
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.from = try container.decode(UUID.self, forKey: .from)
        self.to = try container.decode(UUID.self, forKey: .to)
        self.fromSide = try container.decodeIfPresent(RelationshipSide.self, forKey: .fromSide)
        self.toSide = try container.decodeIfPresent(RelationshipSide.self, forKey: .toSide)
        self.label = try container.decodeIfPresent(RichText.self, forKey: .label)
        self.lineStyle = try container.decodeIfPresent(RelationshipLineStyle.self, forKey: .lineStyle) ?? .curve
        self.dashStyle = try container.decodeIfPresent(RelationshipDashStyle.self, forKey: .dashStyle) ?? .dashed
        self.colorHex = try container.decodeIfPresent(String.self, forKey: .colorHex)
        self.controlOffset = try container.decodeIfPresent(CGSize.self, forKey: .controlOffset)
        self.fromEdgeFraction = try container.decodeIfPresent(CGFloat.self, forKey: .fromEdgeFraction)
        self.toEdgeFraction = try container.decodeIfPresent(CGFloat.self, forKey: .toEdgeFraction)
        self.fromControlOffset = try container.decodeIfPresent(CGSize.self, forKey: .fromControlOffset)
        self.toControlOffset = try container.decodeIfPresent(CGSize.self, forKey: .toControlOffset)
    }
}

/// A summary grouping a range of topics under a dedicated summary topic.
public struct Summary: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var topicIDs: [UUID]
    public var summaryTopic: Topic

    public init(id: UUID = UUID(), topicIDs: [UUID], summaryTopic: Topic = Topic("Summary")) {
        self.id = id
        self.topicIDs = topicIDs
        self.summaryTopic = summaryTopic
    }

    private enum CodingKeys: String, CodingKey {
        case id, topicIDs, summaryTopic
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.topicIDs = try container.decodeIfPresent([UUID].self, forKey: .topicIDs) ?? []
        self.summaryTopic = try container.decodeIfPresent(Topic.self, forKey: .summaryTopic) ?? Topic("Summary")
    }
}

/// A dashed box grouping a topic and its subtree.
public struct Boundary: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var topicID: UUID
    public var label: RichText?

    public init(id: UUID = UUID(), topicID: UUID, label: RichText? = nil) {
        self.id = id
        self.topicID = topicID
        self.label = label
    }
}

/// An independent map anchored by the center of its root topic in layout space.
public struct PositionedTopic: Codable, Hashable, Sendable {
    public var topic: Topic
    private var x: CGFloat
    private var y: CGFloat

    public init(topic: Topic, center: CGPoint) {
        self.topic = topic
        self.x = center.x
        self.y = center.y
    }

    public var center: CGPoint {
        get { CGPoint(x: x, y: y) }
        set {
            x = newValue.x
            y = newValue.y
        }
    }
}

/// One canvas. A document can hold several, XMind-style.
public struct Sheet: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var structure: Structure
    public var theme: Theme
    public var root: Topic
    public var additionalRoots: [PositionedTopic]
    public var relationships: [Relationship]
    public var boundaries: [Boundary]
    public var summaries: [Summary]
    /// Keeps placed icons available after their shared palette is moved or edited.
    public var markerIcons: [UUID: ImportedMarkerIcon]?

    public init(
        id: UUID = UUID(),
        title: String = "Canvas 1",
        structure: Structure = .logicRight,
        theme: Theme = .light,
        root: Topic,
        additionalRoots: [PositionedTopic] = [],
        relationships: [Relationship] = [],
        boundaries: [Boundary] = [],
        summaries: [Summary] = []
    ) {
        self.id = id
        self.title = title
        self.structure = structure
        self.theme = theme
        self.root = root
        self.additionalRoots = additionalRoots
        self.relationships = relationships
        self.boundaries = boundaries
        self.summaries = summaries
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, structure, theme, root, additionalRoots, relationships, boundaries, summaries, markerIcons
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.markerIcons = try container.decodeIfPresent([UUID: ImportedMarkerIcon].self, forKey: .markerIcons)
        self.title = try container.decodeIfPresent(String.self, forKey: .title) ?? "Canvas 1"
        self.structure = try container.decodeIfPresent(Structure.self, forKey: .structure) ?? .logicRight
        self.theme = try container.decodeIfPresent(Theme.self, forKey: .theme) ?? .light
        self.root = try container.decode(Topic.self, forKey: .root)
        self.additionalRoots = try container.decodeIfPresent([PositionedTopic].self, forKey: .additionalRoots) ?? []
        self.relationships = try container.decodeIfPresent([Relationship].self, forKey: .relationships) ?? []
        self.boundaries = try container.decodeIfPresent([Boundary].self, forKey: .boundaries) ?? []
        self.summaries = try container.decodeIfPresent([Summary].self, forKey: .summaries) ?? []
        normalizeLegacySummaryStyles()
    }

    public var topicCount: Int {
        centralTopics.reduce(0) { $0 + $1.subtreeCount } + summaries.reduce(0) { $0 + $1.summaryTopic.subtreeCount }
    }

    public var centralTopics: [Topic] { [root] + additionalRoots.map(\.topic) }

    public mutating func updateCentralTopics(_ edit: (inout Topic) -> Void) {
        edit(&root)
        for index in additionalRoots.indices { edit(&additionalRoots[index].topic) }
    }

    public func isCentralTopic(_ id: UUID) -> Bool {
        id == root.id || additionalRoots.contains { $0.topic.id == id }
    }

    /// Spans sibling gaps while retaining every selected topic when a summary crosses branches.
    public func summaryTopicIDs(for selectedIDs: Set<UUID>) -> [UUID]? {
        let candidates = selectedIDs.filter { !isCentralTopic($0) }
        guard Set(candidates.compactMap { centralTopicID(containing: $0) }).count == 1 else { return nil }
        let locations = candidates.compactMap { topicTree(containing: $0)?.findParentAndIndex(of: $0) }
        guard let first = locations.first else { return nil }

        if locations.allSatisfy({ $0.parent.id == first.parent.id }) {
            let indices = locations.map(\.index)
            let firstIndex = indices.min() ?? first.index
            let lastIndex = indices.max() ?? first.index
            return first.parent.children[firstIndex...lastIndex].map(\.id)
        }

        let trees = centralTopics + summaries.map(\.summaryTopic)
        return trees.flatMap { $0.flattened.map(\.id) }.filter { candidates.contains($0) }
    }

    public func centralTopicID(containing id: UUID) -> UUID? {
        guard let tree = topicTree(containing: id) else { return nil }
        if isCentralTopic(tree.id) { return tree.id }
        return summariesByCentralTopic().first { $0.value.contains { $0.summaryTopic.id == tree.id } }?.key
    }

    func summariesByCentralTopic() -> [UUID: [Summary]] {
        guard !summaries.isEmpty else { return [:] }
        var owners: [UUID: UUID] = [:]
        for centralTopic in centralTopics {
            for topic in centralTopic.flattened { owners[topic.id] = centralTopic.id }
        }
        var pending = summaries
        while !pending.isEmpty {
            let unassigned = pending.filter { summary in
                guard let owner = summary.topicIDs.lazy.compactMap({ owners[$0] }).first else { return true }
                for topic in summary.summaryTopic.flattened { owners[topic.id] = owner }
                return false
            }
            guard unassigned.count < pending.count else { break }
            pending = unassigned
        }
        return Dictionary(grouping: summaries) { owners[$0.summaryTopic.id] ?? root.id }
    }

    public func topic(withID targetID: UUID) -> Topic? {
        if let topic = root.topic(withID: targetID) { return topic }
        if let topic = additionalRoots.lazy.compactMap({ $0.topic.topic(withID: targetID) }).first { return topic }
        return summaries.lazy.compactMap { $0.summaryTopic.topic(withID: targetID) }.first
    }

    public func topicTree(containing id: UUID) -> Topic? {
        treePath(containing: id).map { self[keyPath: $0] }
    }

    private func treePath(containing id: UUID) -> WritableKeyPath<Sheet, Topic>? {
        if root.containsSubtree(topicID: id) { return \.root }
        if let index = additionalRoots.firstIndex(where: { $0.topic.containsSubtree(topicID: id) }) {
            return \Sheet.additionalRoots[index].topic
        }
        if let index = summaries.firstIndex(where: { $0.summaryTopic.containsSubtree(topicID: id) }) {
            return \Sheet.summaries[index].summaryTopic
        }
        return nil
    }

    public mutating func editTopicTree(containing id: UUID, _ edit: (Topic) throws -> Topic) throws {
        guard let path = treePath(containing: id) else { throw TreeEditingError.nodeNotFound(id) }
        self[keyPath: path] = try edit(self[keyPath: path])
    }

    /// Mutates a node anywhere in this sheet's hierarchy in a single pass.
    ///
    /// Changes propagate upwards to keep the sheet struct purely value-typed.
    public mutating func updateTopic(withID targetID: UUID, _ transform: (inout Topic) -> Void) {
        if let updated = root.updatingTopicIfPresent(withID: targetID, transform) {
            root = updated
            return
        }
        for index in additionalRoots.indices {
            if let updated = additionalRoots[index].topic.updatingTopicIfPresent(withID: targetID, transform) {
                additionalRoots[index].topic = updated
                return
            }
        }
        for index in summaries.indices {
            if let updated = summaries[index].summaryTopic.updatingTopicIfPresent(withID: targetID, transform) {
                summaries[index].summaryTopic = updated
                return
            }
        }
    }

    /// Mutates all nodes matching `targetIDs` in a single pass across the sheet (O(N) instead of O(K·N)).
    public mutating func updateTopics(withIDs targetIDs: Set<UUID>, _ transform: (inout Topic) -> Void) {
        guard !targetIDs.isEmpty else { return }
        root = root.updatingTopics(withIDs: targetIDs, transform)
        for index in additionalRoots.indices {
            additionalRoots[index].topic = additionalRoots[index].topic.updatingTopics(withIDs: targetIDs, transform)
        }
        for index in summaries.indices {
            summaries[index].summaryTopic = summaries[index].summaryTopic.updatingTopics(withIDs: targetIDs, transform)
        }
    }

    /// Applies a visual preset while preserving the sheet's branch settings and independent type sizes.
    public mutating func applyTheme(_ preset: Theme) {
        normalizeLegacySummaryStyles()
        var updated = preset
        updated.branchStyle = theme.branchStyle
        updated.multiColorBranches = theme.multiColorBranches
        updated.singleBranchHex = theme.singleBranchHex
        updated.topicFontSizes = theme.topicFontSizes
        theme = updated
    }

    /// Clears theme-snapshot styles that earlier versions baked onto newly created summary topics,
    /// while leaving explicit user style customizations intact.
    public mutating func normalizeLegacySummaryStyles() {
        guard !summaries.isEmpty else { return }
        let candidateThemes = Theme.builtInThemes + [theme]
        var snapshotPairs = Set<String>()
        var defaultFontSizes: Set<Double> = [12, 16, 20]
        for candidate in candidateThemes {
            let fill = (candidate.nodeFillHex ?? candidate.backgroundHex).uppercased()
            let borders = [
                (candidate.nodeBorderHex ?? candidate.textHex).uppercased(),
                candidate.textHex.uppercased(),
                (candidate.branchHexes.first ?? candidate.textHex).uppercased()
            ]
            for border in borders {
                snapshotPairs.insert("\(fill)|\(border)")
            }
            for depth in 0...2 {
                defaultFontSizes.insert(candidate.defaultFontSize(at: depth))
            }
        }

        for index in summaries.indices {
            guard var style = summaries[index].summaryTopic.style,
                  style.hasBorder == true,
                  let fill = style.fillHex?.uppercased(),
                  let border = style.borderHex?.uppercased(),
                  snapshotPairs.contains("\(fill)|\(border)") else { continue }

            style.fillHex = nil
            style.borderHex = nil
            style.hasBorder = nil
            if style.shape == .roundedRect && root.style?.shape == nil {
                style.shape = nil
            }
            if let fs = style.fontSize, defaultFontSizes.contains(fs) {
                style.fontSize = nil
            }
            summaries[index].summaryTopic.style = (style == TopicStyle()) ? nil : style
        }
    }

    /// Keeps existing placements stable if the shared palette later recolors the same icon.
    public mutating func embedMarkerIcon(_ icon: ImportedMarkerIcon) -> Marker {
        var icons = markerIcons ?? [:]
        if icons[icon.id] == icon { return .custom(icon.id) }
        if let prior = icons.values.first(where: {
            $0.name == icon.name && $0.pngData == icon.pngData && $0.tintHex == icon.tintHex
        }) {
            return .custom(prior.id)
        }
        let embedded = icons[icon.id] == nil ? icon
            : ImportedMarkerIcon(name: icon.name, pngData: icon.pngData, tintHex: icon.tintHex)
        icons[embedded.id] = embedded
        markerIcons = icons
        return .custom(embedded.id)
    }

    /// Applies a mark consistently to the selection, or removes it when every selected topic has it.
    /// Changing priority or progress replaces the previous value in that category.
    public mutating func toggleMarker(_ marker: Marker, on topicIDs: Set<UUID>) {
        guard !topicIDs.isEmpty else { return }
        var matchedCount = 0
        var allHaveMarker = true
        func inspect(_ node: Topic) {
            if topicIDs.contains(node.id) {
                matchedCount += 1
                if !node.markers.contains(marker) { allHaveMarker = false }
            }
            for child in node.children { inspect(child) }
        }
        inspect(root)
        for additional in additionalRoots { inspect(additional.topic) }
        for summary in summaries { inspect(summary.summaryTopic) }
        guard matchedCount > 0 else { return }

        let shouldRemove = allHaveMarker
        let apply: (inout Topic) -> Void = { top in
            let index = top.markers.firstIndex { $0.sharesSlot(with: marker) }
            top.markers.removeAll { $0.sharesSlot(with: marker) }
            if !shouldRemove {
                top.markers.insert(marker, at: index ?? top.markers.endIndex)
            }
        }
        root = root.updatingTopics(withIDs: topicIDs, apply)
        for index in additionalRoots.indices {
            additionalRoots[index].topic = additionalRoots[index].topic.updatingTopics(withIDs: topicIDs, apply)
        }
        for index in summaries.indices {
            summaries[index].summaryTopic = summaries[index].summaryTopic.updatingTopics(withIDs: topicIDs, apply)
        }
    }
}
