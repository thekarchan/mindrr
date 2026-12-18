@preconcurrency import CoreGraphics
import Foundation

/// Shares connector paths between bitmap, PDF, and SVG output.
public enum BranchGeometry {
    public static let selectionOutset: CGFloat = 3

    public struct Connector: Sendable {
        public let path: CGPath
        public let clip: CGRect

        public init(path: CGPath, clip: CGRect) {
            self.path = path
            self.clip = clip
        }
    }

    public static func spine(in layout: LayoutResult, rootID requestedRoot: UUID? = nil,
                             selectedTopicIDs: Set<UUID> = []) -> CGPath? {
        guard let rootID = requestedRoot ?? layout.order.first,
              let root = layout.frames[rootID],
              let lastJoint = layout.fishboneSpineEnds[rootID] else { return nil }

        let start = root.maxX + (selectedTopicIDs.contains(rootID) ? selectionOutset : 0)
        guard start < lastJoint else { return nil }
        let path = CGMutablePath()
        path.move(to: CGPoint(x: start, y: root.midY))
        path.addLine(to: CGPoint(x: lastJoint, y: root.midY))
        return path
    }

    public static func connector(
        to id: UUID, in layout: LayoutResult, style: BranchStyle, selectedTopicIDs: Set<UUID> = []
    ) -> Connector? {
        // Summary root topics are connected solely by their summary bracket, not by branch lines.
        guard !layout.summaryTopicIDs.contains(id) else { return nil }
        if !layout.summaryBrackets.isEmpty {
            if layout.summaryBracketParentIDs.contains(id) { return nil }
            if layout.summaryBracketParentIDs.isEmpty,
               layout.summaryBrackets.keys.contains(where: { layout.parents[$0] == id }) {
                return nil
            }
        }
        guard let parentID = layout.parents[id],
              let parent = layout.frames[parentID],
              let child = layout.frames[id] else { return nil }
        let endOutset = selectedTopicIDs.contains(id) ? selectionOutset : 0

        if let joint = layout.fishboneJoints[id] {
            let endY = child.midY < joint.y ? child.maxY : child.minY
            guard let clip = gapClip(from: joint.y, to: endY, startOutset: 0, endOutset: endOutset,
                                     vertical: true, bounds: layout.bounds) else { return nil }
            let path = CGMutablePath()
            path.move(to: joint)
            path.addLine(to: CGPoint(x: child.midX, y: endY))
            return Connector(path: path, clip: clip)
        }

        let vertical = layout.structure == .orgChart || layout.structure == .fishbone
        // For vertical layouts, construct the same path with the two axes exchanged.
        let start: CGPoint
        let end: CGPoint
        if vertical {
            let down = child.midY >= parent.midY
            start = CGPoint(x: down ? parent.maxY : parent.minY, y: parent.midX)
            end = CGPoint(x: down ? child.minY : child.maxY, y: child.midX)
        } else {
            let right = child.midX >= parent.midX
            start = CGPoint(x: right ? parent.maxX : parent.minX, y: parent.midY)
            end = CGPoint(x: right ? child.minX : child.maxX, y: child.midY)
        }

        let startOutset = selectedTopicIDs.contains(parentID) ? selectionOutset : 0
        guard let clip = gapClip(from: start.x, to: end.x, startOutset: startOutset, endOutset: endOutset,
                                 vertical: vertical, bounds: layout.bounds) else { return nil }
        let path = CGMutablePath()
        path.move(to: start)
        switch style {
        case .curve:
            let distance = end.x - start.x
            let sign: CGFloat = distance < 0 ? -1 : 1
            let startOffset = max(28, abs(distance) * 0.60) * sign
            let endOffset = max(24, abs(distance) * 0.45) * sign
            path.addCurve(
                to: end,
                control1: CGPoint(x: start.x + startOffset, y: start.y),
                control2: CGPoint(x: end.x - endOffset, y: end.y)
            )
        case .straight:
            path.addLine(to: end)
        case .rightAngle:
            let midpoint = (start.x + end.x) / 2
            let dx1 = abs(midpoint - start.x)
            let dx2 = abs(end.x - midpoint)
            let dy = abs(end.y - start.y)
            let radius = min(14, dx1, dx2, dy / 2)
            if radius > 1 {
                path.addArc(
                    tangent1End: CGPoint(x: midpoint, y: start.y),
                    tangent2End: CGPoint(x: midpoint, y: end.y),
                    radius: radius
                )
                path.addArc(
                    tangent1End: CGPoint(x: midpoint, y: end.y),
                    tangent2End: CGPoint(x: end.x, y: end.y),
                    radius: radius
                )
                path.addLine(to: end)
            } else {
                path.addLine(to: CGPoint(x: midpoint, y: start.y))
                path.addLine(to: CGPoint(x: midpoint, y: end.y))
                path.addLine(to: end)
            }
        }

        guard vertical else { return Connector(path: path, clip: clip) }
        var swapAxes = CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        return path.copy(using: &swapAxes).map { Connector(path: $0, clip: clip) }
    }

    // A diagonal stroke can cross a topic's edge even when its centerline stops there.
    private static func gapClip(
        from start: CGFloat, to end: CGFloat, startOutset: CGFloat, endOutset: CGFloat,
        vertical: Bool, bounds: CGRect
    ) -> CGRect? {
        let forward = end >= start
        let low = min(start, end) + (forward ? startOutset : endOutset)
        let high = max(start, end) - (forward ? endOutset : startOutset)
        guard high > low else { return nil }
        if vertical {
            return CGRect(x: bounds.minX, y: low, width: bounds.width, height: high - low)
        }
        return CGRect(x: low, y: bounds.minY, width: high - low, height: bounds.height)
    }
}
