import CoreGraphics
import Foundation
import XCTest
@testable import MindKit

final class CollisionSearchTests: XCTestCase {
    func testIgnoresAncestorsAndOnePointContacts() {
        let root = UUID(), child = UUID(), peer = UUID(), missing = UUID()
        var result = LayoutResult.empty
        result.order = [root, child, missing, peer]
        result.parents[child] = root
        result.frames[root] = CGRect(x: 0, y: 0, width: 10, height: 10)
        result.frames[child] = CGRect(x: 0, y: 0, width: 10, height: 10)
        result.frames[peer] = CGRect(x: 9, y: 0, width: 10, height: 10)

        for structure in [Structure.logicRight, .logicBalanced, .orgChart, .fishbone] {
            result.structure = structure
            XCTAssertNil(CollisionSearch.firstPair(in: result))
            result.frames[peer] = CGRect(x: 8, y: 0, width: 10, height: 10)
            let pair = CollisionSearch.firstPair(in: result)
            XCTAssertEqual(pair?.0, root)
            XCTAssertEqual(pair?.1, peer)
            result.frames[peer] = CGRect(x: 9, y: 0, width: 10, height: 10)
        }
    }

    func testSweepMatchesDrawingOrderWithAncestorsAndTies() {
        var generator = SeededGenerator(state: 42)
        for structure in [Structure.logicRight, .logicBalanced, .orgChart, .fishbone] {
            for _ in 0..<150 {
                let ids = (0..<35).map { _ in UUID() }
                var result = LayoutResult.empty
                result.structure = structure
                result.order = ids
                for (index, id) in ids.enumerated() {
                    let x = Int.random(in: -8...8, using: &generator)
                    let y = Int.random(in: -8...8, using: &generator)
                    let width = Int.random(in: 1...8, using: &generator)
                    let height = Int.random(in: 1...8, using: &generator)
                    result.frames[id] = CGRect(x: x, y: y, width: width, height: height)
                    if index > 0, Bool.random(using: &generator) {
                        result.parents[id] = ids[Int.random(in: 0..<index, using: &generator)]
                    }
                }
                let expected = bruteForce(result)
                let actual = CollisionSearch.firstPair(in: result)
                XCTAssertEqual(actual?.0, expected?.0)
                XCTAssertEqual(actual?.1, expected?.1)
            }
        }
    }

    private func bruteForce(_ result: LayoutResult) -> (UUID, UUID)? {
        func isAncestor(_ ancestor: UUID, _ id: UUID) -> Bool {
            var current = id
            while let parent = result.parents[current] {
                if parent == ancestor { return true }
                current = parent
            }
            return false
        }
        for (i, idA) in result.order.enumerated() {
            guard let frameA = result.frames[idA] else { continue }
            for idB in result.order.dropFirst(i + 1) {
                guard let frameB = result.frames[idB],
                      !isAncestor(idA, idB), !isAncestor(idB, idA) else { continue }
                let intersection = frameA.intersection(frameB)
                if !intersection.isNull, intersection.width > 1, intersection.height > 1 {
                    return (idA, idB)
                }
            }
        }
        return nil
    }
}

struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}
