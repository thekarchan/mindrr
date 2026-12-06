import CoreGraphics
import Foundation

/// Reuses the visible geometry across pointer events while preserving front-to-back hit priority.
public struct TopicHitIndex {
    private struct Entry {
        let id: UUID
        let frame: CGRect
        let position: Int
    }

    private struct Bounds {
        let minX: CGFloat
        let minY: CGFloat
        let maxX: CGFloat
        let maxY: CGFloat

        init(_ frame: CGRect) {
            minX = frame.minX
            minY = frame.minY
            maxX = frame.maxX
            maxY = frame.maxY
        }

        init(_ a: Bounds, _ b: Bounds) {
            minX = min(a.minX, b.minX)
            minY = min(a.minY, b.minY)
            maxX = max(a.maxX, b.maxX)
            maxY = max(a.maxY, b.maxY)
        }

        var isFinite: Bool { minX.isFinite && minY.isFinite && maxX.isFinite && maxY.isFinite }

        func mayContain(_ point: CGPoint, padding: CGFloat) -> Bool {
            point.x >= minX - padding && point.x <= maxX + padding
                && point.y >= minY - padding && point.y <= maxY + padding
        }
    }

    private struct Node {
        indirect enum Contents {
            case leaf(ArraySlice<Entry>)
            case branch(Node, Node)
        }

        let bounds: Bounds
        let lastPosition: Int
        let contents: Contents

        init(_ entries: ArraySlice<Entry>, first: Entry) {
            if entries.count <= 8 {
                bounds = entries.dropFirst().reduce(Bounds(first.frame)) { Bounds($0, Bounds($1.frame)) }
                lastPosition = entries.reduce(first.position) { max($0, $1.position) }
                contents = .leaf(entries)
            } else {
                let middle = entries.startIndex + entries.count / 2
                let left = Node(entries[..<middle], first: first)
                let right = Node(entries[middle...], first: entries[middle])
                bounds = Bounds(left.bounds, right.bounds)
                lastPosition = max(left.lastPosition, right.lastPosition)
                contents = left.lastPosition > right.lastPosition ? .branch(left, right) : .branch(right, left)
            }
        }

        func find(
            _ point: CGPoint, padding: CGFloat, boundsPadding: CGFloat,
            accepting: (UUID) -> Bool, best: inout Entry?
        ) {
            guard lastPosition > (best?.position ?? -1), bounds.mayContain(point, padding: boundsPadding) else { return }
            switch contents {
            case .leaf(let entries):
                for entry in entries where entry.position > (best?.position ?? -1) {
                    if TopicHitIndex.contains(point, in: entry.frame, padding: padding), accepting(entry.id) {
                        best = entry
                    }
                }
            case .branch(let first, let second):
                first.find(point, padding: padding, boundsPadding: boundsPadding, accepting: accepting, best: &best)
                second.find(point, padding: padding, boundsPadding: boundsPadding, accepting: accepting, best: &best)
            }
        }
    }

    private let root: Node?
    private let unindexedEntries: [Entry]
    private let roundingAllowance: CGFloat

    public init(layout: LayoutResult) {
        let entries = layout.order.enumerated().compactMap { position, id in
            layout.frames[id].map { Entry(id: id, frame: $0, position: position) }
        }
        guard let first = entries.first, entries.allSatisfy({ Bounds($0.frame).isFinite }) else {
            root = nil
            unindexedEntries = entries
            roundingAllowance = 0
            return
        }

        let bounds = entries.dropFirst().reduce(Bounds(first.frame)) { Bounds($0, Bounds($1.frame)) }
        let useX = bounds.maxX - bounds.minX >= bounds.maxY - bounds.minY
        let sorted = entries.sorted { useX ? $0.frame.midX < $1.frame.midX : $0.frame.midY < $1.frame.midY }
        root = sorted.first.map { Node(sorted[...], first: $0) }
        unindexedEntries = []
        let coordinateMagnitude = max(abs(bounds.minX), abs(bounds.maxX), abs(bounds.minY), abs(bounds.maxY))
        roundingAllowance = 8 * coordinateMagnitude.ulp
    }

    /// Returns the last drawn matching topic. Padding is a nonnegative distance in layout coordinates.
    public func frontmostTopic(
        at point: CGPoint, padding: CGFloat = 0, accepting: (UUID) -> Bool = { _ in true }
    ) -> UUID? {
        guard let root else {
            return unindexedEntries.reversed().first {
                Self.contains(point, in: $0.frame, padding: padding) && accepting($0.id)
            }?.id
        }
        // Leave room for rounding when Core Graphics insets the origin and size separately.
        let boundsPadding = padding == 0 ? 0 : 2 * padding + roundingAllowance
        var best: Entry?
        root.find(point, padding: padding, boundsPadding: boundsPadding, accepting: accepting, best: &best)
        return best?.id
    }

    private static func contains(_ point: CGPoint, in frame: CGRect, padding: CGFloat) -> Bool {
        (padding == 0 ? frame : frame.insetBy(dx: -padding, dy: -padding)).contains(point)
    }
}
