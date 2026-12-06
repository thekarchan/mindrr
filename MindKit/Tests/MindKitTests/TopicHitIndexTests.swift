import CoreGraphics
import Foundation
import Testing
import MindKit

struct TopicHitIndexTests {
    @Test(arguments: 0..<16)
    func indexedHitsMatchReverseDrawingOrder(seed: Int) {
        var random = SeededGenerator(state: UInt64(seed))
        let ids = (0..<128).map { _ in UUID() }
        var layout = LayoutResult.empty
        layout.order = ids + [ids[0], ids[4]]
        for id in ids where Int.random(in: 0..<8, using: &random) != 0 {
            layout.frames[id] = CGRect(
                x: Double(Int.random(in: -100...100, using: &random)) / 3,
                y: Double(Int.random(in: -100...100, using: &random)) / 3,
                width: Double(Int.random(in: 0...48, using: &random)) / 3,
                height: Double(Int.random(in: 0...48, using: &random)) / 3
            )
        }
        let index = TopicHitIndex(layout: layout)
        let excluded = Set(ids.prefix(seed * 7))
        let points = layout.frames.values.flatMap { frame in
            [CGPoint(x: frame.minX, y: frame.midY), CGPoint(x: frame.maxX, y: frame.maxY),
             CGPoint(x: frame.midX, y: frame.midY), CGPoint(x: frame.maxX.nextDown, y: frame.midY)]
        } + [.zero, CGPoint(x: 200, y: -200)]
        for padding: CGFloat in [0, 0.5, 4.0 / 3.0, 80] {
            for point in points {
                let expected = scan(layout, at: point, padding: padding, excluding: excluded)
                let actual = index.frontmostTopic(at: point, padding: padding) { !excluded.contains($0) }
                #expect(actual == expected, "Seed \(seed), point \(point), padding \(padding)")
            }
        }
    }

    @Test func unboundedGeometryKeepsDrawingPriority() {
        let first = UUID(), last = UUID()
        var layout = LayoutResult.empty
        layout.order = [first, last]
        layout.frames = [first: .infinite, last: CGRect(x: 0, y: 0, width: 10, height: 10)]
        let index = TopicHitIndex(layout: layout)
        #expect(index.frontmostTopic(at: CGPoint(x: 1, y: 1)) == last)
        #expect(index.frontmostTopic(at: CGPoint(x: -1, y: -1)) == first)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["MINDRR_BENCHMARK_HITS"] == "1"))
    func canvasHitBenchmark() {
        for branches in [10, 100] {
            let root = SampleDocument.wideTree(branches: branches)
            let layout = TreeLayout().layout(root: root, fontSize: 14, measurer: FixedWidthMeasurer())
            let points = layout.order.enumerated().compactMap { offset, id -> [CGPoint]? in
                guard offset % (layout.order.count / 500) == 0, let rect = layout.frames[id] else { return nil }
                return [CGPoint(x: rect.midX, y: rect.midY), CGPoint(x: layout.bounds.maxX + 1, y: rect.midY)]
            }.flatMap { $0 }
            let start = CFAbsoluteTimeGetCurrent()
            let index = TopicHitIndex(layout: layout)
            let buildMilliseconds = (CFAbsoluteTimeGetCurrent() - start) * 1_000
            func measure(_ hit: (CGPoint) -> UUID?) -> (Double, [UUID?]) {
                var times: [Double] = []
                var hits: [UUID?] = []
                for _ in 0..<7 {
                    let start = CFAbsoluteTimeGetCurrent()
                    hits = points.map(hit)
                    times.append((CFAbsoluteTimeGetCurrent() - start) * 1_000_000 / Double(points.count))
                }
                return (times.sorted()[times.count / 2], hits)
            }
            let (linear, expected) = measure { point in
                layout.order.reversed().first { layout.frames[$0]?.contains(point) == true }
            }
            let (indexed, actual) = measure { index.frontmostTopic(at: $0) }
            #expect(actual == expected)
            print("\(layout.order.count) topics / \(points.count) queries: \(linear) → \(indexed) µs/query (\(linear / indexed)×); index build \(buildMilliseconds) ms")
        }
    }

    private func scan(
        _ layout: LayoutResult, at point: CGPoint, padding: CGFloat = 0, excluding: Set<UUID> = []
    ) -> UUID? {
        layout.order.reversed().first { id in
            guard !excluding.contains(id), let frame = layout.frames[id] else { return false }
            return (padding == 0 ? frame : frame.insetBy(dx: -padding, dy: -padding)).contains(point)
        }
    }
}
