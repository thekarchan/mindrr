import CoreGraphics
import Foundation

/// Shared 1D-midpoint BVH for fast point, padded-point, and rectangle queries.
struct RectBVH<Payload> {
    struct Entry {
        let index: Int
        let rect: CGRect
        let payload: Payload
    }

    private struct Bounds {
        let minX: CGFloat
        let minY: CGFloat
        let maxX: CGFloat
        let maxY: CGFloat

        init(_ rect: CGRect) {
            minX = rect.minX
            minY = rect.minY
            maxX = rect.maxX
            maxY = rect.maxY
        }

        init(_ a: Bounds, _ b: Bounds) {
            minX = min(a.minX, b.minX)
            minY = min(a.minY, b.minY)
            maxX = max(a.maxX, b.maxX)
            maxY = max(a.maxY, b.maxY)
        }

        var isFinite: Bool { minX.isFinite && minY.isFinite && maxX.isFinite && maxY.isFinite }

        func contains(_ point: CGPoint, padX: CGFloat, padY: CGFloat) -> Bool {
            point.x >= minX - padX && point.x <= maxX + padX
                && point.y >= minY - padY && point.y <= maxY + padY
        }

        func intersects(_ rect: CGRect) -> Bool {
            maxX >= rect.minX && minX <= rect.maxX && maxY >= rect.minY && minY <= rect.maxY
        }
    }

    private struct Branch {
        indirect enum Contents {
            case leaf(ArraySlice<Entry>)
            case split(Branch, Branch)
        }

        let bounds: Bounds
        let minIndex: Int
        let maxIndex: Int
        let contents: Contents

        init(_ entries: ArraySlice<Entry>, first: Entry, preferHigherIndex: Bool) {
            if entries.count <= 8 {
                bounds = entries.dropFirst().reduce(Bounds(first.rect)) { Bounds($0, Bounds($1.rect)) }
                var lo = first.index
                var hi = first.index
                for entry in entries.dropFirst() {
                    if entry.index < lo { lo = entry.index }
                    if entry.index > hi { hi = entry.index }
                }
                minIndex = lo
                maxIndex = hi
                contents = .leaf(entries)
            } else {
                let mid = entries.startIndex + entries.count / 2
                let left = Branch(entries[..<mid], first: first, preferHigherIndex: preferHigherIndex)
                let right = Branch(entries[mid...], first: entries[mid], preferHigherIndex: preferHigherIndex)
                bounds = Bounds(left.bounds, right.bounds)
                minIndex = min(left.minIndex, right.minIndex)
                maxIndex = max(left.maxIndex, right.maxIndex)
                let leftFirst = preferHigherIndex ? (left.maxIndex > right.maxIndex) : (left.minIndex < right.minIndex)
                contents = leftFirst ? .split(left, right) : .split(right, left)
            }
        }

        func firstContaining(_ point: CGPoint, best: inout Entry?) {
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

        func lastContaining(
            _ point: CGPoint, padding: CGFloat, boundsPadding: CGFloat,
            accepting: (Payload) -> Bool, best: inout Entry?
        ) {
            guard maxIndex > (best?.index ?? -1), bounds.contains(point, padX: boundsPadding, padY: boundsPadding) else { return }
            switch contents {
            case .leaf(let entries):
                for entry in entries where entry.index > (best?.index ?? -1) {
                    let target = padding == 0 ? entry.rect : entry.rect.insetBy(dx: -padding, dy: -padding)
                    if target.contains(point), accepting(entry.payload) {
                        best = entry
                    }
                }
            case .split(let a, let b):
                a.lastContaining(point, padding: padding, boundsPadding: boundsPadding, accepting: accepting, best: &best)
                b.lastContaining(point, padding: padding, boundsPadding: boundsPadding, accepting: accepting, best: &best)
            }
        }

        func visitNear(_ point: CGPoint, padX: CGFloat, padY: CGFloat, body: (Entry) -> Void) {
            guard bounds.contains(point, padX: padX, padY: padY) else { return }
            switch contents {
            case .leaf(let entries):
                for entry in entries { body(entry) }
            case .split(let a, let b):
                a.visitNear(point, padX: padX, padY: padY, body: body)
                b.visitNear(point, padX: padX, padY: padY, body: body)
            }
        }

        func visitIntersecting(_ rect: CGRect, body: (Entry) -> Void) {
            guard bounds.intersects(rect) else { return }
            switch contents {
            case .leaf(let entries):
                for entry in entries where entry.rect.intersects(rect) { body(entry) }
            case .split(let a, let b):
                a.visitIntersecting(rect, body: body)
                b.visitIntersecting(rect, body: body)
            }
        }
    }

    private let root: Branch?
    private let fallback: [Entry]
    let roundingAllowance: CGFloat

    init(_ items: [(CGRect, Payload)], preferHigherIndex: Bool = false) {
        let entries = items.enumerated().map { Entry(index: $0.offset, rect: $0.element.0, payload: $0.element.1) }
        guard let first = entries.first, entries.allSatisfy({ Bounds($0.rect).isFinite }) else {
            root = nil
            fallback = entries
            roundingAllowance = 0
            return
        }
        let overall = entries.dropFirst().reduce(Bounds(first.rect)) { Bounds($0, Bounds($1.rect)) }
        let useX = overall.maxX - overall.minX >= overall.maxY - overall.minY
        let sorted = entries.sorted { useX ? $0.rect.midX < $1.rect.midX : $0.rect.midY < $1.rect.midY }
        root = sorted.first.map { Branch(sorted[...], first: $0, preferHigherIndex: preferHigherIndex) }
        fallback = []
        let magnitude = max(abs(overall.minX), abs(overall.maxX), abs(overall.minY), abs(overall.maxY))
        roundingAllowance = 8 * magnitude.ulp
    }

    func firstContaining(_ point: CGPoint) -> Payload? {
        guard let root else {
            return fallback.first(where: { $0.rect.contains(point) })?.payload
        }
        var best: Entry?
        root.firstContaining(point, best: &best)
        return best?.payload
    }

    func lastContaining(_ point: CGPoint, padding: CGFloat, accepting: (Payload) -> Bool) -> Payload? {
        guard let root else {
            return fallback.reversed().first {
                let target = padding == 0 ? $0.rect : $0.rect.insetBy(dx: -padding, dy: -padding)
                return target.contains(point) && accepting($0.payload)
            }?.payload
        }
        let boundsPadding = padding == 0 ? 0 : 2 * padding + roundingAllowance
        var best: Entry?
        root.lastContaining(point, padding: padding, boundsPadding: boundsPadding, accepting: accepting, best: &best)
        return best?.payload
    }

    func visitNear(_ point: CGPoint, padX: CGFloat, padY: CGFloat, body: (Entry) -> Void) {
        guard let root else {
            for entry in fallback { body(entry) }
            return
        }
        root.visitNear(point, padX: padX, padY: padY, body: body)
    }

    func visitIntersecting(_ rect: CGRect, body: (Entry) -> Void) {
        guard let root else {
            for entry in fallback where entry.rect.intersects(rect) { body(entry) }
            return
        }
        root.visitIntersecting(rect, body: body)
    }
}
