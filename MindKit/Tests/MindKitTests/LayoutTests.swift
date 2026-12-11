import CoreGraphics
import XCTest
@testable import MindKit

final class LayoutTests: XCTestCase {
    private let measurer = FixedWidthMeasurer(charWidth: 8, lineHeight: 18)
    private let config = LayoutConfig()
    private let fontSize: CGFloat = 15

    private func layout(_ root: Topic) -> LayoutResult {
        TreeLayout(config: config).layout(root: root, fontSize: fontSize, measurer: measurer)
    }

    func testImageTopicWithNoTitleReservesSpaceForItsMarker() throws {
        let image = TopicImage(resourceName: "picture.png", width: 120, height: 80)
        let topic = Topic(title: RichText(""), style: TopicStyle(fontSize: 28), markers: [.flag], image: image)
        let result = layout(topic)
        let frame = try XCTUnwrap(result.frame(of: topic.id))
        let imageRect = try XCTUnwrap(result.imageRect(for: topic))
        let title = try XCTUnwrap(result.titleRect(for: topic, fontSize: 28, config: config, measurer: measurer))
        let metrics = TopicContentLayout(topic: topic, fontSize: 28)

        XCTAssertEqual(title.minY, imageRect.maxY + TopicContentLayout.imageGap, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(title.height, metrics.markerSize)
        XCTAssertEqual(title.minX, frame.minX + config.nodePaddingX + metrics.markerOffset, accuracy: 0.001)
        XCTAssertEqual(frame.maxY - title.maxY, config.nodePaddingY, accuracy: 0.001)
    }

    func testEmptyTopicWithMarkersPreservesMinimumTitleWidth() throws {
        let topic = Topic(title: RichText(""), markers: [.number(20)])
        let result = layout(topic)
        let title = try XCTUnwrap(result.titleRect(for: topic, fontSize: 16, config: config, measurer: measurer))
        let metrics = TopicContentLayout(topic: topic, fontSize: 16)
        let frame = try XCTUnwrap(result.frame(of: topic.id))

        XCTAssertGreaterThanOrEqual(title.width, 16)
        XCTAssertEqual(title.minX, frame.minX + config.nodePaddingX + metrics.markerOffset, accuracy: 0.001)
    }

    func testSingleNode() {
        let topic = Topic("Hello")
        let result = layout(topic)

        XCTAssertEqual(result.frames.count, 1)
        XCTAssertEqual(result.order, [topic.id])
        XCTAssertEqual(result.depths[topic.id], 0)
        XCTAssertEqual(result.branchIndices[topic.id], 0)
        XCTAssertNil(result.parents[topic.id])

        let frame = try! XCTUnwrap(result.frames[topic.id])
        XCTAssertEqual(frame.width, 40 + 2 * config.nodePaddingX, accuracy: 0.5)
        XCTAssertEqual(frame.height, 18 + 2 * config.nodePaddingY, accuracy: 0.5)

        // Bounds always include canvas padding.
        XCTAssertGreaterThan(result.bounds.width, frame.width)
    }

    func testTopicInsetsReserveExtraSpaceOnlyForNotes() throws {
        let plain = Topic("Plain")
        let noted = Topic(title: RichText("Noted"), note: "Note")
        let custom = Topic(title: RichText("Aligned"), style: TopicStyle(textAlignment: .right, customWidth: 180))
        let result = layout(Topic("Root", children: [plain, noted, custom]))

        for topic in [plain, noted, custom] {
            let frame = try XCTUnwrap(result.frame(of: topic.id))
            let title = try XCTUnwrap(result.titleRect(for: topic, fontSize: fontSize, config: config, measurer: measurer))
            XCTAssertEqual(title.minX - frame.minX, config.nodePaddingX, accuracy: 0.001)
            let trailing = topic.note == nil ? config.nodePaddingX : TopicContentLayout.trailingBadgeInset
            XCTAssertEqual(frame.maxX - title.maxX, trailing, accuracy: 0.001)
            XCTAssertEqual(result.textRect(for: topic)?.width, title.width)
            let badge = try XCTUnwrap(result.noteBadgeRect(for: topic.id, config: config))
            let glyph = badge.insetBy(dx: 1, dy: 0)
            XCTAssertGreaterThanOrEqual(glyph.minX - title.maxX, 2)
            XCTAssertGreaterThanOrEqual(frame.maxX - glyph.maxX, 2)
        }
        XCTAssertEqual(result.frame(of: custom.id)?.width, 180)
    }

    func testChildrenAreStackedWithoutOverlap() {
        let childA = Topic("A")
        let childB = Topic("B")
        let childC = Topic("C")
        let root = Topic("Root", children: [childA, childB, childC])
        let result = layout(root)

        let rootFrame = try! XCTUnwrap(result.frames[root.id])
        let frames = [childA, childB, childC].compactMap { result.frames[$0.id] }
        XCTAssertEqual(frames.count, 3)

        // All children share the same column.
        let expectedX = rootFrame.maxX + config.horizontalGap
        for frame in frames {
            XCTAssertEqual(frame.minX, expectedX, accuracy: 0.5)
        }

        // Sorted by y, siblings must not overlap and must keep the vertical gap.
        let sorted = frames.sorted { $0.minY < $1.minY }
        for (previous, next) in zip(sorted, sorted.dropFirst()) {
            let gap = next.minY - previous.maxY
            XCTAssertEqual(gap, config.verticalGap, accuracy: 0.5)
        }
    }

    func testParentIsVerticallyCenteredOnChildren() {
        let root = Topic("Root", children: [Topic("A"), Topic("B")])
        let result = layout(root)

        let rootFrame = try! XCTUnwrap(result.frames[root.id])
        let childFrames = root.children.compactMap { result.frames[$0.id] }
        let spanMidY = (childFrames.map(\.minY).min()! + childFrames.map(\.maxY).max()!) / 2
        XCTAssertEqual(rootFrame.midY, spanMidY, accuracy: 0.5)
    }

    func testCollapsedTopicHidesSubtree() {
        var root = Topic("Root", children: [Topic("A"), Topic("B")])
        root.collapsed = true
        let result = layout(root)

        XCTAssertEqual(result.frames.count, 1)
        XCTAssertEqual(result.order, [root.id])
    }

    func testTopicDisclosureTracksBranchDirectionAndFolding() throws {
        let leaf = Topic("Leaf")
        let branch = Topic("Branch", children: [leaf, Topic("Peer")])
        let root = Topic("Root", children: [Topic("First", children: [Topic("Rib")]), branch])

        for structure in [Structure.logicRight, .logicBalanced, .orgChart, .fishbone] {
            let engine = TreeLayout(config: config)
            let expanded = engine.layout(root: root, fontSize: fontSize, measurer: measurer, structure: structure)
            let folded = engine.layout(root: root.togglingCollapse(for: branch.id),
                                       fontSize: fontSize, measurer: measurer, structure: structure)
            let toggle = try XCTUnwrap(expanded.topicDisclosure(for: branch.id))
            let badge = try XCTUnwrap(folded.topicDisclosure(for: branch.id))
            let frame = try XCTUnwrap(folded.frame(of: branch.id))
            let expandedFrame = try XCTUnwrap(expanded.frame(of: branch.id))

            XCTAssertEqual(toggle.hiddenChildCount, 0)
            XCTAssertEqual(badge.hiddenChildCount, 2)
            XCTAssertEqual(badge.rect.offsetBy(dx: -frame.minX, dy: -frame.minY),
                           toggle.rect.offsetBy(dx: -expandedFrame.minX, dy: -expandedFrame.minY))
            XCTAssertFalse(badge.rect.intersects(frame))
            XCTAssertFalse(badge.rect.intersects(try XCTUnwrap(folded.noteBadgeRect(for: branch.id))))
            XCTAssertFalse(toggle.rect.intersects(try XCTUnwrap(expanded.noteBadgeRect(for: branch.id))))
            XCTAssertTrue(folded.bounds.contains(badge.rect))
            XCTAssertNotNil(expanded.frame(of: leaf.id))
            XCTAssertNil(expanded.topicDisclosure(for: leaf.id))
            XCTAssertNil(folded.frame(of: leaf.id))
            if structure == .logicBalanced {
                XCTAssertLessThan(badge.rect.maxX, frame.minX)
                XCTAssertEqual(badge.rect.midY, frame.midY, accuracy: 0.001)
                XCTAssertEqual(toggle.rect.midY, expandedFrame.midY, accuracy: 0.001)
            } else if structure == .logicRight {
                XCTAssertGreaterThan(badge.rect.minX, frame.maxX)
                XCTAssertEqual(badge.rect.midY, frame.midY, accuracy: 0.001)
                XCTAssertEqual(toggle.rect.midY, expandedFrame.midY, accuracy: 0.001)
            } else {
                XCTAssertGreaterThan(badge.rect.minY, frame.maxY)
                XCTAssertEqual(badge.rect.midX, frame.midX, accuracy: 0.001)
                XCTAssertEqual(toggle.rect.midX, expandedFrame.midX, accuracy: 0.001)
            }
            if structure == .fishbone {
                let upperBranch = root.children[0]
                let upper = try XCTUnwrap(folded.topicDisclosure(for: upperBranch.id))
                let upperFrame = try XCTUnwrap(folded.frame(of: upperBranch.id))
                XCTAssertLessThan(upper.rect.maxY, upperFrame.minY)
                XCTAssertEqual(upper.rect.midX, upperFrame.midX, accuracy: 0.001)
                XCTAssertFalse(upper.rect.intersects(try XCTUnwrap(folded.noteBadgeRect(for: upperBranch.id))))
            }
        }
    }

    func testAlternateStructuresPlaceBranchesAndKeepTreeOrder() throws {
        let first = Topic("First", children: [Topic("A longer nested node"), Topic("Peer")])
        var second = Topic("Second", children: [Topic("Hidden")])
        second.collapsed = true
        let root = Topic("Root", children: [first, second])

        for structure in [Structure.logicBalanced, .orgChart, .fishbone] {
            let result = TreeLayout(config: config).layout(
                root: root, fontSize: fontSize, measurer: measurer, structure: structure
            )
            let center = try XCTUnwrap(result.frames[root.id])
            let a = try XCTUnwrap(result.frames[first.id])
            let b = try XCTUnwrap(result.frames[second.id])
            let descendant = try XCTUnwrap(result.frames[first.children[0].id])

            XCTAssertEqual(result.order, [root.id, first.id] + first.children.map(\.id) + [second.id])
            XCTAssertEqual(result.parents[second.id], root.id)
            XCTAssertEqual(result.branchIndices[second.id], 1)
            XCTAssertNil(result.frames[second.children[0].id])
            XCTAssertTrue(result.frames.values.allSatisfy { result.bounds.contains($0) })

            let frames = Array(result.frames.values)
            for (index, frame) in frames.enumerated() {
                XCTAssertTrue(frames.dropFirst(index + 1).allSatisfy { !$0.intersects(frame) })
            }

            switch structure {
            case .logicBalanced:
                XCTAssertGreaterThan(a.minX, center.maxX)
                XCTAssertLessThan(b.maxX, center.minX)
                XCTAssertGreaterThan(descendant.minX, a.maxX)
                XCTAssertNil(BranchGeometry.spine(in: result))
            case .orgChart:
                XCTAssertEqual(a.minY, b.minY)
                XCTAssertGreaterThan(a.minY, center.maxY)
                XCTAssertGreaterThan(descendant.minY, a.maxY)
                XCTAssertEqual(
                    BranchGeometry.connector(to: first.id, in: result, style: .rightAngle)?.path.currentPoint,
                    CGPoint(x: a.midX, y: a.minY)
                )
            case .fishbone:
                XCTAssertLessThan(a.maxY, center.minY)
                XCTAssertGreaterThan(b.minY, center.maxY)
                XCTAssertLessThan(descendant.maxY, a.minY)
                XCTAssertEqual(BranchGeometry.spine(in: result)?.currentPoint, result.fishboneJoints[second.id])
                XCTAssertEqual(
                    BranchGeometry.connector(to: first.id, in: result, style: .curve)?.path.currentPoint,
                    CGPoint(x: a.midX, y: a.maxY)
                )
            case .logicRight:
                XCTFail("Unexpected structure")
            }
        }
    }

    func testBranchIndicesFollowFirstLevelChildren() {
        let a = Topic("A", children: [Topic("A1")])
        let b = Topic("B", children: [Topic("B1")])
        let root = Topic("Root", children: [a, b])
        let result = layout(root)

        XCTAssertEqual(result.branchIndices[root.id], 0)
        XCTAssertEqual(result.branchIndices[a.id], 0)
        XCTAssertEqual(result.branchIndices[a.children[0].id], 0)
        XCTAssertEqual(result.branchIndices[b.id], 1)
        XCTAssertEqual(result.branchIndices[b.children[0].id], 1)
        XCTAssertEqual(result.depths[b.children[0].id], 2)
    }

    func testDeepChainKeepsSingleColumn() {
        var node = Topic("leaf")
        for index in 0 ..< 20 {
            node = Topic("n\(index)", children: [node])
        }
        let result = layout(node)

        XCTAssertEqual(result.frames.count, 21)
        XCTAssertEqual(Set(result.depths.values), Set(0 ... 20))
    }

    func testWideTreeLayoutIsCompleteAndFast() {
        let root = SampleDocument.wideTree()
        let start = CFAbsoluteTimeGetCurrent()
        let result = layout(root)
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        XCTAssertEqual(result.frames.count, root.subtreeCount)
        XCTAssertEqual(result.frames.count, 1011)
        // Allow for debug builds and shared CI load while catching quadratic regressions.
        XCTAssertLessThan(elapsed, 0.15, "Layout of ~1.1k topics took \(elapsed)s")
    }

    func testDeepTreePreservesAllFramesAndParentOrder() throws {
        var root = Topic("Leaf")
        for index in 0..<999 {
            root = Topic("Level \(index)", children: [root])
        }

        for structure in [Structure.logicRight, .orgChart] {
            let result = TreeLayout(config: config).layout(
                root: root, fontSize: fontSize, measurer: measurer, structure: structure
            )
            XCTAssertEqual(result.frames.count, 1_000)
            for id in result.order.dropFirst() {
                let parentID = try XCTUnwrap(result.parents[id])
                let parent = try XCTUnwrap(result.frames[parentID])
                let child = try XCTUnwrap(result.frames[id])
                if structure == .logicRight {
                    XCTAssertGreaterThanOrEqual(child.minX, parent.maxX)
                } else {
                    XCTAssertGreaterThanOrEqual(child.minY, parent.maxY)
                }
                XCTAssertTrue(result.bounds.contains(child))
            }
        }
    }

    func testSummaryDepthMatchesSummarizedTopics() throws {
        let child1 = Topic("Child 1")
        let child2 = Topic("Child 2")
        let main = Topic("Main", children: [child1, child2])
        let root = Topic("Root", children: [main])
        let summary = Summary(topicIDs: [child1.id, child2.id], summaryTopic: Topic("Summary"))
        let result = TreeLayout(config: config).layout(
            root: root, summaries: [summary], fontSize: 16, measurer: measurer
        )
        XCTAssertEqual(result.depths[child1.id], 2)
        XCTAssertEqual(result.depths[summary.summaryTopic.id], 2)
        XCTAssertEqual(result.fontSize(for: summary.summaryTopic, fallback: Theme()), 12.0)
    }

    func testExpandingSummaryNoteOnlyResizesItsCard() throws {
        let branches = (1...8).map { index in
            Topic("Topic \(index)", children: index == 6 ? (1...3).map { Topic("Subtopic \($0)") } : [])
        }
        let root = Topic("Central Topic", children: branches)
        var card = Topic("Summary")
        card.note = "First line\nSecond line\nThird line\nFourth line\nFifth line"
        let tree = TreeLayout(config: config)

        for structure in Structure.allCases {
            let covered = structure == .logicBalanced ? [branches[1], branches[3], branches[5]] : Array(branches.prefix(6))
            let summary = Summary(topicIDs: covered.map(\.id), summaryTopic: card)
            let sheet = Sheet(structure: structure, root: root, summaries: [summary])
            let collapsed = tree.layout(sheet: sheet, measurer: measurer, expandedNoteIDs: [])
            let expanded = tree.layout(sheet: sheet, measurer: measurer, expandedNoteIDs: [card.id])
            let collapsedFrame = try XCTUnwrap(collapsed.frame(of: card.id))
            let expandedFrame = try XCTUnwrap(expanded.frame(of: card.id))

            XCTAssertEqual(collapsedFrame.origin, expandedFrame.origin, "\(structure)")
            XCTAssertEqual(collapsedFrame.width, expandedFrame.width, "\(structure)")
            XCTAssertLessThan(collapsedFrame.height, expandedFrame.height, "\(structure)")
            XCTAssertEqual(collapsed.summaryBrackets, expanded.summaryBrackets, "\(structure)")
            XCTAssertEqual(collapsed.frames.filter { $0.key != card.id }, expanded.frames.filter { $0.key != card.id }, "\(structure)")
            XCTAssertEqual(collapsed.notePreviews[card.id]?.isExpanded, false)
            XCTAssertEqual(expanded.notePreviews[card.id]?.text, card.note)
            XCTAssertNil(CollisionSearch.firstPair(in: expanded), "\(structure)")
        }
    }

    func testCrossLevelSummaryEncompassesAllSelectedTopicsAndSubtrees() throws {
        let leaf1 = Topic("Leaf 1")
        let child1 = Topic("Child 1", children: [leaf1])
        let main1 = Topic("Main 1", children: [child1])
        let main2 = Topic("Main 2")
        let root = Topic("Root", children: [main1, main2])

        let summary = Summary(topicIDs: [child1.id, main2.id], summaryTopic: Topic("Summary"))
        let result = TreeLayout(config: config).layout(
            root: root, summaries: [summary], fontSize: 16, measurer: measurer
        )

        let bracket = try XCTUnwrap(result.summaryBrackets[summary.id])
        let child1Frame = try XCTUnwrap(result.frames[child1.id])
        let leaf1Frame = try XCTUnwrap(result.frames[leaf1.id])
        let main2Frame = try XCTUnwrap(result.frames[main2.id])
        let summaryFrame = try XCTUnwrap(result.frames[summary.summaryTopic.id])

        // Bracket must encompass from topmost of child1's subtree to bottommost of main2
        let expectedMinY = min(child1Frame.minY, leaf1Frame.minY, main2Frame.minY)
        let expectedMaxY = max(child1Frame.maxY, leaf1Frame.maxY, main2Frame.maxY)
        XCTAssertEqual(bracket.minY, expectedMinY, accuracy: 0.1)
        XCTAssertEqual(bracket.maxY, expectedMaxY, accuracy: 0.1)

        // Bracket must be positioned to the right of all encompassed topics and their subtrees
        XCTAssertGreaterThanOrEqual(bracket.minX, max(child1Frame.maxX, leaf1Frame.maxX, main2Frame.maxX))

        // Summary topic must be positioned to the right of the bracket
        XCTAssertGreaterThanOrEqual(summaryFrame.minX, bracket.maxX)
    }

    func testDeepTreeWithSummaryRemainsResponsive() throws {
        let leaf = Topic("Leaf")
        var root = leaf
        for index in 0..<999 {
            root = Topic("Level \(index)", children: [root])
        }
        let summary = Summary(topicIDs: [leaf.id], summaryTopic: Topic("Summary"))
        let start = CFAbsoluteTimeGetCurrent()
        let result = TreeLayout(config: config).layout(
            root: root, summaries: [summary], fontSize: fontSize, measurer: measurer
        )
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        let leafFrame = try XCTUnwrap(result.frames[leaf.id])
        let summaryFrame = try XCTUnwrap(result.frames[summary.summaryTopic.id])

        XCTAssertEqual(result.frames.count, 1_001)
        XCTAssertGreaterThan(summaryFrame.minX, leafFrame.maxX)
        XCTAssertTrue(result.bounds.contains(summaryFrame))
        XCTAssertNotNil(result.summaryBrackets[summary.id])
        XCTAssertLessThan(elapsed, 0.5, "Deep tree with a summary took \(elapsed)s")
    }

    func testWideTreeWithManySummariesRemainsResponsive() {
        let root = SampleDocument.wideTree()
        let summaries = root.children.flatMap { branch in
            branch.children.prefix(2).map { Summary(topicIDs: [$0.id], summaryTopic: Topic("Summary")) }
        }
        let start = CFAbsoluteTimeGetCurrent()
        let result = TreeLayout(config: config).layout(
            root: root, summaries: summaries, fontSize: fontSize, measurer: measurer
        )
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        XCTAssertEqual(result.frames.count, 1_031)
        XCTAssertNil(CollisionSearch.firstPair(in: result))
        XCTAssertLessThan(elapsed, 0.5, "Wide tree with summaries took \(elapsed)s")
    }

    func testSummarizingExpandedParentAvoidsItsDescendants() throws {
        let first = Topic("First", children: (1...6).map { Topic("Child \($0)") })
        let second = Topic("Second", children: (1...6).map { Topic("Other \($0)") })
        let root = Topic("Root", children: [first, second, Topic("Third")])

        for structure in [Structure.logicRight, .logicBalanced, .orgChart, .fishbone] {
            for target in [first, second] {
                let summary = Summary(topicIDs: [target.id], summaryTopic: Topic("Summary"))
                let result = TreeLayout(config: config).layout(
                    root: root, summaries: [summary], fontSize: fontSize,
                    measurer: measurer, structure: structure
                )
                let summaryFrame = try XCTUnwrap(result.frames[summary.summaryTopic.id])
                let bracket = try XCTUnwrap(result.summaryBrackets[summary.id])
                let childFrames = try target.children.map { try XCTUnwrap(result.frames[$0.id]) }
                XCTAssertTrue(childFrames.allSatisfy { !$0.intersects(summaryFrame) })
                XCTAssertNil(CollisionSearch.firstPair(in: result), "Overlapping topics in \(structure)")
                if structure == .logicBalanced && target.id == second.id {
                    XCTAssertLessThan(bracket.maxX, try XCTUnwrap(childFrames.map(\.minX).min()))
                } else {
                    XCTAssertGreaterThan(bracket.minX, try XCTUnwrap(childFrames.map(\.maxX).max()))
                }
            }
        }
    }

    func testOrgChartCentersParentOverDescendantSpan() throws {
        let branches = (0..<4).map { _ in
            Topic("Department", children: (0..<3).map { _ in Topic("Team") })
        }
        let root = Topic("Company", children: branches)
        let result = TreeLayout(config: config).layout(
            root: root, fontSize: fontSize, measurer: measurer, structure: .orgChart
        )
        let rootFrame = try XCTUnwrap(result.frames[root.id])
        let leafFrames = try branches.flatMap(\.children).map { try XCTUnwrap(result.frames[$0.id]) }
        let left = try XCTUnwrap(leafFrames.map(\.minX).min())
        let right = try XCTUnwrap(leafFrames.map(\.maxX).max())
        XCTAssertEqual(rootFrame.midX, (left + right) / 2, accuracy: 0.5)
        XCTAssertNil(CollisionSearch.firstPair(in: result))
    }

    func testVerticalLayoutsKeepSummaryClearInMixedSizeTree() {
        let variant = 11
        for chinese in [true, false] {
            let branches = (0..<5).map { branch in
                Topic(chinese ? "分支\(branch)" : "Branch \(branch)",
                      children: (0..<(2 + (branch + variant) % 3)).map { item in
                    let title = chinese ? "长标题" : "Long title "
                    let children = (0..<(item % 3)).map {
                        Topic(chinese ? "节点\($0)\(branch)\(item)" : "Node \($0)")
                    }
                    var topic = Topic(String(repeating: title, count: 1 + (item + variant) % 4), children: children)
                    if (item + variant) % 4 == 0 { topic.note = chinese ? "笔记\n第二行" : "Note\nSecond line" }
                    if (item + variant) % 5 == 0 {
                        topic.image = TopicImage(resourceName: "test.png", width: 55 + Double(item * 7), height: 45)
                    }
                    if (item + branch + variant) % 7 == 0 { topic.collapsed = true }
                    return topic
                })
            }
            let root = Topic("Root", children: branches)
            let summary = Summary(topicIDs: [branches[3].children[0].id, branches[3].children[1].id],
                                  summaryTopic: Topic("Group"))
            for structure in [Structure.orgChart, .fishbone] {
                let result = TreeLayout(config: config).layout(
                    root: root, summaries: [summary], fontSize: fontSize, measurer: measurer, structure: structure
                )
                XCTAssertNil(CollisionSearch.firstPair(in: result), "Overlapping topics in \(structure), chinese=\(chinese)")
            }
        }
    }

    func testCrossBranchSummaryAvoidsInterveningTopics() {
        let variant = 10
        let branches = (0..<5).map { branch in
            Topic("分支\(branch)", children: (0..<(2 + (branch + variant) % 3)).map { item in
                var topic = Topic(String(repeating: "长标题", count: 1 + (item + variant) % 4),
                                  children: (0..<(item % 3)).map { Topic("节点\($0)\(branch)\(item)") })
                if (item + variant) % 4 == 0 { topic.note = "笔记\n第二行" }
                if (item + variant) % 5 == 0 {
                    topic.image = TopicImage(resourceName: "test.png", width: 55 + Double(item * 7), height: 45)
                }
                if (item + branch + variant) % 7 == 0 { topic.collapsed = true }
                return topic
            })
        }
        let root = Topic("Root", children: branches)
        let summaries = [
            Summary(topicIDs: [branches[0].children[0].id, branches[3].children[1].id],
                    summaryTopic: Topic("Cross", children: [Topic("Cross child")])),
            Summary(topicIDs: [branches[2].id], summaryTopic: Topic("Second", children: [Topic("Second child")]))
        ]
        for structure in [Structure.logicRight, .logicBalanced, .orgChart, .fishbone] {
            let result = TreeLayout(config: config).layout(
                root: root, summaries: summaries, fontSize: fontSize, measurer: measurer, structure: structure
            )
            XCTAssertNil(CollisionSearch.firstPair(in: result), "Overlapping topics in \(structure)")
            XCTAssertTrue(summaries.allSatisfy { result.summaryBrackets[$0.id] != nil })
        }
    }

    func testFishboneUpperSummaryReservesSpaceBeforeNextSibling() throws {
        let children = [Topic("First"), Topic("Second"), Topic("Third"), Topic("Fourth long sibling")]
        let branch = Topic("Branch", children: children)
        let root = Topic("Root", children: [branch])
        let summary = Summary(topicIDs: [children[1].id, children[2].id], summaryTopic: Topic("Group"))
        let result = TreeLayout(config: config).layout(
            root: root, summaries: [summary], fontSize: fontSize, measurer: measurer, structure: .fishbone
        )
        let summaryFrame = try XCTUnwrap(result.frames[summary.summaryTopic.id])
        let nextFrame = try XCTUnwrap(result.frames[children[3].id])
        XCTAssertGreaterThanOrEqual(nextFrame.minX, summaryFrame.maxX)
        XCTAssertNil(CollisionSearch.firstPair(in: result))
    }

    func testCoreTextMeasurementPreservesWrappingAndSingleLineSpacing() {
        let measurer = CoreTextMeasurer()
        let short = measurer.measure(RichText("叶子 1.1"), fontSize: fontSize, maxWidth: 292)
        let trailingSpace = measurer.measure(RichText("叶子 1.1  "), fontSize: fontSize, maxWidth: 292)
        let wrapped = measurer.measure(RichText("叶子 1.1"), fontSize: fontSize, maxWidth: 25)
        let multiline = measurer.measure(RichText("叶子\n根节点"), fontSize: fontSize, maxWidth: 292)

        XCTAssertEqual(short, trailingSpace)
        XCTAssertGreaterThan(short.height, 0)
        XCTAssertLessThanOrEqual(wrapped.width, 25)
        XCTAssertGreaterThan(wrapped.height, short.height)
        XCTAssertGreaterThan(multiline.height, short.height)
        XCTAssertEqual(measurer.measure(RichText("叶子 1.1"), fontSize: fontSize, maxWidth: 292), short)
    }

    func testTopicTitlesWrapByDefaultAtMaxTopicWidthAndRespectCustomWidth() throws {
        let longLine = "长标题 " + String(repeating: "7", count: 90) + " 尾端"
        let note = String(repeating: "A separate note should wrap. ", count: 16)
        let topic = Topic(title: RichText(longLine), note: note)
        let explicitBreak = Topic(longLine + "\nSecond line")
        var customWide = Topic(title: RichText(longLine))
        customWide.customWidth = 1200
        let sheet = Sheet(root: Topic("Root", children: [topic, explicitBreak, customWide]))
        let layout = TreeLayout(config: config).layout(sheet: sheet, measurer: CoreTextMeasurer(), expandedNoteIDs: [])
        let renderer = MindMapRenderer(theme: sheet.theme, config: config)
        let snapshot = renderer.drawingSnapshot(sheet: sheet, layout: layout)

        // Topic without customWidth wraps within defaultMaxTopicWidth
        let topicFrame = try XCTUnwrap(layout.frame(of: topic.id))
        XCTAssertLessThanOrEqual(topicFrame.width, config.defaultMaxTopicWidth + 1)
        let titleGeometry = try XCTUnwrap(renderer.titleDrawingGeometry(for: topic.id, in: snapshot))
        XCTAssertGreaterThan(titleGeometry.lineCount, 1)

        // Custom wide topic respects customWidth and stays single-line if width permits
        let customWideFrame = try XCTUnwrap(layout.frame(of: customWide.id))
        XCTAssertEqual(customWideFrame.width, 1200, accuracy: 0.01)
        let customWideGeometry = try XCTUnwrap(renderer.titleDrawingGeometry(for: customWide.id, in: snapshot))
        XCTAssertEqual(customWideGeometry.lineCount, 1)

        let noteRect = try XCTUnwrap(renderer.noteRect(for: topic, layout: layout))
        XCTAssertEqual(noteRect.width, titleGeometry.rect.width, accuracy: 0.01)
        let toggle = try XCTUnwrap(renderer.noteDisclosureGeometry(for: topic.id, in: snapshot)?.button)
        XCTAssertEqual(toggle.minX, noteRect.maxX + 2, accuracy: 0.01)
        XCTAssertTrue(SVGExporter.export(sheet: sheet, layout: layout).contains("长标题"))
    }

    func testNoteRewrapsToFitTheCurrentTopicWidth() throws {
        let note = Array(repeating: "A note that wraps", count: 18).joined(separator: " ")
        let narrow = Topic(title: RichText("Short"), note: note)
        var wide = Topic(title: RichText(String(repeating: "长文字", count: 70)), markers: [.flag], note: note)
        wide.customWidth = 1000
        let sheet = Sheet(root: Topic("Root", children: [narrow, wide]))
        let tree = TreeLayout(config: config)
        let measurer = CoreTextMeasurer()
        let renderer = MindMapRenderer(theme: sheet.theme, config: config)

        let interactive = tree.layout(sheet: sheet, measurer: measurer, expandedNoteIDs: [])
        XCTAssertTrue(interactive.hasNoteDisclosure(for: narrow.id))
        XCTAssertFalse(interactive.hasNoteDisclosure(for: wide.id))

        let full = tree.layout(sheet: sheet, measurer: measurer)
        let narrowNote = try XCTUnwrap(renderer.noteRect(for: narrow, layout: full))
        let wideNote = try XCTUnwrap(renderer.noteRect(for: wide, layout: full))
        XCTAssertGreaterThan(wideNote.width, narrowNote.width)
        XCTAssertLessThan(wideNote.height, narrowNote.height)
        XCTAssertEqual(full.frame(of: wide.id)?.size, interactive.frame(of: wide.id)?.size)
        XCTAssertTrue(SVGExporter.export(sheet: sheet, layout: full).contains("A note that wraps"))
    }

    func testTopicCustomWidthAdjustmentAndRoundTrip() throws {
        let longText = "账单默认进入核诊所分别处理，江门诊所按“首端跑递账单”规则执行，其他诊所按收费版本和患者关系共同确定。"
        var topic = Topic(longText)
        let root = Topic("Root", children: [topic])
        let tree = TreeLayout(config: config)
        let measurer = CoreTextMeasurer()

        // 1. Default max width wraps long text and clamps node width to defaultMaxTopicWidth
        let defaultLayout = tree.layout(root: root, fontSize: 14, measurer: measurer)
        let defaultFrame = try XCTUnwrap(defaultLayout.frame(of: topic.id))
        XCTAssertLessThanOrEqual(defaultFrame.width, config.defaultMaxTopicWidth + 1)
        XCTAssertGreaterThan(defaultFrame.height, 30) // Wrapped to multiple lines

        // 2. Custom width expansion
        topic.customWidth = 600
        var rootCustom = Topic("Root", children: [topic])
        let customLayout = tree.layout(root: rootCustom, fontSize: 14, measurer: measurer)
        let customFrame = try XCTUnwrap(customLayout.frame(of: topic.id))
        XCTAssertEqual(customFrame.width, 600, accuracy: 0.01)

        // 3. Custom width narrowing
        topic.customWidth = 200
        rootCustom = Topic("Root", children: [topic])
        let narrowLayout = tree.layout(root: rootCustom, fontSize: 14, measurer: measurer)
        let narrowFrame = try XCTUnwrap(narrowLayout.frame(of: topic.id))
        XCTAssertEqual(narrowFrame.width, 200, accuracy: 0.01)
        XCTAssertGreaterThan(narrowFrame.height, defaultFrame.height) // Tighter wrap -> taller node

        // 4. Reset to automatic sizing
        topic.customWidth = nil
        rootCustom = Topic("Root", children: [topic])
        let resetLayout = tree.layout(root: rootCustom, fontSize: 14, measurer: measurer)
        let resetFrame = try XCTUnwrap(resetLayout.frame(of: topic.id))
        XCTAssertEqual(resetFrame.width, defaultFrame.width, accuracy: 0.01)
        XCTAssertEqual(resetFrame.height, defaultFrame.height, accuracy: 0.01)

        // 5. Codable round-trip
        topic.customWidth = 450
        let encoded = try JSONEncoder().encode(topic)
        let decoded = try JSONDecoder().decode(Topic.self, from: encoded)
        XCTAssertEqual(decoded.customWidth, 450)
        XCTAssertEqual(decoded.title.plain, topic.title.plain)
    }

    func testFirstLayoutBatchMatchesIndependentTitleMeasurements() {
        let titles = [
            "根节点", "   尾随空格 ", "مرحبا 123", "日本語と🍇", "a tab\tand text",
            "换行\n保留", String(repeating: "宽文本 ", count: 36), "עברית", "e\u{301}", "👩‍💻",
        ] + (0..<1_024).map { "叶子 \($0)" }
        let fontSizes = TopicFontSizes(root: 26, topic: 20, subtopic: 14)
        let root = Topic("Root", children: [Topic("Branch", children: titles.map { Topic($0) })])
        for fontName: String? in [nil, "Helvetica"] {
            let prepared = CoreTextMeasurer(fontName: fontName)
            prepared.prepareFirstLayout(of: root, fontSizes: fontSizes, maxWidth: config.maxTextWidth)
            let independent = CoreTextMeasurer(fontName: fontName)

            let fontSize = CGFloat(fontSizes.subtopic)
            for title in titles {
                let text = RichText(title)
                XCTAssertEqual(
                    prepared.measure(text, fontSize: fontSize, maxWidth: config.maxTextWidth),
                    independent.measure(text, fontSize: fontSize, maxWidth: config.maxTextWidth),
                    title
                )
            }
        }
    }

    func testDragAndHitTesting1000NodesPerformance() {
        let root = SampleDocument.wideTree()
        let layoutResult = layout(root)
        XCTAssertEqual(layoutResult.frames.count, 1011)

        let movingNodeID = root.children[0].children[0].id
        let start = CFAbsoluteTimeGetCurrent()

        // Simulate 120 drag events (1 second at 120Hz)
        let iterations = 120
        var hits = 0
        for i in 0..<iterations {
            let testPoint = CGPoint(x: 200 + Double(i % 10) * 20, y: 100 + Double(i) * 5)
            // Spatial frame lookup
            for id in layoutResult.order.reversed() {
                if let frame = layoutResult.frames[id], frame.contains(testPoint) {
                    if id != movingNodeID {
                        // Descendant check
                        _ = root.topic(withID: id)?.containsSubtree(topicID: movingNodeID)
                        hits += 1
                    }
                    break
                }
            }
        }

        let totalElapsed = CFAbsoluteTimeGetCurrent() - start
        let msPerFrame = (totalElapsed / Double(iterations)) * 1000.0

        print("⚡️ Drag hit testing 1000 nodes: \(msPerFrame) ms/frame (\(totalElapsed)s total for 120 frames)")
        // 60fps requires < 16.6ms per frame. Hit testing should take < 1ms per frame!
        XCTAssertLessThan(msPerFrame, 5.0, "Drag frame time must easily exceed 60fps")
    }

    func testNoTwoNodesOverlap() {
        let root = SampleDocument.wideTree(branches: 4, childrenPerBranch: 4, leavesPerChild: 3)
        let result = layout(root)
        let frames = Array(result.frames.values)

        for i in 0 ..< frames.count {
            for j in (i + 1) ..< frames.count {
                XCTAssertFalse(
                    frames[i].insetBy(dx: 0.5, dy: 0.5).intersects(frames[j].insetBy(dx: 0.5, dy: 0.5)),
                    "Frames overlap: \(frames[i]) vs \(frames[j])"
                )
            }
        }
    }

    func testRightAngleBranchRoundedCorners() throws {
        let child1 = Topic("Child 1")
        let child2 = Topic("Child 2")
        let root = Topic("Root", children: [child1, child2])
        let layout = TreeLayout().layout(root: root, fontSize: 15, measurer: FixedWidthMeasurer(charWidth: 8, lineHeight: 18))
        let path = try XCTUnwrap(BranchGeometry.connector(to: child1.id, in: layout, style: .rightAngle)).path
        let childFrame: CGRect = try XCTUnwrap(layout.frames[child1.id])
        XCTAssertEqual(path.currentPoint, CGPoint(x: childFrame.minX, y: childFrame.midY))

        var hasCurveElement = false
        path.applyWithBlock { element in
            if element.pointee.type == .addCurveToPoint || element.pointee.type == .addQuadCurveToPoint {
                hasCurveElement = true
            }
        }
        XCTAssertTrue(hasCurveElement, "Right-angle connector should feature smooth rounded corners")
    }

    func testWrappedNotePreviewFitsTwoVisualLines() throws {
        let measurer = CoreTextMeasurer()
        let width: CGFloat = 90
        let preview = try XCTUnwrap(measurer.twoLineNotePreview(
            "议题记录 📋 请复核所有详细资料并发送完整会议记录给团队。", fontSize: 14, maxWidth: width
        ))
        let text = AttributedText.make(RichText(preview), fontSize: 14, defaultColor: CGColor(gray: 0, alpha: 1))
        let block = try XCTUnwrap(CoreTextBlock(text, in: CGRect(x: 0, y: 0, width: width, height: 128)))
        var lines: [String] = []
        block.forEachLine(verticalOffset: 0) { line, _ in lines.append(line) }
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines.last?.hasSuffix("…") == true)
        XCTAssertNil(measurer.twoLineNotePreview("One short line", fontSize: 14, maxWidth: 120))
    }

    func testMultilineAndTrailingNewlineMeasurementExpandsHeight() {
        let measurer = CoreTextMeasurer()
        let singleLine = measurer.measure(RichText("你说什么呢我不知道呢"), fontSize: fontSize, maxWidth: 292)
        let withTrailingNewline = measurer.measure(RichText("你说什么呢我不知道呢\n"), fontSize: fontSize, maxWidth: 292)
        let twoLines = measurer.measure(RichText("你说什么呢我不知道呢\n第二行"), fontSize: fontSize, maxWidth: 292)
        let twoLinesWithTrailingNewline = measurer.measure(RichText("你说什么呢我不知道呢\n第二行\n"), fontSize: fontSize, maxWidth: 292)

        XCTAssertGreaterThan(withTrailingNewline.height, singleLine.height, "Trailing newline must allocate height for the new input line")
        XCTAssertEqual(withTrailingNewline.height, twoLines.height, accuracy: 2.0, "Trailing newline should match the height of 2 lines")
        XCTAssertGreaterThan(twoLinesWithTrailingNewline.height, twoLines.height, "Trailing newline after line 2 must allocate line 3 height")

        let fixed = FixedWidthMeasurer(charWidth: 8, lineHeight: 18)
        let fixedSingle = fixed.measure(RichText("Test"), fontSize: fontSize, maxWidth: 292)
        let fixedTrailing = fixed.measure(RichText("Test\n"), fontSize: fontSize, maxWidth: 292)
        let fixedDoubleTrailing = fixed.measure(RichText("Test\n\n"), fontSize: fontSize, maxWidth: 292)

        XCTAssertEqual(fixedSingle.height, 18)
        XCTAssertEqual(fixedTrailing.height, 36)
        XCTAssertEqual(fixedDoubleTrailing.height, 54)
    }

    func testMultilineTopicAllocatesVerticalSpaceAndPushesSiblings() throws {
        let child1 = Topic("First\nSecond")
        let child2 = Topic("Sibling Below")
        let root = Topic("Root", children: [child1, child2])

        let result = layout(root)
        let frame1 = try XCTUnwrap(result.frames[child1.id])
        let frame2 = try XCTUnwrap(result.frames[child2.id])

        // child1 has 2 lines: 2 * 18 + 2 * 8 = 52pt
        XCTAssertGreaterThan(frame1.height, 18 + 2 * config.nodePaddingY)
        XCTAssertEqual(frame2.minY - frame1.maxY, config.verticalGap, accuracy: 0.5)
        XCTAssertFalse(frame1.intersects(frame2), "Sibling below must not collide with multiline topic")
    }

    func testTopicWithImageLayoutCalculations() throws {
        let image = TopicImage(resourceName: "pic.png", width: 120, height: 80)
        let topic = Topic(title: RichText("Short"), image: image)
        let result = layout(topic)

        let frame = try XCTUnwrap(result.frames[topic.id])
        // Width should accommodate at least image width + 2 * padding
        XCTAssertGreaterThanOrEqual(frame.width, 120 + 2 * config.nodePaddingX)
        // Height should accommodate image height + gap + text height + 2 * padding
        let minExpectedHeight = 80 + 6 + 18 + 2 * config.nodePaddingY
        XCTAssertGreaterThanOrEqual(frame.height, minExpectedHeight - 0.5)

        // imageRect should be inside node frame
        let imgRect = try XCTUnwrap(result.imageRect(for: topic, nodePaddingX: config.nodePaddingX, nodePaddingY: config.nodePaddingY))
        XCTAssertEqual(imgRect.width, 120)
        XCTAssertEqual(imgRect.height, 80)
        XCTAssertEqual(imgRect.minY, frame.minY + config.nodePaddingY)
        XCTAssertTrue(frame.contains(imgRect))

        // textRect and titleRect should be below imageRect
        let txtRect = try XCTUnwrap(result.textRect(for: topic, nodePaddingX: config.nodePaddingX, nodePaddingY: config.nodePaddingY))
        XCTAssertGreaterThanOrEqual(txtRect.minY, imgRect.maxY)
        let titleRect = try XCTUnwrap(result.titleRect(for: topic, fontSize: 15, config: config, measurer: measurer))
        XCTAssertGreaterThanOrEqual(titleRect.minY, imgRect.maxY)
        XCTAssertFalse(titleRect.intersects(imgRect))
    }

    func testDefaultTopicAndSubtopicFontSizeGap() {
        let theme = Theme(fontSize: 16)
        // Root / Central Topic (depth 0)
        XCTAssertEqual(theme.defaultFontSize(at: 0), 20)
        // Main Topic (depth 1)
        XCTAssertEqual(theme.defaultFontSize(at: 1), 16)
        // Subtopics (depth >= 2)
        XCTAssertEqual(theme.defaultFontSize(at: 2), 12)
        XCTAssertEqual(theme.defaultFontSize(at: 3), 12)
        XCTAssertEqual(theme.defaultFontSize(at: 5), 12)

        // Exactly 4pt contrast between topic and subtopic
        XCTAssertEqual(theme.defaultFontSize(at: 1) - theme.defaultFontSize(at: 2), 4)
        // All subtopic levels share the exact same font size
        XCTAssertEqual(theme.defaultFontSize(at: 2), theme.defaultFontSize(at: 3))
    }

    func testTopicCustomFontSizeOverridesDefault() {
        let theme = Theme(fontSize: 16)
        let defaultSubtopic = Topic("Subtopic")
        XCTAssertEqual(theme.effectiveFontSize(for: defaultSubtopic, at: 2), 12)

        var customSubtopic = Topic("Subtopic")
        customSubtopic.style = TopicStyle(fontSize: 18)
        XCTAssertEqual(theme.effectiveFontSize(for: customSubtopic, at: 2), 18)
    }

    func testTreeLayoutAppliesFourPointHierarchy() throws {
        let text = "统一测试文本"
        let leaf = Topic(text)
        let mid = Topic(text, children: [leaf])
        let main = Topic(text, children: [mid])
        let root = Topic(text, children: [main])

        let layout = TreeLayout().layout(root: root, fontSize: 16, measurer: CoreTextMeasurer())

        let rootFrame = try XCTUnwrap(layout.frames[root.id])
        let mainFrame = try XCTUnwrap(layout.frames[main.id])
        let midFrame = try XCTUnwrap(layout.frames[mid.id])
        let leafFrame = try XCTUnwrap(layout.frames[leaf.id])

        // Root (20pt) > Main Topic (16pt) > Subtopic (12pt)
        XCTAssertGreaterThan(rootFrame.width, mainFrame.width)
        XCTAssertGreaterThan(mainFrame.width, midFrame.width)

        // Subtopics at depth 2 and depth 3 have the identical font size (12pt), hence identical width
        XCTAssertEqual(midFrame.width, leafFrame.width, accuracy: 0.1)
    }

    func testFishboneSummaryWithManyChildrenDoesNotOverlapSubsequentRibs() throws {
        let sub3 = Topic("Subtopic")
        let sub2 = Topic("Subtopic", children: [sub3])
        let sub1 = Topic("Subtopic", children: [sub2])
        let topic1 = Topic("Topic", children: [sub1]) // Rib 0 (UP)
        let topic2 = Topic("Topic")                   // Rib 1 (DOWN)
        let topic3 = Topic("Topic")                   // Rib 2 (UP)
        let root = Topic("Central Topic", children: [topic1, topic2, topic3])

        let sumChildren = (1...7).map { Topic("Subtopic \($0)") }
        let sumTopic = Topic("Summary", children: sumChildren)
        let summary = Summary(topicIDs: [topic1.id, sub1.id, sub2.id, sub3.id], summaryTopic: sumTopic)

        let result = TreeLayout(config: config).layout(root: root, summaries: [summary], fontSize: fontSize, measurer: measurer, structure: .fishbone)

        // Ensure zero overlaps among all frames
        let ids = result.order
        for i in 0..<ids.count {
            for j in (i + 1)..<ids.count {
                let f1 = try XCTUnwrap(result.frames[ids[i]])
                let f2 = try XCTUnwrap(result.frames[ids[j]])
                let inter = f1.intersection(f2)
                XCTAssertTrue(inter.isNull || inter.width <= 1.0 || inter.height <= 1.0,
                              "Overlap detected between node \(ids[i]) and \(ids[j]): \(f1) vs \(f2)")
            }
        }

        // Rib 2 must be placed horizontally after summary's children
        let topic3Frame = try XCTUnwrap(result.frames[topic3.id])
        for child in sumChildren {
            let childFrame = try XCTUnwrap(result.frames[child.id])
            XCTAssertGreaterThanOrEqual(topic3Frame.minX, childFrame.maxX)
        }
    }

    func testBalancedTreeLeftSideSummaryExpandsLeftWithoutOverlap() throws {
        let rightTopic = Topic("Right Topic")
        let leftSub1 = Topic("Left Sub 1")
        let leftSub2 = Topic("Left Sub 2")
        let leftTopic = Topic("Left Topic", children: [leftSub1, leftSub2])
        let root = Topic("Central Topic", children: [rightTopic, leftTopic])
        let summaryTopic = Topic("Left Summary", children: [Topic("Sum Child")])
        let summary = Summary(topicIDs: [leftSub1.id, leftSub2.id], summaryTopic: summaryTopic)

        let result = TreeLayout(config: config).layout(root: root, summaries: [summary], fontSize: fontSize, measurer: measurer, structure: .logicBalanced)

        let rootFrame = try XCTUnwrap(result.frames[root.id])
        let leftFrame = try XCTUnwrap(result.frames[leftTopic.id])
        let sumFrame = try XCTUnwrap(result.frames[summaryTopic.id])
        let bracketRect = try XCTUnwrap(result.summaryBrackets[summary.id])

        // Bracket and summary must be placed strictly to the left of the left branch
        XCTAssertLessThan(bracketRect.maxX, leftFrame.minX)
        XCTAssertLessThan(sumFrame.maxX, bracketRect.minX)

        // Zero overlaps
        let ids = result.order
        for i in 0..<ids.count {
            for j in (i + 1)..<ids.count {
                let f1 = try XCTUnwrap(result.frames[ids[i]])
                let f2 = try XCTUnwrap(result.frames[ids[j]])
                let inter = f1.intersection(f2)
                XCTAssertTrue(inter.isNull || inter.width <= 1.0 || inter.height <= 1.0,
                              "Overlap in balanced tree: \(f1) vs \(f2)")
            }
        }
        XCTAssertFalse(sumFrame.intersects(rootFrame))
    }

    func testOrgChartSummaryDoesNotOverlapNeighborDepartment() throws {
        let ocChild1 = Topic("Sub 1")
        let dept1 = Topic("Dept 1", children: [ocChild1])
        let dept2 = Topic("Dept 2", children: [Topic("Sub 2")])
        let root = Topic("Company", children: [dept1, dept2])
        let sumTopic = Topic("Summary", children: [Topic("S 1")])
        let summary = Summary(topicIDs: [ocChild1.id], summaryTopic: sumTopic)

        let result = TreeLayout(config: config).layout(root: root, summaries: [summary], fontSize: fontSize, measurer: measurer, structure: .orgChart)

        let ids = result.order
        for i in 0..<ids.count {
            for j in (i + 1)..<ids.count {
                let f1 = try XCTUnwrap(result.frames[ids[i]])
                let f2 = try XCTUnwrap(result.frames[ids[j]])
                let inter = f1.intersection(f2)
                XCTAssertTrue(inter.isNull || inter.width <= 1.0 || inter.height <= 1.0,
                              "Overlap in OrgChart: \(f1) vs \(f2)")
            }
        }
    }

    func testLogicRightTallSummaryDoesNotOverlapSiblingBranch() throws {
        let branch1 = Topic("Branch 1", children: [Topic("B1 Sub 1"), Topic("B1 Sub 2")])
        let branch2 = Topic("Branch 2", children: [Topic("B2 Sub 1")])
        let root = Topic("Root", children: [branch1, branch2])
        let sumChildren = (1...8).map { Topic("Sum Sub \($0)") }
        let summary = Summary(topicIDs: [branch1.children[0].id, branch1.children[1].id], summaryTopic: Topic("Summary", children: sumChildren))

        let result = TreeLayout(config: config).layout(root: root, summaries: [summary], fontSize: fontSize, measurer: measurer, structure: .logicRight)

        let ids = result.order
        for i in 0..<ids.count {
            for j in (i + 1)..<ids.count {
                let f1 = try XCTUnwrap(result.frames[ids[i]])
                let f2 = try XCTUnwrap(result.frames[ids[j]])
                let inter = f1.intersection(f2)
                XCTAssertTrue(inter.isNull || inter.width <= 1.0 || inter.height <= 1.0,
                              "Overlap in LogicRight: \(f1) vs \(f2)")
            }
        }
    }

    func testItalicAppliesToEnglishAndKeepsChineseUpright() throws {
        let sample = "产品路线图 Roadmap 2026"
        let attr = AttributedText.make(
            RichText(runs: [TextRun(text: sample, italic: true)]),
            fontSize: 16,
            defaultColor: CGColor(gray: 0, alpha: 1)
        )
        XCTAssertNil(attr.attribute(NSAttributedString.Key("NSObliqueness"), at: 0, effectiveRange: nil))

        let line = CTLineCreateWithAttributedString(attr)
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        XCTAssertFalse(runs.isEmpty)

        var foundUprightChinese = false
        var foundItalicEnglish = false
        let nsSample = sample as NSString
        for run in runs {
            let range = CTRunGetStringRange(run)
            let text = nsSample.substring(with: NSRange(location: range.location, length: range.length))
            let attrs = CTRunGetAttributes(run) as NSDictionary
            let ctFont = try XCTUnwrap(attrs[kCTFontAttributeName as String]).self as! CTFont
            let traits = CTFontGetSymbolicTraits(ctFont)
            let matrix = CTFontGetMatrix(ctFont)
            XCTAssertEqual(matrix.c, 0, accuracy: 0.0001, "Synthetic oblique shear should not be applied")

            if text.contains("产品") {
                foundUprightChinese = true
                XCTAssertFalse(traits.contains(.traitItalic), "Chinese glyphs should stay upright")
            } else if text.contains("Roadmap") {
                foundItalicEnglish = true
                XCTAssertTrue(traits.contains(.traitItalic), "English glyphs should remain italic")
            }
        }
        XCTAssertTrue(foundUprightChinese, "Expected an upright Chinese glyph run")
        XCTAssertTrue(foundItalicEnglish, "Expected an italic English glyph run")
    }

    func testBoldItalicPreservesBoldForChineseWithoutSlant() throws {
        let sample = "产品路线图 Roadmap"
        let attr = AttributedText.make(
            RichText(runs: [TextRun(text: sample, bold: true, italic: true)]),
            fontSize: 16,
            defaultColor: CGColor(gray: 0, alpha: 1)
        )
        let line = CTLineCreateWithAttributedString(attr)
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        let nsSample = sample as NSString
        var foundBoldChinese = false
        var foundBoldItalicEnglish = false
        for run in runs {
            let range = CTRunGetStringRange(run)
            let text = nsSample.substring(with: NSRange(location: range.location, length: range.length))
            let attrs = CTRunGetAttributes(run) as NSDictionary
            let ctFont = try XCTUnwrap(attrs[kCTFontAttributeName as String]).self as! CTFont
            let traits = CTFontGetSymbolicTraits(ctFont)
            let matrix = CTFontGetMatrix(ctFont)
            XCTAssertEqual(matrix.c, 0, accuracy: 0.0001)
            if text.contains("产品") {
                foundBoldChinese = true
                XCTAssertTrue(traits.contains(.traitBold))
                XCTAssertFalse(traits.contains(.traitItalic))
            } else if text.contains("Roadmap") {
                foundBoldItalicEnglish = true
                XCTAssertTrue(traits.contains(.traitBold))
                XCTAssertTrue(traits.contains(.traitItalic))
            }
        }
        XCTAssertTrue(foundBoldChinese)
        XCTAssertTrue(foundBoldItalicEnglish)

        let cjkFont = AttributedText.makeFont(size: 16, bold: true, italic: true, name: "PingFangSC-Regular")
        XCTAssertTrue(CTFontGetSymbolicTraits(cjkFont).contains(.traitBold))
        XCTAssertFalse(CTFontGetSymbolicTraits(cjkFont).contains(.traitItalic))
        XCTAssertEqual(CTFontGetMatrix(cjkFont).c, 0, accuracy: 0.0001)
    }
}
