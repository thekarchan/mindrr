import CoreGraphics
import Foundation

/// Finds the first overlapping pair in drawing order while excluding ancestors.
enum CollisionSearch {
    private struct Entry {
        let index: Int
        let id: UUID
        let frame: CGRect
    }

    static func firstPair(in result: LayoutResult) -> (UUID, UUID)? {
        let unsorted = result.order.enumerated().compactMap { index, id in
            result.frames[id].flatMap { frame in
                frame.width > 1 && frame.height > 1 ? Entry(index: index, id: id, frame: frame) : nil
            }
        }
        func ordered(useX: Bool) -> [Entry] {
            unsorted.sorted {
                let a = useX ? $0.frame.minX : $0.frame.minY
                let b = useX ? $1.frame.minX : $1.frame.minY
                return a == b ? $0.index < $1.index : a < b
            }
        }
        func projectedPairs(_ entries: [Entry], useX: Bool) -> Int {
            let ends = entries.map { useX ? $0.frame.maxX : $0.frame.maxY }.sorted()
            var expired = 0
            var pairs = 0
            for (index, entry) in entries.enumerated() {
                let start = useX ? entry.frame.minX : entry.frame.minY
                while expired < ends.count && ends[expired] - start <= 1 { expired += 1 }
                pairs += index - expired
            }
            return pairs
        }
        // A deep horizontal chain and a wide tree need opposite sweep directions.
        let byX = ordered(useX: true), byY = ordered(useX: false)
        let useX = projectedPairs(byX, useX: true) < projectedPairs(byY, useX: false)
        let entries = useX ? byX : byY
        func lower(_ entry: Entry) -> CGFloat { useX ? entry.frame.minX : entry.frame.minY }
        func upper(_ entry: Entry) -> CGFloat { useX ? entry.frame.maxX : entry.frame.maxY }

        var active: [Entry] = []
        var best: (Entry, Entry)?
        for entry in entries {
            active.removeAll { upper($0) - lower(entry) <= 1 }
            for other in active {
                let a = other.index < entry.index ? other : entry
                let b = other.index < entry.index ? entry : other
                if let best, (a.index > best.0.index || (a.index == best.0.index && b.index >= best.1.index)) {
                    continue
                }
                let intersection = a.frame.intersection(b.frame)
                guard !intersection.isNull, intersection.width > 1, intersection.height > 1,
                      !isAncestor(a.id, of: b.id, parents: result.parents),
                      !isAncestor(b.id, of: a.id, parents: result.parents) else { continue }
                best = (a, b)
            }
            active.append(entry)
        }
        return best.map { ($0.0.id, $0.1.id) }
    }

    private static func isAncestor(_ ancestor: UUID, of node: UUID, parents: [UUID: UUID]) -> Bool {
        var current = node
        while let parent = parents[current] {
            if parent == ancestor { return true }
            current = parent
        }
        return false
    }
}
