import CoreGraphics
import Foundation
import Testing
@testable import MindKit

struct InvariantProperties {
    @Test(arguments: 1...24)
    func reparentingPreservesTheTreeOrRejectsDescendants(seed: Int) throws {
        var random = SeededGenerator(state: UInt64(seed))
        let tree = makeTree(count: 4 + seed % 12, using: &random)
        let topics = tree.flattened
        let before = treeFacts(tree)
        for moving in topics.dropFirst() {
            let forbidden = Set(moving.flattened.map(\.id))
            for destination in topics {
                let index = Int.random(in: -1...(destination.children.count + 1), using: &random)
                if forbidden.contains(destination.id) {
                    #expect(throws: TreeEditingError.self) {
                        try tree.moving(topicID: moving.id, toNewParent: destination.id, at: index)
                    }
                } else {
                    let updated = try tree.moving(topicID: moving.id, toNewParent: destination.id, at: index)
                    let after = treeFacts(updated)
                    var expectedParents = before.parents
                    expectedParents[moving.id] = destination.id
                    #expect(updated.id == tree.id)
                    #expect(updated.subtreeCount == topics.count)
                    #expect(after.titles == before.titles)
                    #expect(after.parents == expectedParents)
                    var expectedSiblings = destination.children.map(\.id).filter { $0 != moving.id }
                    let oldIndex = destination.children.firstIndex { $0.id == moving.id }
                    let targetIndex = oldIndex.map { $0 < index ? index - 1 : index } ?? index
                    expectedSiblings.insert(moving.id, at: min(max(0, targetIndex), expectedSiblings.count))
                    #expect(updated.topic(withID: destination.id)?.children.map(\.id) == expectedSiblings)
                }
            }
        }
        #expect(tree.flattened == topics)
    }

    @Test(arguments: 1...24)
    func layoutContainsExactlyTheVisibleTopics(seed: Int) {
        var random = SeededGenerator(state: UInt64(seed))
        let tree = makeTree(count: 8 + seed, using: &random)
        func visible(_ node: Topic) -> [Topic] {
            [node] + (node.collapsed ? [] : node.children.flatMap(visible))
        }
        let expected = Set(visible(tree).map(\.id))
        for structure in Structure.allCases {
            let layout = TreeLayout().layout(root: tree, fontSize: 14, measurer: FixedWidthMeasurer(), structure: structure)
            #expect(Set(layout.frames.keys) == expected)
            #expect(Set(layout.order) == expected)
            #expect(layout.order.count == expected.count)
            #expect(layout.order.first == tree.id)
            #expect(layout.frames.values.allSatisfy { layout.bounds.contains($0) })
            let parents = treeFacts(tree).parents.filter { expected.contains($0.key) }
            #expect(layout.parents == parents)
        }
    }

    @Test func overlappingCentralMapsCanStillBePickedInDrawingOrder() throws {
        let primary = Topic("A")
        let other = Topic("B")
        let engine = TreeLayout()
        let measurer = FixedWidthMeasurer()
        let original = engine.layout(sheet: Sheet(root: primary), measurer: measurer)
        let frame = try #require(original.frames[primary.id])
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let sheet = Sheet(root: primary, additionalRoots: [PositionedTopic(topic: other, center: center)])
        let layout = engine.layout(sheet: sheet, measurer: measurer)
        withKnownIssue("Independent maps can be positioned at the same center.", isIntermittent: false) {
            #expect(layout.frames[other.id]?.intersects(frame) == false)
        }
        #expect(TopicHitIndex(layout: layout).frontmostTopic(at: center) == other.id)
    }

    @Test func nativeArchiveDoesNotEnforceUniqueTopicIDs() throws {
        let topic = Topic("Child")
        let root = Topic("Root", children: [topic, topic])
        let original = MindMapDocument(sheets: [Sheet(root: root)])
        let decoded = try DocumentStore.readArchive(from: DocumentStore.makeArchive(document: original))
        let decodedRoot = try #require(decoded.document.firstSheet?.root)
        withKnownIssue("Native archives accept duplicate topic IDs.", isIntermittent: false) {
            #expect(Set(decodedRoot.flattened.map(\.id)).count == decodedRoot.subtreeCount)
        }
    }

    @Test func nativeArchiveDoesNotResolveDanglingRelationshipEndpoints() throws {
        let root = Topic("Root")
        let relationship = Relationship(from: root.id, to: UUID())
        let original = MindMapDocument(sheets: [Sheet(root: root, relationships: [relationship])])
        let decoded = try DocumentStore.readArchive(from: DocumentStore.makeArchive(document: original))
        let sheet = try #require(decoded.document.firstSheet)
        withKnownIssue("A saved relationship may reference a missing topic.", isIntermittent: false) {
            #expect(sheet.relationships.allSatisfy { sheet.topic(withID: $0.to) != nil })
        }
        let layout = TreeLayout().layout(sheet: sheet, measurer: FixedWidthMeasurer())
        #expect(MindMapRenderer.relationshipGeometry(for: relationship, in: layout) == nil)
    }

    private func makeTree(count: Int, using random: inout SeededGenerator) -> Topic {
        var children = Array(repeating: [Int](), count: count)
        for index in 1..<count {
            children[Int.random(in: 0..<index, using: &random)].append(index)
        }
        func makeTopic(_ index: Int) -> Topic {
            let collapsed = index > 0 && Int.random(in: 0..<5, using: &random) == 0
            return Topic(title: RichText("Topic \(index)"), collapsed: collapsed, children: children[index].map(makeTopic))
        }
        return makeTopic(0)
    }

    private func treeFacts(_ tree: Topic) -> (parents: [UUID: UUID], titles: [UUID: RichText]) {
        var parents: [UUID: UUID] = [:]
        var titles: [UUID: RichText] = [:]
        for topic in tree.flattened {
            titles[topic.id] = topic.title
            for child in topic.children { parents[child.id] = topic.id }
        }
        return (parents, titles)
    }
}
