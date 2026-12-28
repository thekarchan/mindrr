import CoreGraphics
import CoreText
import Foundation
import ImageIO

/// Draws a laid-out sheet into a Core Graphics context.
///
/// The context is expected to be in **layout space**: origin at the top-left of
/// `LayoutResult.bounds`, y growing downward. Callers (the on-screen view, the PNG
/// exporter) apply zoom and translation before calling `draw`.
///
/// The renderer is intentionally stateless so it can run on a background thread and be
/// exercised by golden-image tests without an app running.
public struct MindMapRenderer {
    public var theme: Theme
    public var config: LayoutConfig
    public var fontName: String?
    public var resources: [String: Data]

    public init(
        theme: Theme,
        config: LayoutConfig = LayoutConfig(),
        fontName: String? = nil,
        resources: [String: Data] = [:]
    ) {
        self.theme = theme
        self.config = config
        self.fontName = fontName ?? theme.fontName
        self.resources = resources
    }

    public func draw(sheet: Sheet, layout: LayoutResult, in ctx: CGContext) {
        draw(sheet: sheet, layout: layout, selectedTopicIDs: [], hiddenTextTopicIDs: [], selectedRelationshipID: nil, in: ctx)
    }

    /// Resolves the hierarchical font size for a topic note based on the topic's title font size.
    public static func noteFontSize(forTitleSize fontSize: CGFloat) -> CGFloat {
        if fontSize >= 19 {
            return max(11, fontSize - 5)
        } else if fontSize >= 15 {
            return max(10, fontSize - 4)
        } else {
            return max(9, fontSize - 3)
        }
    }

    /// Renders the sheet into a Core Graphics context with optional selection highlights,
    /// relationship arrows, summary brackets, and selective text suppression for active inline editors.
    /// A live canvas can supply decoded marker images to keep panning and zooming free of image decoding.
    /// Expanded branch controls are opt-in so static images show only folded counts.
    public func draw(
        sheet: Sheet,
        layout: LayoutResult,
        includedTopicIDs: Set<UUID>? = nil,
        selectedTopicIDs: Set<UUID> = [],
        hiddenTextTopicIDs: Set<UUID> = [],
        selectedRelationshipID: UUID? = nil,
        editingRelationshipID: UUID? = nil,
        hoveredTopicID: UUID? = nil,
        hoveredNoteDisclosureID: UUID? = nil,
        showsExpandedTopicControls: Bool = false,
        markerImage: ((UUID) -> CGImage?)? = nil,
        resourceImage: ((String) -> CGImage?)? = nil,
        in ctx: CGContext
    ) {
        draw(
            sheet: sheet, layout: layout, topics: sheet.outlinedTopics(), preparedText: [:],
            hitIndex: nil,
            includedTopicIDs: includedTopicIDs,
            selectedTopicIDs: selectedTopicIDs, hiddenTextTopicIDs: hiddenTextTopicIDs,
            selectedRelationshipID: selectedRelationshipID, editingRelationshipID: editingRelationshipID,
            hoveredTopicID: hoveredTopicID, hoveredNoteDisclosureID: hoveredNoteDisclosureID,
            showsExpandedTopicControls: showsExpandedTopicControls,
            markerImage: markerImage, resourceImage: resourceImage, in: ctx
        )
    }

    /// Lets a live canvas retain shaped text between draws of the same document layout.
    public struct DrawingSnapshot {
        fileprivate let sheet: Sheet
        fileprivate let layout: LayoutResult
        fileprivate let topics: [UUID: OutlinedTopic]
        fileprivate let hitIndex: TopicHitIndex
        fileprivate var text: [UUID: PreparedTopicText] = [:]
        fileprivate var textRecency: [UUID] = []
        fileprivate var textBounds: CGRect = .null
        fileprivate var textStyle: TextStyle?

        fileprivate init(sheet: Sheet, layout: LayoutResult, hitIndex: TopicHitIndex? = nil) {
            self.sheet = sheet
            self.layout = layout
            self.topics = sheet.outlinedTopics()
            self.hitIndex = hitIndex ?? TopicHitIndex(layout: layout)
        }

        /// Reuses cached shaped text for topics whose content, frame, and preview are unchanged.
        public func updating(
            sheet newSheet: Sheet,
            layout newLayout: LayoutResult,
            hitIndex: TopicHitIndex? = nil,
            using renderer: MindMapRenderer
        ) -> DrawingSnapshot {
            var updated = DrawingSnapshot(sheet: newSheet, layout: newLayout, hitIndex: hitIndex)
            let style = renderer.textStyle
            guard textStyle == style, !text.isEmpty else { return updated }
            let oldSummaries = layout.summaryTopicIDs
            let newSummaries = newLayout.summaryTopicIDs
            var reused: [UUID: PreparedTopicText] = [:]
            reused.reserveCapacity(min(text.count, newLayout.frames.count))
            var recency: [UUID] = []
            recency.reserveCapacity(textRecency.count)
            for id in textRecency {
                guard let prepared = text[id],
                      let oldFrame = layout.frames[id], let newFrame = newLayout.frames[id], oldFrame == newFrame,
                      let oldTopic = topics[id]?.topic, let newTopic = updated.topics[id]?.topic,
                      oldTopic.styledTitle == newTopic.styledTitle,
                      oldTopic.note == newTopic.note,
                      oldTopic.style == newTopic.style,
                      oldTopic.markers == newTopic.markers,
                      oldTopic.image == newTopic.image,
                      oldTopic.textAlignment == newTopic.textAlignment,
                      layout.depths[id] == newLayout.depths[id],
                      layout.notePreviews[id] == newLayout.notePreviews[id],
                      oldSummaries.contains(id) == newSummaries.contains(id) else { continue }
                reused[id] = prepared
                recency.append(id)
            }
            updated.text = reused
            updated.textRecency = recency
            updated.textStyle = style
            return updated
        }

        /// Keeps a bounded set of recently visible text so reversing a pan does not reshape it all.
        public mutating func prepareText(
            in clip: CGRect,
            using renderer: MindMapRenderer,
            measurer: TextMeasuring? = nil
        ) {
            let visible = clip.insetBy(dx: -22, dy: -22)
            guard !visible.isEmpty, visible.width.isFinite, visible.height.isFinite else { return }
            let style = renderer.textStyle
            let reusesText = textStyle == style
            guard !reusesText || visible != textBounds else { return }
            let background = renderer.contrastBackground(for: sheet)
            let summaries = layout.summaryTopicIDs
            let sharedMeasurer: TextMeasuring = measurer ?? CoreTextMeasurer(fontName: renderer.fontName)
            var next: [UUID: PreparedTopicText] = [:]
            var visibleIDs: [UUID] = []
            let candidates = hitIndex.topicsIntersecting(visible)
            next.reserveCapacity(min(candidates.count, 1_024))
            visibleIDs.reserveCapacity(min(candidates.count, 1_024))
            for id in candidates {
                guard let frame = layout.frames[id], let topic = topics[id]?.topic else { continue }
                next[id] = (reusesText ? text[id] : nil) ?? renderer.prepareTopicText(
                    for: topic, frame: frame, layout: layout,
                    isSummary: summaries.contains(id), canvasBackground: background, measurer: sharedMeasurer
                )
                visibleIDs.append(id)
                if next.count == 1_024 { break }
            }
            var retainedIDs: [UUID] = []
            if reusesText {
                for id in textRecency.reversed() where next[id] == nil {
                    guard next.count < 1_536 else { break }
                    guard let prepared = text[id] else { continue }
                    next[id] = prepared
                    retainedIDs.append(id)
                }
            }
            text = next
            textRecency = retainedIDs.reversed() + visibleIDs
            textBounds = visible
            textStyle = style
        }
    }

    fileprivate struct TextStyle: Equatable {
        let theme: Theme
        let config: LayoutConfig
        let fontName: String?
    }

    private var textStyle: TextStyle {
        TextStyle(theme: theme, config: config, fontName: fontName)
    }

    /// Binds render input to one layout so changing the sheet or its theme discards the previous text.
    public func drawingSnapshot(sheet: Sheet, layout: LayoutResult, hitIndex: TopicHitIndex? = nil) -> DrawingSnapshot {
        DrawingSnapshot(sheet: sheet, layout: layout, hitIndex: hitIndex)
    }

    /// Draws the prepared viewport while keeping selection, hover and the editor overlay independent.
    public func draw(
        _ snapshot: DrawingSnapshot, selectedTopicIDs: Set<UUID> = [], hiddenTextTopicIDs: Set<UUID> = [],
        selectedRelationshipID: UUID? = nil, editingRelationshipID: UUID? = nil, relationshipPreview: Relationship? = nil,
        hoveredTopicID: UUID? = nil,
        hoveredNoteDisclosureID: UUID? = nil, showsExpandedTopicControls: Bool = false,
        markerImage: ((UUID) -> CGImage?)? = nil,
        resourceImage: ((String) -> CGImage?)? = nil,
        in ctx: CGContext
    ) {
        draw(
            sheet: snapshot.sheet, layout: snapshot.layout, topics: snapshot.topics,
            preparedText: snapshot.textStyle == textStyle ? snapshot.text : [:],
            hitIndex: snapshot.hitIndex,
            relationshipPreview: relationshipPreview,
            selectedTopicIDs: selectedTopicIDs, hiddenTextTopicIDs: hiddenTextTopicIDs,
            selectedRelationshipID: selectedRelationshipID, editingRelationshipID: editingRelationshipID,
            hoveredTopicID: hoveredTopicID, hoveredNoteDisclosureID: hoveredNoteDisclosureID,
            showsExpandedTopicControls: showsExpandedTopicControls,
            markerImage: markerImage, resourceImage: resourceImage, in: ctx
        )
    }

    private func contrastBackground(for sheet: Sheet) -> CGColor {
        let background = HexColor.cgColor(theme.backgroundHex) ?? TopicColors.white
        // Transparent exports still use the document's colors as the contrast reference.
        return background.alpha == 0 ? HexColor.cgColor(sheet.theme.backgroundHex) ?? background : background
    }

    private func draw(
        sheet: Sheet, layout: LayoutResult, topics: [UUID: OutlinedTopic], preparedText: [UUID: PreparedTopicText],
        hitIndex: TopicHitIndex?,
        includedTopicIDs: Set<UUID>? = nil,
        relationshipPreview: Relationship? = nil,
        selectedTopicIDs: Set<UUID>, hiddenTextTopicIDs: Set<UUID>, selectedRelationshipID: UUID?,
        editingRelationshipID: UUID? = nil, hoveredTopicID: UUID?, hoveredNoteDisclosureID: UUID?,
        showsExpandedTopicControls: Bool,
        markerImage: ((UUID) -> CGImage?)?,
        resourceImage: ((String) -> CGImage?)?,
        in ctx: CGContext
    ) {
        drawBackground(in: ctx)
        ctx.saveGState()
        clipOutsideNodes(topics: topics, layout: layout, hitIndex: hitIndex, includedTopicIDs: includedTopicIDs, in: ctx)
        drawBranches(layout: layout, includedTopicIDs: includedTopicIDs, selectedTopicIDs: selectedTopicIDs, in: ctx)
        drawSummaries(sheet: sheet, layout: layout, includedTopicIDs: includedTopicIDs, selectedTopicIDs: selectedTopicIDs, in: ctx)
        ctx.restoreGState()
        drawNodes(
            topics: topics,
            preparedText: preparedText,
            layout: layout,
            hitIndex: hitIndex,
            includedTopicIDs: includedTopicIDs,
            selectedTopicIDs: selectedTopicIDs,
            hiddenTextTopicIDs: hiddenTextTopicIDs,
            summaryTopicIDs: layout.summaryTopicIDs,
            hoveredTopicID: hoveredTopicID,
            hoveredNoteDisclosureID: hoveredNoteDisclosureID,
            showsExpandedTopicControls: showsExpandedTopicControls,
            markerIcons: sheet.markerIcons ?? [:],
            markerImage: markerImage,
            resourceImage: resourceImage,
            canvasBackground: contrastBackground(for: sheet),
            in: ctx
        )
        drawRelationships(sheet: sheet, layout: layout, includedTopicIDs: includedTopicIDs,
                          selectedRelationshipID: selectedRelationshipID,
                          editingRelationshipID: editingRelationshipID, preview: relationshipPreview, in: ctx)
    }

    // MARK: - Layers

    private func drawSummaries(
        sheet: Sheet,
        layout: LayoutResult,
        includedTopicIDs: Set<UUID>?,
        selectedTopicIDs: Set<UUID>,
        in ctx: CGContext
    ) {
        guard !sheet.summaries.isEmpty else { return }
        let visibleBounds = ctx.boundingBoxOfClipPath.insetBy(dx: -16, dy: -16)

        let bracketColor = HexColor.cgColor(sheet.theme.selectionColorHex) ?? CGColor(red: 0.20, green: 0.45, blue: 0.90, alpha: 1)
        ctx.setStrokeColor(bracketColor)
        ctx.setLineWidth(2.0)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        for summary in sheet.summaries {
            if let includedTopicIDs {
                guard includedTopicIDs.contains(summary.summaryTopic.id),
                      summary.topicIDs.contains(where: { includedTopicIDs.contains($0) }) else { continue }
            }
            guard let bracketRect = layout.summaryBrackets[summary.id],
                  let summaryFrame = layout.frames[summary.summaryTopic.id],
                  bracketRect.union(summaryFrame).intersects(visibleBounds) else { continue }

            let endOutset = selectedTopicIDs.contains(summary.summaryTopic.id) ? BranchGeometry.selectionOutset : 0
            let path = Self.summaryBracketPath(
                bracketRect: bracketRect,
                summaryFrame: summaryFrame,
                endOutset: endOutset
            )
            ctx.addPath(path)
            ctx.strokePath()
        }
    }

    /// Constructs the curved curly bracket path uniting a group of topics with rounded corners and an elegant center cusp.
    public static func summaryBracketPath(
        bracketRect: CGRect,
        summaryFrame: CGRect,
        endOutset: CGFloat = 0
    ) -> CGPath {
        let isRight = summaryFrame.minX >= bracketRect.minX
        let x = isRight ? (bracketRect.maxX - 2) : (bracketRect.minX + 2)
        let top = bracketRect.minY + 2
        let bottom = bracketRect.maxY - 2
        let midY = (top + bottom) / 2
        let height = abs(bottom - top)
        let hookLength: CGFloat = isRight ? 8 : -8

        let r: CGFloat = min(8, height * 0.18)
        let cuspW: CGFloat = (isRight ? 1 : -1) * min(6, max(3, r * 0.75))

        let path = CGMutablePath()

        // 1. Top hook: starts at (x - hookLength, top), rounds into vertical line at x
        path.move(to: CGPoint(x: x - hookLength, y: top))
        path.addArc(tangent1End: CGPoint(x: x, y: top), tangent2End: CGPoint(x: x, y: midY), radius: r)

        // 2. Upper vertical down to center cusp
        if (top + r) < (midY - r) {
            path.addLine(to: CGPoint(x: x, y: midY - r))
        }
        path.addCurve(
            to: CGPoint(x: x + cuspW, y: midY),
            control1: CGPoint(x: x, y: midY - r * 0.4),
            control2: CGPoint(x: x + cuspW * 0.6, y: midY)
        )

        // 3. Lower curve from center cusp down to lower vertical
        path.addCurve(
            to: CGPoint(x: x, y: midY + r),
            control1: CGPoint(x: x + cuspW * 0.6, y: midY),
            control2: CGPoint(x: x, y: midY + r * 0.4)
        )
        if (midY + r) < (bottom - r) {
            path.addLine(to: CGPoint(x: x, y: bottom - r))
        }

        // 4. Bottom hook: rounds from vertical line at x to (x - hookLength, bottom)
        path.addArc(tangent1End: CGPoint(x: x, y: bottom), tangent2End: CGPoint(x: x - hookLength, y: bottom), radius: r)
        path.addLine(to: CGPoint(x: x - hookLength, y: bottom))

        // 5. Connector from cusp to summary topic (inset by 1pt for the 2pt round line cap)
        let cuspX = x + cuspW
        let targetX = isRight ? (summaryFrame.minX - endOutset - 1) : (summaryFrame.maxX + endOutset + 1)
        if isRight ? (targetX > cuspX) : (targetX < cuspX) {
            path.move(to: CGPoint(x: cuspX, y: midY))
            path.addLine(to: CGPoint(x: targetX, y: midY))
        }

        return path
    }

    private func drawRelationships(
        sheet: Sheet,
        layout: LayoutResult,
        includedTopicIDs: Set<UUID>?,
        selectedRelationshipID: UUID?,
        editingRelationshipID: UUID? = nil,
        preview: Relationship?,
        in ctx: CGContext
    ) {
        guard !sheet.relationships.isEmpty else { return }

        let canvas = HexColor.cgColor(sheet.theme.backgroundHex) ?? TopicColors.white
        let foreground = HexColor.cgColor(sheet.theme.textHex) ?? CGColor(gray: 0.1, alpha: 1)
        // A low-contrast surface stays in the canvas palette while the outline identifies the link.
        let anchorSurface = SRGB(foreground).over(SRGB(canvas), alpha: 0.14)
        let anchorFill = CGColor(srgbRed: anchorSurface.red, green: anchorSurface.green, blue: anchorSurface.blue, alpha: 1)

        let visibleBounds = ctx.boundingBoxOfClipPath.insetBy(dx: -40, dy: -40)
        for relationship in sheet.relationships {
            let rel = preview?.id == relationship.id ? preview ?? relationship : relationship
            if let includedTopicIDs {
                guard includedTopicIDs.contains(rel.from), includedTopicIDs.contains(rel.to) else { continue }
            }
            guard let geometry = Self.relationshipGeometry(for: rel, in: layout) else { continue }
            let path = geometry.path
            guard path.boundingBoxOfPath.insetBy(dx: -32, dy: -32).intersects(visibleBounds) else { continue }
            let p1 = geometry.start
            let p2 = geometry.end

            let isSelected = (selectedRelationshipID == rel.id)
            let color = rel.colorHex.flatMap { HexColor.cgColor($0) }
                ?? HexColor.cgColor(sheet.theme.selectionColorHex)
                ?? CGColor(red: 0.20, green: 0.55, blue: 0.90, alpha: 1)

            ctx.saveGState()

            // If selected: draw translucent halo highlight behind the line
            if isSelected {
                ctx.saveGState()
                ctx.setStrokeColor(color.copy(alpha: 0.25) ?? color)
                ctx.setLineWidth(8)
                ctx.setLineCap(.round)
                ctx.addPath(path)
                ctx.strokePath()
                ctx.restoreGState()
            }

            // Stroke the line
            ctx.setStrokeColor(color)
            ctx.setLineWidth(2.0)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            ctx.setLineDash(phase: 0, lengths: [5, 4])

            ctx.addPath(path)
            ctx.strokePath()

            // Draw the start anchor over the line with its relationship-colored outline.
            ctx.saveGState()
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.setFillColor(anchorFill)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(1.5)
            let anchorRect = CGRect(x: p1.x - 3.5, y: p1.y - 3.5, width: 7, height: 7)
            ctx.fillEllipse(in: anchorRect)
            ctx.strokeEllipse(in: anchorRect)
            ctx.restoreGState()

            // Draw arrow head at p2
            let control = geometry.control2 == p2
                ? Self.edgePointOutside(p2, on: geometry.toSide)
                : geometry.control2
            Self.drawArrowHead(at: p2, control: control, color: color, in: ctx)

            // Draw label if present and not currently being edited inline
            if rel.id != editingRelationshipID,
               let label = rel.label?.plain, !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                drawRelationshipLabel(
                    label, geometry: geometry, theme: sheet.theme, lineColor: color, in: ctx
                )
            }

            ctx.restoreGState()
        }
    }

    /// Draws a directional arrowhead at a relationship endpoint aligned to the tangent vector.
    public static func drawArrowHead(at endPoint: CGPoint, control: CGPoint, color: CGColor, in ctx: CGContext) {
        let dx = endPoint.x - control.x
        let dy = endPoint.y - control.y
        var angle = atan2(dy, dx)
        if dx == 0 && dy == 0 { angle = 0 }

        let arrowLength: CGFloat = 9
        let arrowWidth: CGFloat = 6

        let p1 = endPoint
        let p2 = CGPoint(
            x: endPoint.x - arrowLength * cos(angle) + arrowWidth * sin(angle),
            y: endPoint.y - arrowLength * sin(angle) - arrowWidth * cos(angle)
        )
        let p3 = CGPoint(
            x: endPoint.x - arrowLength * cos(angle) - arrowWidth * sin(angle),
            y: endPoint.y - arrowLength * sin(angle) + arrowWidth * cos(angle)
        )

        ctx.saveGState()
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.setFillColor(color)
        let arrowPath = CGMutablePath()
        arrowPath.move(to: p1)
        arrowPath.addLine(to: p2)
        arrowPath.addLine(to: p3)
        arrowPath.closeSubpath()
        ctx.addPath(arrowPath)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private static func edgePointOutside(_ point: CGPoint, on side: RelationshipSide) -> CGPoint {
        let outward = RelationshipGeometry.outwardDirection(for: side)
        return CGPoint(x: point.x + outward.dx, y: point.y + outward.dy)
    }

    private func drawRelationshipLabel(
        _ label: String,
        geometry: RelationshipGeometry,
        theme: Theme,
        lineColor: CGColor,
        in ctx: CGContext
    ) {
        let textColor = HexColor.cgColor(theme.textHex) ?? CGColor(gray: 0.1, alpha: 1)
        let text = AttributedText.make(RichText(label), fontSize: 11, defaultColor: textColor, fontName: fontName)
        let line = CTLineCreateWithAttributedString(text)
        let inkBounds = CoreTextBlock.inkBounds(of: line)
        let badgeRect = Self.relationshipBadgeRect(for: line, centeredAt: geometry.midpoint)

        ctx.saveGState()
        ctx.setLineDash(phase: 0, lengths: [])
        let bg = HexColor.cgColor(theme.backgroundHex) ?? CGColor(gray: 1, alpha: 1)
        ctx.setFillColor(bg)
        let badgePath = CGPath(roundedRect: badgeRect, cornerWidth: 4, cornerHeight: 4, transform: nil)
        ctx.addPath(badgePath)
        ctx.fillPath()

        ctx.setStrokeColor(lineColor)
        ctx.setLineWidth(1)
        ctx.addPath(badgePath)
        ctx.strokePath()

        ctx.translateBy(x: badgeRect.midX - inkBounds.midX, y: badgeRect.midY + inkBounds.midY)
        ctx.scaleBy(x: 1.0, y: -1.0)
        ctx.textMatrix = .identity
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    /// Determines which side of a topic the incoming branch line connects to.
    public static func branchSide(of topicID: UUID, in layout: LayoutResult) -> RelationshipSide? {
        if layout.summaryTopicIDs.contains(topicID) || layout.summaryBrackets.keys.contains(where: { layout.parents[$0] == topicID }) {
            guard let topicFrame = layout.frames[topicID] else { return nil }
            if let summaryID = layout.parents.first(where: { $0.value == topicID && layout.summaryBrackets[$0.key] != nil })?.key,
               let bracket = layout.summaryBrackets[summaryID] {
                return topicFrame.midX >= bracket.midX ? .left : .right
            }
            return topicFrame.midX >= 0 ? .left : .right
        }
        guard let parentID = layout.parents[topicID],
              let parent = layout.frames[parentID],
              let child = layout.frames[topicID] else {
            return nil
        }
        let vertical = layout.structure == .orgChart || layout.structure == .fishbone
        if vertical {
            return child.midY >= parent.midY ? .top : .bottom
        } else {
            return child.midX >= parent.midX ? .left : .right
        }
    }

    /// Available relationship connection sides for a topic, excluding the side where its branch line connects.
    public static func candidateRelationshipSides(for topicID: UUID, in layout: LayoutResult) -> [RelationshipSide] {
        let branch = branchSide(of: topicID, in: layout)
        let all: [RelationshipSide] = [.top, .bottom, .left, .right]
        if let branch {
            return all.filter { $0 != branch }
        } else {
            return all
        }
    }

    /// Computes the midpoint of a specified side of a rectangle.
    public static func edgeMidpoint(of rect: CGRect, side: RelationshipSide) -> CGPoint {
        switch side {
        case .top: return CGPoint(x: rect.midX, y: rect.minY)
        case .bottom: return CGPoint(x: rect.midX, y: rect.maxY)
        case .left: return CGPoint(x: rect.minX, y: rect.midY)
        case .right: return CGPoint(x: rect.maxX, y: rect.midY)
        }
    }

    /// Computes the midpoint along a relationship line, used for badge positioning and inline editor alignment.
    public static func relationshipMidpoint(
        from fromFrame: CGRect,
        to toFrame: CGRect,
        lineStyle: RelationshipLineStyle = .curve,
        controlOffset: CGSize? = nil,
        fromSide: RelationshipSide? = nil,
        toSide: RelationshipSide? = nil,
        layout: LayoutResult? = nil,
        fromID: UUID? = nil,
        toID: UUID? = nil
    ) -> CGPoint {
        resolvedRelationshipGeometry(
            from: fromFrame, to: toFrame, lineStyle: lineStyle, fromSide: fromSide, toSide: toSide,
            fromControlOffset: controlOffset, toControlOffset: controlOffset,
            layout: layout, fromID: fromID, toID: toID
        ).midpoint
    }

    /// Computes the layout-space badge rectangle for a relationship label so the canvas inline editor aligns seamlessly with rendered output.
    public static func relationshipLabelRect(
        for label: String?,
        from fromFrame: CGRect,
        to toFrame: CGRect,
        lineStyle: RelationshipLineStyle = .curve,
        controlOffset: CGSize? = nil,
        fontName: String? = nil,
        fromSide: RelationshipSide? = nil,
        toSide: RelationshipSide? = nil,
        layout: LayoutResult? = nil,
        fromID: UUID? = nil,
        toID: UUID? = nil
    ) -> CGRect {
        let midPt = relationshipMidpoint(
            from: fromFrame, to: toFrame, lineStyle: lineStyle, controlOffset: controlOffset,
            fromSide: fromSide, toSide: toSide, layout: layout, fromID: fromID, toID: toID
        )
        return relationshipLabelRect(for: label, centeredAt: midPt, fontName: fontName)
    }

    /// Uses the resolved curve midpoint for both draft and committed labels.
    public static func relationshipLabelRect(for label: String?, geometry: RelationshipGeometry, fontName: String?) -> CGRect {
        relationshipLabelRect(for: label, centeredAt: geometry.midpoint, fontName: fontName)
    }

    private static func relationshipLabelRect(for label: String?, centeredAt midPt: CGPoint, fontName: String?) -> CGRect {
        guard let label, !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return CGRect(x: midPt.x - 32, y: midPt.y - 10, width: 64, height: 20)
        }
        let text = AttributedText.make(RichText(label), fontSize: 11, defaultColor: CGColor(gray: 0.1, alpha: 1), fontName: fontName)
        return relationshipBadgeRect(for: CTLineCreateWithAttributedString(text), centeredAt: midPt)
    }

    private static func relationshipBadgeRect(for line: CTLine, centeredAt center: CGPoint) -> CGRect {
        let textBounds = CTLineGetBoundsWithOptions(line, [])
        let inkBounds = CoreTextBlock.inkBounds(of: line)
        let width = ceil(max(textBounds.width, inkBounds.width)) + 12
        let height = max(18, ceil(max(textBounds.height, inkBounds.height)) + 6)
        return CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
    }

    public static func relationshipPath(
        from fromFrame: CGRect,
        to toFrame: CGRect,
        lineStyle: RelationshipLineStyle = .curve,
        controlOffset: CGSize? = nil,
        fromSide: RelationshipSide? = nil,
        toSide: RelationshipSide? = nil,
        layout: LayoutResult? = nil,
        fromID: UUID? = nil,
        toID: UUID? = nil
    ) -> (path: CGPath, start: CGPoint, end: CGPoint, control1: CGPoint, control2: CGPoint) {
        let geometry = resolvedRelationshipGeometry(
            from: fromFrame, to: toFrame, lineStyle: lineStyle,
            fromSide: fromSide, toSide: toSide,
            fromControlOffset: controlOffset, toControlOffset: controlOffset,
            layout: layout, fromID: fromID, toID: toID
        )
        return (geometry.path, geometry.start, geometry.end, geometry.control1, geometry.control2)
    }

    /// Resolves the document's attachments against the current topic frames so the canvas and exports agree.
    public static func relationshipGeometry(for relationship: Relationship, in layout: LayoutResult) -> RelationshipGeometry? {
        guard let from = layout.frames[relationship.from], let to = layout.frames[relationship.to] else { return nil }
        return resolvedRelationshipGeometry(
            from: from, to: to, fromSide: relationship.fromSide, toSide: relationship.toSide,
            fromEdgeFraction: relationship.fromEdgeFraction, toEdgeFraction: relationship.toEdgeFraction,
            fromControlOffset: relationship.fromControlOffset ?? relationship.controlOffset,
            toControlOffset: relationship.toControlOffset ?? relationship.controlOffset,
            layout: layout, fromID: relationship.from, toID: relationship.to
        )
    }

    private static func resolvedRelationshipGeometry(
        from fromFrame: CGRect,
        to toFrame: CGRect,
        lineStyle: RelationshipLineStyle = .curve,
        fromSide: RelationshipSide? = nil,
        toSide: RelationshipSide? = nil,
        fromEdgeFraction: CGFloat? = nil,
        toEdgeFraction: CGFloat? = nil,
        fromControlOffset: CGSize? = nil,
        toControlOffset: CGSize? = nil,
        layout: LayoutResult? = nil,
        fromID: UUID? = nil,
        toID: UUID? = nil
    ) -> RelationshipGeometry {
        let dy = toFrame.midY - fromFrame.midY
        let isSameColumn = abs(fromFrame.minX - toFrame.minX) < 120 || abs(fromFrame.maxX - toFrame.maxX) < 120
        let isLeft = fromFrame.maxX < 0 && toFrame.maxX < 0

        let resolvedToSide: RelationshipSide
        if let toSide {
            resolvedToSide = toSide
        } else if isSameColumn && abs(dy) > 20 {
            resolvedToSide = isLeft ? .left : .right
        } else {
            resolvedToSide = nearestRelationshipSide(
                for: toID, frame: toFrame, toward: CGPoint(x: fromFrame.midX, y: fromFrame.midY),
                in: layout, fallback: isLeft ? .left : .right
            )
        }

        let end = RelationshipGeometry.edgePoint(in: toFrame, side: resolvedToSide, fraction: toEdgeFraction)

        let resolvedFromSide: RelationshipSide
        if let fromSide {
            resolvedFromSide = fromSide
        } else if isSameColumn && abs(dy) > 20 {
            resolvedFromSide = isLeft ? .left : .right
        } else {
            resolvedFromSide = nearestRelationshipSide(
                for: fromID, frame: fromFrame, toward: end,
                in: layout, fallback: isLeft ? .left : .right
            )
        }

        let start = RelationshipGeometry.edgePoint(in: fromFrame, side: resolvedFromSide, fraction: fromEdgeFraction)

        let distance = hypot(end.x - start.x, end.y - start.y)
        let tangentLength = resolvedFromSide == resolvedToSide && (resolvedFromSide == .left || resolvedFromSide == .right)
            ? max(40, abs(dy) * 0.45)
            : max(28, distance * 0.40)

        func control(at point: CGPoint, side: RelationshipSide, offset: CGSize?) -> CGPoint {
            let outward = RelationshipGeometry.outwardDirection(for: side)
            return CGPoint(x: point.x + outward.dx * tangentLength + (offset?.width ?? 0),
                           y: point.y + outward.dy * tangentLength + (offset?.height ?? 0))
        }

        if lineStyle == .straight {
            let midpoint = CGPoint(x: (start.x + end.x) / 2 + (fromControlOffset?.width ?? 0),
                                   y: (start.y + end.y) / 2 + (fromControlOffset?.height ?? 0))
            return RelationshipGeometry(start: start, end: end, control1: midpoint, control2: midpoint,
                                        fromSide: resolvedFromSide, toSide: resolvedToSide, lineStyle: lineStyle)
        }
        return RelationshipGeometry(
            start: start, end: end,
            control1: control(at: start, side: resolvedFromSide, offset: fromControlOffset),
            control2: control(at: end, side: resolvedToSide, offset: toControlOffset),
            fromSide: resolvedFromSide, toSide: resolvedToSide, lineStyle: lineStyle
        )
    }

    public static func distanceToRelationship(
        point: CGPoint,
        from fromFrame: CGRect,
        to toFrame: CGRect,
        lineStyle: RelationshipLineStyle,
        controlOffset: CGSize?,
        fromSide: RelationshipSide? = nil,
        toSide: RelationshipSide? = nil,
        layout: LayoutResult? = nil,
        fromID: UUID? = nil,
        toID: UUID? = nil
    ) -> CGFloat {
        let geometry = resolvedRelationshipGeometry(
            from: fromFrame, to: toFrame, lineStyle: lineStyle, fromSide: fromSide, toSide: toSide,
            fromControlOffset: controlOffset, toControlOffset: controlOffset,
            layout: layout, fromID: fromID, toID: toID
        )
        return (0...20).map {
            let sample = geometry.point(at: CGFloat($0) / 20)
            return hypot(point.x - sample.x, point.y - sample.y)
        }.min() ?? .greatestFiniteMagnitude
    }

    /// Picks the nearest candidate relationship edge on `frame` toward `target`.
    public static func nearestRelationshipSide(
        for topicID: UUID?,
        frame: CGRect,
        toward target: CGPoint,
        in layout: LayoutResult?,
        fallback: RelationshipSide = .right
    ) -> RelationshipSide {
        let candidates: [RelationshipSide]
        if let topicID, let layout {
            candidates = candidateRelationshipSides(for: topicID, in: layout)
        } else if frame.midX > 0 {
            candidates = [.top, .right, .bottom]
        } else if frame.midX < 0 {
            candidates = [.top, .left, .bottom]
        } else {
            candidates = [.top, .bottom, .left, .right]
        }
        return candidates.min(by: { s1, s2 in
            let p1 = edgeMidpoint(of: frame, side: s1)
            let p2 = edgeMidpoint(of: frame, side: s2)
            return hypot(p1.x - target.x, p1.y - target.y) < hypot(p2.x - target.x, p2.y - target.y)
        }) ?? fallback
    }

    private func drawBackground(in ctx: CGContext) {
        let clip = ctx.boundingBoxOfClipPath
        guard clip.width.isFinite, clip.height.isFinite, !clip.isEmpty else { return }
        ctx.setFillColor(HexColor.cgColor(theme.backgroundHex) ?? CGColor(gray: 1, alpha: 1))
        ctx.fill(clip)
    }

    private func cornerRadius(for shape: NodeShape, in rect: CGRect, outset: CGFloat = 0) -> CGFloat {
        switch shape {
        case .capsule:
            return rect.height / 2
        case .rectangle:
            return 0
        case .underline:
            return outset == 0 ? CGFloat(theme.cornerRadius) : 0
        case .roundedRect:
            return CGFloat(theme.cornerRadius) + outset
        }
    }

    private func clipOutsideNodes(
        topics: [UUID: OutlinedTopic],
        layout: LayoutResult,
        hitIndex: TopicHitIndex?,
        includedTopicIDs: Set<UUID>?,
        in ctx: CGContext
    ) {
        let clipBounds = ctx.boundingBoxOfClipPath
        guard clipBounds.width.isFinite, clipBounds.height.isFinite, !clipBounds.isEmpty else { return }
        let mask = CGMutablePath()
        mask.addRect(clipBounds.insetBy(dx: -64, dy: -64))
        let visibleBounds = clipBounds.insetBy(dx: -2, dy: -2)
        if let hitIndex {
            for id in hitIndex.topicsIntersecting(visibleBounds) {
                if let includedTopicIDs, !includedTopicIDs.contains(id) { continue }
                guard let frame = layout.frames[id],
                      let shape = topics[id]?.outline.shape,
                      let path = nodeOutlinePath(for: shape, frame: frame) else { continue }
                mask.addPath(path)
            }
        } else {
            for (id, frame) in layout.frames where frame.intersects(visibleBounds) {
                if let includedTopicIDs, !includedTopicIDs.contains(id) { continue }
                guard let shape = topics[id]?.outline.shape,
                      let path = nodeOutlinePath(for: shape, frame: frame) else { continue }
                mask.addPath(path)
            }
        }
        ctx.addPath(mask)
        ctx.clip(using: .evenOdd)
    }

    private func nodeOutlinePath(for shape: NodeShape, frame: CGRect) -> CGPath? {
        guard shape != .underline else { return nil }
        let radius = cornerRadius(for: shape, in: frame)
        return CGPath(
            roundedRect: frame,
            cornerWidth: radius,
            cornerHeight: radius,
            transform: nil
        )
    }

    private func drawBranches(
        layout: LayoutResult,
        includedTopicIDs: Set<UUID>?,
        selectedTopicIDs: Set<UUID>,
        in ctx: CGContext
    ) {
        ctx.setLineCap(.butt)
        ctx.setLineJoin(.round)

        ctx.setLineWidth(theme.lineWidth)
        let strokeMargin = max(1, CGFloat(theme.lineWidth))
        let visibleBounds = ctx.boundingBoxOfClipPath.insetBy(dx: -strokeMargin, dy: -strokeMargin)
        for rootID in layout.centralTopicIDs {
            if let includedTopicIDs {
                guard includedTopicIDs.contains(rootID),
                      let root = layout.frames[rootID] else { continue }
                let selectedJoints = layout.fishboneJoints.compactMap { childID, joint -> CGFloat? in
                    guard includedTopicIDs.contains(childID),
                          layout.parents[childID] == rootID else { return nil }
                    return joint.x
                }
                guard let maxJointX = selectedJoints.max(), root.maxX < maxJointX else { continue }
                let path = CGMutablePath()
                path.move(to: CGPoint(x: root.maxX, y: root.midY))
                path.addLine(to: CGPoint(x: maxJointX, y: root.midY))
                ctx.setStrokeColor(HexColor.cgColor(theme.textHex) ?? CGColor(gray: 0.5, alpha: 1))
                ctx.addPath(path)
                ctx.strokePath()
                continue
            }
            guard let spine = BranchGeometry.spine(in: layout, rootID: rootID, selectedTopicIDs: selectedTopicIDs) else { continue }
            ctx.setStrokeColor(HexColor.cgColor(theme.textHex) ?? CGColor(gray: 0.5, alpha: 1))
            ctx.addPath(spine)
            ctx.strokePath()
        }

        let curvePadding = strokeMargin + 32
        for id in layout.order {
            guard let parentID = layout.parents[id],
                  let parentFrame = layout.frames[parentID],
                  let childFrame = layout.frames[id] else { continue }
            if let includedTopicIDs {
                guard includedTopicIDs.contains(id), includedTopicIDs.contains(parentID) else { continue }
            }
            var edgeBounds = parentFrame.union(childFrame)
            if let joint = layout.fishboneJoints[id] {
                edgeBounds = edgeBounds.union(CGRect(origin: joint, size: .zero))
            }
            guard edgeBounds.insetBy(dx: -curvePadding, dy: -curvePadding).intersects(visibleBounds) else { continue }
            guard let connector = BranchGeometry.connector(to: id, in: layout, style: theme.branchStyle,
                                                           selectedTopicIDs: selectedTopicIDs),
                  connector.path.boundingBoxOfPath.insetBy(dx: -1, dy: -1).intersects(visibleBounds) else { continue }
            let branchIndex = layout.branchIndices[id] ?? 0
            let color = HexColor.cgColor(theme.branchHex(at: branchIndex)) ?? CGColor(gray: 0.5, alpha: 1)
            ctx.saveGState()
            ctx.clip(to: connector.clip)
            ctx.setStrokeColor(color)
            ctx.addPath(connector.path)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    private func drawNodes(
        topics: [UUID: OutlinedTopic],
        preparedText: [UUID: PreparedTopicText],
        layout: LayoutResult,
        hitIndex: TopicHitIndex?,
        includedTopicIDs: Set<UUID>?,
        selectedTopicIDs: Set<UUID>,
        hiddenTextTopicIDs: Set<UUID>,
        summaryTopicIDs: Set<UUID> = [],
        hoveredTopicID: UUID? = nil,
        hoveredNoteDisclosureID: UUID?,
        showsExpandedTopicControls: Bool,
        markerIcons: [UUID: ImportedMarkerIcon],
        markerImage: ((UUID) -> CGImage?)?,
        resourceImage: ((String) -> CGImage?)?,
        canvasBackground: CGColor,
        in ctx: CGContext
    ) {
        let clip = ctx.boundingBoxOfClipPath
        let visibleBounds = clip.insetBy(dx: -22, dy: -22)
        var markerImages: [UUID: CGImage] = [:]
        func resolveMarkerImage(_ id: UUID) -> CGImage? {
            if let markerImage { return markerImage(id) }
            if let image = markerImages[id] { return image }
            let image = markerIcons[id]?.image()
            markerImages[id] = image
            return image
        }
        var resourceImages: [String: CGImage] = [:]
        func resolveResourceImage(_ name: String) -> CGImage? {
            if let resourceImage { return resourceImage(name) }
            if let image = resourceImages[name] { return image }
            let image = cgImage(for: name)
            resourceImages[name] = image
            return image
        }
        var activeDisclosures: [(
            disclosure: LayoutResult.TopicDisclosure,
            frame: CGRect,
            outline: TopicOutline,
            depth: Int,
            branchIndex: Int,
            isSelected: Bool,
            isHovered: Bool
        )] = []
        let candidateIDs: [UUID]
        if let hitIndex {
            candidateIDs = hitIndex.topicsIntersecting(clip.insetBy(dx: -36, dy: -36))
        } else {
            candidateIDs = layout.order
        }
        for id in candidateIDs {
            if let includedTopicIDs, !includedTopicIDs.contains(id) { continue }
            guard let frame = layout.frames[id], let topic = topics[id] else { continue }
            let isSelected = selectedTopicIDs.contains(id)
            let isHovered = hoveredTopicID == id
            let disclosure = layout.topicDisclosure(for: id).flatMap { disclosure in
                disclosure.hiddenChildCount > 0 || (showsExpandedTopicControls && (isSelected || isHovered))
                    ? disclosure : nil
            }
            let hideText = hiddenTextTopicIDs.contains(id)
            let showsNoteBadge = !hideText || topic.topic.note?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            let noteBadge = showsNoteBadge && (isSelected || isHovered) ? layout.noteBadgeRect(for: id, config: config) : nil
            guard frame.intersects(visibleBounds) || disclosure?.rect.intersects(clip) == true
                || noteBadge?.intersects(clip) == true else { continue }
            drawNode(
                topic: topic.topic,
                outline: topic.outline,
                preparedText: preparedText[id],
                frame: frame,
                layout: layout,
                branchIndex: layout.branchIndices[id] ?? 0,
                hideText: hideText,
                isSummary: summaryTopicIDs.contains(id),
                isSelected: isSelected,
                showsNoteDisclosure: hoveredNoteDisclosureID == id,
                noteBadge: noteBadge,
                markerImage: resolveMarkerImage,
                resourceImage: resolveResourceImage,
                canvasBackground: canvasBackground,
                in: ctx
            )
            if let disclosure {
                activeDisclosures.append((
                    disclosure: disclosure,
                    frame: frame,
                    outline: topic.outline,
                    depth: layout.depths[id] ?? 0,
                    branchIndex: layout.branchIndices[id] ?? 0,
                    isSelected: isSelected,
                    isHovered: isHovered
                ))
            }
        }

        // Draw selection rings on top of nodes
        for id in selectedTopicIDs {
            guard let frame = layout.frames[id], frame.intersects(visibleBounds), let topic = topics[id] else { continue }
            drawSelectionRing(for: topic.outline.shape, frame: frame, in: ctx)
        }

        // Draw branch disclosure controls above selection rings and converging branch stems
        for item in activeDisclosures {
            drawTopicDisclosure(
                item.disclosure,
                topicFrame: item.frame,
                outline: item.outline,
                depth: item.depth,
                branchIndex: item.branchIndex,
                isSelected: item.isSelected,
                isHovered: item.isHovered,
                canvasBackground: canvasBackground,
                in: ctx
            )
        }
    }

    private func drawNode(
        topic: Topic,
        outline: TopicOutline,
        preparedText: PreparedTopicText?,
        frame: CGRect,
        layout: LayoutResult,
        branchIndex: Int,
        hideText: Bool,
        isSummary: Bool = false,
        isSelected: Bool = false,
        showsNoteDisclosure: Bool,
        noteBadge: CGRect?,
        markerImage: (UUID) -> CGImage?,
        resourceImage: (String) -> CGImage?,
        canvasBackground: CGColor,
        in ctx: CGContext
    ) {
        let shape = outline.shape
        let prepared = preparedText ?? prepareTopicText(
            for: topic, frame: frame, layout: layout, isSummary: isSummary, canvasBackground: canvasBackground
        )
        let colors = prepared.colors

        let borderHex = outline.borderColor(in: theme)
        let borderColor = borderHex.flatMap(HexColor.cgColor)

        if shape == .underline {
            if let color = colors.fill {
                let rectPath = CGPath(rect: frame, transform: nil)
                ctx.addPath(rectPath)
                ctx.setFillColor(color)
                ctx.fillPath()
            }
            if borderHex != nil {
                let color = borderColor ?? HexColor.cgColor(theme.textHex) ?? CGColor(gray: 0.5, alpha: 1)
                ctx.setStrokeColor(color)
                ctx.setLineWidth(2)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: frame.minX, y: frame.maxY - 1))
                ctx.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY - 1))
                ctx.strokePath()
            }
        } else {
            let radius = cornerRadius(for: shape, in: frame)
            let path = CGPath(
                roundedRect: frame,
                cornerWidth: radius,
                cornerHeight: radius,
                transform: nil
            )

            if let color = colors.fill {
                ctx.addPath(path)
                ctx.setFillColor(color)
                ctx.fillPath()
            }
            if let borderColor {
                ctx.addPath(path)
                ctx.setStrokeColor(borderColor)
                ctx.setLineWidth(isSummary && !theme.hasNodeBorder ? 1.5 : 1)
                ctx.strokePath()
            }
        }

        // Draw attached image if present
        if let imageRect = layout.imageRect(for: topic, nodePaddingX: config.nodePaddingX, nodePaddingY: config.nodePaddingY) {
            drawImage(topic: topic, in: imageRect, resolveImage: resourceImage, in: ctx)
        }

        let text = prepared.drawing
        for (index, marker) in topic.markers.enumerated() {
            let rect = text.markerRect(at: index)
            if case .custom(let id) = marker, let image = markerImage(id) {
                ctx.saveGState()
                ctx.translateBy(x: rect.minX, y: rect.maxY)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
                ctx.restoreGState()
            } else {
                MarkerArtwork.draw(marker, in: rect, foreground: colors.text, background: colors.backdrop, themeColor: colors.themeColor, context: ctx)
            }
        }

        if !hideText {
            text.title?.draw(in: ctx, verticalOffset: text.verticalOffset)
        }
        text.note?.draw(in: ctx, verticalOffset: text.verticalOffset)
        if showsNoteDisclosure, !hideText, let preview = layout.notePreviews[topic.id],
           let disclosure = text.noteDisclosureRect() {
            drawNoteDisclosure(in: disclosure, expanded: preview.isExpanded, color: colors.text, context: ctx)
        }

        if let noteBadge {
            drawNoteBadge(in: text.aligningNoteBadge(noteBadge), color: colors.text,
                          isHoveredOnly: !isSelected && text.content.note == nil, context: ctx)
        }
    }

    /// Returns the painted marker boxes in layout coordinates so hit testing follows zoom and text alignment.
    public func markerRects(for topic: Topic, layout: LayoutResult) -> [CGRect] {
        guard !topic.markers.isEmpty, let frame = layout.frame(of: topic.id) else { return [] }
        let colors = TopicColors(topic: topic, theme: theme, isSummary: false)
        let text = prepareText(for: topic, frame: frame, fontSize: layout.fontSize(for: topic, fallback: theme),
                               colors: colors, preview: layout.notePreviews[topic.id])
        return topic.markers.indices.map { text.markerRect(at: $0) }
    }

    /// Matches the painted note area so the canvas can open its editor directly from the text.
    public func noteRect(for topic: Topic, layout: LayoutResult) -> CGRect? {
        guard let note = topic.note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let frame = layout.frame(of: topic.id) else { return nil }
        let colors = TopicColors(topic: topic, theme: theme, isSummary: false)
        let text = prepareText(for: topic, frame: frame, fontSize: layout.fontSize(for: topic, fallback: theme),
                               colors: colors, preview: layout.notePreviews[topic.id])
        return text.noteRect?.offsetBy(dx: 0, dy: text.verticalOffset)
    }

    /// Aligns the click target and popover anchor with the painted note badge beside the first title line.
    public func noteBadgeRect(for id: UUID, in snapshot: DrawingSnapshot) -> CGRect? {
        guard let badge = snapshot.layout.noteBadgeRect(for: id, config: config),
              let text = topicText(for: id, in: snapshot) else { return nil }
        return text.aligningNoteBadge(badge)
    }

    /// Uses the same shaped text as drawing to keep the hover area and click target aligned.
    public func noteDisclosureGeometry(for id: UUID, in snapshot: DrawingSnapshot) -> (button: CGRect, hoverArea: CGRect)? {
        let layout = snapshot.layout
        guard layout.hasNoteDisclosure(for: id), let text = topicText(for: id, in: snapshot),
              let button = text.noteDisclosureRect(),
              let noteRect = text.noteRect else { return nil }
        return (button, noteRect.offsetBy(dx: 0, dy: text.verticalOffset).union(button))
    }

    /// Supplies the native editor with the same title box and first baseline the canvas paints.
    public func titleDrawingGeometry(for id: UUID, in snapshot: DrawingSnapshot)
        -> (rect: CGRect, baseline: CGFloat?, lineCount: Int, markerEndX: CGFloat?)? {
        guard let text = topicText(for: id, in: snapshot) else { return nil }
        let baseline = text.title.map { $0.firstLineBaselineY + text.verticalOffset }
        let markerEndX = snapshot.topics[id]?.topic.markers.indices.last.map { text.markerRect(at: $0).maxX }
        return (text.titleRect.offsetBy(dx: 0, dy: text.verticalOffset), baseline, text.title?.lineCount ?? 0, markerEndX)
    }

    private func topicText(for id: UUID, in snapshot: DrawingSnapshot) -> TopicTextDrawing? {
        let layout = snapshot.layout
        guard let topic = snapshot.topics[id]?.topic, let frame = layout.frame(of: id) else { return nil }
        let cached = snapshot.textStyle == textStyle ? snapshot.text[id] : nil
        return (cached ?? prepareTopicText(for: topic, frame: frame, layout: layout,
                                          isSummary: layout.summaryTopicIDs.contains(id),
                                          canvasBackground: contrastBackground(for: snapshot.sheet))).drawing
    }

    fileprivate struct PreparedTopicText {
        let colors: TopicColors
        let drawing: TopicTextDrawing
    }

    private func prepareTopicText(
        for topic: Topic,
        frame: CGRect,
        layout: LayoutResult,
        isSummary: Bool,
        canvasBackground: CGColor,
        measurer: TextMeasuring? = nil
    ) -> PreparedTopicText {
        let colors = TopicColors(topic: topic, theme: theme, isSummary: isSummary, canvasBackground: canvasBackground)
        let fontSize = layout.fontSize(for: topic, fallback: theme)
        let drawing = prepareText(for: topic, frame: frame, fontSize: fontSize,
                                  colors: colors, preview: layout.notePreviews[topic.id], measurer: measurer)
        return PreparedTopicText(colors: colors, drawing: drawing)
    }

    fileprivate struct TopicTextDrawing {
        let content: TopicContentLayout
        let titleRect: CGRect
        let title: CoreTextBlock?
        let noteRect: CGRect?
        let note: CoreTextBlock?
        let verticalOffset: CGFloat

        private var titleLineCenterY: CGFloat {
            (title?.firstLineCenterY ?? titleRect.midY) + verticalOffset
        }

        func markerRect(at index: Int) -> CGRect {
            let origin = content.markerOrigin(at: index, before: titleRect, centeredAt: titleLineCenterY)
            return CGRect(origin: origin, size: CGSize(width: content.markerSize, height: content.markerSize))
        }

        func aligningNoteBadge(_ badge: CGRect) -> CGRect {
            guard title != nil else { return badge }
            return badge.offsetBy(dx: 0, dy: titleLineCenterY - badge.midY)
        }

        func noteDisclosureRect() -> CGRect? {
            guard let note, let noteRect else { return nil }
            let side = TopicContentLayout.noteDisclosureSize
            let gap = TopicContentLayout.trailingBadgeInset - TopicContentLayout.noteBadgeTrailingMargin - side
            return CGRect(x: noteRect.maxX + gap,
                          y: note.firstLineTypographicCenterY + verticalOffset - side / 2, width: side, height: side)
        }
    }

    private func prepareText(
        for topic: Topic,
        frame: CGRect,
        fontSize: CGFloat,
        colors: TopicColors,
        preview: LayoutResult.NotePreview?,
        measurer: TextMeasuring? = nil
    ) -> TopicTextDrawing {
        let content = TopicContentLayout(topic: topic, fontSize: fontSize)
        let rects = content.textRects(for: topic, in: frame, config: config, measurer: measurer ?? CoreTextMeasurer(fontName: fontName))
        let titleText = AttributedText.make(
            topic.styledTitle, fontSize: fontSize, defaultColor: colors.text,
            fontName: fontName, alignment: topic.textAlignment, readableRunColor: colors.readableRunColor
        )
        let title = CoreTextBlock(titleText, in: rects.title)
        let note: CoreTextBlock?
        if let value = preview?.text ?? content.note, let rect = rects.note {
            note = textBlock(RichText(value), in: rect, fontSize: content.noteFontSize, color: colors.noteText, alignment: topic.textAlignment)
        } else {
            note = nil
        }
        let verticalOffset = note.flatMap { title?.centeringOffset(endingWith: $0) } ?? 0

        return TopicTextDrawing(
            content: content, titleRect: rects.title, title: title,
            noteRect: rects.note, note: note, verticalOffset: verticalOffset
        )
    }

    private func drawNoteDisclosure(in rect: CGRect, expanded: Bool, color: CGColor, context: CGContext) {
        context.saveGState()
        context.setFillColor(color.copy(alpha: 0.12) ?? color)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: 4, cornerHeight: 4, transform: nil))
        context.fillPath()
        context.setStrokeColor(color)
        context.setLineWidth(1.3)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        let direction: CGFloat = expanded ? -1 : 1
        context.strokeLineSegments(between: [
            CGPoint(x: rect.midX - 3, y: rect.midY - 1.5 * direction),
            CGPoint(x: rect.midX, y: rect.midY + 1.5 * direction),
            CGPoint(x: rect.midX, y: rect.midY + 1.5 * direction),
            CGPoint(x: rect.midX + 3, y: rect.midY - 1.5 * direction)
        ])
        context.restoreGState()
    }

    /// Places the note badge in the gap between levels so it cannot cover the topic or its siblings.
    public static func noteBadgeRect(for frame: CGRect, structure: Structure = .logicRight) -> CGRect {
        LayoutResult.noteBadgeRect(for: frame, structure: structure)
    }

    private static let noteQuoteSymbolBounds = CGRect(x: 0, y: 0, width: 25.572, height: 21.975)

    private static let noteQuoteSymbolPath: CGPath = {
        let path = CGMutablePath()
        func addRoundedBar(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
            let radius = height / 2
            path.addRoundedRect(in: CGRect(x: x, y: y, width: width, height: height),
                                cornerWidth: radius, cornerHeight: radius)
        }
        addRoundedBar(x: 16.481, y: 0.006, width: 9.091, height: 2.044)
        addRoundedBar(x: 16.481, y: 6.648, width: 9.091, height: 2.043)
        addRoundedBar(x: 0.000, y: 13.289, width: 25.572, height: 2.044)
        addRoundedBar(x: 0.000, y: 19.931, width: 25.572, height: 2.044)

        path.move(to: CGPoint(x: 3.499, y: 9.423))
        path.addCurve(to: CGPoint(x: 6.448, y: 6.627),
                      control1: CGPoint(x: 5.110, y: 9.423),
                      control2: CGPoint(x: 6.448, y: 8.344))
        path.addCurve(to: CGPoint(x: 3.836, y: 3.939),
                      control1: CGPoint(x: 6.448, y: 4.998),
                      control2: CGPoint(x: 5.345, y: 3.939))
        path.addCurve(to: CGPoint(x: 1.779, y: 5.586),
                      control1: CGPoint(x: 2.780, y: 3.939),
                      control2: CGPoint(x: 2.042, y: 4.490))
        path.addLine(to: CGPoint(x: 1.983, y: 5.612))
        path.addCurve(to: CGPoint(x: 5.697, y: 1.761),
                      control1: CGPoint(x: 2.119, y: 3.372),
                      control2: CGPoint(x: 3.596, y: 1.854))
        path.addCurve(to: CGPoint(x: 6.540, y: 0.908),
                      control1: CGPoint(x: 6.179, y: 1.734),
                      control2: CGPoint(x: 6.540, y: 1.377))
        path.addCurve(to: CGPoint(x: 5.434, y: 0.013),
                      control1: CGPoint(x: 6.540, y: 0.321),
                      control2: CGPoint(x: 6.057, y: 0.013))
        path.addCurve(to: CGPoint(x: 0.043, y: 5.668),
                      control1: CGPoint(x: 2.573, y: 0.013),
                      control2: CGPoint(x: 0.043, y: 2.449))
        path.addCurve(to: CGPoint(x: 3.499, y: 9.423),
                      control1: CGPoint(x: 0.043, y: 7.948),
                      control2: CGPoint(x: 1.567, y: 9.423))
        path.closeSubpath()

        path.move(to: CGPoint(x: 11.273, y: 9.423))
        path.addCurve(to: CGPoint(x: 14.227, y: 6.627),
                      control1: CGPoint(x: 12.888, y: 9.423),
                      control2: CGPoint(x: 14.227, y: 8.344))
        path.addCurve(to: CGPoint(x: 11.604, y: 3.939),
                      control1: CGPoint(x: 14.227, y: 4.998),
                      control2: CGPoint(x: 13.116, y: 3.939))
        path.addCurve(to: CGPoint(x: 9.566, y: 5.586),
                      control1: CGPoint(x: 10.554, y: 3.939),
                      control2: CGPoint(x: 9.826, y: 4.490))
        path.addLine(to: CGPoint(x: 9.770, y: 5.612))
        path.addCurve(to: CGPoint(x: 13.452, y: 1.761),
                      control1: CGPoint(x: 9.887, y: 3.372),
                      control2: CGPoint(x: 11.364, y: 1.840))
        path.addCurve(to: CGPoint(x: 14.311, y: 0.908),
                      control1: CGPoint(x: 13.950, y: 1.734),
                      control2: CGPoint(x: 14.311, y: 1.377))
        path.addCurve(to: CGPoint(x: 13.202, y: 0.013),
                      control1: CGPoint(x: 14.311, y: 0.321),
                      control2: CGPoint(x: 13.851, y: 0.013))
        path.addCurve(to: CGPoint(x: 7.814, y: 5.668),
                      control1: CGPoint(x: 10.357, y: 0.013),
                      control2: CGPoint(x: 7.814, y: 2.449))
        path.addCurve(to: CGPoint(x: 11.273, y: 9.423),
                      control1: CGPoint(x: 7.814, y: 7.948),
                      control2: CGPoint(x: 9.338, y: 9.423))
        path.closeSubpath()

        return path
    }()

    private func drawNoteBadge(in badgeRect: CGRect, color: CGColor, isHoveredOnly: Bool, context ctx: CGContext) {
        ctx.saveGState()
        let alpha: CGFloat = isHoveredOnly ? 0.45 : 0.75
        let symbolBounds = Self.noteQuoteSymbolBounds
        let symbolSize = min(badgeRect.width, badgeRect.height) - 2 * TopicContentLayout.noteBadgeGlyphInset
        let scale = symbolSize / max(symbolBounds.width, symbolBounds.height)
        let drawnWidth = symbolBounds.width * scale
        let drawnHeight = symbolBounds.height * scale
        ctx.translateBy(
            x: badgeRect.minX + (badgeRect.width - drawnWidth) / 2,
            y: badgeRect.minY + (badgeRect.height - drawnHeight) / 2
        )
        ctx.scaleBy(x: scale, y: scale)
        ctx.setFillColor(color.copy(alpha: alpha) ?? color)
        ctx.addPath(Self.noteQuoteSymbolPath)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func drawImage(topic: Topic, in rect: CGRect, resolveImage: (String) -> CGImage?, in ctx: CGContext) {
        guard let imageInfo = topic.image else { return }
        ctx.saveGState()
        let clipPath = CGPath(roundedRect: rect, cornerWidth: 4, cornerHeight: 4, transform: nil)
        ctx.addPath(clipPath)
        ctx.clip()

        if let cgImg = resolveImage(imageInfo.resourceName) {
            ctx.translateBy(x: rect.minX, y: rect.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(cgImg, in: CGRect(origin: .zero, size: rect.size))
        } else {
            // Clean placeholder when resource data is not yet loaded
            ctx.setFillColor(CGColor(gray: 0.92, alpha: 1))
            ctx.fill(rect)
            ctx.setStrokeColor(CGColor(gray: 0.75, alpha: 1))
            ctx.setLineWidth(1)
            ctx.stroke(rect)
        }
        ctx.restoreGState()
    }

    private func cgImage(for resourceName: String) -> CGImage? {
        guard let data = resources[resourceName] else { return nil }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private struct DisclosureCountKey: Hashable {
        let count: Int
        let isDarkText: Bool
    }

    private static let disclosureCountLock = NSLock()
    private static var disclosureCountCache: [DisclosureCountKey: (line: CTLine, ink: CGRect)] = [:]

    private static func cachedDisclosureCount(count: Int, isDarkText: Bool) -> (line: CTLine, ink: CGRect) {
        let key = DisclosureCountKey(count: count, isDarkText: isDarkText)
        disclosureCountLock.lock()
        if let cached = disclosureCountCache[key] {
            disclosureCountLock.unlock()
            return cached
        }
        disclosureCountLock.unlock()
        let textColor = CGColor(gray: isDarkText ? 0 : 1, alpha: 1)
        let text = AttributedText.make(RichText(String(count)), fontSize: 10, defaultColor: textColor)
        let line = CTLineCreateWithAttributedString(text)
        let entry = (line: line, ink: CoreTextBlock.inkBounds(of: line))
        disclosureCountLock.lock()
        if disclosureCountCache.count >= 256 { disclosureCountCache.removeAll(keepingCapacity: true) }
        disclosureCountCache[key] = entry
        disclosureCountLock.unlock()
        return entry
    }

    private func drawTopicDisclosure(
        _ disclosure: LayoutResult.TopicDisclosure,
        topicFrame: CGRect,
        outline: TopicOutline,
        depth: Int,
        branchIndex: Int,
        isSelected: Bool,
        isHovered: Bool = false,
        canvasBackground: CGColor,
        in ctx: CGContext
    ) {
        let rect = disclosure.rect
        let collapsed = disclosure.hiddenChildCount > 0
        let controlRect = collapsed
            ? rect
            : CGRect(x: rect.midX - rect.height / 2, y: rect.minY, width: rect.height, height: rect.height)
        let radius = controlRect.height / 2

        let usesRootNeutralColor = (depth == 0 && theme.multiColorBranches)
        let rawColor: CGColor
        if usesRootNeutralColor {
            rawColor = HexColor.cgColor(theme.textHex)
                ?? CGColor(gray: 0.35, alpha: 1)
        } else {
            rawColor = HexColor.cgColor(theme.branchHex(at: branchIndex)) ?? CGColor(gray: 0.5, alpha: 1)
        }
        let bgSRGB = SRGB(canvasBackground)
        let whiteSRGB = SRGB(TopicColors.white)
        let blackSRGB = SRGB(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        let targetEndpoint = bgSRGB.luminance < 0.2 ? whiteSRGB : blackSRGB
        let resolvedColor = SRGB(rawColor)
            .over(bgSRGB, alpha: rawColor.alpha)
            .adjusted(against: bgSRGB, toward: targetEndpoint, minimumContrast: 3.5)
        let borderColor = collapsed
            ? resolvedColor.cgColor
            : resolvedColor.over(bgSRGB, alpha: 0.85).cgColor
        let fillColor: CGColor
        if collapsed {
            fillColor = isHovered ? resolvedColor.over(bgSRGB, alpha: 0.12).cgColor : resolvedColor.cgColor
        } else {
            fillColor = resolvedColor.over(bgSRGB, alpha: isHovered ? 0.20 : 0.10).cgColor
        }

        ctx.saveGState()

        // 1. Mask converging multi-branch fan in the narrow clearance gap and draw a single centered stem
        let selectionMargin: CGFloat = isSelected ? (BranchGeometry.selectionOutset + 1.25) : 0.5
        let stemAttachOffset: CGFloat = isSelected ? (BranchGeometry.selectionOutset + 0.5) : 0
        var stemStart: CGPoint?
        var stemEnd: CGPoint?
        var bridgeRect: CGRect?

        if rect.minX >= topicFrame.maxX {
            let startX = topicFrame.maxX + selectionMargin
            if controlRect.midX > startX {
                bridgeRect = CGRect(x: startX, y: controlRect.minY - 2, width: controlRect.midX - startX, height: controlRect.height + 4)
            }
            stemStart = CGPoint(x: topicFrame.maxX + stemAttachOffset, y: controlRect.midY)
            stemEnd = CGPoint(x: controlRect.minX, y: controlRect.midY)
        } else if rect.maxX <= topicFrame.minX {
            let endX = topicFrame.minX - selectionMargin
            if endX > controlRect.midX {
                bridgeRect = CGRect(x: controlRect.midX, y: controlRect.minY - 2, width: endX - controlRect.midX, height: controlRect.height + 4)
            }
            stemStart = CGPoint(x: controlRect.maxX, y: controlRect.midY)
            stemEnd = CGPoint(x: topicFrame.minX - stemAttachOffset, y: controlRect.midY)
        } else if rect.minY >= topicFrame.maxY {
            let startY = topicFrame.maxY + selectionMargin
            if controlRect.midY > startY {
                bridgeRect = CGRect(x: controlRect.minX - 2, y: startY, width: controlRect.width + 4, height: controlRect.midY - startY)
            }
            stemStart = CGPoint(x: controlRect.midX, y: topicFrame.maxY + stemAttachOffset)
            stemEnd = CGPoint(x: controlRect.midX, y: controlRect.minY)
        } else if rect.maxY <= topicFrame.minY {
            let endY = topicFrame.minY - selectionMargin
            if endY > controlRect.midY {
                bridgeRect = CGRect(x: controlRect.minX - 2, y: controlRect.midY, width: controlRect.width + 4, height: endY - controlRect.midY)
            }
            stemStart = CGPoint(x: controlRect.midX, y: controlRect.maxY)
            stemEnd = CGPoint(x: controlRect.midX, y: topicFrame.minY - stemAttachOffset)
        }

        if !collapsed, let bridgeRect {
            ctx.setFillColor(canvasBackground)
            ctx.fill(bridgeRect)
        }

        // 2. Canvas knockout halo around the disclosure pill/circle so converging branches never bleed into its rim
        let haloRect = controlRect.insetBy(dx: -1.75, dy: -1.75)
        let haloPath = CGPath(
            roundedRect: haloRect,
            cornerWidth: haloRect.height / 2,
            cornerHeight: haloRect.height / 2,
            transform: nil
        )
        ctx.setFillColor(canvasBackground)
        ctx.addPath(haloPath)
        ctx.fillPath()

        let hasVisibleBoxBoundary = outline.shape != .underline
        if hasVisibleBoxBoundary, !isSelected, let stemStart, let stemEnd,
           (abs(stemEnd.x - stemStart.x) > 0.5 || abs(stemEnd.y - stemStart.y) > 0.5) {
            ctx.setStrokeColor(borderColor)
            ctx.setLineWidth(max(1.4, min(2.0, theme.lineWidth)))
            ctx.setLineCap(.butt)
            ctx.strokeLineSegments(between: [stemStart, stemEnd])
        }

        // 3. Disclosure surface and border
        let pillRect = controlRect.insetBy(dx: 0.5, dy: 0.5)
        let path = CGPath(roundedRect: pillRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.setFillColor(fillColor)
        ctx.setStrokeColor(borderColor)
        ctx.setLineWidth(collapsed ? 1.0 : 1.25)
        ctx.addPath(path)
        ctx.drawPath(using: .fillStroke)

        // 4. Interior glyph (child count when folded, plus bar when folded and hovered, crisp minus bar when expanded)
        if collapsed && isHovered {
            let symbolColor = resolvedColor.cgColor
            ctx.setStrokeColor(symbolColor)
            ctx.setLineWidth(1.5)
            ctx.setLineCap(.round)
            ctx.strokeLineSegments(between: [
                CGPoint(x: controlRect.midX - 3.5, y: controlRect.midY),
                CGPoint(x: controlRect.midX + 3.5, y: controlRect.midY),
                CGPoint(x: controlRect.midX, y: controlRect.midY - 3.5),
                CGPoint(x: controlRect.midX, y: controlRect.midY + 3.5)
            ])
        } else if collapsed {
            let cached = Self.cachedDisclosureCount(count: disclosure.hiddenChildCount, isDarkText: resolvedColor.luminance > 0.179)
            ctx.translateBy(x: controlRect.midX - cached.ink.midX, y: controlRect.midY + cached.ink.midY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.textMatrix = .identity
            ctx.textPosition = .zero
            CTLineDraw(cached.line, ctx)
        } else {
            let symbolColor = resolvedColor.cgColor
            ctx.setStrokeColor(symbolColor)
            ctx.setLineWidth(1.5)
            ctx.setLineCap(.round)
            ctx.strokeLineSegments(between: [
                CGPoint(x: controlRect.midX - 3.0, y: controlRect.midY),
                CGPoint(x: controlRect.midX + 3.0, y: controlRect.midY)
            ])
        }
        ctx.restoreGState()
    }

    private func drawSelectionRing(for shape: NodeShape, frame: CGRect, in ctx: CGContext) {
        let outset = BranchGeometry.selectionOutset
        let ringRect = frame.insetBy(dx: -outset, dy: -outset)
        let radius = cornerRadius(for: shape, in: ringRect, outset: outset)

        let path = CGPath(
            roundedRect: ringRect,
            cornerWidth: radius,
            cornerHeight: radius,
            transform: nil
        )

        ctx.saveGState()
        let selectionColor = HexColor.cgColor(theme.selectionColorHex) ?? CGColor(red: 0.18, green: 0.61, blue: 0.86, alpha: 1)
        ctx.setStrokeColor(selectionColor)
        ctx.setLineWidth(2.5)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func textBlock(_ text: RichText, in rect: CGRect, fontSize: CGFloat, color: CGColor, alignment: TopicTextAlignment = .left) -> CoreTextBlock? {
        let attributed = AttributedText.make(text, fontSize: fontSize, defaultColor: color, fontName: fontName, alignment: alignment)
        return CoreTextBlock(attributed, in: rect)
    }
}
