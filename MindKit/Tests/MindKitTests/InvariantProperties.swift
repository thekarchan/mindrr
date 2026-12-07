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

    // MARK: - Proven / Verified Invariants

    @Test(arguments: 1...16)
    func summaryFreeLayoutsAreCollisionFree(seed: Int) {
        var random = SeededGenerator(state: UInt64(seed &* 131))
        let tree = makeTree(count: 10 + seed * 3, using: &random)
        for structure in [Structure.logicRight, .logicBalanced, .orgChart] {
            let layout = TreeLayout().layout(root: tree, fontSize: 14, measurer: FixedWidthMeasurer(), structure: structure)
            #expect(CollisionSearch.firstPair(in: layout) == nil)
        }
    }

    @Test(arguments: 1...16)
    func updatingTopicPreservesAllOtherNodes(seed: Int) {
        var random = SeededGenerator(state: UInt64(seed &* 97))
        let tree = makeTree(count: 8 + seed * 2, using: &random)
        let before = treeFacts(tree)
        let topics = tree.flattened
        for target in topics {
            let renamed = RichText("Updated \(target.id.uuidString.prefix(6))")
            let updated = tree.updatingTopic(withID: target.id) { $0.title = renamed }
            let after = treeFacts(updated)
            #expect(after.parents == before.parents)
            var expectedTitles = before.titles
            expectedTitles[target.id] = renamed
            #expect(after.titles == expectedTitles)
        }
    }

    @Test(arguments: [Int.min, -100, -1, 0, 1, 6, Int.max])
    func themeBranchHexIsTotalForAllIndices(index: Int) {
        for theme in Theme.builtInThemes {
            #expect(!theme.branchHex(at: index).isEmpty)
        }
        let emptyBranches = Theme(branchHexes: [])
        #expect(emptyBranches.branchHex(at: index) == emptyBranches.textHex)
    }

    // MARK: - Counterexamples to Implicit Invariants

    @Test func insertingChildDoesNotRejectDuplicateTopicIDs() throws {
        let child = Topic("Child")
        let root = Topic("Root", children: [child])
        let duplicated = try root.insertingChild(child, under: root.id)
        let layout = TreeLayout().layout(root: duplicated, fontSize: 14, measurer: FixedWidthMeasurer())
        withKnownIssue("Topic.insertingChild does not enforce unique topic IDs.", isIntermittent: false) {
            #expect(layout.order.count == Set(layout.order).count)
        }
    }

    @Test func markdownHeadingRoundTripFlattensDepthBeyondSix() throws {
        var current = Topic("Level 7")
        for depth in stride(from: 6, through: 1, by: -1) {
            current = Topic("Level \(depth)", children: [current])
        }
        let exported = MarkdownFormat.export(topic: current, style: .headings)
        let imported = try #require(MarkdownFormat.importText(exported))
        func maxDepth(_ node: Topic) -> Int {
            1 + (node.children.map(maxDepth).max() ?? 0)
        }
        withKnownIssue("Markdown headings clamp at H6, flattening trees deeper than 6 levels.", isIntermittent: false) {
            #expect(maxDepth(imported) == 7)
        }
    }

    @Test func opmlRoundTripCollapsesAdditionalRoots() throws {
        let sheet = Sheet(
            title: "Multi",
            root: Topic("Primary"),
            additionalRoots: [PositionedTopic(topic: Topic("Floating"), center: CGPoint(x: 200, y: 0))]
        )
        let xml = OPMLFormat.export(sheet: sheet)
        let imported = try OPMLFormat.read(Data(xml.utf8))
        let importedSheet = try #require(imported.firstSheet)
        withKnownIssue("OPML import wraps multiple top-level outlines under a synthetic root.", isIntermittent: false) {
            #expect(importedSheet.additionalRoots.count == 1)
        }
    }

    @Test func zipArchiveDropsDirectorySuffixedEntries() throws {
        let entry = ZipArchive.Entry(path: "folder/", data: Data("ignored".utf8))
        let archive = try ZipArchive.create(entries: [entry])
        let decoded = try ZipArchive.readEntries(from: archive)
        withKnownIssue("ZipArchive.readEntries skips any path ending with '/'.", isIntermittent: false) {
            #expect(decoded["folder/"] == entry.data)
        }
    }

    @Test func layoutDoesNotGuardNaNAdditionalRootCenter() {
        let floating = Topic("Floating")
        let sheet = Sheet(
            root: Topic("Root"),
            additionalRoots: [PositionedTopic(topic: floating, center: CGPoint(x: CGFloat.nan, y: CGFloat.nan))]
        )
        let layout = TreeLayout().layout(sheet: sheet, measurer: FixedWidthMeasurer())
        let frame = layout.frames[floating.id] ?? .null
        withKnownIssue("TreeLayout does not reject non-finite additionalRoot centers.", isIntermittent: false) {
            #expect(frame.origin.x.isFinite && frame.origin.y.isFinite && frame.size.width.isFinite && frame.size.height.isFinite)
        }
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
