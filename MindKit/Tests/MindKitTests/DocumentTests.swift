import CoreGraphics
import XCTest
@testable import MindKit

final class DocumentTests: XCTestCase {
    func testRoundTripPreservesContent() throws {
        let document = SampleDocument.productPlan()
        let data = try document.encodedJSON()
        let decoded = try MindMapDocument.decodeJSON(data)

        XCTAssertEqual(decoded, document)
        XCTAssertEqual(decoded.firstSheet?.root.plainTitle(), "Mac 原生思维导图")
        XCTAssertEqual(decoded.firstSheet?.topicCount, 16)
    }

    func testEncodingIsDeterministic() throws {
        let document = SampleDocument.productPlan()
        let first = try document.encodedJSON()
        let second = try document.encodedJSON()
        XCTAssertEqual(first, second)
    }

    func testUnsupportedVersionIsRejected() {
        let document = MindMapDocument(formatVersion: 99, sheets: [])
        let data = try! document.encodedJSON()
        XCTAssertThrowsError(try MindMapDocument.decodeJSON(data)) { error in
            guard case DocumentCodingError.unsupportedVersion(99) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testSubtreeLookupAndFlatten() {
        let document = SampleDocument.productPlan()
        let root = try! XCTUnwrap(document.firstSheet?.root)

        XCTAssertEqual(root.flattened.count, root.subtreeCount)
        XCTAssertEqual(root.flattened.first?.id, root.id)

        let child = try! XCTUnwrap(root.children.first)
        XCTAssertEqual(root.topic(withID: child.id)?.id, child.id)
        XCTAssertNil(root.topic(withID: UUID()))
    }

    func testUpdatingTopicPreservesTreeStructure() throws {
        var document = SampleDocument.productPlan()
        let sheet = try XCTUnwrap(document.firstSheet)
        guard let firstChildID = sheet.root.children.first?.id else {
            XCTFail("Missing child")
            return
        }

        document.sheets[0].updateTopic(withID: firstChildID) { topic in
            topic.title = RichText("更新后的产品规划")
            topic.style = TopicStyle(fillHex: "#FFEAA7")
        }

        let updatedTopic = try XCTUnwrap(document.sheets[0].root.topic(withID: firstChildID))
        XCTAssertEqual(updatedTopic.title.plain, "更新后的产品规划")
        XCTAssertEqual(updatedTopic.style?.fillHex, "#FFEAA7")
        XCTAssertEqual(document.sheets[0].topicCount, 16) // tree size preserved
    }

    func testTopicStyleNodeShapeRoundTrip() throws {
        for shape in NodeShape.allCases {
            let style = TopicStyle(shape: shape, fillHex: "#E3F2FD", borderHex: "#2D9CDB", fontSize: 16)
            let topic = Topic(title: RichText("Shape Test"), style: style)
            let data = try JSONEncoder().encode(topic)
            let decoded = try JSONDecoder().decode(Topic.self, from: data)
            XCTAssertEqual(decoded.style?.shape, shape)
            XCTAssertEqual(decoded.style?.fillHex, "#E3F2FD")
            XCTAssertEqual(decoded.style?.fontSize, 16)
        }
    }

    func testHexColorParsing() {
        XCTAssertNotNil(HexColor.cgColor("#4C8DFF"))
        XCTAssertNotNil(HexColor.cgColor("4C8DFF"))
        XCTAssertNotNil(HexColor.cgColor("#FFF"))
        XCTAssertNotNil(HexColor.cgColor("#4C8DFF80"))
        XCTAssertNil(HexColor.cgColor("#GGGGGG"))
        XCTAssertNil(HexColor.cgColor(""))
        XCTAssertNil(HexColor.cgColor("#12345"))
    }

    func testThemeIsDarkDetection() {
        XCTAssertFalse(Theme.light.isDark)
        XCTAssertTrue(Theme.dark.isDark)
        XCTAssertTrue(Theme.nord.isDark)
        XCTAssertFalse(Theme.solarizedLight.isDark)
        XCTAssertTrue(Theme.monokai.isDark)
        XCTAssertFalse(Theme.forest.isDark)
        XCTAssertTrue(Theme.oceanic.isDark)
        XCTAssertFalse(Theme.lavender.isDark)
    }

    func testThemeBranchColorMode() {
        var theme = Theme.monokai
        XCTAssertTrue(theme.multiColorBranches)
        XCTAssertNotEqual(theme.branchHex(at: 0), theme.branchHex(at: 1))

        // Switch to solid color mode
        theme.multiColorBranches = false
        XCTAssertEqual(theme.branchHex(at: 0), theme.branchHex(at: 1))
        XCTAssertEqual(theme.branchHex(at: 0), theme.branchHexes.first)

        // Custom single branch color
        theme.singleBranchHex = "#333333"
        XCTAssertEqual(theme.branchHex(at: 0), "#333333")
        XCTAssertEqual(theme.branchHex(at: 5), "#333333")
    }

    func testApplyingThemePreservesStructureAndBranchSettings() {
        var sheet = Sheet(structure: .logicBalanced, theme: .forest, root: Topic("Root"))
        sheet.theme.branchStyle = .rightAngle
        sheet.theme.multiColorBranches = false
        sheet.theme.singleBranchHex = "#2D9CDB"

        sheet.applyTheme(.dark)

        XCTAssertEqual(sheet.theme.name, Theme.dark.name)
        XCTAssertEqual(sheet.theme.backgroundHex, Theme.dark.backgroundHex)
        XCTAssertEqual(sheet.structure, .logicBalanced)
        XCTAssertEqual(sheet.theme.branchStyle, .rightAngle)
        XCTAssertFalse(sheet.theme.multiColorBranches)
        XCTAssertEqual(sheet.theme.branchHex(at: 1), "#2D9CDB")

        sheet.theme.multiColorBranches = true
        sheet.applyTheme(.lavender)

        XCTAssertTrue(sheet.theme.multiColorBranches)
        XCTAssertEqual(sheet.theme.branchHexes, Theme.lavender.branchHexes)
        XCTAssertEqual(sheet.theme.singleBranchHex, "#2D9CDB")
    }

    func testThemeBranchColorModeRoundTrip() throws {
        var theme = Theme.dark
        theme.multiColorBranches = false
        theme.singleBranchHex = "#2D9CDB"
        let data = try JSONEncoder().encode(theme)
        let decoded = try JSONDecoder().decode(Theme.self, from: data)
        XCTAssertFalse(decoded.multiColorBranches)
        XCTAssertEqual(decoded.singleBranchHex, "#2D9CDB")
        XCTAssertEqual(decoded.branchHex(at: 3), "#2D9CDB")
    }

    func testThemeNodeBorderConfigurationRoundTrip() throws {
        var theme = Theme.nord
        XCTAssertTrue(theme.hasNodeBorder)

        // Toggle border off
        theme.hasNodeBorder = false
        let data = try JSONEncoder().encode(theme)
        let decoded = try JSONDecoder().decode(Theme.self, from: data)
        XCTAssertFalse(decoded.hasNodeBorder)
    }

    func testThemeSelectionColor() throws {
        XCTAssertEqual(Theme.light.selectionColorHex, "#0FC082")
        XCTAssertEqual(Theme.dark.selectionColorHex, "#0FC082")
        XCTAssertEqual(Theme.forest.selectionColorHex, "#2D6A4F")
        XCTAssertEqual(Theme.lavender.selectionColorHex, "#8B5CF6")
        XCTAssertEqual(Theme.monokai.selectionColorHex, "#F92672")
        XCTAssertEqual(Theme.nord.selectionColorHex, "#88C0D0")
        XCTAssertEqual(Theme.oceanic.selectionColorHex, "#38BDF8")
        XCTAssertEqual(Theme.solarizedLight.selectionColorHex, "#268BD2")

        var theme = Theme.dark
        theme.singleBranchHex = "#52B788"
        XCTAssertEqual(theme.selectionColorHex, "#52B788")

        theme.selectionHex = "#FF5722"
        XCTAssertEqual(theme.selectionColorHex, "#FF5722")

        let data = try JSONEncoder().encode(theme)
        let decoded = try JSONDecoder().decode(Theme.self, from: data)
        XCTAssertEqual(decoded.selectionHex, "#FF5722")
        XCTAssertEqual(decoded.selectionColorHex, "#FF5722")
    }

    func testTopicStyleBorderConfigurationRoundTrip() throws {
        var style = TopicStyle(fillHex: "#FFD8DE", borderHex: "#F48B96", hasBorder: true)
        let data = try JSONEncoder().encode(style)
        let decoded = try JSONDecoder().decode(TopicStyle.self, from: data)
        XCTAssertEqual(decoded.hasBorder, true)
        XCTAssertEqual(decoded.fillHex, "#FFD8DE")
        XCTAssertEqual(decoded.borderHex, "#F48B96")

        style.hasBorder = false
        style.borderHex = nil
        let noBorderData = try JSONEncoder().encode(style)
        let noBorderDecoded = try JSONDecoder().decode(TopicStyle.self, from: noBorderData)
        XCTAssertEqual(noBorderDecoded.hasBorder, false)
        XCTAssertNil(noBorderDecoded.borderHex)
    }

    func testDirectMarkerEditPreservesNeighboringMarkers() {
        var topic = Topic(title: RichText("Topic"), markers: [.progress(4), .flag, .number(20)])
        XCTAssertFalse(topic.replaceMarker(at: 1, with: .progress(7)))
        XCTAssertFalse(topic.replaceMarker(at: 3, with: nil))
        XCTAssertEqual(topic.markers, [.progress(4), .flag, .number(20)])

        XCTAssertTrue(topic.replaceMarker(at: 1, with: .symbol(.idea)))
        XCTAssertEqual(topic.markers, [.progress(4), .symbol(.idea), .number(20)])
        XCTAssertTrue(topic.replaceMarker(at: 2, with: .number(3)))
        XCTAssertTrue(topic.replaceMarker(at: 0, with: nil))
        XCTAssertEqual(topic.markers, [.symbol(.idea), .number(3)])
    }

    func testMarkerNumbersRoundTripAndSlotSharing() throws {
        for n in 0...20 {
            let marker = Marker.number(n)
            let data = try JSONEncoder().encode(marker)
            let decoded = try JSONDecoder().decode(Marker.self, from: data)
            XCTAssertEqual(marker, decoded)
        }

        // Test slot sharing: two numbers replace each other
        let m0 = Marker.number(0)
        let m5 = Marker.number(5)
        let m20 = Marker.number(20)
        let flag = Marker.flag

        XCTAssertTrue(m0.sharesSlot(with: m5))
        XCTAssertTrue(m5.sharesSlot(with: m20))
        XCTAssertFalse(m0.sharesSlot(with: flag))
    }

    func testTopicImageSerializationRoundTrip() throws {
        let image = TopicImage(resourceName: "test-photo.png", width: 320, height: 240)
        let topic = Topic(title: RichText("Image Node"), image: image)
        let data = try JSONEncoder().encode(topic)
        let decoded = try JSONDecoder().decode(Topic.self, from: data)
        XCTAssertEqual(decoded.image?.resourceName, "test-photo.png")
        XCTAssertEqual(decoded.image?.width, 320)
        XCTAssertEqual(decoded.image?.height, 240)
    }

    func testRelationshipAndSummaryRoundTrip() throws {
        let child1 = Topic("Main Topic 1")
        let child2 = Topic("Main Topic 2")
        let child3 = Topic("Main Topic 3")
        let root = Topic("Central Topic", children: [child1, child2, child3])

        let rel = Relationship(from: child1.id, to: child2.id, label: RichText("Relates"), lineStyle: .curve, dashStyle: .dashed, fromSide: .top, toSide: .right)
        let summaryTopic = Topic("Summary of 1 & 2")
        let summary = Summary(topicIDs: [child1.id, child2.id], summaryTopic: summaryTopic)

        let sheet = Sheet(
            title: "Test Sheet",
            root: root,
            relationships: [rel],
            summaries: [summary]
        )
        let doc = MindMapDocument(sheets: [sheet])
        let data = try doc.encodedJSON()
        let decoded = try MindMapDocument.decodeJSON(data)

        let decodedSheet = try XCTUnwrap(decoded.firstSheet)
        XCTAssertEqual(decodedSheet.relationships.count, 1)
        XCTAssertEqual(decodedSheet.relationships[0].from, child1.id)
        XCTAssertEqual(decodedSheet.relationships[0].to, child2.id)
        XCTAssertEqual(decodedSheet.relationships[0].label?.plain, "Relates")
        XCTAssertEqual(decodedSheet.relationships[0].lineStyle, .curve)
        XCTAssertEqual(decodedSheet.relationships[0].dashStyle, .dashed)
        XCTAssertEqual(decodedSheet.relationships[0].fromSide, .top)
        XCTAssertEqual(decodedSheet.relationships[0].toSide, .right)

        XCTAssertEqual(decodedSheet.summaries.count, 1)
        XCTAssertEqual(decodedSheet.summaries[0].topicIDs, [child1.id, child2.id])
        XCTAssertEqual(decodedSheet.summaries[0].summaryTopic.title.plain, "Summary of 1 & 2")

        // Assert topic lookup finds summary topic
        XCTAssertNotNil(decodedSheet.topic(withID: summaryTopic.id))
    }

    func testTopicTextAlignmentRoundTrip() throws {
        var topic = Topic("Alignment Test")
        XCTAssertEqual(topic.textAlignment, .left)

        for alignment in TopicTextAlignment.allCases {
            topic.style = TopicStyle(textAlignment: alignment)
            let data = try JSONEncoder().encode(topic)
            let decoded = try JSONDecoder().decode(Topic.self, from: data)
            XCTAssertEqual(decoded.textAlignment, alignment)
        }
    }

    func testLegacySummaryThemeSnapshotStylesNormalizeWhilePreservingCustomStyles() throws {
        let child1 = Topic("Branch 1")
        let child2 = Topic("Branch 2")
        let root = Topic("Root", children: [child1, child2])

        // Simulate legacy dark-theme and light-theme baked summary styles alongside a user-customized summary
        let darkBakedSummary = Summary(
            topicIDs: [child1.id],
            summaryTopic: Topic(
                title: RichText("Dark Baked"),
                style: TopicStyle(shape: .roundedRect, fillHex: "#2C2C2E", borderHex: "#3A3A3C", fontSize: 12, hasBorder: true)
            )
        )
        let lightBakedWithCustomWidth = Summary(
            topicIDs: [child2.id],
            summaryTopic: Topic(
                title: RichText("Light Baked"),
                style: TopicStyle(shape: .roundedRect, fillHex: "#FFFFFF", borderHex: "#1F2328", fontSize: 16, hasBorder: true, customWidth: 260)
            )
        )
        let userCustomizedSummary = Summary(
            topicIDs: [child1.id, child2.id],
            summaryTopic: Topic(
                title: RichText("User Pink"),
                style: TopicStyle(shape: .capsule, fillHex: "#FFD8DE", borderHex: "#F48B96", hasBorder: true)
            )
        )

        let rawSheet = Sheet(
            theme: .solarizedLight,
            root: root,
            summaries: [darkBakedSummary, lightBakedWithCustomWidth, userCustomizedSummary]
        )

        let encoded = try JSONEncoder().encode(rawSheet)
        var decoded = try JSONDecoder().decode(Sheet.self, from: encoded)

        // 1. Dark-baked summary is fully cleared to nil so it adopts Solarized Light cleanly
        XCTAssertNil(decoded.summaries[0].summaryTopic.style)
        let summaryColorsSolarized = TopicColors(topic: decoded.summaries[0].summaryTopic, theme: decoded.theme, isSummary: true)
        let regularColorsSolarized = TopicColors(topic: child1, theme: decoded.theme, isSummary: false)
        XCTAssertEqual(summaryColorsSolarized.fill.map { SRGB($0) }, regularColorsSolarized.fill.map { SRGB($0) })
        XCTAssertEqual(SRGB(summaryColorsSolarized.text), SRGB(regularColorsSolarized.text))

        // 2. Light-baked summary clears snapshot colors/fontSize while preserving customWidth
        XCTAssertEqual(decoded.summaries[1].summaryTopic.style, TopicStyle(customWidth: 260))

        // 3. Explicit user pink customization remains intact across decode and theme switch
        decoded.applyTheme(.dark)
        XCTAssertEqual(decoded.summaries[2].summaryTopic.style?.fillHex, "#FFD8DE")
        XCTAssertEqual(decoded.summaries[2].summaryTopic.style?.borderHex, "#F48B96")
        XCTAssertEqual(decoded.summaries[2].summaryTopic.style?.shape, .capsule)

        let summaryColorsDark = TopicColors(topic: decoded.summaries[0].summaryTopic, theme: decoded.theme, isSummary: true)
        let regularColorsDark = TopicColors(topic: child1, theme: decoded.theme, isSummary: false)
        XCTAssertEqual(summaryColorsDark.fill.map { SRGB($0) }, regularColorsDark.fill.map { SRGB($0) })
        XCTAssertEqual(SRGB(summaryColorsDark.text), SRGB(regularColorsDark.text))
    }
}

private extension Topic {
    func plainTitle() -> String { title.plain }
}
