import Foundation
import MindKit
import XCTest

final class TreeEditingTests: XCTestCase {
    func testInsertChildAndSibling() throws {
        var root = Topic("Root")
        let child1 = Topic("Child 1")
        let child2 = Topic("Child 2")

        // Insert child under root
        root = try root.insertingChild(child1, under: root.id)
        XCTAssertEqual(root.children.count, 1)
        XCTAssertEqual(root.children[0].title.plain, "Child 1")

        // Insert sibling after Child 1
        root = try root.insertingSibling(child2, adjacentTo: child1.id, after: true)
        XCTAssertEqual(root.children.count, 2)
        XCTAssertEqual(root.children[1].title.plain, "Child 2")

        // Insert sibling before Child 1
        let child0 = Topic("Child 0")
        root = try root.insertingSibling(child0, adjacentTo: child1.id, after: false)
        XCTAssertEqual(root.children.count, 3)
        XCTAssertEqual(root.children[0].title.plain, "Child 0")
        XCTAssertEqual(root.children[1].title.plain, "Child 1")
        XCTAssertEqual(root.children[2].title.plain, "Child 2")
    }

    func testDeleteTopic() throws {
        var root = Topic("Root", children: [
            Topic("Node A", children: [Topic("Sub A1")]),
            Topic("Node B"),
        ])

        let nodeAID = root.children[0].id
        root = try root.deleting(topicID: nodeAID)
        XCTAssertEqual(root.children.count, 1)
        XCTAssertEqual(root.children[0].title.plain, "Node B")
        XCTAssertEqual(root.subtreeCount, 2)

        // Deleting root must be rejected
        XCTAssertThrowsError(try root.deleting(topicID: root.id)) { error in
            guard case TreeEditingError.cannotDeleteRoot = error else {
                XCTFail("Expected cannotDeleteRoot, got \(error)")
                return
            }
        }
    }

    func testMoveSibling() throws {
        var root = Topic("Root", children: [
            Topic("A"),
            Topic("B"),
            Topic("C"),
        ])

        let nodeAID = root.children[0].id
        // Move A down
        root = try root.movingSibling(topicID: nodeAID, direction: .down)
        XCTAssertEqual(root.children.map(\.title.plain), ["B", "A", "C"])

        // Move A down again
        root = try root.movingSibling(topicID: nodeAID, direction: .down)
        XCTAssertEqual(root.children.map(\.title.plain), ["B", "C", "A"])

        // Move A up
        root = try root.movingSibling(topicID: nodeAID, direction: .up)
        XCTAssertEqual(root.children.map(\.title.plain), ["B", "A", "C"])
    }

    func testIndentAndOutdent() throws {
        var root = Topic("Root", children: [
            Topic("A"),
            Topic("B"),
        ])

        let nodeBID = root.children[1].id
        // Indent B (becomes child of A)
        root = try root.indenting(topicID: nodeBID)
        XCTAssertEqual(root.children.count, 1)
        XCTAssertEqual(root.children[0].title.plain, "A")
        XCTAssertEqual(root.children[0].children.count, 1)
        XCTAssertEqual(root.children[0].children[0].title.plain, "B")

        // Outdent B (promotes back to sibling of A under root)
        root = try root.outdenting(topicID: nodeBID)
        XCTAssertEqual(root.children.count, 2)
        XCTAssertEqual(root.children[0].title.plain, "A")
        XCTAssertEqual(root.children[1].title.plain, "B")
    }

    func testCycleDetectionRejectsReparentingIntoDescendant() throws {
        let leaf = Topic("Deep Leaf")
        let middle = Topic("Middle Node", children: [leaf])
        let root = Topic("Root", children: [middle])

        // Moving 'middle' to become a child of 'leaf' (its descendant) must fail!
        XCTAssertThrowsError(try root.moving(topicID: middle.id, toNewParent: leaf.id)) { error in
            guard case TreeEditingError.cannotReparentIntoDescendant(let node, let target) = error else {
                XCTFail("Expected cannotReparentIntoDescendant, got: \(error)")
                return
            }
            XCTAssertEqual(node, middle.id)
            XCTAssertEqual(target, leaf.id)
        }

        // Moving 'root' must also be rejected
        XCTAssertThrowsError(try root.moving(topicID: root.id, toNewParent: middle.id)) { error in
            guard case TreeEditingError.cannotMoveRoot = error else {
                XCTFail("Expected cannotMoveRoot, got: \(error)")
                return
            }
        }
    }

    func testToggleCollapse() {
        var root = Topic("Root", children: [Topic("Child")])
        XCTAssertFalse(root.collapsed)

        root = root.togglingCollapse(for: root.id)
        XCTAssertTrue(root.collapsed)

        root = root.togglingCollapse(for: root.id)
        XCTAssertFalse(root.collapsed)
    }

    func testMovingReorderWithinSameParent() throws {
        var root = Topic("Root", children: [
            Topic("A"),
            Topic("B"),
            Topic("C"),
            Topic("D"),
        ])

        let nodeAID = root.children[0].id
        // Move A to after B (original index of B was 1, so target index is 2)
        root = try root.moving(topicID: nodeAID, toNewParent: root.id, at: 2)
        XCTAssertEqual(root.children.map(\.title.plain), ["B", "A", "C", "D"])

        let nodeDID = root.children[3].id
        // Move D to before A (index of A is 1)
        root = try root.moving(topicID: nodeDID, toNewParent: root.id, at: 1)
        XCTAssertEqual(root.children.map(\.title.plain), ["B", "D", "A", "C"])
    }

    func testMovingReparentAcrossHierarchy() throws {
        var root = Topic("Root", children: [
            Topic("Parent 1", children: [Topic("Child 1A"), Topic("Child 1B")]),
            Topic("Parent 2", children: [Topic("Child 2A")]),
        ])

        let child1AID = root.children[0].children[0].id
        let parent2ID = root.children[1].id

        // Reparent Child 1A to become child of Parent 2 at index 0
        root = try root.moving(topicID: child1AID, toNewParent: parent2ID, at: 0)
        XCTAssertEqual(root.children[0].children.map(\.title.plain), ["Child 1B"])
        XCTAssertEqual(root.children[1].children.map(\.title.plain), ["Child 1A", "Child 2A"])
    }

    func testHierarchyCapabilityQueries() {
        let nested = Topic("Nested")
        let child1 = Topic("Child 1", children: [nested])
        let child2 = Topic("Child 2")
        let root = Topic("Root", children: [child1, child2])

        // Root cannot move, indent, or outdent
        XCTAssertFalse(root.canMoveSibling(topicID: root.id, direction: .up))
        XCTAssertFalse(root.canMoveSibling(topicID: root.id, direction: .down))
        XCTAssertFalse(root.canIndent(topicID: root.id))
        XCTAssertFalse(root.canOutdent(topicID: root.id))

        // Child 1 (first child under root)
        XCTAssertFalse(root.canMoveSibling(topicID: child1.id, direction: .up))
        XCTAssertTrue(root.canMoveSibling(topicID: child1.id, direction: .down))
        XCTAssertFalse(root.canIndent(topicID: child1.id)) // No preceding sibling
        XCTAssertFalse(root.canOutdent(topicID: child1.id)) // Already under root

        // Child 2 (second child under root)
        XCTAssertTrue(root.canMoveSibling(topicID: child2.id, direction: .up))
        XCTAssertFalse(root.canMoveSibling(topicID: child2.id, direction: .down))
        XCTAssertTrue(root.canIndent(topicID: child2.id)) // Preceding sibling child1 exists
        XCTAssertFalse(root.canOutdent(topicID: child2.id))

        // Nested (child under child1)
        XCTAssertFalse(root.canMoveSibling(topicID: nested.id, direction: .up))
        XCTAssertFalse(root.canMoveSibling(topicID: nested.id, direction: .down))
        XCTAssertFalse(root.canIndent(topicID: nested.id)) // only child
        XCTAssertTrue(root.canOutdent(topicID: nested.id)) // can promote to sibling of child1
    }

    func testPlainTextOutlineRoundTrip() throws {
        let outline = """
        产品计划
        \t核心架构
        \t\t原生渲染
        \t\t纯函数布局
        \t快捷操作
        \t\t全键盘支持
        """

        let tree = try XCTUnwrap(Topic.fromPlainTextOutline(outline))
        XCTAssertEqual(tree.title.plain, "产品计划")
        XCTAssertEqual(tree.children.count, 2)
        XCTAssertEqual(tree.children[0].title.plain, "核心架构")
        XCTAssertEqual(tree.children[0].children.count, 2)
        XCTAssertEqual(tree.children[0].children[0].title.plain, "原生渲染")
        XCTAssertEqual(tree.children[1].title.plain, "快捷操作")

        let exported = tree.plainTextOutline()
        let reimported = try XCTUnwrap(Topic.fromPlainTextOutline(exported))
        XCTAssertEqual(reimported.title.plain, tree.title.plain)
        XCTAssertEqual(reimported.subtreeCount, tree.subtreeCount)
    }

    func testParseListHierarchyMarkdownBullets() {
        let text = """
        - Project Root
          - Subtopic A
            - Deep Detail 1
            - Deep Detail 2
          - Subtopic B
        """
        let topics = Topic.parseListHierarchy(text)
        XCTAssertEqual(topics.count, 1)
        XCTAssertEqual(topics[0].title.plain, "Project Root")
        XCTAssertEqual(topics[0].children.count, 2)
        XCTAssertEqual(topics[0].children[0].title.plain, "Subtopic A")
        XCTAssertEqual(topics[0].children[0].children.count, 2)
        XCTAssertEqual(topics[0].children[0].children[0].title.plain, "Deep Detail 1")
        XCTAssertEqual(topics[0].children[1].title.plain, "Subtopic B")
    }

    func testParseListHierarchyNumberedAndChecklists() {
        let text = """
        1. First Phase
        - [x] Task done
        - [ ] Task pending
        2. Second Phase
        ① Urgent Review
        """
        let topics = Topic.parseListHierarchy(text)
        XCTAssertEqual(topics.count, 5)
        XCTAssertEqual(topics[0].title.plain, "First Phase")
        XCTAssertEqual(topics[0].markers, [.number(1)])

        XCTAssertEqual(topics[1].title.plain, "Task done")
        XCTAssertEqual(topics[1].markers, [.symbol(.check)])

        XCTAssertEqual(topics[2].title.plain, "Task pending")
        XCTAssertEqual(topics[2].markers, [.symbol(.waiting)])

        XCTAssertEqual(topics[3].title.plain, "Second Phase")
        XCTAssertEqual(topics[3].markers, [.number(2)])

        XCTAssertEqual(topics[4].title.plain, "Urgent Review")
        XCTAssertEqual(topics[4].markers, [.number(1)])
    }

    func testParseListHierarchyHierarchicalDottedNumbers() {
        let text = """
        1. 章节一
        1.1 背景
        1.2 目标
        1.2.1 性能指标
        2. 章节二
        """
        let topics = Topic.parseListHierarchy(text)
        XCTAssertEqual(topics.count, 2)
        XCTAssertEqual(topics[0].title.plain, "章节一")
        XCTAssertEqual(topics[0].children.count, 2)
        XCTAssertEqual(topics[0].children[0].title.plain, "背景")
        XCTAssertEqual(topics[0].children[1].title.plain, "目标")
        XCTAssertEqual(topics[0].children[1].children.count, 1)
        XCTAssertEqual(topics[0].children[1].children[0].title.plain, "性能指标")
        XCTAssertEqual(topics[1].title.plain, "章节二")
    }

    func testParseListHierarchyChineseOutline() {
        let text = """
        一、 项目背景
        （一） 历史沿革
        （1） 第一阶段
        二、 方案设计
        """
        let topics = Topic.parseListHierarchy(text)
        XCTAssertEqual(topics.count, 2)
        XCTAssertEqual(topics[0].title.plain, "项目背景")
        XCTAssertEqual(topics[0].children.count, 1)
        XCTAssertEqual(topics[0].children[0].title.plain, "历史沿革")
        XCTAssertEqual(topics[0].children[0].children.count, 1)
        XCTAssertEqual(topics[0].children[0].children[0].title.plain, "第一阶段")
        XCTAssertEqual(topics[0].children[0].children[0].markers, [.number(1)])
        XCTAssertEqual(topics[1].title.plain, "方案设计")
    }

    func testParseListHierarchyFlatList() {
        let text = """
        • Item 1
        • Item 2
        • Item 3
        """
        let topics = Topic.parseListHierarchy(text)
        XCTAssertEqual(topics.count, 3)
        XCTAssertEqual(topics[0].title.plain, "Item 1")
        XCTAssertEqual(topics[1].title.plain, "Item 2")
        XCTAssertEqual(topics[2].title.plain, "Item 3")
    }

    func testParseListHierarchyMarkdownHeadingsWithBullets() {
        let text = """
        # Main Title
        - Feature 1
        - Feature 2
        ## Sub Section
        - Detail A
        # Second Section
        """
        let topics = Topic.parseListHierarchy(text)
        XCTAssertEqual(topics.count, 2)
        XCTAssertEqual(topics[0].title.plain, "Main Title")
        XCTAssertEqual(topics[0].children.count, 3)
        XCTAssertEqual(topics[0].children[0].title.plain, "Feature 1")
        XCTAssertEqual(topics[0].children[1].title.plain, "Feature 2")
        XCTAssertEqual(topics[0].children[2].title.plain, "Sub Section")
        XCTAssertEqual(topics[0].children[2].children.count, 1)
        XCTAssertEqual(topics[0].children[2].children[0].title.plain, "Detail A")
        XCTAssertEqual(topics[1].title.plain, "Second Section")
    }

    func testNextTopicToSelectPicksMostRecentlyCreatedSiblingAtSameLevel() {
        let now = Date()
        let t1 = Topic("Subtopic 1", createdAt: now.addingTimeInterval(10))
        let t2 = Topic("Subtopic 2", createdAt: now.addingTimeInterval(20))
        let t3 = Topic("Subtopic 3", createdAt: now.addingTimeInterval(30))
        let branch = Topic("Topic", children: [t1, t2, t3], createdAt: now)
        let root = Topic("Central Topic", children: [branch], createdAt: now.addingTimeInterval(-10))
        let sheet = Sheet(root: root)

        // Deleting t3: remaining siblings are t1 and t2; t2 is the most recently created
        let nextAfterT3 = sheet.nextTopicToSelect(afterDeleting: [t3.id], primaryTarget: t3.id)
        XCTAssertEqual(nextAfterT3, t2.id)

        // Deleting t2: remaining sibling is t1
        let nextAfterT2 = sheet.nextTopicToSelect(afterDeleting: [t2.id, t3.id], primaryTarget: t2.id)
        XCTAssertEqual(nextAfterT2, t1.id)

        // Deleting t1: no remaining siblings; falls back to parent (branch)
        let nextAfterT1 = sheet.nextTopicToSelect(afterDeleting: [t1.id, t2.id, t3.id], primaryTarget: t1.id)
        XCTAssertEqual(nextAfterT1, branch.id)
    }

    func testNextTopicToSelectAtTopLevel() {
        let now = Date()
        let b1 = Topic("Branch 1", createdAt: now.addingTimeInterval(10))
        let b2 = Topic("Branch 2", createdAt: now.addingTimeInterval(20))
        let b3 = Topic("Branch 3", createdAt: now.addingTimeInterval(30))
        let root = Topic("Central Topic", children: [b1, b2, b3])
        let sheet = Sheet(root: root)

        // Deleting b3 should select the most recently created remaining branch at level 1 (b2)
        let next = sheet.nextTopicToSelect(afterDeleting: [b3.id], primaryTarget: b3.id)
        XCTAssertEqual(next, b2.id)
    }

    func testNextTopicToSelectAcrossSubtreesInSameBranchWhenSiblingsExhausted() {
        let now = Date()
        let leafA1 = Topic("Leaf A1", createdAt: now.addingTimeInterval(10))
        let leafA2 = Topic("Leaf A2", createdAt: now.addingTimeInterval(20))
        let subA = Topic("Sub A", children: [leafA1, leafA2], createdAt: now.addingTimeInterval(5))

        let leafB1 = Topic("Leaf B1", createdAt: now.addingTimeInterval(15))
        let subB = Topic("Sub B", children: [leafB1], createdAt: now.addingTimeInterval(8))

        let branch = Topic("Main Branch", children: [subA, subB], createdAt: now)
        let root = Topic("Central Topic", children: [branch], createdAt: now.addingTimeInterval(-10))
        let sheet = Sheet(root: root)

        // Deleting leafB1: subB has no other children, but in the same branch at depth 3, leafA2 was created at +20
        let next = sheet.nextTopicToSelect(afterDeleting: [leafB1.id], primaryTarget: leafB1.id)
        XCTAssertEqual(next, leafA2.id)
    }

    func testNormalizedTopicIDs() {
        let childA1 = Topic("Child A1")
        let childA2 = Topic("Child A2")
        let parentA = Topic("Parent A", children: [childA1, childA2])
        let parentB = Topic("Parent B", children: [Topic("Child B1")])
        let root = Topic("Root", children: [parentA, parentB])

        // 1. If parentA and its child childA1 are both selected, only parentA is returned
        let selected1: Set<UUID> = [parentA.id, childA1.id, parentB.id]
        let normalized1 = root.normalizedTopicIDs(from: selected1)
        XCTAssertEqual(normalized1, [parentA.id, parentB.id])

        // 2. Document order is preserved even if set has reverse insertion
        let selected2: Set<UUID> = [childA2.id, childA1.id]
        let normalized2 = root.normalizedTopicIDs(from: selected2)
        XCTAssertEqual(normalized2, [childA1.id, childA2.id])

        // 3. Root is excluded
        let selected3: Set<UUID> = [root.id, parentB.id]
        let normalized3 = root.normalizedTopicIDs(from: selected3)
        XCTAssertEqual(normalized3, [parentB.id])
    }

    func testSelectedTopicSubtreesPreserveOrderAndHierarchyAcrossTrees() {
        let child = Topic("Child")
        let first = Topic("First", children: [child])
        let second = Topic("Second")
        let root = Topic("Root", children: [first, second])
        let additionalRoot = Topic("Additional Root")
        let summaryTopic = Topic("Summary")
        let sheet = Sheet(
            root: root,
            additionalRoots: [PositionedTopic(topic: additionalRoot, center: .zero)],
            summaries: [Summary(topicIDs: [first.id, second.id], summaryTopic: summaryTopic)]
        )

        let selected = sheet.selectedTopicSubtrees(from: [summaryTopic.id, second.id, child.id, additionalRoot.id, first.id])
        XCTAssertEqual(selected, [first, second, additionalRoot, summaryTopic])
        XCTAssertEqual(sheet.selectedTopicSubtrees(from: [root.id, first.id]), [root])
        XCTAssertTrue(sheet.selectedTopicSubtrees(from: []).isEmpty)
    }

    func testMoveMultipleTopicsToNewParent() throws {
        let t1 = Topic("T1")
        let t2 = Topic("T2")
        let t3 = Topic("T3")
        let target = Topic("Target")
        var root = Topic("Root", children: [t1, t2, t3, target])

        root = try root.moving(topicIDs: [t1.id, t3.id], toNewParent: target.id)
        XCTAssertEqual(root.children.map(\.title.plain), ["T2", "Target"])

        let updatedTarget = root.topic(withID: target.id)!
        XCTAssertEqual(updatedTarget.children.map(\.title.plain), ["T1", "T3"])
    }

    func testMoveMultipleTopicsBeforeSibling() throws {
        let t1 = Topic("T1")
        let t2 = Topic("T2")
        let s = Topic("Sibling")
        let other = Topic("Other")
        var root = Topic("Root", children: [t1, other, s, t2])

        // Move [t1, t2] before Sibling
        root = try root.moving(topicIDs: [t1.id, t2.id], adjacentTo: s.id, after: false)
        XCTAssertEqual(root.children.map(\.title.plain), ["Other", "T1", "T2", "Sibling"])
    }

    func testMoveMultipleTopicsAfterSibling() throws {
        let t1 = Topic("T1")
        let t2 = Topic("T2")
        let s = Topic("Sibling")
        let other = Topic("Other")
        var root = Topic("Root", children: [t1, other, s, t2])

        // Move [t1, t2] after Sibling
        root = try root.moving(topicIDs: [t1.id, t2.id], adjacentTo: s.id, after: true)
        XCTAssertEqual(root.children.map(\.title.plain), ["Other", "Sibling", "T1", "T2"])
    }

    func testMoveMultipleTopicsRejectsCycle() {
        let leaf = Topic("Leaf")
        let branch = Topic("Branch", children: [leaf])
        let root = Topic("Root", children: [branch])

        XCTAssertThrowsError(try root.moving(topicIDs: [branch.id], toNewParent: leaf.id)) { error in
            guard case TreeEditingError.cannotReparentIntoDescendant = error else {
                XCTFail("Expected cannotReparentIntoDescendant error, got \(error)")
                return
            }
        }
    }
}
