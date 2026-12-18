import CoreGraphics
import Foundation

/// Reuses the visible geometry across pointer events while preserving front-to-back hit priority.
public struct TopicHitIndex {
    private let bvh: RectBVH<UUID>

    public init(layout: LayoutResult) {
        let items: [(CGRect, UUID)] = layout.order.compactMap { id in
            layout.frames[id].map { ($0, id) }
        }
        self.bvh = RectBVH(items, preferHigherIndex: true)
    }

    /// Returns the last drawn matching topic. Padding is a nonnegative distance in layout coordinates.
    public func frontmostTopic(
        at point: CGPoint, padding: CGFloat = 0, accepting: (UUID) -> Bool = { _ in true }
    ) -> UUID? {
        bvh.lastContaining(point, padding: padding, accepting: accepting)
    }

    /// Returns all topics whose frame intersects `rect`, preserving drawing order.
    public func topicsIntersecting(_ rect: CGRect) -> [UUID] {
        var hits: [(Int, UUID)] = []
        bvh.visitIntersecting(rect) { entry in
            hits.append((entry.index, entry.payload))
        }
        hits.sort { $0.0 < $1.0 }
        return hits.map(\.1)
    }

    /// Visits all topics whose bounding box is within `padding` of `point`.
    public func visitNear(_ point: CGPoint, padding: CGFloat, body: (UUID, CGRect) -> Void) {
        let pad = padding + bvh.roundingAllowance
        bvh.visitNear(point, padX: pad, padY: pad) { entry in
            body(entry.payload, entry.rect)
        }
    }
}
