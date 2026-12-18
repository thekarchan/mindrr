import CoreGraphics
import Foundation

/// Geometry produced by the layout engine.
///
/// The layout engine never mutates the model and never touches AppKit, so this struct is
/// the only contract between "what the map looks like" and "how it is drawn".
public struct LayoutResult: Sendable {
    /// Node id -> rect in layout coordinates (y grows downward).
    public var frames: [UUID: CGRect]
    /// Node id -> parent id.
    public var parents: [UUID: UUID]
    /// Node id -> depth (root == 0).
    public var depths: [UUID: Int]
    /// Node id -> index of the first-level branch it belongs to.
    public var branchIndices: [UUID: Int]
    /// Pre-order traversal, useful for hit testing and diffing.
    public var order: [UUID]
    /// Union of all frames, expanded by `LayoutConfig.canvasPadding`.
    public var bounds: CGRect
    /// Summary id -> bracket rect in layout space.
    public var summaryBrackets: [UUID: CGRect]
    /// Topic IDs of the root topic of each summary.
    public var summaryTopicIDs: Set<UUID> = []
    /// Parent IDs of summary bracket entries, precomputed for O(1) connector skipping.
    var summaryBracketParentIDs: Set<UUID> = []
    /// Topic id -> attached image height in layout space.
    public var imageHeights: [UUID: CGFloat] = [:]
    public fileprivate(set) var centralTopicIDs: [UUID] = []

    public var structure: Structure = .logicRight
    var fishboneJoints: [UUID: CGPoint] = [:]
    var fishboneSpineEnds: [UUID: CGFloat] = [:]
    var fontSizes: TopicFontSizes?
    fileprivate var topicsWithNotes: Set<UUID> = []
    var notePreviews: [UUID: NotePreview] = [:]
    var topicDisclosures: [UUID: TopicDisclosure] = [:]
    fileprivate var treePositions: [UUID: Int]?
    fileprivate var subtreeBounds: [UUID: CGRect] = [:]
    fileprivate var collapsedSummaryHeights: [UUID: CGFloat] = [:]

    /// Shares the branch control's geometry and display state between drawing and hit testing.
    public struct TopicDisclosure: Sendable {
        /// The control's target in layout coordinates, outside the topic's editable area.
        public let rect: CGRect
        /// A nonzero count keeps the badge visible while the immediate children are hidden.
        public let hiddenChildCount: Int
    }

    struct NotePreview: Sendable, Equatable {
        let text: String
        let isExpanded: Bool
    }

    public init(
        frames: [UUID: CGRect],
        parents: [UUID: UUID],
        depths: [UUID: Int],
        branchIndices: [UUID: Int],
        order: [UUID],
        bounds: CGRect,
        summaryBrackets: [UUID: CGRect] = [:],
        summaryTopicIDs: Set<UUID> = [],
        imageHeights: [UUID: CGFloat] = [:]
    ) {
        self.frames = frames
        self.parents = parents
        self.depths = depths
        self.branchIndices = branchIndices
        self.order = order
        self.bounds = bounds
        self.summaryBrackets = summaryBrackets
        self.summaryTopicIDs = summaryTopicIDs
        self.imageHeights = imageHeights
    }

    public static let empty = LayoutResult(
        frames: [:], parents: [:], depths: [:], branchIndices: [:], order: [], bounds: .zero, summaryBrackets: [:]
    )

    public func frame(of id: UUID) -> CGRect? { frames[id] }

    /// Fast axis-aligned bounding box covering a topic's connector to its parent (including any fishbone joint).
    public func connectorQuickBounds(for childID: UUID) -> CGRect? {
        guard let parentID = parents[childID],
              let parentFrame = frames[parentID],
              let childFrame = frames[childID] else { return nil }
        var rect = parentFrame.union(childFrame)
        if let joint = fishboneJoints[childID] {
            rect = rect.union(CGRect(origin: joint, size: .zero))
        }
        return rect
    }

    fileprivate mutating func add(_ layout: LayoutResult, translatedBy delta: CGPoint) {
        func offset(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: delta.x, dy: delta.y) }
        frames.merge(layout.frames.mapValues(offset)) { first, _ in first }
        parents.merge(layout.parents) { first, _ in first }
        depths.merge(layout.depths) { first, _ in first }
        branchIndices.merge(layout.branchIndices) { first, _ in first }
        imageHeights.merge(layout.imageHeights) { first, _ in first }
        summaryBrackets.merge(layout.summaryBrackets.mapValues(offset)) { first, _ in first }
        summaryTopicIDs.formUnion(layout.summaryTopicIDs)
        summaryBracketParentIDs.formUnion(layout.summaryBracketParentIDs)
        topicsWithNotes.formUnion(layout.topicsWithNotes)
        notePreviews.merge(layout.notePreviews) { first, _ in first }
        topicDisclosures.merge(layout.topicDisclosures.mapValues {
            TopicDisclosure(rect: offset($0.rect), hiddenChildCount: $0.hiddenChildCount)
        }) { first, _ in first }
        fishboneJoints.merge(layout.fishboneJoints.mapValues {
            CGPoint(x: $0.x + delta.x, y: $0.y + delta.y)
        }) { first, _ in first }
        fishboneSpineEnds.merge(layout.fishboneSpineEnds.mapValues { $0 + delta.x }) { first, _ in first }
        centralTopicIDs.append(contentsOf: layout.centralTopicIDs)
        order.append(contentsOf: layout.order)
        bounds = bounds.union(offset(layout.bounds))
    }

    /// Allows the canvas to skip leaves and hidden topics without looking up the tree on mouse movement.
    public func topicDisclosure(for id: UUID) -> TopicDisclosure? { topicDisclosures[id] }

    /// Positions the note badge neatly inside the topic frame at the top-right corner, clear of text and borders.
    public func noteBadgeRect(for id: UUID, config: LayoutConfig = LayoutConfig()) -> CGRect? {
        guard let frame = frames[id] else { return nil }
        let trailingPadding = TopicContentLayout.trailingPadding(nodePadding: config.nodePaddingX, hasNote: topicsWithNotes.contains(id))
        let inset = TopicContentLayout.noteBadgeGlyphInset
        let clearance = TopicContentLayout.noteBadgeClearance
        let glyphWidth = min(TopicContentLayout.noteBadgeWidth - 2 * inset, trailingPadding - 2 * clearance)
        guard glyphWidth > 0 else { return nil }
        let size = CGSize(width: glyphWidth + 2 * inset, height: TopicContentLayout.noteBadgeHeight)
        let preferredX = frame.maxX - TopicContentLayout.noteBadgeTrailingMargin - size.width
        let x = max(preferredX, frame.maxX - trailingPadding + clearance - inset)
        let textY = frame.minY + config.nodePaddingY + (imageHeights[id].map { $0 + TopicContentLayout.imageGap } ?? 0)
        let availableHeight = max(size.height, min(frame.maxY - config.nodePaddingY - textY, 20))
        let y = textY + (availableHeight - size.height) / 2
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    public static func noteBadgeRect(for frame: CGRect, structure: Structure = .logicRight) -> CGRect {
        let size = CGSize(width: TopicContentLayout.noteBadgeWidth, height: TopicContentLayout.noteBadgeHeight)
        let x = frame.maxX - TopicContentLayout.noteBadgeTrailingMargin - size.width
        let availableHeight = max(size.height, min(frame.height - 16, 20))
        let y = frame.minY + 8 + (availableHeight - size.height) / 2
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    public func hasNoteDisclosure(for id: UUID) -> Bool { notePreviews[id] != nil }

    func fontSize(for topic: Topic, fallback theme: Theme) -> CGFloat {
        let defaults = fontSizes ?? theme.resolvedTopicFontSizes
        return CGFloat(topic.style?.fontSize ?? defaults.size(at: depths[topic.id] ?? 0))
    }

    /// Computes the layout rect for an attached image inside a topic's frame.
    public func imageRect(for topic: Topic, nodePaddingX: CGFloat = 14, nodePaddingY: CGFloat = 8) -> CGRect? {
        guard let img = topic.image, let frame = frames[topic.id] else { return nil }
        let imgW = CGFloat(img.width)
        let imgH = CGFloat(img.height)
        let x = frame.minX + max(0, (frame.width - imgW) / 2)
        let y = frame.minY + nodePaddingY
        return CGRect(x: x, y: y, width: imgW, height: imgH)
    }

    /// Computes the layout rect for the text / title portion inside a topic's frame.
    public func textRect(
        for topic: Topic,
        nodePaddingX: CGFloat = 14,
        nodePaddingY: CGFloat = 8,
        markerOffset: CGFloat = 0
    ) -> CGRect? {
        guard let frame = frames[topic.id] else { return nil }
        let textX = frame.minX + nodePaddingX + markerOffset
        let padding = TopicContentLayout.horizontalPadding(nodePadding: nodePaddingX, hasNote: TopicContentLayout.noteText(for: topic) != nil)
        let textWidth = max(1, frame.width - padding - markerOffset)
        if let img = topic.image {
            let textY = frame.minY + nodePaddingY + CGFloat(img.height) + TopicContentLayout.imageGap
            let textHeight = max(1, frame.maxY - nodePaddingY - textY)
            return CGRect(x: textX, y: textY, width: textWidth, height: textHeight)
        } else {
            let textY = frame.minY + nodePaddingY
            let textHeight = max(1, frame.height - 2 * nodePaddingY)
            return CGRect(x: textX, y: textY, width: textWidth, height: textHeight)
        }
    }

    /// Gives the inline editor the same title area as the canvas, including room for markers and notes.
    public func titleRect(
        for topic: Topic,
        fontSize: CGFloat,
        config: LayoutConfig,
        measurer: TextMeasuring
    ) -> CGRect? {
        guard let frame = frames[topic.id] else { return nil }
        return TopicContentLayout(topic: topic, fontSize: fontSize)
            .textRects(for: topic, in: frame, config: config, measurer: measurer).title
    }
}

/// Measures visible nodes once, then lays out their subtrees in linear time.
public struct TreeLayout {
    public var config: LayoutConfig

    public init(config: LayoutConfig = LayoutConfig()) {
        self.config = config
    }

    /// Accepts a structure and optional summaries so the canvas and exporters can share the same geometry.
    public func layout(
        root: Topic,
        summaries: [Summary] = [],
        fontSize: CGFloat,
        measurer: TextMeasuring,
        structure: Structure = .logicRight
    ) -> LayoutResult {
        layout(root: root, summaries: summaries, fontSizes: TopicFontSizes(base: Double(fontSize)), measurer: measurer, structure: structure)
    }

    private func layout(
        root: Topic, summaries: [Summary], fontSizes: TopicFontSizes, measurer: TextMeasuring, structure: Structure,
        expandedNoteIDs: Set<UUID>? = nil
    ) -> LayoutResult {
        guard fontSizes.root > 0, fontSizes.topic > 0, fontSizes.subtopic > 0 else { return .empty }

        (measurer as? CoreTextMeasurer)?.prepareFirstLayout(
            of: root, fontSizes: fontSizes, maxWidth: TopicContentLayout.unwrappedTitleWidth
        )
        let rootNode = build(root, depth: 0, branchIndex: 0, measurer: measurer,
                            fontSizes: fontSizes, expandedNoteIDs: expandedNoteIDs)
        var result = LayoutResult.empty
        result.structure = structure
        result.fontSizes = fontSizes
        if !summaries.isEmpty { result.treePositions = indexTree(rootNode, summaries: summaries) }

        // Pre-measure summary extents to ensure branches allocate sufficient breadth
        var summaryExtents: [UUID: CGFloat] = [:]
        for summary in summaries {
            let summaryNode = build(summary.summaryTopic, depth: 1, branchIndex: 0, measurer: measurer,
                                    fontSizes: fontSizes, expandedNoteIDs: expandedNoteIDs, reservesNoteSpace: true)
            measureExtent(of: summaryNode, direction: .right)
            for tid in summary.topicIDs {
                summaryExtents[tid] = max(summaryExtents[tid] ?? 0, summaryNode.extent)
            }
        }

        var placedSummaryIDs = Set<UUID>()
        switch structure {
        case .logicRight, .orgChart:
            let direction: Direction = structure == .logicRight ? .right : .down
            measureExtent(of: rootNode, direction: direction, summaryExtents: summaryExtents)
            place(rootNode, leading: 0, crossStart: 0, direction: direction,
                  summaries: summaries, placedSummaryIDs: &placedSummaryIDs,
                  fontSizes: fontSizes, measurer: measurer, expandedNoteIDs: expandedNoteIDs, into: &result)
        case .logicBalanced:
            placeBalanced(rootNode, summaries: summaries, fontSizes: fontSizes, measurer: measurer,
                          expandedNoteIDs: expandedNoteIDs, summaryExtents: summaryExtents, into: &result)
        case .fishbone:
            placeFishbone(rootNode, summaries: summaries, fontSizes: fontSizes, measurer: measurer,
                          expandedNoteIDs: expandedNoteIDs, into: &result)
        }

        // Layout any remaining summaries not attached to a single placed branch
        for summary in summaries where result.summaryBrackets[summary.id] == nil {
            let matched = summary.topicIDs.compactMap { result.frames[$0] }
            guard !matched.isEmpty else { continue }
            let isLeft: Bool
            if structure == .logicBalanced, let rootID = result.order.first, let rootFrame = result.frames[rootID] {
                let avgMidX = matched.map(\.midX).reduce(0, +) / CGFloat(matched.count)
                isLeft = avgMidX < rootFrame.midX
            } else {
                isLeft = false
            }
            layoutSingleSummary(summary, fontSizes: fontSizes, measurer: measurer,
                                expandedNoteIDs: expandedNoteIDs, isLeft: isLeft, into: &result)
        }

        result.treePositions = nil
        result.subtreeBounds.removeAll()
        // Without summaries, logicRight/logicBalanced/orgChart allocate disjoint cross-axis bands
        // per subtree, so unique-ID trees are collision-free by construction.
        if !summaries.isEmpty || structure == .fishbone || result.frames.count != result.order.count {
            resolveCollisions(into: &result)
        }

        // Collision checks use the full card, while drawing and hit testing use the visible height.
        for (id, height) in result.collapsedSummaryHeights {
            result.frames[id]?.size.height = height
        }
        result.collapsedSummaryHeights.removeAll()

        var allRects = Array(result.frames.values)
        allRects.append(contentsOf: result.summaryBrackets.values)
        result.bounds = union(of: allRects)
            .insetBy(dx: -config.canvasPadding, dy: -config.canvasPadding)
        for disclosure in result.topicDisclosures.values where disclosure.hiddenChildCount > 0 {
            result.bounds = result.bounds.union(disclosure.rect)
        }
        result.centralTopicIDs = [root.id]
        result.fishboneSpineEnds[root.id] = result.fishboneJoints.values.map(\.x).max()
        return result
    }

    /// Convenience layout for root-only trees.
    public func layout(
        root: Topic,
        fontSize: CGFloat,
        measurer: TextMeasuring,
        structure: Structure = .logicRight
    ) -> LayoutResult {
        layout(root: root, summaries: [], fontSize: fontSize, measurer: measurer, structure: structure)
    }

    /// Lays out a sheet with full notes by default. A set of expanded IDs enables canvas previews.
    public func layout(
        sheet: Sheet,
        fontSize: CGFloat? = nil,
        measurer: TextMeasuring,
        expandedNoteIDs: Set<UUID>? = nil
    ) -> LayoutResult {
        let defaults = fontSize.map { TopicFontSizes(base: Double($0)) } ?? sheet.theme.resolvedTopicFontSizes
        func layoutMap(root: Topic, summaries: [Summary]) -> LayoutResult {
            layout(root: root, summaries: summaries, fontSizes: defaults, measurer: measurer,
                   structure: sheet.structure, expandedNoteIDs: expandedNoteIDs)
        }
        var result: LayoutResult
        if sheet.additionalRoots.isEmpty {
            result = layoutMap(root: sheet.root, summaries: sheet.summaries)
        } else {
            let summaries = sheet.summariesByCentralTopic()
            result = layoutMap(root: sheet.root, summaries: summaries[sheet.root.id] ?? [])
            for map in sheet.additionalRoots {
                let local = layoutMap(root: map.topic, summaries: summaries[map.topic.id] ?? [])
                guard let frame = local.frames[map.topic.id] else { continue }
                result.add(local, translatedBy: CGPoint(x: map.center.x - frame.midX, y: map.center.y - frame.midY))
            }
        }
        for relationship in sheet.relationships {
            guard let geometry = MindMapRenderer.relationshipGeometry(for: relationship, in: result) else { continue }
            var bounds = geometry.path.boundingBoxOfPath
            if let label = relationship.label?.plain, !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                bounds = bounds.union(MindMapRenderer.relationshipLabelRect(for: label, geometry: geometry, fontName: sheet.theme.fontName))
            }
            result.bounds = result.bounds.union(bounds.insetBy(dx: -10, dy: -10))
        }
        return result
    }

    private func layoutSingleSummary(
        _ summary: Summary,
        fontSizes: TopicFontSizes,
        measurer: TextMeasuring,
        expandedNoteIDs: Set<UUID>?,
        isLeft: Bool,
        into result: inout LayoutResult
    ) {
        // Expanded descendants occupy space even when only their parent is summarized.
        let matchedSubtrees = summary.topicIDs.compactMap { result.subtreeBounds[$0] ?? result.frames[$0] }
        guard !matchedSubtrees.isEmpty else { return }

        let minY = matchedSubtrees.map(\.minY).min()!
        let maxY = matchedSubtrees.map(\.maxY).max()!
        let midY = (minY + maxY) / 2
        let bracketWidth: CGFloat = 12
        let branchIndex = summary.topicIDs.compactMap { result.branchIndices[$0] }.first ?? 0
        let targetDepth = summary.topicIDs.compactMap { result.depths[$0] }.min() ?? 1
        let summaryNode = build(summary.summaryTopic, depth: targetDepth, branchIndex: branchIndex, measurer: measurer,
                                fontSizes: fontSizes, expandedNoteIDs: expandedNoteIDs, reservesNoteSpace: true)
        measureExtent(of: summaryNode, direction: isLeft ? .left : .right)
        let crossStart = midY - summaryNode.extent / 2
        let occupiedMinY = min(minY, crossStart)
        let cardMinY = midY - summaryNode.size.height / 2
        let cardMaxY = cardMinY + (summaryNode.expandedHeight ?? summaryNode.size.height)
        let occupiedMaxY = max(maxY, crossStart + summaryNode.extent, cardMaxY)
        var minX = matchedSubtrees.map(\.minX).min()!
        var maxX = matchedSubtrees.map(\.maxX).max()!
        // A group can span other branches, so avoid every topic within its vertical span.
        for frame in result.frames.values where frame.maxY > occupiedMinY + 1 && frame.minY < occupiedMaxY - 1 {
            minX = min(minX, frame.minX)
            maxX = max(maxX, frame.maxX)
        }

        if isLeft {
            let bracketX = minX - 10 - bracketWidth
            let bracketRect = CGRect(x: bracketX, y: minY, width: bracketWidth, height: maxY - minY)
            result.summaryBrackets[summary.id] = bracketRect

            let summaryX = bracketX - 14
            place(summaryNode, leading: summaryX, crossStart: crossStart, direction: .left, into: &result)
        } else {
            let bracketX = maxX + 10
            let bracketRect = CGRect(x: bracketX, y: minY, width: bracketWidth, height: maxY - minY)
            result.summaryBrackets[summary.id] = bracketRect

            let summaryX = bracketX + bracketWidth + 14
            place(summaryNode, leading: summaryX, crossStart: crossStart, direction: .right, into: &result)
        }

        // Keep the card anchored to its preview and reserve downward growth once, at the card.
        if let height = summaryNode.expandedHeight, var frame = result.frames[summaryNode.id] {
            if summaryNode.notePreview?.isExpanded == false {
                result.collapsedSummaryHeights[summaryNode.id] = frame.height
            }
            frame.size.height = height
            result.frames[summaryNode.id] = frame
        }

        // Connect summary topic hierarchy to main tree for unified collision handling
        result.summaryTopicIDs.insert(summary.summaryTopic.id)
        if let primaryTopicID = summary.topicIDs.first {
            result.parents[summary.summaryTopic.id] = primaryTopicID
            result.parents[summary.id] = summary.summaryTopic.id
            result.summaryBracketParentIDs.insert(summary.summaryTopic.id)
        }
    }

    // MARK: - Build

    private final class LayoutNode {
        let id: UUID
        let size: CGSize
        let depth: Int
        let branchIndex: Int
        let hasNote: Bool
        let notePreview: LayoutResult.NotePreview?
        let expandedHeight: CGFloat?
        let childCount: Int
        let imageHeight: CGFloat?
        var children: [LayoutNode] = []
        var extent: CGFloat = 0
        var placedBounds: CGRect = .null
        var treeStart = 0
        var treeEnd = 0

        init(topic: Topic, size: CGSize, depth: Int, branchIndex: Int, hasNote: Bool, notePreview: LayoutResult.NotePreview?,
             expandedHeight: CGFloat?, imageHeight: CGFloat?) {
            self.id = topic.id
            self.size = size
            self.depth = depth
            self.branchIndex = branchIndex
            self.hasNote = hasNote
            self.notePreview = notePreview
            self.expandedHeight = expandedHeight
            self.childCount = topic.children.count
            self.imageHeight = imageHeight
        }
    }

    private func build(
        _ topic: Topic,
        depth: Int,
        branchIndex: Int,
        measurer: TextMeasuring,
        fontSizes: TopicFontSizes,
        expandedNoteIDs: Set<UUID>?,
        reservesNoteSpace: Bool = false
    ) -> LayoutNode {
        let effectiveFontSize = CGFloat(topic.style?.fontSize ?? fontSizes.size(at: depth))
        let content = TopicContentLayout(topic: topic, fontSize: effectiveFontSize)
        let minimumTitleWidth = max(16, ceil(effectiveFontSize))
        let totalHorizontalPadding = content.horizontalPadding(config: config)
        let minimumContentWidth = content.markerOffset + minimumTitleWidth
        let minRequiredWidth = max(config.minNodeWidth, minimumContentWidth + totalHorizontalPadding)

        let targetCustomWidth: CGFloat? = topic.customWidth.map { CGFloat($0) }
        let textSize: CGSize
        if let targetCustomWidth {
            let availableTextWidth = content.textWidth(in: max(minRequiredWidth, targetCustomWidth), config: config)
            let titleMaxWidth = max(minimumTitleWidth, availableTextWidth)
            textSize = measurer.measure(
                topic.styledTitle,
                fontSize: effectiveFontSize,
                maxWidth: titleMaxWidth
            )
        } else {
            let defaultTextMax = content.textWidth(in: config.defaultMaxTopicWidth, config: config)
            let unwrappedSize = measurer.measure(
                topic.styledTitle,
                fontSize: effectiveFontSize,
                maxWidth: TopicContentLayout.unwrappedTitleWidth
            )
            if unwrappedSize.width > defaultTextMax {
                textSize = measurer.measure(
                    topic.styledTitle,
                    fontSize: effectiveFontSize,
                    maxWidth: defaultTextMax
                )
            } else {
                textSize = unwrappedSize
            }
        }

        let preferredNoteWidth: CGFloat
        if let targetCustomWidth {
            preferredNoteWidth = content.textWidth(in: max(minRequiredWidth, targetCustomWidth), config: config)
        } else {
            preferredNoteWidth = content.preferredNoteWidth(config: config)
        }

        let noteSize: CGSize
        if let note = content.note {
            noteSize = measurer.measure(
                RichText(note),
                fontSize: content.noteFontSize,
                maxWidth: preferredNoteWidth
            )
        } else {
            noteSize = .zero
        }

        let imageSize: CGSize? = topic.image.map {
            CGSize(width: CGFloat($0.width), height: CGFloat($0.height))
        }

        let textBlockWidth = max(ceil(textSize.width), ceil(noteSize.width)) + content.markerOffset
        let contentWidth = max(imageSize?.width ?? 0, textBlockWidth)

        // An unusually large marker row still needs enough room for at least one title glyph.
        let effectiveContentWidth = max(minimumContentWidth, contentWidth)
        let naturalWidth = max(config.minNodeWidth, effectiveContentWidth + totalHorizontalPadding)
        let width: CGFloat
        if let targetCustomWidth {
            width = max(minRequiredWidth, targetCustomWidth)
        } else {
            width = naturalWidth
        }

        var noteHeight = ceil(noteSize.height)
        var notePreview: LayoutResult.NotePreview?
        var noteExpansion: CGFloat?
        let noteWidth = content.textWidth(in: width, config: config)
        if let note = content.note {
            if let expandedNoteIDs,
               let preview = measurer.twoLineNotePreview(note, fontSize: content.noteFontSize, maxWidth: noteWidth) {
                let isExpanded = expandedNoteIDs.contains(topic.id)
                notePreview = LayoutResult.NotePreview(text: isExpanded ? note : preview, isExpanded: isExpanded)
                let sizingNote = isExpanded && !reservesNoteSpace ? note : preview
                noteHeight = ceil(measurer.measure(RichText(sizingNote), fontSize: content.noteFontSize, maxWidth: noteWidth).height)
                if reservesNoteSpace {
                    let fullHeight = noteWidth == preferredNoteWidth
                        ? ceil(noteSize.height)
                        : ceil(measurer.measure(RichText(note), fontSize: content.noteFontSize, maxWidth: noteWidth).height)
                    noteExpansion = max(0, fullHeight - noteHeight)
                }
            } else if noteWidth != preferredNoteWidth {
                noteHeight = ceil(measurer.measure(RichText(note), fontSize: content.noteFontSize, maxWidth: noteWidth).height)
            }
        }

        let titleHeight = max(content.markerSize, ceil(textSize.height))
        let textBlockHeight: CGFloat
        if content.note != nil {
            textBlockHeight = titleHeight + TopicContentLayout.noteGap + noteHeight
        } else {
            textBlockHeight = titleHeight
        }

        let contentHeight: CGFloat
        if let imgSize = imageSize {
            let hasTextRow = !topic.markers.isEmpty || content.note != nil
                || !topic.title.plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            contentHeight = imgSize.height + (hasTextRow ? TopicContentLayout.imageGap + textBlockHeight : 0)
        } else {
            contentHeight = textBlockHeight
        }

        let paddedHeight = contentHeight + 2 * config.nodePaddingY

        let node = LayoutNode(
            topic: topic,
            size: CGSize(width: width, height: max(config.minNodeHeight, paddedHeight)),
            depth: depth,
            branchIndex: branchIndex,
            hasNote: content.note != nil,
            notePreview: notePreview,
            expandedHeight: noteExpansion.map { max(config.minNodeHeight, paddedHeight + $0) },
            imageHeight: imageSize?.height
        )

        guard !topic.collapsed else { return node }
        for (index, child) in topic.children.enumerated() {
            let childBranch = depth == 0 ? index : branchIndex
            node.children.append(
                build(child, depth: depth + 1, branchIndex: childBranch, measurer: measurer,
                      fontSizes: fontSizes, expandedNoteIDs: expandedNoteIDs)
            )
        }
        return node
    }

    private enum Direction {
        case right, left, down, up

        var isHorizontal: Bool { self == .right || self == .left }
        var sign: CGFloat { self == .right || self == .down ? 1 : -1 }

        func breadth(of size: CGSize) -> CGFloat { isHorizontal ? size.height : size.width }
        func length(of size: CGSize) -> CGFloat { isHorizontal ? size.width : size.height }

        func frame(size: CGSize, leading: CGFloat, crossCenter: CGFloat) -> CGRect {
            let mainStart = sign > 0 ? leading : leading - length(of: size)
            let crossStart = crossCenter - breadth(of: size) / 2
            return CGRect(origin: isHorizontal
                ? CGPoint(x: mainStart, y: crossStart)
                : CGPoint(x: crossStart, y: mainStart), size: size)
        }

        func disclosureRect(for frame: CGRect, childCount: Int) -> CGRect {
            let height: CGFloat = 16
            let width = max(height, CGFloat(String(childCount).count) * 7 + 8)
            let clearance: CGFloat = 3.5
            var x = frame.midX - width / 2
            var y = frame.midY - height / 2
            switch self {
            case .right: x = frame.maxX + clearance
            case .left: x = frame.minX - clearance - width
            case .down: y = frame.maxY + clearance
            case .up: y = frame.minY - clearance - height
            }
            return CGRect(x: x, y: y, width: width, height: height)
        }
    }

    private func measureExtent(of node: LayoutNode, direction: Direction, summaryExtents: [UUID: CGFloat] = [:]) {
        for child in node.children {
            measureExtent(of: child, direction: direction, summaryExtents: summaryExtents)
        }
        let selfSummaryExtent = summaryExtents[node.id] ?? 0
        node.extent = max(
            direction.breadth(of: node.size),
            combinedExtent(of: node.children, gap: direction == .down ? config.horizontalGap : config.verticalGap),
            selfSummaryExtent
        )
    }

    private func combinedExtent(of nodes: [LayoutNode], gap: CGFloat? = nil) -> CGFloat {
        nodes.reduce(0) { $0 + $1.extent } + CGFloat(max(0, nodes.count - 1)) * (gap ?? config.verticalGap)
    }

    private func place(
        _ node: LayoutNode,
        leading: CGFloat,
        crossStart: CGFloat,
        direction: Direction,
        into result: inout LayoutResult
    ) {
        var dummy = Set<UUID>()
        let fontSizes = result.fontSizes ?? TopicFontSizes(base: 14)
        place(node, leading: leading, crossStart: crossStart, direction: direction,
              summaries: [], placedSummaryIDs: &dummy, fontSizes: fontSizes,
              measurer: FixedWidthMeasurer(), expandedNoteIDs: nil, into: &result)
    }

    private func place(
        _ node: LayoutNode,
        leading: CGFloat,
        crossStart: CGFloat,
        direction: Direction,
        summaries: [Summary],
        placedSummaryIDs: inout Set<UUID>,
        fontSizes: TopicFontSizes,
        measurer: TextMeasuring,
        expandedNoteIDs: Set<UUID>?,
        into result: inout LayoutResult
    ) {
        let frame = direction.frame(size: node.size, leading: leading, crossCenter: crossStart + node.extent / 2)
        record(node, frame: frame, direction: direction, into: &result)
        var subtreeBounds = frame
        let childLeading = leading + direction.sign * (direction.length(of: node.size) + config.horizontalGap)
        let breadthGap = direction == .down ? config.horizontalGap : config.verticalGap
        var cursor = crossStart + (node.extent - combinedExtent(of: node.children, gap: breadthGap)) / 2

        for child in node.children {
            result.parents[child.id] = node.id
            place(child, leading: childLeading, crossStart: cursor, direction: direction,
                  summaries: summaries, placedSummaryIDs: &placedSummaryIDs,
                  fontSizes: fontSizes, measurer: measurer, expandedNoteIDs: expandedNoteIDs, into: &result)
            subtreeBounds = subtreeBounds.union(child.placedBounds)

            placeReadySummaries(for: node, excludingSelf: true, direction: direction,
                                summaries: summaries, placedSummaryIDs: &placedSummaryIDs,
                                fontSizes: fontSizes, measurer: measurer, expandedNoteIDs: expandedNoteIDs, into: &result)

            let isBreadthY = direction != .down && direction != .up
            let childMax = branchBoundingMax(child: child, summaries: summaries, placedSummaryIDs: placedSummaryIDs, result: result, isBreadthY: isBreadthY)
            cursor = max(cursor + child.extent + breadthGap, childMax + breadthGap)
        }

        node.placedBounds = subtreeBounds
        if result.treePositions != nil { result.subtreeBounds[node.id] = subtreeBounds }
        placeReadySummaries(for: node, excludingSelf: false, direction: direction,
                            summaries: summaries, placedSummaryIDs: &placedSummaryIDs,
                            fontSizes: fontSizes, measurer: measurer, expandedNoteIDs: expandedNoteIDs, into: &result)
    }

    private func placeReadySummaries(
        for node: LayoutNode,
        excludingSelf: Bool,
        direction: Direction,
        summaries: [Summary],
        placedSummaryIDs: inout Set<UUID>,
        fontSizes: TopicFontSizes,
        measurer: TextMeasuring,
        expandedNoteIDs: Set<UUID>?,
        into result: inout LayoutResult
    ) {
        guard placedSummaryIDs.count < summaries.count else { return }
        let nodeIDs = result.treePositions == nil ? collectNodeIDs(of: node) : nil
        for summary in summaries where !placedSummaryIDs.contains(summary.id) {
            if excludingSelf && summary.topicIDs.contains(node.id) { continue }
            if summary.topicIDs.allSatisfy({ result.frames[$0] != nil && contains($0, in: node, positions: result.treePositions, fallback: nodeIDs) }) {
                layoutSingleSummary(summary, fontSizes: fontSizes, measurer: measurer,
                                    expandedNoteIDs: expandedNoteIDs, isLeft: direction == .left, into: &result)
                placedSummaryIDs.insert(summary.id)
            }
        }
    }

    private func placeBalanced(
        _ root: LayoutNode,
        summaries: [Summary],
        fontSizes: TopicFontSizes,
        measurer: TextMeasuring,
        expandedNoteIDs: Set<UUID>?,
        summaryExtents: [UUID: CGFloat],
        into result: inout LayoutResult
    ) {
        let frame = Direction.right.frame(size: root.size, leading: 0, crossCenter: 0)
        record(root, frame: frame, direction: .right, into: &result)
        for child in root.children { measureExtent(of: child, direction: .right, summaryExtents: summaryExtents) }

        let right = root.children.filter { $0.branchIndex.isMultiple(of: 2) }
        let left = root.children.filter { !$0.branchIndex.isMultiple(of: 2) }
        var rightCursor = -combinedExtent(of: right) / 2
        var leftCursor = -combinedExtent(of: left) / 2
        var placedSummaryIDs = Set<UUID>()

        for child in root.children {
            result.parents[child.id] = root.id
            let isRight = child.branchIndex.isMultiple(of: 2)
            let leading = isRight ? frame.maxX + config.horizontalGap : frame.minX - config.horizontalGap
            let crossStart = isRight ? rightCursor : leftCursor
            place(child, leading: leading, crossStart: crossStart, direction: isRight ? .right : .left,
                  summaries: summaries, placedSummaryIDs: &placedSummaryIDs,
                  fontSizes: fontSizes, measurer: measurer, expandedNoteIDs: expandedNoteIDs, into: &result)
            let branchMaxY = branchBoundingMax(child: child, summaries: summaries, placedSummaryIDs: placedSummaryIDs, result: result, isBreadthY: true)
            let nextCursor = max(crossStart + child.extent + config.verticalGap, branchMaxY + config.verticalGap)
            if isRight { rightCursor = nextCursor } else { leftCursor = nextCursor }
        }
    }

    private func placeFishbone(
        _ root: LayoutNode,
        summaries: [Summary],
        fontSizes: TopicFontSizes,
        measurer: TextMeasuring,
        expandedNoteIDs: Set<UUID>?,
        into result: inout LayoutResult
    ) {
        let frame = Direction.right.frame(size: root.size, leading: 0, crossCenter: 0)
        record(root, frame: frame, direction: .right, into: &result)
        let distanceFromSpine = max(frame.height / 2, 24) + config.verticalGap
        var laneStart = frame.maxX + config.horizontalGap

        var lastUpMaxX = frame.maxX
        var lastDownMaxX = frame.maxX
        var placedSummaryIDs = Set<UUID>()

        for child in root.children {
            let isUp = child.branchIndex.isMultiple(of: 2)
            let direction: Direction = isUp ? .up : .down
            measureExtent(of: child, direction: direction)

            let ribMinXRequired = (isUp ? lastUpMaxX : lastDownMaxX) + config.horizontalGap
            laneStart = max(laneStart, ribMinXRequired)

            result.parents[child.id] = root.id
            place(child, leading: direction.sign * distanceFromSpine, crossStart: laneStart, direction: direction,
                  summaries: summaries, placedSummaryIDs: &placedSummaryIDs,
                  fontSizes: fontSizes, measurer: measurer, expandedNoteIDs: expandedNoteIDs, into: &result)
            result.fishboneJoints[child.id] = CGPoint(x: laneStart + child.extent / 2 - config.horizontalGap / 2, y: frame.midY)

            let ribIDs = collectNodeIDs(of: child)
            for summary in summaries where !placedSummaryIDs.contains(summary.id) {
                if summary.topicIDs.allSatisfy({ result.frames[$0] != nil && ribIDs.contains($0) }) {
                    layoutSingleSummary(summary, fontSizes: fontSizes, measurer: measurer,
                                        expandedNoteIDs: expandedNoteIDs, isLeft: false, into: &result)
                    placedSummaryIDs.insert(summary.id)
                }
            }

            var allRibFrames: [CGRect] = []
            for id in ribIDs {
                if let f = result.frames[id] { allRibFrames.append(f) }
            }
            for summary in summaries where placedSummaryIDs.contains(summary.id) {
                if summary.topicIDs.contains(where: { ribIDs.contains($0) }) {
                    if let bf = result.summaryBrackets[summary.id] { allRibFrames.append(bf) }
                    let sumIDs = collectTopicIDs(of: summary.summaryTopic)
                    for sid in sumIDs {
                        if let f = result.frames[sid] { allRibFrames.append(f) }
                    }
                }
            }

            let ribMaxX = allRibFrames.map(\.maxX).max() ?? (laneStart + child.extent)
            let ribMinY = allRibFrames.map(\.minY).min() ?? 0
            let ribMaxY = allRibFrames.map(\.maxY).max() ?? 0

            if isUp {
                lastUpMaxX = max(lastUpMaxX, ribMaxX)
                if ribMaxY >= frame.midY - config.verticalGap {
                    lastDownMaxX = max(lastDownMaxX, ribMaxX)
                }
            } else {
                lastDownMaxX = max(lastDownMaxX, ribMaxX)
                if ribMinY <= frame.midY + config.verticalGap {
                    lastUpMaxX = max(lastUpMaxX, ribMaxX)
                }
            }

            laneStart = max(laneStart + child.extent + config.horizontalGap, (isUp ? lastUpMaxX : lastDownMaxX) + config.horizontalGap)
        }
    }

    private func collectNodeIDs(of node: LayoutNode) -> Set<UUID> {
        var ids = Set<UUID>()
        func visit(_ current: LayoutNode) {
            ids.insert(current.id)
            for child in current.children { visit(child) }
        }
        visit(node)
        return ids
    }

    private func collectTopicIDs(of topic: Topic) -> Set<UUID> {
        var ids = Set<UUID>()
        func visit(_ current: Topic) {
            ids.insert(current.id)
            for child in current.children { visit(child) }
        }
        visit(topic)
        return ids
    }

    private func indexTree(_ root: LayoutNode, summaries: [Summary]) -> [UUID: Int]? {
        var positions: [UUID: Int] = [:]
        var next = 0
        var duplicate = false
        func visit(_ node: LayoutNode) {
            node.treeStart = next
            if positions.updateValue(next, forKey: node.id) != nil { duplicate = true }
            next += 1
            for child in node.children { visit(child) }
            node.treeEnd = next
        }
        visit(root)
        var seen = Set(positions.keys)
        func check(_ topic: Topic) {
            if !seen.insert(topic.id).inserted { duplicate = true }
            for child in topic.children { check(child) }
        }
        for summary in summaries { check(summary.summaryTopic) }
        return duplicate ? nil : positions
    }

    private func contains(_ id: UUID, in node: LayoutNode, positions: [UUID: Int]?, fallback: Set<UUID>?) -> Bool {
        if let positions, let position = positions[id] { return node.treeStart <= position && position < node.treeEnd }
        return fallback?.contains(id) ?? false
    }

    private func branchBoundingMax(
        child: LayoutNode,
        summaries: [Summary],
        placedSummaryIDs: Set<UUID>,
        result: LayoutResult,
        isBreadthY: Bool
    ) -> CGFloat {
        if placedSummaryIDs.isEmpty {
            return isBreadthY ? child.placedBounds.maxY : child.placedBounds.maxX
        }
        let childIDs = result.treePositions == nil ? collectNodeIDs(of: child) : nil
        var maximum = isBreadthY ? child.placedBounds.maxY : child.placedBounds.maxX
        if let childIDs {
            // Repeated IDs require looking up the current frames by ID.
            let frames = childIDs.compactMap { result.frames[$0] }
            maximum = (isBreadthY ? frames.map(\.maxY).max() : frames.map(\.maxX).max()) ?? 0
        }
        for summary in summaries where placedSummaryIDs.contains(summary.id) {
            if summary.topicIDs.contains(where: { contains($0, in: child, positions: result.treePositions, fallback: childIDs) }) {
                if let frame = result.summaryBrackets[summary.id] {
                    maximum = max(maximum, isBreadthY ? frame.maxY : frame.maxX)
                }
                for id in collectTopicIDs(of: summary.summaryTopic) {
                    if let frame = result.frames[id] {
                        maximum = max(maximum, isBreadthY ? frame.maxY : frame.maxX)
                    }
                }
            }
        }
        return maximum
    }

    private func resolveCollisions(into result: inout LayoutResult) {
        let maxPasses = 10
        let rootID = result.order.first
        var childrenByParent: [UUID: [UUID]]?
        for _ in 0..<maxPasses {
            guard let (idA, idB) = CollisionSearch.firstPair(in: result),
                  let frameA = result.frames[idA], let frameB = result.frames[idB] else { break }
            if childrenByParent == nil {
                var map: [UUID: [UUID]] = [:]
                map.reserveCapacity(result.parents.count)
                for (child, parent) in result.parents { map[parent, default: []].append(child) }
                childrenByParent = map
            }
            let branchB = findBranchRoot(for: idB, rootID: rootID, in: result)
            let subtreeB = collectSubtreeAndSummaries(from: branchB, children: childrenByParent ?? [:])

            switch result.structure {
            case .fishbone:
                let shiftX = (frameA.maxX - frameB.minX) + config.horizontalGap
                shiftNodes(ids: subtreeB, dx: shiftX, dy: 0, in: &result)
                if let joint = result.fishboneJoints[branchB] {
                    result.fishboneJoints[branchB] = CGPoint(x: joint.x + shiftX, y: joint.y)
                }
            case .orgChart:
                let shiftX = (frameA.maxX - frameB.minX) + config.horizontalGap
                shiftNodes(ids: subtreeB, dx: shiftX, dy: 0, in: &result)
            case .logicRight, .logicBalanced:
                let shiftY = (frameA.maxY - frameB.minY) + config.verticalGap
                shiftNodes(ids: subtreeB, dx: 0, dy: shiftY, in: &result)
            }
        }
    }

    private func findBranchRoot(for id: UUID, rootID: UUID?, in result: LayoutResult) -> UUID {
        var current = id
        while let parent = result.parents[current], parent != rootID {
            current = parent
        }
        return current
    }

    private func collectSubtreeAndSummaries(from root: UUID, children: [UUID: [UUID]]) -> Set<UUID> {
        var subtree: Set<UUID> = [root]
        var queue = [root]
        var index = 0
        while index < queue.count {
            let current = queue[index]
            index += 1
            for child in children[current, default: []] where subtree.insert(child).inserted {
                queue.append(child)
            }
        }
        return subtree
    }

    private func shiftNodes(ids: Set<UUID>, dx: CGFloat, dy: CGFloat, in result: inout LayoutResult) {
        for id in ids {
            if let f = result.frames[id] {
                result.frames[id] = f.offsetBy(dx: dx, dy: dy)
            }
            if let d = result.topicDisclosures[id] {
                result.topicDisclosures[id] = LayoutResult.TopicDisclosure(
                    rect: d.rect.offsetBy(dx: dx, dy: dy),
                    hiddenChildCount: d.hiddenChildCount
                )
            }
            if let b = result.summaryBrackets[id] {
                result.summaryBrackets[id] = b.offsetBy(dx: dx, dy: dy)
            }
        }
    }

    private func record(_ node: LayoutNode, frame: CGRect, direction: Direction, into result: inout LayoutResult) {
        result.frames[node.id] = frame
        result.depths[node.id] = node.depth
        result.branchIndices[node.id] = node.branchIndex
        result.order.append(node.id)
        if node.hasNote { result.topicsWithNotes.insert(node.id) }
        result.notePreviews[node.id] = node.notePreview
        if let h = node.imageHeight {
            result.imageHeights[node.id] = h
        }
        if node.childCount > 0 {
            result.topicDisclosures[node.id] = LayoutResult.TopicDisclosure(
                rect: direction.disclosureRect(for: frame, childCount: node.childCount),
                hiddenChildCount: node.children.isEmpty ? node.childCount : 0
            )
        }
    }

    private func union<S: Sequence>(of rects: S) -> CGRect where S.Element == CGRect {
        var result: CGRect?
        for rect in rects {
            result = result.map { $0.union(rect) } ?? rect
        }
        return result ?? .zero
    }
}
