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

    private let nodes: [Node]
    private let gaps: [Gap]
    private let laneEdges: [LaneEdge]
    private let rootID: UUID
    private let horizontal: Bool

    public init(layout: LayoutResult, sourceTree: Topic, draggedIDs: [UUID]) {
        rootID = sourceTree.id
        let horizontal = layout.structure == .orgChart || layout.structure == .fishbone
        self.horizontal = horizontal
        let sourceIDs = Set(sourceTree.flattened.map(\.id))
        let dragged = Set(draggedIDs)
        let descendants = Set(draggedIDs.flatMap { sourceTree.topic(withID: $0)?.flattened.map(\.id) ?? [] })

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
        self.nodes = nodes.reversed()
        self.gaps = gaps
        self.laneEdges = laneEdges
    }

    public func hit(at point: CGPoint, zoom: CGFloat) -> Hit {
        if let node = nodes.first(where: { $0.frame.contains(point) }) {
            return hit(on: node, at: point)
        }

        let unit = 1 / max(zoom, 0.1)
        let crossMargin = (horizontal ? 16 : 24) * unit
        var bestGap: Gap?
        var bestDistance = CGFloat.infinity
        for gap in gaps {
            let bounds = gap.rect.insetBy(dx: horizontal ? 0 : -crossMargin, dy: horizontal ? -crossMargin : 0)
            guard bounds.contains(point) else { continue }
            let guideRect = CGRect(origin: gap.guide.start,
                                   size: CGSize(width: gap.guide.end.x - gap.guide.start.x,
                                                height: gap.guide.end.y - gap.guide.start.y))
            let distance = Self.distanceSquared(from: point, to: guideRect)
            if distance < bestDistance {
                bestGap = gap
                bestDistance = distance
            }
        }
        if let bestGap { return .target(bestGap.intent, guide: bestGap.guide) }

        var bestEdge: LaneEdge?
        let edgeReach = 44 * unit
        for edge in laneEdges {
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
                  cross >= crossMin - crossMargin, cross <= crossMax + crossMargin else { continue }
            let score = Self.distanceSquared(from: point, to: frame)
            if score < bestDistance {
                bestEdge = edge
                bestDistance = score
            }
        }
        if let bestEdge {
            return .target(bestEdge.isBefore ? .beforeSibling(siblingID: bestEdge.siblingID)
                                           : .afterSibling(siblingID: bestEdge.siblingID))
        }

        var nearest: Node?
        bestDistance = .infinity
        for node in nodes where node.frame.insetBy(dx: -24 * unit, dy: -12 * unit).contains(point) {
            let distance = Self.distanceSquared(from: point, to: node.frame)
            if distance < bestDistance {
                nearest = node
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
