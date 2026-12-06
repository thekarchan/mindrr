import CoreGraphics
import XCTest
@testable import MindKit

final class TopicDropTargetsTests: XCTestCase {
    func testWideGapInEachLayoutMovesTopicBeforeTheFollowingSibling() throws {
        let first = Topic("First", children: [Topic("Tall branch"), Topic("Another branch")])
        let next = Topic("Next")
        let filler = Topic("Other side")
        let dragged = Topic("Dragged")

        for structure in Structure.allCases {
            let siblings = structure == .logicBalanced ? [first, filler, next, dragged] : [first, next, dragged]
            let root = Topic("Root", children: siblings)
            let config = LayoutConfig(horizontalGap: 96, verticalGap: 92)
            let layout = TreeLayout(config: config).layout(
                root: root, fontSize: 16, measurer: FixedWidthMeasurer(), structure: structure
            )
            let a = try XCTUnwrap(layout.frame(of: first.id))
            let b = try XCTUnwrap(layout.frame(of: next.id))
            let horizontal = structure == .orgChart || structure == .fishbone
            let midpoint = horizontal
                ? CGPoint(x: (a.maxX + b.minX) / 2, y: (a.midY + b.midY) / 2)
                : CGPoint(x: b.midX, y: (a.maxY + b.minY) / 2)
            let targets = TopicDropTargets(layout: layout, sourceTree: root, draggedIDs: [dragged.id])

            for zoom: CGFloat in [0.5, 1, 2] {
                guard case .target(.beforeSibling(let id), let guide?) = targets.hit(at: midpoint, zoom: zoom) else {
                    XCTFail("Missed the sibling gap in \(structure) at zoom \(zoom)")
                    continue
                }
                XCTAssertEqual(id, next.id)
                XCTAssertEqual(horizontal ? guide.start.x : guide.start.y, horizontal ? midpoint.x : midpoint.y)
                let moved = try root.moving(topicIDs: [dragged.id], adjacentTo: id, after: false)
                XCTAssertEqual(moved.children.suffix(2).map(\.id), [dragged.id, next.id])
            }
            XCTAssertEqual(targets.hit(at: CGPoint(x: b.midX, y: b.midY), zoom: 1),
                           .target(.asChild(parentID: next.id)))
            XCTAssertEqual(targets.hit(at: CGPoint(x: -10_000, y: -10_000), zoom: 1), .none)
        }
    }

    func testGapCannotOverrideAHitOnADescendantOfTheDraggedTopic() {
        let descendant = Topic("Descendant")
        let dragged = Topic("Dragged", children: [descendant])
        let before = Topic("Before")
        let after = Topic("After")
        let root = Topic("Root", children: [before, dragged, after])
        let layout = LayoutResult(
            frames: [root.id: CGRect(x: 0, y: 50, width: 40, height: 30),
                     before.id: CGRect(x: 80, y: 10, width: 70, height: 30),
                     descendant.id: CGRect(x: 100, y: 50, width: 40, height: 30),
                     after.id: CGRect(x: 80, y: 100, width: 70, height: 30)],
            parents: [before.id: root.id, descendant.id: dragged.id, after.id: root.id],
            depths: [:], branchIndices: [:], order: [root.id, before.id, dragged.id, descendant.id, after.id],
            bounds: CGRect(x: 0, y: 0, width: 150, height: 130)
        )
        let targets = TopicDropTargets(layout: layout, sourceTree: root, draggedIDs: [dragged.id])
        XCTAssertEqual(targets.hit(at: CGPoint(x: 120, y: 65), zoom: 1), .invalid)
    }

    func testTwoSiblingGapRemainsAvailableAndEndDropsActuallyReorder() throws {
        let first = Topic("First")
        let last = Topic("Last")
        let root = Topic("Root", children: [first, last])
        let config = LayoutConfig(horizontalGap: 120, verticalGap: 120)
        for structure: Structure in [.logicRight, .orgChart] {
            let horizontal = structure == .orgChart
            let layout = TreeLayout(config: config).layout(
                root: root, fontSize: 16, measurer: FixedWidthMeasurer(), structure: structure
            )
            let a = try XCTUnwrap(layout.frame(of: first.id))
            let b = try XCTUnwrap(layout.frame(of: last.id))

            func point(axis: CGFloat, across: CGFloat) -> CGPoint {
                horizontal ? CGPoint(x: axis, y: across) : CGPoint(x: across, y: axis)
            }
            let crossEdge = horizontal ? max(a.maxY, b.maxY) : max(a.maxX, b.maxX)
            let midpoint = ((horizontal ? a.maxX : a.maxY) + (horizontal ? b.minX : b.minY)) / 2
            let gapPoint = point(axis: midpoint, across: crossEdge + 13)
            let draggingLast = TopicDropTargets(layout: layout, sourceTree: root, draggedIDs: [last.id])
            let draggingFirst = TopicDropTargets(layout: layout, sourceTree: root, draggedIDs: [first.id])
            guard case .target(.afterSibling(let leftAnchor), let guide?) = draggingLast.hit(at: gapPoint, zoom: 1),
                  case .target(.beforeSibling(let rightAnchor), _) = draggingFirst.hit(at: gapPoint, zoom: 1) else {
                XCTFail("The gap must remain active whichever sibling is dragged")
                continue
            }
            XCTAssertEqual(leftAnchor, first.id)
            XCTAssertEqual(rightAnchor, last.id)
            XCTAssertEqual(horizontal ? guide.start.x : guide.start.y, midpoint)

            let before = point(axis: (horizontal ? a.minX : a.minY) - 36, across: horizontal ? a.midY : a.midX)
            let after = point(axis: (horizontal ? b.maxX : b.maxY) + 36, across: horizontal ? b.midY : b.midX)
            XCTAssertEqual(draggingLast.hit(at: before, zoom: 1), .target(.beforeSibling(siblingID: first.id)))
            XCTAssertEqual(draggingFirst.hit(at: after, zoom: 1), .target(.afterSibling(siblingID: last.id)))
            let moved = try root.moving(topicIDs: [last.id], adjacentTo: first.id, after: false)
            XCTAssertEqual(moved.children.map(\.id), [last.id, first.id])

            let outside = point(axis: (horizontal ? a.minX : a.minY) - 100, across: horizontal ? a.midY : a.midX)
            XCTAssertEqual(draggingLast.hit(at: outside, zoom: 1), .none)
        }
    }

    func testGapBetweenTwoDraggedSiblingsUsesAStationaryAnchor() throws {
        let first = Topic("First")
        let second = Topic("Second")
        let last = Topic("Last")
        let root = Topic("Root", children: [first, second, last])
        let layout = TreeLayout(config: LayoutConfig(verticalGap: 100)).layout(
            root: root, fontSize: 16, measurer: FixedWidthMeasurer()
        )
        let a = try XCTUnwrap(layout.frame(of: second.id))
        let b = try XCTUnwrap(layout.frame(of: last.id))
        let point = CGPoint(x: a.midX, y: (a.maxY + b.minY) / 2)
        let targets = TopicDropTargets(layout: layout, sourceTree: root, draggedIDs: [second.id, last.id])
        guard case .target(.afterSibling(let id), _?) = targets.hit(at: point, zoom: 1) else {
            XCTFail("An insertion slot must have a stationary anchor")
            return
        }
        XCTAssertEqual(id, first.id)
    }
}
