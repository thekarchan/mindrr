import Foundation
import XCTest
@testable import MindKit

final class TopicOutlineTests: XCTestCase {
    func testSubtopicEditChangesItsBranchAndPreservesLocalStyle() throws {
        let leaf = Topic(title: RichText("Legacy"), style: TopicStyle(
            shape: .rectangle, fillHex: "#FFF3B0", borderHex: "none", fontSize: 19, bold: true
        ))
        let sibling = Topic("Sibling")
        let branch = Topic("Branch", children: [leaf, sibling])
        let other = Topic("Other", children: [Topic("Other child")])
        var sheet = Sheet(root: Topic("Center", children: [branch, other]))

        sheet.applyTopicOutline(.shape(.capsule), to: [leaf.id, sibling.id])
        sheet.applyTopicOutline(.borderColor("#F48B96"), to: [leaf.id])
        let added = Topic("New child")
        sheet.root = try sheet.root.insertingChild(added, under: leaf.id)
        let inspected = try XCTUnwrap(sheet.topicOutlines(for: [leaf.id]).first)
        let topics = sheet.outlinedTopics()

        XCTAssertEqual(sheet.topicOutlines(for: [leaf.id, sibling.id]), [inspected])
        XCTAssertEqual(inspected.shape, .capsule)
        XCTAssertEqual(inspected.borderColor(in: sheet.theme), "#F48B96")
        for id in [branch.id, leaf.id, sibling.id, added.id] {
            XCTAssertEqual(topics[id]?.outline.shape, inspected.shape)
            XCTAssertEqual(topics[id]?.outline.borderColor(in: sheet.theme), inspected.borderColor(in: sheet.theme))
        }
        XCTAssertEqual(topics[other.id]?.outline.shape, .roundedRect)
        // Subtopics inherit outline from their branch owner and clear conflicting outline overrides,
        // while preserving their local non-outline styles (fill, font size, bold).
        XCTAssertEqual(sheet.topic(withID: leaf.id)?.style, TopicStyle(fillHex: "#FFF3B0", fontSize: 19, bold: true))

        sheet.root = try sheet.root.moving(topicID: leaf.id, toNewParent: other.id)
        XCTAssertEqual(sheet.outlinedTopics()[leaf.id]?.outline, sheet.outlinedTopics()[other.id]?.outline)
    }

    func testDeepSubtopicInheritanceAndClearingOverrides() throws {
        let level4 = Topic("Level 4")
        let level3 = Topic(title: RichText("Level 3"), children: [level4], style: TopicStyle(shape: .underline, hasBorder: false))
        let level2 = Topic(title: RichText("Level 2"), children: [level3], style: TopicStyle(fontSize: 16))
        let branch = Topic(title: RichText("Branch"), children: [level2], style: TopicStyle(shape: .rectangle, borderHex: "#3B82F6"))
        let otherBranch = Topic(title: RichText("Other"), style: TopicStyle(shape: .capsule))
        var sheet = Sheet(root: Topic("Center", children: [branch, otherBranch]))

        // By default, every topic in a branch inherits the outline from its parent topic.
        var topics = sheet.outlinedTopics()
        XCTAssertEqual(topics[branch.id]?.outline.shape, .rectangle)
        XCTAssertEqual(topics[level2.id]?.outline.shape, .rectangle)
        // Before editing, level3 had an explicit legacy shape override
        XCTAssertEqual(topics[level3.id]?.outline.shape, .underline)
        XCTAssertEqual(topics[level4.id]?.outline.shape, .underline)

        // When outline is changed for the branch (or by selecting any subtopic in the branch),
        // all subtopics in the branch have their outline overrides cleared and inherit the branch outline.
        sheet.applyTopicOutline(.shape(.capsule), to: [level3.id])
        topics = sheet.outlinedTopics()
        for id in [branch.id, level2.id, level3.id, level4.id] {
            XCTAssertEqual(topics[id]?.outline.shape, .capsule, "Topic \(id) should inherit capsule shape")
        }
        // Non-outline style on level 2 (fontSize) must be preserved
        XCTAssertEqual(sheet.topic(withID: level2.id)?.style?.fontSize, 16)
        // Outline override on level 3 must be cleared
        XCTAssertNil(sheet.topic(withID: level3.id)?.style?.shape)

        // Moving level3 under otherBranch makes it and its children inherit otherBranch's outline
        sheet.root = try sheet.root.moving(topicID: level3.id, toNewParent: otherBranch.id)
        topics = sheet.outlinedTopics()
        XCTAssertEqual(topics[level3.id]?.outline.shape, topics[otherBranch.id]?.outline.shape)
        XCTAssertEqual(topics[level4.id]?.outline.shape, topics[otherBranch.id]?.outline.shape)
    }

    func testInspectorShowsInheritedBorderAndCanResetLegacyOverrides() throws {
        let legacy = Topic(title: RichText("Legacy"), style: TopicStyle(borderHex: "none"))
        let branch = Topic("Branch", children: [legacy])
        let sibling = Topic("Other")
        let root = Topic(title: RichText("Center"), children: [branch, sibling], style: TopicStyle(borderHex: "#3B82F6"))
        var sheet = Sheet(root: root)

        let inherited = try XCTUnwrap(sheet.topicOutlines(for: [sibling.id]).first)
        XCTAssertEqual(inherited.borderColor(in: sheet.theme), "#3B82F6")
        XCTAssertNil(inherited.borderOverride)
        XCTAssertFalse(inherited.hasOverrides)

        XCTAssertEqual(sheet.topicOutlines(for: [branch.id]).first?.hasOverrides, true)
        sheet.applyTopicOutline(.reset, to: [branch.id])
        XCTAssertEqual(sheet.topicOutlines(for: [branch.id]), [inherited])
        XCTAssertEqual(sheet.outlinedTopics()[legacy.id]?.outline.borderColor(in: sheet.theme), "#3B82F6")
    }

    func testWholeTreeChangesClearConflictingOverridesForTheEditedField() throws {
        let leaf = Topic("Child")
        let branch = Topic(title: RichText("Branch"), children: [leaf], style: TopicStyle(
            shape: .capsule, fillHex: "#FFF3B0", borderHex: "#F48B96"
        ))
        let other = Topic(title: RichText("Other"), style: TopicStyle(shape: .underline, hasBorder: true))
        var sheet = Sheet(root: Topic("Center", children: [branch, other]))
        sheet.applyTopicOutline(.shape(.rectangle), to: [sheet.root.id])
        XCTAssertTrue(sheet.topicOutlines(for: []).allSatisfy { $0.shape == .rectangle })
        XCTAssertEqual(sheet.topic(withID: branch.id)?.style?.borderHex, "#F48B96")
        XCTAssertEqual(sheet.topic(withID: branch.id)?.style?.fillHex, "#FFF3B0")

        sheet.applyTopicOutline(.border(false), to: [])
        XCTAssertTrue(sheet.topicOutlines(for: []).allSatisfy { $0.borderColor(in: sheet.theme) == nil })
        XCTAssertNil(sheet.topic(withID: branch.id)?.style?.borderHex)
        XCTAssertTrue(sheet.topicOutlines(for: []).allSatisfy { $0.shape == .rectangle })

        sheet.applyTopicOutline(.borderColor("#52B788"), to: [leaf.id])
        XCTAssertEqual(sheet.topicOutlines(for: [leaf.id]).first?.borderColor(in: sheet.theme), "#52B788")
        sheet.applyTopicOutline(.border(nil), to: [leaf.id])
        XCTAssertNil(sheet.topicOutlines(for: [leaf.id]).first?.borderColor(in: sheet.theme))

        let reopened = try JSONDecoder().decode(Sheet.self, from: JSONEncoder().encode(sheet))
        XCTAssertEqual(reopened.topicOutlines(for: []), sheet.topicOutlines(for: []))
        sheet.applyTopicOutline(.reset, to: [])
        XCTAssertTrue(sheet.topicOutlines(for: []).allSatisfy { !$0.hasOverrides })
        XCTAssertEqual(sheet.topic(withID: branch.id)?.style?.fillHex, "#FFF3B0")
    }

    func testSummarySubtopicsShareTheirSummaryOutline() throws {
        let child = Topic("Summary detail")
        let summaryTopic = Topic("Summary", children: [child])
        let main = Topic("Main branch")
        var sheet = Sheet(root: Topic("Center", children: [main]), summaries: [
            Summary(topicIDs: [main.id], summaryTopic: summaryTopic)
        ])
        sheet.applyTopicOutline(.shape(.underline), to: [child.id, main.id])
        sheet.applyTopicOutline(.border(false), to: [child.id])

        let topics = sheet.outlinedTopics()
        let outline = try XCTUnwrap(topics[child.id]?.outline)
        XCTAssertEqual(outline.shape, .underline)
        XCTAssertNil(outline.borderColor(in: sheet.theme))
        XCTAssertEqual(topics[summaryTopic.id]?.outline.shape, outline.shape)
        XCTAssertNil(topics[summaryTopic.id]?.outline.borderColor(in: sheet.theme))
        XCTAssertEqual(topics[main.id]?.outline.shape, .underline)
        XCTAssertEqual(topics[sheet.root.id]?.outline.shape, .roundedRect)

        // Whole-sheet outline updates (empty selection) must include summary topics too
        sheet.applyTopicOutline(.shape(.capsule), to: [])
        let updatedTopics = sheet.outlinedTopics()
        XCTAssertEqual(updatedTopics[sheet.root.id]?.outline.shape, .capsule)
        XCTAssertEqual(updatedTopics[main.id]?.outline.shape, .capsule)
        XCTAssertEqual(updatedTopics[summaryTopic.id]?.outline.shape, .capsule)
        XCTAssertEqual(updatedTopics[child.id]?.outline.shape, .capsule)
    }
}
