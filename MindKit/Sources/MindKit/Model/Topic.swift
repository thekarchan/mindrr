import Foundation

/// A single node of the map. Children are stored in display order.
///
/// `Topic` is a value type on purpose: undo/redo registers semantic operations and
/// keeps snapshots, so cheap copies with structural sharing matter more than
/// reference identity.
public struct Topic: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: RichText
    public var collapsed: Bool
    public var children: [Topic]
    public var style: TopicStyle?
    public var markers: [Marker]
    public var note: String?
    public var link: URL?
    public var image: TopicImage?
    public var createdAt: Date?

    public init(
        id: UUID = UUID(),
        title: RichText,
        collapsed: Bool = false,
        children: [Topic] = [],
        style: TopicStyle? = nil,
        markers: [Marker] = [],
        note: String? = nil,
        link: URL? = nil,
        image: TopicImage? = nil,
        createdAt: Date? = Date()
    ) {
        self.id = id
        self.title = title
        self.collapsed = collapsed
        self.children = children
        self.style = style
        self.markers = markers
        self.note = note
        self.link = link
        self.image = image
        self.createdAt = createdAt
    }

    public init(_ text: String, children: [Topic] = [], image: TopicImage? = nil, createdAt: Date? = Date()) {
        self.init(title: RichText(text), children: children, image: image, createdAt: createdAt)
    }

    /// Older documents and newly created topics share the same left-aligned default.
    public var textAlignment: TopicTextAlignment { style?.textAlignment ?? .left }

    /// Optional user-defined node width override in points.
    public var customWidth: Double? {
        get { style?.customWidth }
        set {
            if style == nil {
                style = TopicStyle()
            }
            style?.customWidth = newValue
        }
    }

    /// Applies node-wide traits for rendering and export while preserving imported rich text.
    public var styledTitle: RichText {
        let bold = style?.bold
        let italic = style?.italic
        guard bold != nil || italic != nil else { return title }
        return RichText(runs: title.runs.map { original in
            var run = original
            run.bold = bold ?? run.bold
            run.italic = italic ?? run.italic
            return run
        })
    }

    /// Keeps a direct replacement from displacing another marker already using the same slot.
    public func canReplaceMarker(at index: Int, with replacement: Marker) -> Bool {
        guard markers.indices.contains(index), markers[index] != replacement else { return false }
        return !markers.enumerated().contains {
            $0.offset != index && $0.element.sharesSlot(with: replacement)
        }
    }

    /// Edits only the clicked marker, preserving the order and identity of its neighbors.
    @discardableResult
    public mutating func replaceMarker(at index: Int, with replacement: Marker?) -> Bool {
        guard markers.indices.contains(index) else { return false }
        if let replacement {
            guard canReplaceMarker(at: index, with: replacement) else { return false }
            markers[index] = replacement
        } else {
            markers.remove(at: index)
        }
        return true
    }
}

/// Reference and sizing geometry for an image attached to a `Topic`.
///
/// Images are stored out-of-line in the package's `resources/` directory (keyed by
/// `resourceName`) so that node value-type copying stays lightweight and multiple
/// nodes can share image bytes without duplication.
public struct TopicImage: Codable, Hashable, Sendable {
    /// Unique resource identifier stored in `resources/` of the `.mindx` package.
    public var resourceName: String
    /// Display width in layout points.
    public var width: Double
    /// Display height in layout points.
    public var height: Double

    public init(resourceName: String, width: Double, height: Double) {
        self.resourceName = resourceName
        self.width = width
        self.height = height
    }
}

/// Visual shape of a topic node.
public enum NodeShape: String, Codable, Hashable, Sendable, CaseIterable {
    case roundedRect
    case rectangle
    case capsule
    case underline
}

/// Keeps title and note alignment independent of the operating system's text APIs.
public enum TopicTextAlignment: String, Codable, Hashable, Sendable, CaseIterable {
    case left
    case center
    case right
    case justified
}

/// Overrides for local appearance and branch outlines. Unset outline fields inherit through the sheet's hierarchy.
public struct TopicStyle: Codable, Hashable, Sendable {
    public var shape: NodeShape?
    public var fillHex: String?
    public var borderHex: String?
    public var textHex: String?
    public var fontSize: Double?
    public var hasBorder: Bool?
    /// Overrides title weight while keeping the original rich-text runs available for reset.
    public var bold: Bool?
    /// Overrides title slant without changing other inline traits.
    public var italic: Bool?
    /// Applies to the topic's title and note. Missing values preserve the left-aligned default.
    public var textAlignment: TopicTextAlignment?
    /// User-defined width override in points. When nil, uses automatic layout with default max width.
    public var customWidth: Double?

    public init(
        shape: NodeShape? = nil,
        fillHex: String? = nil,
        borderHex: String? = nil,
        textHex: String? = nil,
        fontSize: Double? = nil,
        hasBorder: Bool? = nil,
        bold: Bool? = nil,
        italic: Bool? = nil,
        textAlignment: TopicTextAlignment? = nil,
        customWidth: Double? = nil
    ) {
        self.shape = shape
        self.fillHex = fillHex
        self.borderHex = borderHex
        self.textHex = textHex
        self.fontSize = fontSize
        self.hasBorder = hasBorder
        self.bold = bold
        self.italic = italic
        self.textAlignment = textAlignment
        self.customWidth = customWidth
    }
}

public extension Topic {
    /// Total number of topics in this subtree, including `self`.
    var subtreeCount: Int {
        1 + children.reduce(0) { $0 + $1.subtreeCount }
    }

    /// Breadth-first lookup by id.
    func topic(withID id: UUID) -> Topic? {
        if self.id == id { return self }
        for child in children {
            if let found = child.topic(withID: id) { return found }
        }
        return nil
    }

    /// Depth-first list of every topic in this subtree.
    var flattened: [Topic] {
        var result: [Topic] = []
        var stack: [Topic] = [self]
        while let node = stack.popLast() {
            result.append(node)
            stack.append(contentsOf: node.children.reversed())
        }
        return result
    }

    /// Returns a new subtree where the topic identified by `targetID` has been mutated in place.
    ///
    /// Preserving immutability through copy-on-write structural transformation allows
    /// cheap undo snapshots without sacrificing safe multi-threaded rendering.
    /// Only copies the O(depth) ancestor path to the updated topic, leaving untouched subtrees shared.
    func updatingTopic(withID targetID: UUID, _ transform: (inout Topic) -> Void) -> Topic {
        updatingTopicIfPresent(withID: targetID, transform) ?? self
    }

    internal func updatingTopicIfPresent(withID targetID: UUID, _ transform: (inout Topic) -> Void) -> Topic? {
        if self.id == targetID {
            var copy = self
            transform(&copy)
            return copy
        }
        for index in children.indices {
            if let updatedChild = children[index].updatingTopicIfPresent(withID: targetID, transform) {
                var copy = self
                copy.children[index] = updatedChild
                return copy
            }
        }
        return nil
    }

    /// Updates every topic whose ID is in `targetIDs` in a single pass, copying only modified paths.
    internal func updatingTopics(withIDs targetIDs: Set<UUID>, _ transform: (inout Topic) -> Void) -> Topic {
        guard !targetIDs.isEmpty else { return self }
        return updatingTopicsIfPresent(withIDs: targetIDs, transform) ?? self
    }

    private func updatingTopicsIfPresent(withIDs targetIDs: Set<UUID>, _ transform: (inout Topic) -> Void) -> Topic? {
        var copy: Topic?
        if targetIDs.contains(self.id) {
            var updated = self
            transform(&updated)
            copy = updated
        }
        let currentChildren = copy?.children ?? children
        for index in currentChildren.indices {
            if let updatedChild = currentChildren[index].updatingTopicsIfPresent(withIDs: targetIDs, transform) {
                if copy == nil { copy = self }
                copy!.children[index] = updatedChild
            }
        }
        return copy
    }
}
