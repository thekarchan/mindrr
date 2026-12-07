import CoreGraphics
import Foundation

/// Visible drop targets for one drag operation. Frames and guides use layout coordinates.
public struct TopicDropTargets {
    public enum Intent: Equatable {
        case asChild(parentID: UUID)
        case beforeSibling(siblingID: UUID)
        case afterSibling(siblingID: UUID)

        public var targetTopicID: UUID {
            switch self {
            case .asChild(let id), .beforeSibling(let id), .afterSibling(let id): id
            }
        }
    }

    public struct Guide: Equatable {
        public let start: CGPoint
        public let end: CGPoint
    }

    public enum Hit: Equatable {
        case none
        case invalid
        case target(Intent, guide: Guide? = nil)
    }

    private struct Node {
        let id: UUID
        let frame: CGRect
        let acceptsDrop: Bool
    }

    private struct Lane: Hashable {
        let parent: UUID
        let isLeft: Bool
    }

    private struct Sibling {
        let id: UUID
        let frame: CGRect
        let isDragged: Bool
    }

    private struct Gap {
        let rect: CGRect
        let guide: Guide
        let intent: Intent
    }

    private struct LaneEdge {
        let frame: CGRect
        let siblingID: UUID
        let isBefore: Bool
    }

    private struct IndexedRect<Payload> {
        let index: Int
        let rect: CGRect
        let payload: Payload
    }

    private struct RectBVH<Payload> {
        private struct Bounds {
            let minX: CGFloat
            let minY: CGFloat
            let maxX: CGFloat
            let maxY: CGFloat

            init(_ rect: CGRect) {
                minX = rect.minX; minY = rect.minY; maxX = rect.maxX; maxY = rect.maxY
            }

            init(_ a: Bounds, _ b: Bounds) {
                minX = min(a.minX, b.minX); minY = min(a.minY, b.minY)
                maxX = max(a.maxX, b.maxX); maxY = max(a.maxY, b.maxY)
            }

            var isFinite: Bool { minX.isFinite && minY.isFinite && maxX.isFinite && maxY.isFinite }

            func contains(_ point: CGPoint, padX: CGFloat, padY: CGFloat) -> Bool {
                point.x >= minX - padX && point.x <= maxX + padX
                    && point.y >= minY - padY && point.y <= maxY + padY
            }
        }

        private struct Branch {
            indirect enum Contents {
                case leaf(ArraySlice<IndexedRect<Payload>>)
                case split(Branch, Branch)
            }

            let bounds: Bounds
            let minIndex: Int
            let contents: Contents

            init(_ entries: ArraySlice<IndexedRect<Payload>>, first: IndexedRect<Payload>) {
                if entries.count <= 8 {
                    bounds = entries.dropFirst().reduce(Bounds(first.rect)) { Bounds($0, Bounds($1.rect)) }
                    minIndex = entries.reduce(first.index) { min($0, $1.index) }
                    contents = .leaf(entries)
                } else {
                    let mid = entries.startIndex + entries.count / 2
                    let left = Branch(entries[..<mid], first: first)
                    let right = Branch(entries[mid...], first: entries[mid])
                    bounds = Bounds(left.bounds, right.bounds)
                    minIndex = min(left.minIndex, right.minIndex)
                    contents = left.minIndex < right.minIndex ? .split(left, right) : .split(right, left)
                }
            }

            func firstContaining(_ point: CGPoint, best: inout IndexedRect<Payload>?) {
                if let best, minIndex >= best.index { return }
                guard bounds.contains(point, padX: 0, padY: 0) else { return }
                switch contents {
                case .leaf(let entries):
                    for entry in entries {
                        if let best, entry.index >= best.index { continue }
                        if entry.rect.contains(point) { best = entry }
                    }
                case .split(let a, let b):
                    a.firstContaining(point, best: &best)
                    b.firstContaining(point, best: &best)
                }
            }

            func visitNear(_ point: CGPoint, padX: CGFloat, padY: CGFloat, body: (IndexedRect<Payload>) -> Void) {
                guard bounds.contains(point, padX: padX, padY: padY) else { return }
                switch contents {
                case .leaf(let entries):
                    for entry in entries { body(entry) }
                case .split(let a, let b):
                    a.visitNear(point, padX: padX, padY: padY, body: body)
                    b.visitNear(point, padX: padX, padY: padY, body: body)
                }
            }
        }

        private let root: Branch?
        private let fallback: [IndexedRect<Payload>]

        init(_ items: [(CGRect, Payload)]) {
            let entries = items.enumerated().map { IndexedRect(index: $0.offset, rect: $0.element.0, payload: $0.element.1) }
            guard let first = entries.first, entries.allSatisfy({ Bounds($0.rect).isFinite }) else {
                root = nil
                fallback = entries
                return
            }
            let overall = entries.dropFirst().reduce(Bounds(first.rect)) { Bounds($0, Bounds($1.rect)) }
            let useX = overall.maxX - overall.minX >= overall.maxY - overall.minY
            let sorted = entries.sorted { useX ? $0.rect.midX < $1.rect.midX : $0.rect.midY < $1.rect.midY }
            root = sorted.first.map { Branch(sorted[...], first: $0) }
            fallback = []
        }

        func firstContaining(_ point: CGPoint) -> Payload? {
            guard let root else {
                return fallback.first(where: { $0.rect.contains(point) })?.payload
            }
            var best: IndexedRect<Payload>?
            root.firstContaining(point, best: &best)
            return best?.payload
        }

        func visitNear(_ point: CGPoint, padX: CGFloat, padY: CGFloat, body: (IndexedRect<Payload>) -> Void) {
            guard let root else {
                for entry in fallback { body(entry) }
                return
            }
            root.visitNear(point, padX: padX, padY: padY, body: body)
        }
    }

    private let nodeIndex: RectBVH<Node>
    private let gapIndex: RectBVH<Gap>
    private let edgeIndex: RectBVH<LaneEdge>
    private let rootID: UUID
    private let horizontal: Bool

    public init(layout: LayoutResult, sourceTree: Topic, draggedIDs: [UUID]) {
        rootID = sourceTree.id
        let horizontal = layout.structure == .orgChart || layout.structure == .fishbone
        self.horizontal = horizontal
        let dragged = Set(draggedIDs)
        var sourceIDs = Set<UUID>()
        var descendants = Set<UUID>()
        func collect(_ topic: Topic, insideDragged: Bool) {
            sourceIDs.insert(topic.id)
            let isInside = insideDragged || dragged.contains(topic.id)
            if isInside { descendants.insert(topic.id) }
            for child in topic.children { collect(child, insideDragged: isInside) }
        }
        collect(sourceTree, insideDragged: false)

        var nodes: [Node] = []
        var lanes: [Lane: [Sibling]] = [:]
        var laneOrder: [Lane] = []
        for id in layout.order {
            guard let frame = layout.frames[id] else { continue }
            let isDragged = dragged.contains(id)
            let acceptsDrop = sourceIDs.contains(id) && !descendants.contains(id)
            if !isDragged {
                nodes.append(Node(id: id, frame: frame, acceptsDrop: acceptsDrop))
            }
            // Moving roots still bound a visible gap, but cannot be insertion anchors.
            guard acceptsDrop || isDragged, let parent = layout.parents[id], let parentFrame = layout.frames[parent] else { continue }
            let lane = Lane(parent: parent, isLeft: layout.structure == .logicBalanced && frame.midX < parentFrame.midX)
            if lanes[lane] == nil { laneOrder.append(lane) }
            lanes[lane, default: []].append(Sibling(id: id, frame: frame, isDragged: isDragged))
        }

        var gaps: [Gap] = []
        var laneEdges: [LaneEdge] = []
        for lane in laneOrder {
            guard let siblings = lanes[lane],
                  let first = siblings.first(where: { !$0.isDragged }),
                  let last = siblings.last(where: { !$0.isDragged }) else { continue }

            var previousAnchor: UUID?
            var nextAnchor = 0
            for (index, previous) in siblings.dropLast().enumerated() {
                if !previous.isDragged { previousAnchor = previous.id }
                let next = siblings[index + 1]
                nextAnchor = max(nextAnchor, index + 1)
                while nextAnchor < siblings.count, siblings[nextAnchor].isDragged { nextAnchor += 1 }
                let intent: Intent
                if nextAnchor < siblings.count {
                    intent = .beforeSibling(siblingID: siblings[nextAnchor].id)
                } else if let previousAnchor {
                    intent = .afterSibling(siblingID: previousAnchor)
                } else {
                    continue
                }
                if let gap = Self.gap(from: previous.frame, to: next.frame, intent: intent, horizontal: horizontal) {
                    gaps.append(gap)
                }
            }
            laneEdges.append(LaneEdge(frame: first.frame, siblingID: first.id, isBefore: true))
            laneEdges.append(LaneEdge(frame: last.frame, siblingID: last.id, isBefore: false))
        }
        let reversedNodes = Array(nodes.reversed())
        self.nodeIndex = RectBVH(reversedNodes.map { ($0.frame, $0) })
        self.gapIndex = RectBVH(gaps.map { ($0.rect, $0) })
        self.edgeIndex = RectBVH(laneEdges.map { ($0.frame, $0) })
    }

    public func hit(at point: CGPoint, zoom: CGFloat) -> Hit {
        if let node = nodeIndex.firstContaining(point) {
            return hit(on: node, at: point)
        }

        let unit = 1 / max(zoom, 0.1)
        let crossMargin = (horizontal ? 16 : 24) * unit
        let gapPadX = horizontal ? 0 : crossMargin
        let gapPadY = horizontal ? crossMargin : 0
        var bestGap: Gap?
        var bestGapIndex = Int.max
        var bestDistance = CGFloat.infinity
        gapIndex.visitNear(point, padX: gapPadX + 1, padY: gapPadY + 1) { entry in
            let gap = entry.payload
            let bounds = gap.rect.insetBy(dx: -gapPadX, dy: -gapPadY)
            guard bounds.contains(point) else { return }
            let guideRect = CGRect(origin: gap.guide.start,
                                   size: CGSize(width: gap.guide.end.x - gap.guide.start.x,
                                                height: gap.guide.end.y - gap.guide.start.y))
            let distance = Self.distanceSquared(from: point, to: guideRect)
            if distance < bestDistance || (distance == bestDistance && entry.index < bestGapIndex) {
                bestGap = gap
                bestGapIndex = entry.index
                bestDistance = distance
            }
        }
        if let bestGap { return .target(bestGap.intent, guide: bestGap.guide) }

        var bestEdge: LaneEdge?
        var bestEdgeIndex = Int.max
        let edgeReach = 44 * unit
        let edgePadX = horizontal ? edgeReach : crossMargin
        let edgePadY = horizontal ? crossMargin : edgeReach
        edgeIndex.visitNear(point, padX: edgePadX + 1, padY: edgePadY + 1) { entry in
            let edge = entry.payload
            let frame = edge.frame
            let end = horizontal
                ? (edge.isBefore ? frame.minX : frame.maxX)
                : (edge.isBefore ? frame.minY : frame.maxY)
            let position = horizontal ? point.x : point.y
            let distance = edge.isBefore ? end - position : position - end
            let cross = horizontal ? point.y : point.x
            let crossMin = horizontal ? frame.minY : frame.minX
            let crossMax = horizontal ? frame.maxY : frame.maxX
            guard distance >= 0, distance <= edgeReach,
                  cross >= crossMin - crossMargin, cross <= crossMax + crossMargin else { return }
            let score = Self.distanceSquared(from: point, to: frame)
            if score < bestDistance || (score == bestDistance && entry.index < bestEdgeIndex) {
                bestEdge = edge
                bestEdgeIndex = entry.index
                bestDistance = score
            }
        }
        if let bestEdge {
            return .target(bestEdge.isBefore ? .beforeSibling(siblingID: bestEdge.siblingID)
                                           : .afterSibling(siblingID: bestEdge.siblingID))
        }

        var nearest: Node?
        var nearestIndex = Int.max
        bestDistance = .infinity
        let nodePadX = 24 * unit
        let nodePadY = 12 * unit
        nodeIndex.visitNear(point, padX: nodePadX + 1, padY: nodePadY + 1) { entry in
            let node = entry.payload
            guard node.frame.insetBy(dx: -nodePadX, dy: -nodePadY).contains(point) else { return }
            let distance = Self.distanceSquared(from: point, to: node.frame)
            if distance < bestDistance || (distance == bestDistance && entry.index < nearestIndex) {
                nearest = node
                nearestIndex = entry.index
                bestDistance = distance
            }
        }
        return nearest.map { hit(on: $0, at: point) } ?? .none
    }

    private func hit(on node: Node, at point: CGPoint) -> Hit {
        guard node.acceptsDrop else { return .invalid }
        let frame = node.frame
        if node.id == rootID { return .target(.asChild(parentID: node.id)) }

        let offset = horizontal ? point.x - frame.minX : point.y - frame.minY
        let extent = max(1, horizontal ? frame.width : frame.height)
        let facesChild = !horizontal && offset >= 0 && offset <= extent && point.x > frame.minX + frame.width * 0.65
        if !facesChild {
            if offset < extent * 0.25 { return .target(.beforeSibling(siblingID: node.id)) }
            if offset > extent * 0.75 { return .target(.afterSibling(siblingID: node.id)) }
        }
        return .target(.asChild(parentID: node.id))
    }

    private static func gap(from previous: CGRect, to next: CGRect, intent: Intent, horizontal: Bool) -> Gap? {
        if horizontal {
            guard previous.maxX < next.minX else { return nil }
            let minY = min(previous.minY, next.minY)
            let maxY = max(previous.maxY, next.maxY)
            let rect = CGRect(x: previous.maxX, y: minY, width: next.minX - previous.maxX, height: maxY - minY)
            return Gap(rect: rect, guide: Guide(start: CGPoint(x: rect.midX, y: minY),
                                               end: CGPoint(x: rect.midX, y: maxY)), intent: intent)
        }
        guard previous.maxY < next.minY else { return nil }
        let minX = min(previous.minX, next.minX)
        let maxX = max(previous.maxX, next.maxX)
        let rect = CGRect(x: minX, y: previous.maxY, width: maxX - minX, height: next.minY - previous.maxY)
        return Gap(rect: rect, guide: Guide(start: CGPoint(x: minX, y: rect.midY),
                                           end: CGPoint(x: maxX, y: rect.midY)), intent: intent)
    }

    private static func distanceSquared(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, point.x - rect.maxX, 0)
        let dy = max(rect.minY - point.y, point.y - rect.maxY, 0)
        return dx * dx + dy * dy
    }
}
