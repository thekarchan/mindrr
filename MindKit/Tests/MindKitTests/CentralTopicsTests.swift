import CoreGraphics
import XCTest
@testable import MindKit

final class CentralTopicsTests: XCTestCase {
    func testIndependentMapStaysAnchoredWithoutMovingThePrimaryMap() throws {
        let primary = Topic("Primary", children: [Topic("Original branch")])
        let firstBranch = Topic("First branch")
        let secondBranch = Topic("Second branch")
        let other = Topic("Independent", children: [firstBranch, secondBranch])
        let summary = Summary(topicIDs: [firstBranch.id, secondBranch.id])
        let center = CGPoint(x: -400, y: 300)
        let engine = TreeLayout()
        let measurer = FixedWidthMeasurer(charWidth: 8, lineHeight: 18)

        for structure in Structure.allCases {
            var sheet = Sheet(structure: structure, root: primary)
            let baseline = engine.layout(sheet: sheet, measurer: measurer)
            sheet.additionalRoots = [PositionedTopic(topic: other, center: center)]
            sheet.summaries = [summary]
            let result = engine.layout(sheet: sheet, measurer: measurer)
            let rootFrame = try XCTUnwrap(result.frame(of: other.id))

            XCTAssertEqual(result.centralTopicIDs, [primary.id, other.id])
            XCTAssertEqual(result.frame(of: primary.id), baseline.frame(of: primary.id))
            XCTAssertEqual(rootFrame.midX, center.x, accuracy: 0.001)
            XCTAssertEqual(rootFrame.midY, center.y, accuracy: 0.001)
            XCTAssertNil(result.parents[other.id])
            XCTAssertEqual(result.parents[firstBranch.id], other.id)
            XCTAssertEqual(result.depths[other.id], 0)
            XCTAssertNotNil(result.summaryBrackets[summary.id])
            XCTAssertTrue(result.bounds.contains(rootFrame))
            if structure == .fishbone {
                XCTAssertEqual(BranchGeometry.spine(in: result, rootID: other.id)?.currentPoint.y, center.y)
            }
        }
    }

    func testIndependentTreeEditsAndFileRoundTrips() throws {
        let primary = Topic("Primary", children: [Topic("Unchanged")])
        let additional = Topic("Independent")
        let child = Topic("Added branch")
        let center = CGPoint(x: 200, y: -550)
        var sheet = Sheet(root: primary, additionalRoots: [PositionedTopic(topic: additional, center: center)])
        try sheet.editTopicTree(containing: additional.id) { try $0.insertingChild(child, under: additional.id) }
        sheet.updateTopic(withID: additional.id) { $0.title = RichText("Edited") }
        sheet.relationships = [Relationship(from: primary.id, to: child.id)]
        let document = MindMapDocument(sheets: [sheet])

        XCTAssertEqual(sheet.root, primary)
        XCTAssertEqual(sheet.topic(withID: child.id), child)
        XCTAssertEqual(sheet.centralTopicID(containing: child.id), additional.id)
        XCTAssertEqual(sheet.topicCount, 4)

        let native = try DocumentStore.readArchive(from: DocumentStore.makeArchive(document: document))
        XCTAssertEqual(native.document, document)

        let imported = try XMindFormat.readWithReport(archiveData: XMindFormat.write(document: document))
        let importedSheet = try XCTUnwrap(imported.document.firstSheet)
        let importedMap = try XCTUnwrap(importedSheet.additionalRoots.first)
        XCTAssertEqual(imported.skippedDetachedBranches, 0)
        XCTAssertEqual(importedMap.center, center)
        XCTAssertEqual(importedMap.topic.title.plain, "Edited")
        XCTAssertEqual(importedMap.topic.children.map(\.title.plain), ["Added branch"])
        XCTAssertEqual(importedSheet.relationships.first?.to, importedMap.topic.children.first?.id)
    }
}
