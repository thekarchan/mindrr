import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import MindKit

/// Renders the sample map to PNG so that both humans and coding agents can inspect the
/// result without launching the GUI. Artifacts land in `<repo>/artifacts/`.
final class SnapshotTests: XCTestCase {
    private var artifactsDirectory: URL {
        URL(fileURLWithPath: #filePath)      // .../MindKit/Tests/MindKitTests/SnapshotTests.swift
            .deletingLastPathComponent()      // .../Tests/MindKitTests
            .deletingLastPathComponent()      // .../Tests
            .deletingLastPathComponent()      // .../MindKit
            .deletingLastPathComponent()      // .../<repo>
            .appendingPathComponent("artifacts", isDirectory: true)
    }

    func testViewportMatchesFullRenderIncludingDecorationsAtEdges() throws {
        let branches = (0..<12).map { Topic("分支 \($0 + 1)") }
        let root = Topic("Root", children: branches)
        let sheet = Sheet(root: root)
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())
        let selected: Set<UUID> = [branches[5].id]
        let frame = try XCTUnwrap(layout.frames[branches[5].id])
        let cropRect = CGRect(x: floor(frame.minX - layout.bounds.minX - 44),
                              y: floor(frame.midY - layout.bounds.minY - 44), width: 148, height: 95)
        let viewport = cropRect.offsetBy(dx: layout.bounds.minX, dy: layout.bounds.minY)
        func context() throws -> CGContext {
            try XCTUnwrap(CGContext(data: nil, width: Int(viewport.width), height: Int(viewport.height),
                                    bitsPerComponent: 8, bytesPerRow: 0,
                                    space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        }
        let clipped = try context()
        clipped.translateBy(x: -viewport.minX, y: viewport.maxY)
        clipped.scaleBy(x: 1, y: -1)
        let renderer = MindMapRenderer(theme: sheet.theme)
        var snapshot = renderer.drawingSnapshot(sheet: sheet, layout: layout)
        snapshot.prepareText(in: viewport, using: renderer)
        snapshot.prepareText(in: viewport.offsetBy(dx: 0, dy: 1_000), using: renderer)
        snapshot.prepareText(in: viewport.offsetBy(dx: 0, dy: -40), using: renderer)
        snapshot.prepareText(in: clipped.boundingBoxOfClipPath, using: renderer)
        renderer.draw(snapshot, selectedTopicIDs: selected, in: clipped)

        let full = try XCTUnwrap(BitmapRenderer.image(sheet: sheet, layout: layout, scale: 1, selectedTopicIDs: selected))
        let crop = try XCTUnwrap(full.cropping(to: cropRect))
        let reference = try context()
        reference.draw(crop, in: CGRect(origin: .zero, size: viewport.size))
        let clippedImage = try XCTUnwrap(clipped.makeImage())
        let referenceImage = try XCTUnwrap(reference.makeImage())
        let clippedBytes = try XCTUnwrap(clippedImage.dataProvider?.data) as Data
        let referenceBytes = try XCTUnwrap(referenceImage.dataProvider?.data) as Data
        let largestDifference = (0..<clippedImage.height).map { row in
            let length = clippedImage.width * 4
            let a = row * clippedImage.bytesPerRow
            let b = row * referenceImage.bytesPerRow
            return zip(clippedBytes[a..<(a + length)], referenceBytes[b..<(b + length)])
                .map { abs(Int($0) - Int($1)) }.max() ?? 0
        }.max() ?? 0
        XCTAssertLessThanOrEqual(largestDifference, 1, "Core Graphics may round edge coverage differently in a clipped context")

        try FileManager.default.createDirectory(at: artifactsDirectory, withIntermediateDirectories: true)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            artifactsDirectory.appendingPathComponent("clipped-canvas.png") as CFURL, "public.png" as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, clippedImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    func testSampleMapRendersToPNG() throws {
        let document = SampleDocument.productPlan()
        let sheet = try XCTUnwrap(document.firstSheet)
        let measurer = CoreTextMeasurer()
        let layout = TreeLayout().layout(
            root: sheet.root,
            fontSize: CGFloat(sheet.theme.fontSize),
            measurer: measurer
        )

        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 2))
        XCTAssertGreaterThan(png.count, 8_000, "PNG looks empty")

        try FileManager.default.createDirectory(
            at: artifactsDirectory,
            withIntermediateDirectories: true
        )
        let url = artifactsDirectory.appendingPathComponent("sample-map.png")
        try png.write(to: url)
        print("📸 Snapshot written to \(url.path)")
    }

    func testSummaryOfExpandedParentRendersOutsideChildren() throws {
        let branch = Topic("First branch", children: (1...6).map { Topic("Child \($0)") })
        let root = Topic("Central topic", children: [branch, Topic("Second branch")])
        let summary = Summary(topicIDs: [branch.id], summaryTopic: Topic("Summary"))
        let sheet = Sheet(root: root, summaries: [summary])
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())
        let summaryFrame = try XCTUnwrap(layout.frames[summary.summaryTopic.id])
        for child in branch.children {
            XCTAssertFalse(summaryFrame.intersects(try XCTUnwrap(layout.frames[child.id])))
        }
        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 2))
        try FileManager.default.createDirectory(at: artifactsDirectory, withIntermediateDirectories: true)
        try png.write(to: artifactsDirectory.appendingPathComponent("summary-expanded-parent.png"))
    }

    func testRoundedRightAngleSolidBranchRendersToPNG() throws {
        var document = SampleDocument.productPlan()
        document.sheets[0].theme.branchStyle = .rightAngle
        document.sheets[0].theme.multiColorBranches = false
        document.sheets[0].theme.singleBranchHex = "#2D9CDB"
        let sheet = document.sheets[0]
        let layout = TreeLayout().layout(
            root: sheet.root,
            fontSize: CGFloat(sheet.theme.fontSize),
            measurer: CoreTextMeasurer()
        )
        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 2))
        XCTAssertGreaterThan(png.count, 8_000)
        let url = artifactsDirectory.appendingPathComponent("sample-rounded-solid.png")
        try png.write(to: url)
        print("📸 Snapshot written to \(url.path)")
    }

    func testTopicMarkersRenderInPNGAndSVG() throws {
        let children = [
            Topic(title: RichText("Ready to ship"), markers: [.priority(1), .progress(8), .symbol(.check)]),
            Topic(title: RichText("Waiting for feedback"), markers: [.progress(6), .symbol(.waiting)]),
            Topic(title: RichText("Needs review"), markers: [.priority(2), .symbol(.attention), .flag]),
            Topic(title: RichText("Ideas for next sprint"), markers: [.symbol(.idea), .symbol(.smile), .star]),
            Topic(title: RichText("Backlog"), markers: [.progress(0), .question])
        ]
        let sheet = Sheet(root: Topic("Release", children: children))
        let layout = TreeLayout().layout(root: sheet.root, fontSize: 15, measurer: CoreTextMeasurer())
        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 2))

        try FileManager.default.createDirectory(at: artifactsDirectory, withIntermediateDirectories: true)
        try png.write(to: artifactsDirectory.appendingPathComponent("topic-markers.png"))

        let svg = SVGExporter.export(sheet: sheet, layout: layout)
        for symbol in Marker.Symbol.allCases {
            XCTAssertTrue(svg.contains(symbol.glyph))
        }
        XCTAssertTrue(svg.contains("stroke-linecap=\"round\" stroke-linejoin=\"round\" />"))
    }

    func testImportedMarkersRenderInPNGAndSVG() throws {
        var sheet = Sheet(theme: .dark, root: Topic("Custom Markers", children: [
            Topic("Original"), Topic(title: RichText("Custom color"), style: TopicStyle(fontSize: 25))
        ]))
        let png = try ImportedMarkerTests.makeIconPNG()
        let original = sheet.embedMarkerIcon(ImportedMarkerIcon(name: "check", pngData: png))
        let tinted = sheet.embedMarkerIcon(ImportedMarkerIcon(name: "check", pngData: png, tintHex: "#3FE4A5"))
        sheet.root.markers = [.star, tinted]
        sheet.root.children[0].markers = [original]
        sheet.root.children[1].markers = [tinted]
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())
        let snapshot = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 3))
        try FileManager.default.createDirectory(at: artifactsDirectory, withIntermediateDirectories: true)
        try snapshot.write(to: artifactsDirectory.appendingPathComponent("custom-marker-icons.png"))

        let svg = SVGExporter.export(sheet: sheet, layout: layout)
        XCTAssertEqual(svg.components(separatedBy: "data:image/png;base64,").count - 1, 3)
        XCTAssertTrue(svg.contains(png.base64EncodedString()))
        let icon = try XCTUnwrap(sheet.markerIcons?.values.first(where: { $0.tintHex != nil }))
        let tintedPNG = try XCTUnwrap(icon.renderedPNG())
        XCTAssertNotEqual(tintedPNG, png)
        XCTAssertTrue(svg.contains(tintedPNG.base64EncodedString()))
    }

    func testTopicTypographyCentersInkAndScalesMarkers() throws {
        let small = Topic(title: RichText("Regular topic"), style: TopicStyle(fontSize: 12), markers: [.progress(4)])
        let large = Topic(title: RichText("首行对齐\nSecond line"), style: TopicStyle(fontSize: 26), markers: [.progress(4)])
        let noted = Topic(
            title: RichText("With a note"), style: TopicStyle(fontSize: 20),
            markers: [.progress(4)], note: "Additional context"
        )
        let root = Topic(
            title: RichText("Central Topic"), children: [small, large, noted],
            style: TopicStyle(fontSize: 20), markers: [.progress(4)]
        )
        let sheet = Sheet(theme: .dark, root: root)
        let measurer = CoreTextMeasurer()
        let config = LayoutConfig()
        let layout = TreeLayout(config: config).layout(sheet: sheet, measurer: measurer)
        let renderer = MindMapRenderer(theme: sheet.theme, config: config)
        let scale: CGFloat = 3
        let bitmap = try XCTUnwrap(BitmapRenderer.image(sheet: sheet, layout: layout, scale: scale))
        let pixels = try XCTUnwrap(bitmap.dataProvider?.data) as Data

        func inkRows(in rect: CGRect, matches: (Int, Int, Int) -> Bool) -> ClosedRange<CGFloat>? {
            let x0 = Int(((rect.minX - layout.bounds.minX) * scale).rounded(.up))
            let x1 = Int(((rect.maxX - layout.bounds.minX) * scale).rounded(.down))
            let y0 = Int(((rect.minY - layout.bounds.minY) * scale).rounded(.up))
            let y1 = Int(((rect.maxY - layout.bounds.minY) * scale).rounded(.down))
            let rows = pixels.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                (y0..<y1).filter { y in
                    (x0..<x1).contains { x in
                        let offset = y * bitmap.bytesPerRow + x * 4
                        return matches(Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]))
                    }
                }
            }
            guard let first = rows.first, let last = rows.last else { return nil }
            return (CGFloat(first) / scale + layout.bounds.minY)...(CGFloat(last + 1) / scale + layout.bounds.minY)
        }

        var markerHeights: [CGFloat] = []
        for (topic, size, multiline) in [(small, 12.0, false), (root, 20.0, false), (large, 26.0, true), (noted, 20.0, false)] {
            let frame = try XCTUnwrap(layout.frame(of: topic.id))
            let title = try XCTUnwrap(layout.titleRect(for: topic, fontSize: size, config: config, measurer: measurer))
            let markerArea = CGRect(x: frame.minX, y: frame.minY, width: title.minX - frame.minX, height: frame.height)
            let marker = try XCTUnwrap(inkRows(in: markerArea) { r, g, b in max(r, g, b) > 100 })
            let hitBox = try XCTUnwrap(renderer.markerRects(for: topic, layout: layout).first)
            XCTAssertEqual(hitBox.midY, (marker.lowerBound + marker.upperBound) / 2, accuracy: 0.8)
            let visibleText: (Int, Int, Int) -> Bool = { r, g, b in min(r, g, b) > 112 }
            var textArea = title
            if topic.note != nil {
                textArea.size.height = frame.maxY - config.nodePaddingY - title.minY
            } else if !multiline {
                textArea.size.width = min(title.width, CGFloat(size) * 0.8)
            }
            let text = try XCTUnwrap(inkRows(in: textArea, matches: visibleText))
            var firstLine = title
            if multiline {
                firstLine.size.height = title.height / 2
            } else {
                firstLine.size.width = min(title.width, CGFloat(size) * 0.8)
            }
            let first = try XCTUnwrap(inkRows(in: firstLine, matches: visibleText))
            XCTAssertEqual((marker.lowerBound + marker.upperBound) / 2, (first.lowerBound + first.upperBound) / 2, accuracy: 0.8)
            XCTAssertEqual(text.lowerBound - frame.minY, frame.maxY - text.upperBound, accuracy: 0.8)
            markerHeights.append(marker.upperBound - marker.lowerBound)
        }
        XCTAssertGreaterThan(markerHeights[1], markerHeights[0] + 4)
        XCTAssertGreaterThan(markerHeights[2], markerHeights[1] + 3)

        let svg = SVGExporter.export(sheet: sheet, layout: layout)
        XCTAssertTrue(svg.contains("scale(0.8750)"))
        XCTAssertTrue(svg.contains("scale(1.7500)"))
        XCTAssertTrue(svg.contains(">首行对齐</text>"))
        XCTAssertTrue(svg.contains(">Second line</text>"))

        let png = try XCTUnwrap(BitmapRenderer.pngData(
            sheet: sheet, layout: layout, scale: scale, selectedTopicIDs: [root.id]
        ))
        try png.write(to: artifactsDirectory.appendingPathComponent("topic-text-and-marker-alignment.png"))
    }

    func testMarkerDigitsAreLargeAndOpticallyCentered() throws {
        let smaller = Topic(title: RichText("Needs review"), markers: [.number(3), .star, .question])
        let completed = Topic(title: RichText("Ready"), markers: [.progress(8), .symbol(.check), .symbol(.idea)])
        let root = Topic(title: RichText("Central Topic"), children: [smaller, completed],
                         style: TopicStyle(fontSize: 28), markers: [.progress(3), .flag, .number(20)])
        let sheet = Sheet(theme: .dark, root: root)
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())
        let renderer = MindMapRenderer(theme: sheet.theme)
        let scale: CGFloat = 4
        let bitmap = try XCTUnwrap(BitmapRenderer.image(sheet: sheet, layout: layout, scale: scale))
        let pixels = try XCTUnwrap(bitmap.dataProvider?.data) as Data
        for (topic, index) in [(root, 2), (smaller, 0)] {
            let rect = renderer.markerRects(for: topic, layout: layout)[index]
            let area = rect.offsetBy(dx: -layout.bounds.minX, dy: -layout.bounds.minY)
            let bounds = CGRect(x: area.minX * scale, y: area.minY * scale,
                                width: area.width * scale, height: area.height * scale).integral
            let glyphs = pixels.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                var glyphs = CGRect.null
                for y in Int(bounds.minY)..<Int(bounds.maxY) {
                    for x in Int(bounds.minX)..<Int(bounds.maxX) {
                        let i = y * bitmap.bytesPerRow + x * 4
                        if min(bytes[i], bytes[i + 1], bytes[i + 2]) > 205 {
                            glyphs = glyphs.union(CGRect(x: x, y: y, width: 1, height: 1))
                        }
                    }
                }
                return glyphs
            }
            XCTAssertFalse(glyphs.isNull)
            XCTAssertGreaterThanOrEqual(glyphs.height / scale, rect.height * 0.35)
            XCTAssertEqual(glyphs.midX / scale, area.midX, accuracy: 0.6)
            XCTAssertEqual(glyphs.midY / scale, area.midY, accuracy: 0.6)
        }

        let svg = SVGExporter.export(sheet: sheet, layout: layout)
        XCTAssertTrue(svg.contains("font-size=\"8.5\" font-weight=\"bold\""))
        XCTAssertTrue(svg.contains(">20</text>"))
        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: scale))
        try png.write(to: artifactsDirectory.appendingPathComponent("modern-topic-markers.png"))
    }

    func testReadableTopicColorsRenderAndExport() throws {
        let pastel = Topic(
            title: RichText("浅粉填充"), style: TopicStyle(fillHex: "#FFD8DE"),
            note: "Readable title and note"
        )
        let middle = Topic(
            title: RichText("中间色填充"), style: TopicStyle(fillHex: "#777777", textHex: "#FFFFFF"),
            note: "Contrast stays high"
        )
        let dark = Topic(title: RichText("深色填充"), style: TopicStyle(fillHex: "#2C2C2E"))
        let sheet = Sheet(theme: .dark, root: Topic("Automatic contrast", children: [pastel, middle, dark]))
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())
        let svg = SVGExporter.export(sheet: sheet, layout: layout)
        XCTAssertTrue(svg.contains("fill=\"#FFD8DE\""))
        XCTAssertTrue(svg.contains("fill=\"#000000\" fill-opacity=\"1.0\">浅粉填充</text>"))
        XCTAssertTrue(svg.contains("fill=\"#000000\" fill-opacity=\"1.0\">Contrast stays high</text>"))
        XCTAssertTrue(svg.contains("fill=\"#F2F2F7\" fill-opacity=\"1.0\">深色填充</text>"))

        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 2))
        try png.write(to: artifactsDirectory.appendingPathComponent("topic-color-contrast.png"))
    }

    func testDarkThemeRenders() throws {
        var document = SampleDocument.productPlan()
        document.sheets[0].theme = .dark
        let sheet = document.sheets[0]
        let layout = TreeLayout().layout(
            root: sheet.root,
            fontSize: CGFloat(sheet.theme.fontSize),
            measurer: CoreTextMeasurer()
        )
        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 2))
        XCTAssertGreaterThan(png.count, 8_000)
    }

    func testAlternateStructureSnapshots() throws {
        var sheet = try XCTUnwrap(SampleDocument.productPlan().firstSheet)
        let directory = artifactsDirectory.appendingPathComponent("layouts", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let measurer = CoreTextMeasurer(fontName: sheet.theme.fontName)
        var layouts: Set<Data> = []
        for structure in Structure.allCases {
            sheet.structure = structure
            let layout = TreeLayout().layout(
                root: sheet.root, fontSize: CGFloat(sheet.theme.fontSize), measurer: measurer, structure: structure
            )
            let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 1))
            XCTAssertTrue(layouts.insert(png).inserted, "Duplicate image for \(structure)")
            try png.write(to: directory.appendingPathComponent("\(structure.rawValue).png"))
        }
    }

    func testBranchEndsAtTheSelectedTopicOutline() throws {
        let middle = Topic("Timeline")
        let root = Topic("Project Plan", children: [Topic("Review"), middle, Topic("Launch")])
        let sheet = Sheet(theme: .dark, root: root)
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())
        let source = try XCTUnwrap(layout.frame(of: root.id))
        let target = try XCTUnwrap(layout.frame(of: middle.id))
        XCTAssertEqual(source.midY, target.midY, accuracy: 0.01)

        let scale: CGFloat = 4
        let selection: Set<UUID> = [root.id, middle.id]
        let bitmap = try XCTUnwrap(BitmapRenderer.image(sheet: sheet, layout: layout, scale: scale, selectedTopicIDs: selection))
        let pixels = try XCTUnwrap(bitmap.dataProvider?.data) as Data
        func pixel(at x: CGFloat) -> [Int] {
            let column = Int((x - layout.bounds.minX) * scale)
            let row = Int((source.midY - layout.bounds.minY) * scale)
            let index = row * bitmap.bytesPerRow + column * 4
            return pixels[index..<index + 3].map(Int.init)
        }

        XCTAssertEqual(pixel(at: source.maxX + 1), [28, 28, 30])
        XCTAssertEqual(pixel(at: target.minX - 1), [28, 28, 30])
        let controlEnd = layout.topicDisclosure(for: root.id)?.rect.maxX ?? source.maxX + 5
        let connectorEnd = target.minX - 5
        XCTAssertLessThan(controlEnd, connectorEnd)
        XCTAssertEqual(pixel(at: (controlEnd + connectorEnd) / 2), [255, 164, 91])
        XCTAssertEqual(pixel(at: target.minX - 5), [255, 164, 91])

        let svg = SVGExporter.export(sheet: sheet, layout: layout)
        XCTAssertTrue(svg.contains("clip-path=\"url(#branch-gap-"))
        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: scale, selectedTopicIDs: selection))
        try png.write(to: artifactsDirectory.appendingPathComponent("branch-topic-joins.png"))
    }

    func testSummaryBracketEndsAtTheSelectedTopicOutline() throws {
        let scale: CGFloat = 4
        let backgroundRGB = [244, 247, 244] // Theme.forest #F4F7F4
        let accentRGB = [45, 106, 79]       // Theme.forest #2D6A4F

        func pixel(in bitmap: CGImage, layout: LayoutResult, x: CGFloat, y: CGFloat) throws -> [Int] {
            let pixels = try XCTUnwrap(bitmap.dataProvider?.data) as Data
            let column = Int((x - layout.bounds.minX) * scale)
            let row = Int((y - layout.bounds.minY) * scale)
            let index = row * bitmap.bytesPerRow + column * 4
            return pixels[index..<index + 3].map(Int.init)
        }

        // 1. Right-side summary (logicRight)
        let first = Topic("Topic")
        let second = Topic("Topic")
        let root = Topic("Central Topic", children: [first, second])
        let rightSummaryTopic = Topic("Summary")
        let rightSummary = Summary(topicIDs: [first.id, second.id], summaryTopic: rightSummaryTopic)
        let rightSheet = Sheet(theme: .forest, root: root, summaries: [rightSummary])
        let rightLayout = TreeLayout().layout(sheet: rightSheet, measurer: CoreTextMeasurer())
        let rightFrame = try XCTUnwrap(rightLayout.frame(of: rightSummaryTopic.id))
        let rightBracket = try XCTUnwrap(rightLayout.summaryBrackets[rightSummary.id])
        XCTAssertGreaterThan(rightFrame.minX, rightBracket.maxX)

        let rightSelected = try XCTUnwrap(BitmapRenderer.image(
            sheet: rightSheet, layout: rightLayout, scale: scale, selectedTopicIDs: [rightSummaryTopic.id]
        ))
        // Gap between selection ring and node border stays clear canvas background
        XCTAssertEqual(try pixel(in: rightSelected, layout: rightLayout, x: rightFrame.minX - 1, y: rightBracket.midY), backgroundRGB)
        // Selection ring stroke and connector outside the ring are rendered in the accent color
        XCTAssertEqual(try pixel(in: rightSelected, layout: rightLayout, x: rightFrame.minX - 3, y: rightBracket.midY), accentRGB)
        XCTAssertEqual(try pixel(in: rightSelected, layout: rightLayout, x: rightFrame.minX - 5, y: rightBracket.midY), accentRGB)

        let rightUnselected = try XCTUnwrap(BitmapRenderer.image(
            sheet: rightSheet, layout: rightLayout, scale: scale, selectedTopicIDs: []
        ))
        XCTAssertEqual(try pixel(in: rightUnselected, layout: rightLayout, x: rightFrame.minX - 1, y: rightBracket.midY), accentRGB)

        let rightPNG = try XCTUnwrap(BitmapRenderer.pngData(
            sheet: rightSheet, layout: rightLayout, scale: scale, selectedTopicIDs: [rightSummaryTopic.id]
        ))
        try rightPNG.write(to: artifactsDirectory.appendingPathComponent("summary-selected-join-right.png"))

        // 2. Left-side summary (logicBalanced)
        let rightBranch = Topic("Right Topic")
        let leftSub1 = Topic("Left Sub 1")
        let leftSub2 = Topic("Left Sub 2")
        let leftBranch = Topic("Left Topic", children: [leftSub1, leftSub2])
        let balancedRoot = Topic("Central Topic", children: [rightBranch, leftBranch])
        let leftSummaryTopic = Topic("Summary")
        let leftSummary = Summary(topicIDs: [leftSub1.id, leftSub2.id], summaryTopic: leftSummaryTopic)
        let leftSheet = Sheet(structure: .logicBalanced, theme: .forest, root: balancedRoot, summaries: [leftSummary])
        let leftLayout = TreeLayout().layout(sheet: leftSheet, measurer: CoreTextMeasurer())
        let leftFrame = try XCTUnwrap(leftLayout.frame(of: leftSummaryTopic.id))
        let leftBracket = try XCTUnwrap(leftLayout.summaryBrackets[leftSummary.id])
        XCTAssertLessThan(leftFrame.maxX, leftBracket.minX)

        let leftSelected = try XCTUnwrap(BitmapRenderer.image(
            sheet: leftSheet, layout: leftLayout, scale: scale, selectedTopicIDs: [leftSummaryTopic.id]
        ))
        XCTAssertEqual(try pixel(in: leftSelected, layout: leftLayout, x: leftFrame.maxX + 1, y: leftBracket.midY), backgroundRGB)
        XCTAssertEqual(try pixel(in: leftSelected, layout: leftLayout, x: leftFrame.maxX + 3, y: leftBracket.midY), accentRGB)
        XCTAssertEqual(try pixel(in: leftSelected, layout: leftLayout, x: leftFrame.maxX + 5, y: leftBracket.midY), accentRGB)

        let leftUnselected = try XCTUnwrap(BitmapRenderer.image(
            sheet: leftSheet, layout: leftLayout, scale: scale, selectedTopicIDs: []
        ))
        XCTAssertEqual(try pixel(in: leftUnselected, layout: leftLayout, x: leftFrame.maxX + 1, y: leftBracket.midY), accentRGB)

        let leftPNG = try XCTUnwrap(BitmapRenderer.pngData(
            sheet: leftSheet, layout: leftLayout, scale: scale, selectedTopicIDs: [leftSummaryTopic.id]
        ))
        try leftPNG.write(to: artifactsDirectory.appendingPathComponent("summary-selected-join-left.png"))

        // 3. Degenerate close frame: endOutset never draws a connector backwards past the cusp
        let tightBracket = CGRect(x: 100, y: 0, width: 12, height: 80)
        let tightFrame = CGRect(x: 118, y: 20, width: 80, height: 40)
        let tightPath = MindMapRenderer.summaryBracketPath(
            bracketRect: tightBracket,
            summaryFrame: tightFrame,
            endOutset: BranchGeometry.selectionOutset
        )
        XCTAssertLessThanOrEqual(tightPath.boundingBoxOfPath.maxX, tightBracket.maxX - 2 + 6 + 0.01)
    }

    func testDiagonalBranchStrokeStaysOutsideUnfilledTopic() throws {
        for branchStyle in [BranchStyle.straight, .curve] {
            let children = (1...6).map { index in
                Topic(title: RichText("Topic \(index)"), style: TopicStyle(shape: .capsule, hasBorder: true))
            }
            let root = Topic(
                title: RichText("Central Topic"),
                children: children,
                style: TopicStyle(shape: .capsule, hasBorder: true),
                markers: [.number(6), .symbol(.waiting)]
            )
            var theme = Theme.solarizedLight
            theme.branchStyle = branchStyle
            theme.nodeFillHex = nil
            theme.nodeBorderHex = "#52B788"
            theme.lineWidth = branchStyle == .straight ? 6 : 2
            let sheet = Sheet(theme: theme, root: root)
            let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())
            let scale: CGFloat = 4
            let bitmap = try XCTUnwrap(BitmapRenderer.image(sheet: sheet, layout: layout, scale: scale))
            let pixels = try XCTUnwrap(bitmap.dataProvider?.data) as Data

            let rootFrame = try XCTUnwrap(layout.frame(of: root.id))
            let rootRadius = rootFrame.height / 2
            let rootCenter = Int((rootFrame.midY - layout.bounds.minY) * scale)
            for row in (rootCenter - 16)..<(rootCenter + 16) {
                let dy = abs(CGFloat(row - rootCenter) / scale)
                guard dy < rootRadius - 2 else { continue }
                let borderX = rootFrame.maxX - rootRadius + sqrt(max(0, rootRadius * rootRadius - dy * dy))
                let innerEdge = Int(((borderX - 0.75 - layout.bounds.minX) * scale).rounded(.down))
                for column in (innerEdge - 6)..<innerEdge {
                    let index = row * bitmap.bytesPerRow + column * 4
                    XCTAssertGreaterThanOrEqual(pixels[index], 248, "Branch (\(branchStyle)) penetrated inside root at col \(column), row \(row)")
                    XCTAssertGreaterThanOrEqual(pixels[index + 1], 242, "Branch (\(branchStyle)) penetrated inside root at col \(column), row \(row)")
                }
            }

            for child in children {
                let childFrame = try XCTUnwrap(layout.frame(of: child.id))
                let childRadius = childFrame.height / 2
                let childCenter = Int((childFrame.midY - layout.bounds.minY) * scale)
                for row in (childCenter - 12)..<(childCenter + 12) {
                    let dy = abs(CGFloat(row - childCenter) / scale)
                    guard dy < childRadius - 2 else { continue }
                    let borderX = childFrame.minX + childRadius - sqrt(max(0, childRadius * childRadius - dy * dy))
                    let innerEdge = Int(((borderX + 0.75 - layout.bounds.minX) * scale).rounded(.up))
                    for column in innerEdge..<(innerEdge + 6) {
                        let index = row * bitmap.bytesPerRow + column * 4
                        XCTAssertGreaterThanOrEqual(pixels[index], 248, "Branch (\(branchStyle)) penetrated inside child at col \(column), row \(row)")
                        XCTAssertGreaterThanOrEqual(pixels[index + 1], 242, "Branch (\(branchStyle)) penetrated inside child at col \(column), row \(row)")
                    }
                }
            }
        }
    }

    func testSelectedNodeRendersRing() throws {
        let document = SampleDocument.productPlan()
        let sheet = try XCTUnwrap(document.firstSheet)
        let rootID = sheet.root.id
        let layout = TreeLayout().layout(
            root: sheet.root,
            fontSize: CGFloat(sheet.theme.fontSize),
            measurer: CoreTextMeasurer()
        )

        let png = try XCTUnwrap(BitmapRenderer.pngData(
            sheet: sheet,
            layout: layout,
            scale: 2,
            selectedTopicIDs: [rootID]
        ))

        let url = artifactsDirectory.appendingPathComponent("selected-node.png")
        try png.write(to: url)
        print("📸 Snapshot written to \(url.path)")
    }

    func testDarkThemeSelectedNodeWritesArtifact() throws {
        let sheet = Sheet(
            title: "Dark Selection",
            structure: .logicRight,
            theme: .dark,
            root: Topic("Central Topic")
        )
        let rootID = sheet.root.id
        let layout = TreeLayout().layout(
            root: sheet.root,
            fontSize: CGFloat(sheet.theme.fontSize),
            measurer: CoreTextMeasurer()
        )

        let png = try XCTUnwrap(BitmapRenderer.pngData(
            sheet: sheet,
            layout: layout,
            scale: 2,
            selectedTopicIDs: [rootID]
        ))

        let url = artifactsDirectory.appendingPathComponent("selected-node-dark.png")
        try png.write(to: url)
        print("📸 Snapshot written to \(url.path)")
    }

    func testEditingStateRendersEditorArtifact() throws {
        let document = SampleDocument.productPlan()
        let sheet = try XCTUnwrap(document.firstSheet)
        guard let firstChildID = sheet.root.children.first?.id else { return }

        let layout = TreeLayout().layout(
            root: sheet.root,
            fontSize: CGFloat(sheet.theme.fontSize),
            measurer: CoreTextMeasurer()
        )

        let png = try XCTUnwrap(BitmapRenderer.pngData(
            sheet: sheet,
            layout: layout,
            scale: 2,
            selectedTopicIDs: [firstChildID]
        ))

        let url = artifactsDirectory.appendingPathComponent("editor-state.png")
        try png.write(to: url)
        print("📸 Snapshot written to \(url.path)")
    }

    func testAllBuiltInThemesOutputSnapshots() throws {
        let themesDir = artifactsDirectory.appendingPathComponent("themes", isDirectory: true)
        try FileManager.default.createDirectory(at: themesDir, withIntermediateDirectories: true)

        let root = Topic(
            title: RichText("主题与表现力"),
            children: [
                Topic(
                    title: RichText("标记系统"),
                    children: [
                        Topic(title: RichText("高优先级任务"), markers: [Marker.priority(1)]),
                        Topic(title: RichText("进行中项目"), markers: [Marker.progress(4)]),
                        Topic(title: RichText("重点关注"), markers: [Marker.star, Marker.flag]),
                    ]
                ),
                Topic(
                    title: RichText("节点样式定制"),
                    children: [
                        Topic(title: RichText("自定义填充与边框"), style: TopicStyle(fillHex: "#FFF3CD", borderHex: "#FFEEBA", textHex: "#856404")),
                        Topic(title: RichText("大号文字"), style: TopicStyle(fontSize: 18)),
                    ]
                ),
            ]
        )

        for theme in Theme.builtInThemes {
            var themedSheet = Sheet(root: root)
            themedSheet.theme = theme

            // Vary branch style across themes to verify all 3 connector styles
            if theme.name == "Nord" {
                themedSheet.theme.branchStyle = .straight
            } else if theme.name == "Solarized Light" {
                themedSheet.theme.branchStyle = .rightAngle
            }

            let layout = TreeLayout().layout(
                root: themedSheet.root,
                fontSize: CGFloat(themedSheet.theme.fontSize),
                measurer: CoreTextMeasurer()
            )

            let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: themedSheet, layout: layout, scale: 2))
            XCTAssertGreaterThan(png.count, 6_000, "Theme \(theme.name) produced unexpectedly small PNG")

            let safeName = theme.name.lowercased().replacingOccurrences(of: " ", with: "-")
            let fileURL = themesDir.appendingPathComponent("\(safeName).png")
            try png.write(to: fileURL)
            print("📸 Theme snapshot written to \(fileURL.path)")
        }
    }

    func testInheritedTopicOutlineRendersInPNGAndSVG() throws {
        let leaf = Topic(title: RichText("Legacy subtopic"), style: TopicStyle(
            shape: .capsule, fillHex: "#D8F3DC", borderHex: "#F48B96"
        ))
        let branch = Topic("Underline branch", children: [leaf, Topic("New subtopic")])
        let other = Topic("Separate branch", children: [Topic("Other subtopic")])
        var sheet = Sheet(root: Topic("Center", children: [branch, other]))
        sheet.applyTopicOutline(.shape(.underline), to: [leaf.id])
        sheet.applyTopicOutline(.borderColor("#276749"), to: [leaf.id])
        sheet.applyTopicOutline(.shape(.capsule), to: [other.id])
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())

        let scale: CGFloat = 2
        let bitmap = try XCTUnwrap(BitmapRenderer.image(sheet: sheet, layout: layout, scale: scale))
        let frame = try XCTUnwrap(layout.frames[leaf.id])
        let x = Int((frame.midX - layout.bounds.minX) * scale)
        let y = Int((frame.maxY - 1 - layout.bounds.minY) * scale)
        let pixels = try XCTUnwrap(bitmap.dataProvider?.data) as Data
        let start = y * bitmap.bytesPerRow + x * 4
        XCTAssertEqual(Array(pixels[start..<start + 3]), [0x27, 0x67, 0x49])

        let svg = SVGExporter.export(sheet: sheet, layout: layout)
        XCTAssertEqual(svg.components(separatedBy: "stroke=\"#276749\" stroke-width=\"2\"").count - 1, 3)
        XCTAssertFalse(svg.contains("stroke=\"#F48B96\""))

        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: scale))
        try FileManager.default.createDirectory(at: artifactsDirectory, withIntermediateDirectories: true)
        try png.write(to: artifactsDirectory.appendingPathComponent("inherited-topic-outlines.png"))
    }

    func testMacaronColorsAndBorderOptionsRenders() throws {
        let root = Topic(
            title: RichText("马卡龙主题与外框"),
            children: [
                Topic(
                    title: RichText("马卡龙粉 (有外框)"),
                    style: TopicStyle(shape: .roundedRect, fillHex: "#FFD8DE", borderHex: "#F48B96", hasBorder: true)
                ),
                Topic(
                    title: RichText("马卡龙杏 (无外框)"),
                    style: TopicStyle(shape: .roundedRect, fillHex: "#FFE5D9", borderHex: "#F4A261", hasBorder: false)
                ),
                Topic(
                    title: RichText("马卡龙黄 (胶囊带框)"),
                    style: TopicStyle(shape: .capsule, fillHex: "#FFF3B0", borderHex: "#E9C46A", hasBorder: true)
                ),
                Topic(
                    title: RichText("马卡龙绿 (下划线)"),
                    style: TopicStyle(shape: .underline, fillHex: "#D8F3DC", borderHex: "#52B788", hasBorder: true)
                ),
                Topic(
                    title: RichText("马卡龙蓝 (无外框)"),
                    style: TopicStyle(shape: .roundedRect, fillHex: "#D7EDFF", borderHex: "#5390D9", hasBorder: false)
                ),
                Topic(
                    title: RichText("马卡龙紫 (矩形带框)"),
                    style: TopicStyle(shape: .rectangle, fillHex: "#EBDDF9", borderHex: "#9D71E8", hasBorder: true)
                ),
            ]
        )

        var sheet = Sheet(root: root)
        sheet.theme.hasNodeBorder = true
        let layout = TreeLayout().layout(root: sheet.root, fontSize: 15, measurer: CoreTextMeasurer())
        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 2))

        let url = artifactsDirectory.appendingPathComponent("macaron-theme-borders.png")
        try png.write(to: url)
        print("📸 Snapshot written to \(url.path)")
        XCTAssertGreaterThan(png.count, 5_000)

        let underlineTopic = try XCTUnwrap(sheet.root.children.first { $0.style?.shape == .underline })
        let underlineFrame = try XCTUnwrap(layout.frame(of: underlineTopic.id))
        let scale: CGFloat = 2
        let selectedBitmap = try XCTUnwrap(
            BitmapRenderer.image(sheet: sheet, layout: layout, scale: scale, selectedTopicIDs: [underlineTopic.id])
        )
        let pixels = try XCTUnwrap(selectedBitmap.dataProvider?.data) as Data
        let cornerX = Int((underlineFrame.minX - 1 - layout.bounds.minX) * scale)
        let cornerY = Int((underlineFrame.maxY - 1 - layout.bounds.minY) * scale)
        let index = cornerY * selectedBitmap.bytesPerRow + cornerX * 4
        let cornerRGB = pixels[index..<index + 3].map(Int.init)
        XCTAssertEqual(cornerRGB, [255, 255, 255], "Selection ring for an underline topic must stay outside the rectangular corners")
    }

    func testMarkerNumbersRendersSnapshot() throws {
        let root = Topic(
            title: RichText("序号标记 0-20"),
            children: [
                Topic(title: RichText("序号 0 起始点"), markers: [.number(0)]),
                Topic(title: RichText("步骤 1 初始化"), markers: [.number(1)]),
                Topic(title: RichText("步骤 10 批量操作"), markers: [.number(10)]),
                Topic(title: RichText("步骤 20 最终交付"), markers: [.number(20)]),
            ]
        )

        let sheet = Sheet(root: root)
        let layout = TreeLayout().layout(root: sheet.root, fontSize: 15, measurer: CoreTextMeasurer())
        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 2))

        let url = artifactsDirectory.appendingPathComponent("number-markers.png")
        try png.write(to: url)
        print("📸 Snapshot written to \(url.path)")
        XCTAssertGreaterThan(png.count, 5_000)
    }

    func testTopicWithImageRendersSnapshot() throws {
        let testImagePNG = createTestImagePNG(width: 240, height: 160, color: CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1.0))
        let resourceName = "sample-image.png"
        let resources = [resourceName: testImagePNG]

        let root = Topic(
            title: RichText("支持图片主题"),
            children: [
                Topic(
                    title: RichText("带有贴图的主题 (支持缩放预览)"),
                    markers: [.priority(1), .star],
                    image: TopicImage(resourceName: resourceName, width: 160, height: 106.67)
                ),
                Topic(
                    title: RichText("普通纯文本主题"),
                    markers: [.symbol(.idea)]
                )
            ]
        )

        let sheet = Sheet(root: root)
        let layout = TreeLayout().layout(root: sheet.root, fontSize: 15, measurer: CoreTextMeasurer())
        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 2, resources: resources))

        let url = artifactsDirectory.appendingPathComponent("topic-with-image.png")
        try png.write(to: url)
        print("📸 Snapshot written to \(url.path)")
        XCTAssertGreaterThan(png.count, 5_000)
    }

    func testTopicImageRendersRightSideUp() throws {
        let width = 200
        let height = 100
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        // In CG image creation: y=0 is bottom, y=100 is top
        // Bottom half (y=0..<50): Blue
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: 50))
        // Top half (y=50..<100): Red
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 50, width: width, height: 50))

        let image = try XCTUnwrap(ctx.makeImage())
        let data = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)

        let resourceName = "orientation-test.png"
        let topic = Topic(
            title: RichText("Image Node"),
            image: TopicImage(resourceName: resourceName, width: Double(width), height: Double(height))
        )
        let root = Topic(title: RichText("Root"), children: [topic])
        let sheet = Sheet(root: root)
        let layout = TreeLayout().layout(root: sheet.root, fontSize: 15, measurer: CoreTextMeasurer())
        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 1, resources: [resourceName: data as Data]))

        let rep = try XCTUnwrap(NSBitmapImageRep(data: png))
        let imageRect = try XCTUnwrap(layout.imageRect(for: topic, nodePaddingX: 18, nodePaddingY: 10))
        let bounds = layout.bounds

        let sampleX = Int(round(imageRect.midX - bounds.minX))
        let topSampleY = Int(round(imageRect.minY + imageRect.height * 0.25 - bounds.minY))
        let bottomSampleY = Int(round(imageRect.minY + imageRect.height * 0.75 - bounds.minY))

        let topColor = try XCTUnwrap(rep.colorAt(x: sampleX, y: topSampleY))
        let bottomColor = try XCTUnwrap(rep.colorAt(x: sampleX, y: bottomSampleY))

        // Top half must be RED (not inverted)
        XCTAssertGreaterThan(topColor.redComponent, 0.8, "Top of image must be red")
        XCTAssertLessThan(topColor.blueComponent, 0.2, "Top of image must not be blue")

        // Bottom half must be BLUE (not inverted)
        XCTAssertGreaterThan(bottomColor.blueComponent, 0.8, "Bottom of image must be blue")
        XCTAssertLessThan(bottomColor.redComponent, 0.2, "Bottom of image must not be red")
    }

    func testTopicWithNoteRendersBadgeSnapshot() throws {
        let root = Topic(
            title: RichText("备注指示器与 Markdown 列表"),
            children: [
                Topic(
                    title: RichText("带有详细 Markdown 备注的节点"),
                    markers: [.priority(1)],
                    note: "这是记录在当前主题中的详细备注内容：\n- 支持多段落 Markdown\n- 支持导出为列表\n- 鼠标悬停可快速浮窗预览"
                ),
                Topic(
                    title: RichText("普通主题节点"),
                    markers: [.symbol(.check)]
                )
            ]
        )

        let sheet = Sheet(root: root)
        let layout = TreeLayout().layout(root: sheet.root, fontSize: CGFloat(sheet.theme.fontSize), measurer: CoreTextMeasurer())
        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 2))

        let url = artifactsDirectory.appendingPathComponent("topic-with-note.png")
        try png.write(to: url)
        print("📸 Snapshot written to \(url.path)")
        XCTAssertGreaterThan(png.count, 5_000)
    }

    func testTopicTypographyUsesIndependentDefaultsAndStyles() throws {
        let subtopic = Topic("Subtopic")
        let topic = Topic(title: RichText("Bold and italic"), children: [subtopic], style: TopicStyle(bold: true, italic: true))
        let root = Topic("Central topic", children: [topic])
        var theme = Theme.dark
        theme.topicFontSizes = TopicFontSizes(root: 26, topic: 18.5, subtopic: 15)
        let sheet = Sheet(theme: theme, root: root)
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())
        XCTAssertEqual(layout.fontSize(for: root, fallback: theme), 26)
        XCTAssertEqual(layout.fontSize(for: topic, fallback: theme), 18.5)
        XCTAssertEqual(layout.fontSize(for: subtopic, fallback: theme), 15)
        XCTAssertEqual(topic.styledTitle.runs[0].bold, true)
        XCTAssertEqual(topic.styledTitle.runs[0].italic, true)
        XCTAssertEqual(topic.title.runs[0].bold, false)
        let svg = SVGExporter.export(sheet: sheet, layout: layout)
        XCTAssertTrue(svg.contains("font-size=\"18.5\" font-weight=\"bold\" font-style=\"italic\""))
        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 2))
        try png.write(to: artifactsDirectory.appendingPathComponent("topic-typography-controls.png"))
    }

    func testSVGExportAppliesItalicOnlyToEnglishRuns() throws {
        let chineseOnly = Topic(title: RichText("产品路线图"), style: TopicStyle(italic: true))
        let mixed = Topic(title: RichText("产品路线图 Roadmap"), style: TopicStyle(italic: true))
        let englishOnly = Topic(title: RichText("English Italic"), style: TopicStyle(italic: true))
        let root = Topic("Central", children: [chineseOnly, mixed, englishOnly])
        let sheet = Sheet(theme: .light, root: root)
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())

        let svg = SVGExporter.export(sheet: sheet, layout: layout)
        XCTAssertTrue(svg.contains("font-synthesis-style: none;"))
        let lines = svg.components(separatedBy: "\n")

        let chineseLine = try XCTUnwrap(lines.first { $0.contains(">产品路线图</text>") })
        XCTAssertFalse(chineseLine.contains("font-style=\"italic\""))

        let mixedLine = try XCTUnwrap(lines.first { $0.contains("产品路线图<tspan font-style=\"italic\"> Roadmap</tspan></text>") })
        XCTAssertFalse(mixedLine.components(separatedBy: ">").first?.contains("font-style=\"italic\"") ?? true)

        let englishLine = try XCTUnwrap(lines.first { $0.contains(">English Italic</text>") })
        XCTAssertTrue(englishLine.contains("font-style=\"italic\""))
    }

    func testNoteIconStaysOutOfTopicFramesAndTitleWidth() throws {
        let lead = Topic(title: RichText("真实"), style: TopicStyle(fillHex: "#FFD8DE", fontSize: 28),
                         markers: [.number(20)], note: "备注")
        let root = Topic("Plan", children: [
            lead, Topic("Review", children: [Topic("Draft"), Topic("Decision")]), Topic("Timeline")
        ])
        let measurer = CoreTextMeasurer()
        let tree = TreeLayout()
        for structure in Structure.allCases {
            let sheet = Sheet(structure: structure, theme: .dark, root: root)
            let layout = tree.layout(sheet: sheet, measurer: measurer)
            for id in layout.frames.keys {
                let badge = try XCTUnwrap(layout.noteBadgeRect(for: id))
                let frame = try XCTUnwrap(layout.frames[id])
                XCTAssertEqual(badge.size, CGSize(width: 12, height: 12))
                XCTAssertTrue(frame.contains(badge), "\(structure) note badge must be inside the topic frame")
            }
        }

        let sheet = Sheet(theme: .dark, root: root)
        let layout = tree.layout(sheet: sheet, measurer: measurer)
        var noNote = sheet
        noNote.updateTopic(withID: lead.id) { $0.note = nil }
        let noNoteLayout = tree.layout(sheet: noNote, measurer: measurer)
        let noNoteTopic = try XCTUnwrap(noNote.topic(withID: lead.id))
        let title = try XCTUnwrap(layout.titleRect(for: lead, fontSize: 28, config: tree.config, measurer: measurer))
        let titleWithoutNote = try XCTUnwrap(
            noNoteLayout.titleRect(for: noNoteTopic, fontSize: 28, config: tree.config, measurer: measurer)
        )
        XCTAssertEqual(title.width, titleWithoutNote.width, accuracy: 0.001)

        let leadFrame = try XCTUnwrap(layout.frames[lead.id])
        let renderer = MindMapRenderer(theme: sheet.theme)
        let badgeRect = try XCTUnwrap(renderer.noteBadgeRect(for: lead.id, in: renderer.drawingSnapshot(sheet: sheet, layout: layout)))
        let noteRect = try XCTUnwrap(renderer.noteRect(for: lead, layout: layout))
        XCTAssertFalse(badgeRect.intersects(title), "note badge must not overlap topic title text")
        let scale: CGFloat = 2

        func nonFillBounds(in rect: CGRect, image: CGImage) throws -> CGRect {
            let pixels = try XCTUnwrap(image.dataProvider?.data) as Data
            let minX = max(0, Int(floor((rect.minX - layout.bounds.minX) * scale)))
            let maxX = min(image.width - 1, Int(ceil((rect.maxX - layout.bounds.minX) * scale)))
            let minY = max(0, Int(floor((rect.minY - layout.bounds.minY) * scale)))
            let maxY = min(image.height - 1, Int(ceil((rect.maxY - layout.bounds.minY) * scale)))
            let fillIdx = Int(((leadFrame.minY + 4) - layout.bounds.minY) * scale) * image.bytesPerRow
                + Int(((leadFrame.minX + 4) - layout.bounds.minX) * scale) * 4
            let fillR = Int(pixels[fillIdx]), fillG = Int(pixels[fillIdx + 1]), fillB = Int(pixels[fillIdx + 2])
            var bounds = CGRect.null
            for y in minY...maxY {
                for x in minX...maxX {
                    let idx = y * image.bytesPerRow + x * 4
                    if abs(Int(pixels[idx]) - fillR) > 15
                        || abs(Int(pixels[idx + 1]) - fillG) > 15
                        || abs(Int(pixels[idx + 2]) - fillB) > 15 {
                        bounds = bounds.union(CGRect(x: x, y: y, width: 1, height: 1))
                    }
                }
            }
            return bounds
        }

        let unselectedImage = try XCTUnwrap(BitmapRenderer.image(sheet: sheet, layout: layout, scale: scale, selectedTopicIDs: []))
        XCTAssertTrue(try nonFillBounds(in: badgeRect, image: unselectedImage).isNull)

        let selectedImage = try XCTUnwrap(BitmapRenderer.image(sheet: sheet, layout: layout, scale: scale, selectedTopicIDs: [lead.id]))
        let glyphBounds = try nonFillBounds(in: badgeRect, image: selectedImage)
        XCTAssertEqual(glyphBounds.width, 10 * scale, accuracy: 1)

        let editingTitleImage = try XCTUnwrap(
            BitmapRenderer.image(sheet: sheet, layout: layout, scale: scale, selectedTopicIDs: [lead.id], hiddenTextTopicIDs: [lead.id])
        )
        XCTAssertFalse(try nonFillBounds(in: badgeRect, image: editingTitleImage).isNull)
        let notePixels = try XCTUnwrap(editingTitleImage.dataProvider?.data) as Data
        let fillIdx = Int(((leadFrame.minY + 4) - layout.bounds.minY) * scale) * editingTitleImage.bytesPerRow
            + Int(((leadFrame.minX + 4) - layout.bounds.minX) * scale) * 4
        let fillR = Int(notePixels[fillIdx]), fillG = Int(notePixels[fillIdx + 1]), fillB = Int(notePixels[fillIdx + 2])
        var noteRenderedWhileEditingTitle = false
        for y in Int(floor((noteRect.minY - layout.bounds.minY) * scale))...Int(ceil((noteRect.maxY - layout.bounds.minY) * scale)) {
            for x in Int(floor((noteRect.minX - layout.bounds.minX) * scale))...Int(ceil((noteRect.maxX - layout.bounds.minX) * scale)) {
                let idx = y * editingTitleImage.bytesPerRow + x * 4
                if abs(Int(notePixels[idx]) - fillR) > 10
                    || abs(Int(notePixels[idx + 1]) - fillG) > 10
                    || abs(Int(notePixels[idx + 2]) - fillB) > 10 {
                    noteRenderedWhileEditingTitle = true
                    break
                }
            }
        }
        XCTAssertTrue(noteRenderedWhileEditingTitle)

        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: scale, selectedTopicIDs: [lead.id]))
        try png.write(to: artifactsDirectory.appendingPathComponent("note-icon-outside-topic.png"))
    }

    func testTopicDisclosureSnapshot() throws {
        let expanded = Topic("Expanded branch", children: [Topic("Visible child")])
        let folded = Topic(title: RichText("Folded branch"), collapsed: true,
                           children: (1...12).map { Topic("Hidden child \($0)") })
        let leaf = Topic("Leaf topic")
        let sheet = Sheet(root: Topic("Project", children: [expanded, folded, leaf]))
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())
        let image = try XCTUnwrap(BitmapRenderer.image(
            sheet: sheet, layout: layout, scale: 2, selectedTopicIDs: [expanded.id], showsExpandedTopicControls: true
        ))
        let normal = try XCTUnwrap(BitmapRenderer.image(sheet: sheet, layout: layout, scale: 2))
        let normalPixels = try XCTUnwrap(normal.dataProvider?.data) as Data
        let selectedPixels = try XCTUnwrap(image.dataProvider?.data) as Data

        func pixels(at point: CGPoint, in data: Data) -> Data {
            let x = Int((point.x - layout.bounds.minX) * 2)
            let y = Int((point.y - layout.bounds.minY) * 2)
            let index = y * image.bytesPerRow + x * 4
            return data[index..<(index + 4)]
        }

        let toggle = try XCTUnwrap(layout.topicDisclosure(for: expanded.id)).rect
        let toggleOutline = CGPoint(x: toggle.midX, y: toggle.minY + 0.5)
        XCTAssertNotEqual(pixels(at: toggleOutline, in: selectedPixels), pixels(at: toggleOutline, in: normalPixels))
        let badge = try XCTUnwrap(layout.topicDisclosure(for: folded.id)).rect
        XCTAssertNotEqual(pixels(at: CGPoint(x: badge.midX, y: badge.minY + 3), in: normalPixels),
                          pixels(at: CGPoint(x: layout.bounds.minX, y: layout.bounds.minY), in: normalPixels))
        let png = try XCTUnwrap(BitmapRenderer.pngData(
            sheet: sheet, layout: layout, scale: 2, selectedTopicIDs: [expanded.id], showsExpandedTopicControls: true
        ))
        try FileManager.default.createDirectory(at: artifactsDirectory, withIntermediateDirectories: true)
        try png.write(to: artifactsDirectory.appendingPathComponent("topic-branch-disclosure.png"))
    }

    func testSelectedTopicTitleClearsTheAddNoteIcon() throws {
        let root = Topic(title: RichText("Central Topic"), style: TopicStyle(borderHex: "#1F2328", hasBorder: true))
        let sheet = Sheet(root: root)
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())
        let renderer = MindMapRenderer(theme: sheet.theme)
        let badge = try XCTUnwrap(renderer.noteBadgeRect(for: root.id, in: renderer.drawingSnapshot(sheet: sheet, layout: layout)))
        let title = try XCTUnwrap(layout.textRect(for: root))
        let scale: CGFloat = 2
        let plain = try XCTUnwrap(BitmapRenderer.image(sheet: sheet, layout: layout, scale: scale))
        let selected = try XCTUnwrap(BitmapRenderer.image(sheet: sheet, layout: layout, scale: scale, selectedTopicIDs: [root.id]))
        let plainPixels = try XCTUnwrap(plain.dataProvider?.data) as Data
        let selectedPixels = try XCTUnwrap(selected.dataProvider?.data) as Data

        func inkColumns(in rect: CGRect, includes: (Int) -> Bool) -> [Int] {
            let minX = Int(ceil((rect.minX - layout.bounds.minX) * scale))
            let maxX = Int(floor((rect.maxX - layout.bounds.minX) * scale))
            let minY = Int(ceil((rect.minY - layout.bounds.minY) * scale))
            let maxY = Int(floor((rect.maxY - layout.bounds.minY) * scale))
            return (minX..<maxX).filter { x in
                (minY..<maxY).contains { y in includes(y * plain.bytesPerRow + 4 * x) }
            }
        }

        let titleColumns = inkColumns(in: title) { plainPixels[$0] < 180 }
        let iconColumns = inkColumns(in: badge) { Int(plainPixels[$0]) - Int(selectedPixels[$0]) > 20 }
        let titleRight = try XCTUnwrap(titleColumns.last) + 1
        let iconLeft = try XCTUnwrap(iconColumns.first)
        XCTAssertGreaterThanOrEqual(CGFloat(iconLeft - titleRight), 2 * scale)

        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: scale, selectedTopicIDs: [root.id]))
        try FileManager.default.createDirectory(at: artifactsDirectory, withIntermediateDirectories: true)
        try png.write(to: artifactsDirectory.appendingPathComponent("topic-note-badge-clearance.png"))
    }

    func testNoteBadgeIsCenteredOnFirstTitleLine() throws {
        let topic = Topic(title: RichText("FIRST ROW\nSecond row"),
                          style: TopicStyle(borderHex: "#1F2328", fontSize: 36, hasBorder: true),
                          note: "A short note")
        let sheet = Sheet(root: topic)
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())
        let node = try XCTUnwrap(layout.frame(of: topic.id))
        let renderer = MindMapRenderer(theme: sheet.theme)
        let snapshot = renderer.drawingSnapshot(sheet: sheet, layout: layout)
        let badge = try XCTUnwrap(renderer.noteBadgeRect(for: topic.id, in: snapshot))
        let title = try XCTUnwrap(renderer.titleDrawingGeometry(for: topic.id, in: snapshot))
        let baseline = try XCTUnwrap(title.baseline)
        XCTAssertEqual(title.lineCount, 2)

        let scale: CGFloat = 2
        let plain = try XCTUnwrap(BitmapRenderer.image(sheet: sheet, layout: layout, scale: scale))
        let selected = try XCTUnwrap(BitmapRenderer.image(sheet: sheet, layout: layout, scale: scale, selectedTopicIDs: [topic.id]))
        let plainPixels = try XCTUnwrap(plain.dataProvider?.data) as Data
        let selectedPixels = try XCTUnwrap(selected.dataProvider?.data) as Data

        func inkRows(in rect: CGRect, matching: (Int) -> Bool) -> [Int] {
            let minX = Int(ceil((rect.minX - layout.bounds.minX) * scale))
            let maxX = Int(floor((rect.maxX - layout.bounds.minX) * scale))
            let minY = Int(ceil((rect.minY - layout.bounds.minY) * scale))
            let maxY = Int(floor((rect.maxY - layout.bounds.minY) * scale))
            return (minY..<maxY).filter { y in
                (minX..<maxX).contains { x in matching(y * plain.bytesPerRow + 4 * x) }
            }
        }

        let firstLine = CGRect(x: title.rect.minX, y: node.minY + 2, width: title.rect.width, height: baseline - node.minY)
        let titleRows = inkRows(in: firstLine) { plainPixels[$0] < 180 }
        let badgeArea = CGRect(x: badge.minX, y: node.minY + 2, width: badge.width, height: node.height - 4)
        let badgeRows = inkRows(in: badgeArea) { Int(plainPixels[$0]) - Int(selectedPixels[$0]) > 20 }
        let titleCenter = CGFloat(try XCTUnwrap(titleRows.first) + XCTUnwrap(titleRows.last)) / 2
        let badgeCenter = CGFloat(try XCTUnwrap(badgeRows.first) + XCTUnwrap(badgeRows.last)) / 2
        XCTAssertEqual(badgeCenter, titleCenter, accuracy: 1.5)
        XCTAssertEqual((badge.midY - layout.bounds.minY) * scale, badgeCenter + 0.5, accuracy: 1.5)

        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: scale, selectedTopicIDs: [topic.id]))
        try FileManager.default.createDirectory(at: artifactsDirectory, withIntermediateDirectories: true)
        try png.write(to: artifactsDirectory.appendingPathComponent("topic-note-badge-first-line.png"))
    }

    func testTopicDisclosureHoverShowsExpandGlyphOnCollapsedAndConnectorHitTesting() throws {
        let child1 = Topic("Child 1")
        let child2 = Topic("Child 2")
        let folded = Topic(title: RichText("Folded"), collapsed: true, children: [child1, child2])
        let expanded = Topic(title: RichText("Expanded"), children: [Topic("Subtopic")])
        let root = Topic("Root", children: [folded, expanded])
        let sheet = Sheet(root: root)
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())

        // 1. Verify connector geometry is queryable for connector-hover hit-testing
        let connector = try XCTUnwrap(BranchGeometry.connector(to: expanded.id, in: layout, style: sheet.theme.branchStyle))
        XCTAssertFalse(connector.path.isEmpty)
        XCTAssertGreaterThan(connector.path.boundingBox.width, 0)
        let hitMargin: CGFloat = 14.0
        let stroked = connector.path.copy(strokingWithWidth: hitMargin * 2, lineCap: .round, lineJoin: .round, miterLimit: 10)
        let midPoint = CGPoint(x: connector.path.boundingBox.midX, y: connector.path.boundingBox.midY)
        XCTAssertTrue(stroked.boundingBox.contains(midPoint))

        // 2. Verify rendering collapsed topic under hover renders the "+" expand glyph
        let unhoveredImage = try XCTUnwrap(BitmapRenderer.image(sheet: sheet, layout: layout, scale: 2))
        let hoveredImage = try XCTUnwrap(BitmapRenderer.image(
            sheet: sheet, layout: layout, scale: 2, hoveredTopicID: folded.id, showsExpandedTopicControls: true
        ))
        let unhoveredData = try XCTUnwrap(unhoveredImage.dataProvider?.data) as Data
        let hoveredData = try XCTUnwrap(hoveredImage.dataProvider?.data) as Data
        let badge = try XCTUnwrap(layout.topicDisclosure(for: folded.id))
        let badgeRect = badge.rect

        func pixelColor(at point: CGPoint, in data: Data, image: CGImage) -> [UInt8] {
            let x = Int((point.x - layout.bounds.minX) * 2)
            let y = Int((point.y - layout.bounds.minY) * 2)
            let index = y * image.bytesPerRow + x * 4
            return Array(data[index..<(index + 3)])
        }

        let badgeCenter = CGPoint(x: badgeRect.midX, y: badgeRect.midY)
        let unhoveredCenterColor = pixelColor(at: badgeCenter, in: unhoveredData, image: unhoveredImage)
        let hoveredCenterColor = pixelColor(at: badgeCenter, in: hoveredData, image: hoveredImage)
        // In unhovered badge, the background is solid branch color. In hovered badge, it switches to tinted background with "+" symbol
        XCTAssertNotEqual(unhoveredCenterColor, hoveredCenterColor)
    }

    func testRootTopicDisclosureContrastInDarkTheme() throws {
        let child1 = Topic("Sub 1")
        let child2 = Topic("Sub 2")
        let child3 = Topic("Sub 3")
        let root = Topic("Root", children: [child1, child2, child3])
        let sheet = Sheet(theme: .dark, root: root)
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())

        let image = try XCTUnwrap(BitmapRenderer.image(
            sheet: sheet, layout: layout, scale: 2, hoveredTopicID: root.id, showsExpandedTopicControls: true
        ))
        let data = try XCTUnwrap(image.dataProvider?.data) as Data
        let disclosure = try XCTUnwrap(layout.topicDisclosure(for: root.id))

        func pixelColor(at point: CGPoint) -> [UInt8] {
            let x = Int((point.x - layout.bounds.minX) * 2)
            let y = Int((point.y - layout.bounds.minY) * 2)
            let index = y * image.bytesPerRow + x * 4
            return Array(data[index..<(index + 3)])
        }

        // The minus sign glyph inside the expanded collapse control must have high brightness and contrast
        let glyphCenter = CGPoint(x: disclosure.rect.midX, y: disclosure.rect.midY)
        let glyphColor = pixelColor(at: glyphCenter)
        // With dark theme background ~28, the glyph should be light/white (>= 180) rather than invisible ~58
        XCTAssertGreaterThan(glyphColor[0], 180)
        XCTAssertGreaterThan(glyphColor[1], 180)
        XCTAssertGreaterThan(glyphColor[2], 180)

        // The outline of the disclosure button must also be clearly distinguishable from the canvas
        let outlinePoint = CGPoint(x: disclosure.rect.midX, y: disclosure.rect.minY + 0.5)
        let outlineColor = pixelColor(at: outlinePoint)
        XCTAssertGreaterThan(outlineColor[0], 120)
        XCTAssertGreaterThan(outlineColor[1], 120)
        XCTAssertGreaterThan(outlineColor[2], 120)

        // Save dark disclosure artifact
        let png = try XCTUnwrap(BitmapRenderer.pngData(
            sheet: sheet, layout: layout, scale: 2, hoveredTopicID: root.id, showsExpandedTopicControls: true
        ))
        try png.write(to: artifactsDirectory.appendingPathComponent("dark-topic-disclosure.png"))
    }

    func testLongNotesCollapseToTwoLinesWithDisclosure() throws {
        let note = (1...8).map { "Review checkpoint \($0)" }.joined(separator: "\n")
        let collapsed = Topic(title: RichText("Collapsed"), note: note)
        let expanded = Topic(title: RichText("Expanded"), note: note)
        let short = Topic(title: RichText("Short"), note: "Only one line")
        let sheet = Sheet(theme: .dark, root: Topic("Plan", children: [collapsed, expanded, short]))
        let measurer = CoreTextMeasurer()
        let tree = TreeLayout()
        let layout = tree.layout(sheet: sheet, measurer: measurer, expandedNoteIDs: [expanded.id])
        let preview = try XCTUnwrap(layout.notePreviews[collapsed.id])
        XCTAssertEqual(preview.text.split(separator: "\n").count, 2)
        XCTAssertTrue(preview.text.hasSuffix("…"))
        XCTAssertFalse(preview.text.contains("checkpoint 3"))
        XCTAssertEqual(layout.notePreviews[expanded.id]?.text, note)
        XCTAssertFalse(layout.hasNoteDisclosure(for: short.id))

        let renderer = MindMapRenderer(theme: sheet.theme)
        let snapshot = renderer.drawingSnapshot(sheet: sheet, layout: layout)
        let disclosure = try XCTUnwrap(renderer.noteDisclosureGeometry(for: collapsed.id, in: snapshot))
        let toggle = disclosure.button
        let textRect = try XCTUnwrap(renderer.noteRect(for: collapsed, layout: layout))
        XCTAssertFalse(textRect.intersects(toggle))
        XCTAssertTrue(disclosure.hoverArea.contains(textRect))
        XCTAssertTrue(disclosure.hoverArea.contains(toggle))
        let fontSize = layout.fontSize(for: collapsed, fallback: sheet.theme)
        let lineHeight = AttributedText.lineHeight(fontSize: TopicContentLayout(topic: collapsed, fontSize: fontSize).noteFontSize)
        XCTAssertEqual(toggle.midY, textRect.minY + lineHeight / 2, accuracy: 4)

        let idle = try XCTUnwrap(BitmapRenderer.image(sheet: sheet, layout: layout, hoveredTopicID: collapsed.id))
        let hovered = try XCTUnwrap(BitmapRenderer.image(
            sheet: sheet, layout: layout, hoveredTopicID: collapsed.id, hoveredNoteDisclosureID: collapsed.id
        ))
        let row = Int((toggle.midY - layout.bounds.minY) * 2)
        let column = Int((toggle.maxX - 3 - layout.bounds.minX) * 2)
        let idleOffset = row * idle.bytesPerRow + column * 4
        let hoverOffset = row * hovered.bytesPerRow + column * 4
        let idlePixels = try XCTUnwrap(idle.dataProvider?.data) as Data
        let hoverPixels = try XCTUnwrap(hovered.dataProvider?.data) as Data
        XCTAssertNotEqual(idlePixels[idleOffset..<(idleOffset + 3)], hoverPixels[hoverOffset..<(hoverOffset + 3)])

        let compactFrame = try XCTUnwrap(layout.frame(of: collapsed.id))
        let fullFrame = try XCTUnwrap(layout.frame(of: expanded.id))
        XCTAssertEqual(compactFrame.width, fullFrame.width, accuracy: 0.01)
        XCTAssertLessThan(compactFrame.height, fullFrame.height)

        let fullLayout = tree.layout(sheet: sheet, measurer: measurer)
        XCTAssertTrue(fullLayout.notePreviews.isEmpty)
        XCTAssertTrue(SVGExporter.export(sheet: sheet, layout: fullLayout).contains("Review checkpoint 8"))
        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, hoveredNoteDisclosureID: collapsed.id))
        try png.write(to: artifactsDirectory.appendingPathComponent("note-two-line-preview.png"))
    }

    func testLongNoteDisplaysThroughItsLastLine() throws {
        let lines = (1...10).map { "Review checkpoint \($0)" } + ["Final note line."]
        let topic = Topic(title: RichText("Meeting Notes"), note: lines.joined(separator: "\n"))
        let sheet = Sheet(theme: .dark, root: Topic("Project Plan", children: [topic, Topic("Timeline")]))
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())
        let renderer = MindMapRenderer(theme: sheet.theme)
        let note = try XCTUnwrap(renderer.noteRect(for: topic, layout: layout))
        let frame = try XCTUnwrap(layout.frame(of: topic.id))
        XCTAssertGreaterThan(note.height, 128)
        XCTAssertTrue(frame.contains(note))

        let svg = SVGExporter.export(sheet: sheet, layout: layout)
        for line in lines {
            XCTAssertTrue(svg.contains(">\(line)</text>"), "Missing note line \(line)")
        }
        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 2))
        try png.write(to: artifactsDirectory.appendingPathComponent("full-topic-note.png"))
    }

    func testCentralTopicWithMarkerAndNoteSnapshot() throws {
        let root = Topic(
            title: RichText("Central Topic"),
            markers: [.symbol(.smile)],
            note: "Key insights and notes for this topic"
        )
        let sheet = Sheet(root: root)
        let layout = TreeLayout().layout(root: sheet.root, fontSize: CGFloat(sheet.theme.fontSize), measurer: CoreTextMeasurer())
        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 2))

        let url = artifactsDirectory.appendingPathComponent("central-topic-with-note.png")
        try png.write(to: url)
        print("📸 Snapshot written to \(url.path)")
        XCTAssertGreaterThan(png.count, 3_000)
    }

    func testRelationshipAnchorUsesAMutedCanvasColor() throws {
        let source = Topic("Topic")
        let target = Topic(title: RichText("真实"), style: TopicStyle(fillHex: "#FFD8DE"), markers: [.number(20)])
        let relationship = Relationship(from: source.id, to: target.id, label: RichText("包含"), dashStyle: .solid)
        let root = Topic("Plan", children: [target, source])
        let scale: CGFloat = 4

        for theme in [Theme.dark, .light] {
            let sheet = Sheet(theme: theme, root: root, relationships: [relationship])
            let layout = TreeLayout(config: LayoutConfig(canvasPadding: 80)).layout(sheet: sheet, measurer: CoreTextMeasurer())
            let from = try XCTUnwrap(layout.frame(of: source.id))
            let to = try XCTUnwrap(layout.frame(of: target.id))
            let start = MindMapRenderer.relationshipPath(from: from, to: to).start
            let bitmap = try XCTUnwrap(BitmapRenderer.image(sheet: sheet, layout: layout, scale: scale))
            let pixels = try XCTUnwrap(bitmap.dataProvider?.data) as Data
            let x = Int((start.x + 1 - layout.bounds.minX) * scale)
            let y = Int((start.y - layout.bounds.minY) * scale)
            let offset = y * bitmap.bytesPerRow + x * 4
            let expected = theme.isDark ? [58, 58, 60] : [224, 224, 225]
            for channel in 0..<3 {
                XCTAssertLessThanOrEqual(abs(Int(pixels[offset + channel]) - expected[channel]), 2)
            }

            let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: scale))
            let name = theme.isDark ? "relationship-anchor-dark.png" : "relationship-anchor-light.png"
            try png.write(to: artifactsDirectory.appendingPathComponent(name))
        }
    }

    func testRelationshipLabelMatchesTheLineAndCentersItsText() throws {
        let topics = ["Source", "Target", "Draft", "Review"].map { Topic($0) }
        let relationships = [
            Relationship(from: topics[0].id, to: topics[1].id, label: RichText("包含")),
            Relationship(from: topics[2].id, to: topics[3].id, label: RichText("Agyp"), colorHex: "#F06486")
        ]
        let sheet = Sheet(theme: .dark, root: Topic("Plan", children: topics), relationships: relationships)
        let layout = TreeLayout(config: LayoutConfig(canvasPadding: 80)).layout(sheet: sheet, measurer: CoreTextMeasurer())
        let scale: CGFloat = 4
        let image = try XCTUnwrap(BitmapRenderer.image(sheet: sheet, layout: layout, scale: scale))
        let pixels = try XCTUnwrap(image.dataProvider?.data) as Data

        for relationship in relationships {
            let from = try XCTUnwrap(layout.frame(of: relationship.from))
            let to = try XCTUnwrap(layout.frame(of: relationship.to))
            let path = MindMapRenderer.relationshipPath(from: from, to: to)
            let center = CGPoint(
                x: (path.start.x + 3 * path.control1.x + 3 * path.control2.x + path.end.x) / 8,
                y: (path.start.y + 3 * path.control1.y + 3 * path.control2.y + path.end.y) / 8
            )
            let expected = SRGB(try XCTUnwrap(HexColor.cgColor(relationship.colorHex ?? sheet.theme.selectionColorHex)))
            let centerX = Int((center.x - layout.bounds.minX) * scale)
            let centerY = Int((center.y - layout.bounds.minY) * scale)
            let xRadius = Int(24 * scale)
            let yRadius = Int(13 * scale)
            var text = CGRect.null
            var matchedBorder = false
            pixels.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                for y in (centerY - yRadius)..<(centerY + yRadius) {
                    for x in (centerX - xRadius)..<(centerX + xRadius) {
                        let index = y * image.bytesPerRow + x * 4
                        let (r, g, b) = (CGFloat(bytes[index]), CGFloat(bytes[index + 1]), CGFloat(bytes[index + 2]))
                        if min(r, g, b) > 180 {
                            text = text.union(CGRect(x: x, y: y, width: 1, height: 1))
                        }
                        if x > centerX + Int(14 * scale), abs(y - centerY) < Int(2 * scale),
                           abs(r - expected.red * 255) < 8, abs(g - expected.green * 255) < 8, abs(b - expected.blue * 255) < 8 {
                            matchedBorder = true
                        }
                    }
                }
            }
            XCTAssertTrue(matchedBorder, "The badge outline uses the actual relationship color")
            XCTAssertFalse(text.isNull)
            XCTAssertEqual(text.midX / scale + layout.bounds.minX, center.x, accuracy: 0.6)
            XCTAssertEqual(text.midY / scale + layout.bounds.minY, center.y, accuracy: 0.6)
        }

        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: scale))
        try png.write(to: artifactsDirectory.appendingPathComponent("relationship-label-alignment.png"))
    }

    func testRelationshipLabelGeometryAndInlineEditingState() throws {
        let child1 = Topic("Source Topic")
        let child2 = Topic("Target Topic")
        let root = Topic("Root", children: [child1, child2])
        let rel = Relationship(from: child1.id, to: child2.id, label: RichText("Connection"), lineStyle: .curve)
        let sheet = Sheet(theme: .dark, root: root, relationships: [rel])
        let layout = TreeLayout(config: LayoutConfig(canvasPadding: 80)).layout(sheet: sheet, measurer: CoreTextMeasurer())

        let fromFrame = try XCTUnwrap(layout.frame(of: child1.id))
        let toFrame = try XCTUnwrap(layout.frame(of: child2.id))

        // 1. Midpoint computation
        let mid = MindMapRenderer.relationshipMidpoint(from: fromFrame, to: toFrame, lineStyle: .curve)
        XCTAssertGreaterThan(mid.x, fromFrame.maxX)

        // 2. Empty/initial label badge rect is 64x20 centered at midpoint
        let initialBadge = MindMapRenderer.relationshipLabelRect(for: nil, from: fromFrame, to: toFrame, lineStyle: .curve)
        XCTAssertEqual(initialBadge.width, 64)
        XCTAssertEqual(initialBadge.height, 20)
        XCTAssertEqual(initialBadge.midX, mid.x, accuracy: 0.1)
        XCTAssertEqual(initialBadge.midY, mid.y, accuracy: 0.1)

        // 3. Label badge with text sizes according to text width and centers on midpoint
        let labeledBadge = MindMapRenderer.relationshipLabelRect(for: "Connection", from: fromFrame, to: toFrame, lineStyle: .curve)
        XCTAssertGreaterThan(labeledBadge.width, 30)
        XCTAssertEqual(labeledBadge.midX, mid.x, accuracy: 0.1)
        XCTAssertEqual(labeledBadge.midY, mid.y, accuracy: 0.1)

        // 4. Suppress static label when editingRelationshipID is active so inline editor doesn't double-draw
        let scale: CGFloat = 2
        let normalData = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: scale))
        let editingData = try XCTUnwrap(BitmapRenderer.pngData(
            sheet: sheet, layout: layout, scale: scale,
            selectedRelationshipID: rel.id, editingRelationshipID: rel.id
        ))
        XCTAssertNotEqual(normalData, editingData, "Rendering while editing suppresses the static label badge")

        try editingData.write(to: artifactsDirectory.appendingPathComponent("relationship-inline-editor.png"))
    }

    func testRelationshipAttachmentsRoundTripAndKeepLongCurvesInExports() throws {
        let from = Topic("Source")
        let to = Topic("Target")
        let legacy = Relationship(from: from.id, to: to.id, label: RichText("Connection"),
                                  lineStyle: .straight, dashStyle: .solid, controlOffset: CGSize(width: 12, height: -8),
                                  fromSide: .top, toSide: .bottom)
        let legacySheet = Sheet(theme: .dark, root: Topic("Root", children: [from, to]), relationships: [legacy])
        let archive = try DocumentStore.makeArchive(document: MindMapDocument(formatVersion: 6, sheets: [legacySheet]),
                                                    manifest: Manifest(formatVersion: 6))
        var sheet = try XCTUnwrap(DocumentStore.readArchive(from: archive).document.firstSheet)
        let loaded = try XCTUnwrap(sheet.relationships.first)
        let measurer = CoreTextMeasurer()
        let layout = TreeLayout().layout(sheet: sheet, measurer: measurer)
        let geometry = try XCTUnwrap(MindMapRenderer.relationshipGeometry(for: loaded, in: layout))
        let fromFrame = try XCTUnwrap(layout.frame(of: from.id))
        let toFrame = try XCTUnwrap(layout.frame(of: to.id))
        XCTAssertEqual(geometry.start, CGPoint(x: fromFrame.midX, y: fromFrame.minY))
        XCTAssertEqual(geometry.end, CGPoint(x: toFrame.midX, y: toFrame.maxY))
        XCTAssertEqual(geometry.control1.x, fromFrame.midX + 12, accuracy: 0.001)
        XCTAssertEqual(geometry.control2.x, toFrame.midX + 12, accuracy: 0.001)

        var adjusted = loaded
        adjusted.fromControlOffset = CGSize(width: 245, height: -165)
        let pulled = try XCTUnwrap(MindMapRenderer.relationshipGeometry(for: adjusted, in: layout))
        XCTAssertNotEqual(pulled.control1, geometry.control1)
        XCTAssertEqual(pulled.control2, geometry.control2)

        let attachment = RelationshipGeometry.attachment(nearest: CGPoint(x: toFrame.maxX, y: toFrame.minY + toFrame.height * 0.25),
                                                         in: toFrame, preferring: .bottom)
        XCTAssertEqual(attachment.side, .right)
        XCTAssertEqual(attachment.fraction, 0.25, accuracy: 0.001)
        adjusted.fromEdgeFraction = 0.25
        adjusted.toSide = attachment.side
        adjusted.toEdgeFraction = attachment.fraction
        adjusted.toControlOffset = CGSize(width: 165, height: 30)
        sheet.relationships = [adjusted]
        sheet.updateTopic(withID: from.id) { $0.customWidth = 160 }
        let reopened = try DocumentStore.readArchive(from: DocumentStore.makeArchive(document: MindMapDocument(sheets: [sheet])))
        XCTAssertEqual(reopened.manifest.formatVersion, 7)
        XCTAssertEqual(reopened.document.firstSheet?.relationships, [adjusted])

        let exportLayout = TreeLayout().layout(sheet: sheet, measurer: measurer)
        let exportGeometry = try XCTUnwrap(MindMapRenderer.relationshipGeometry(for: adjusted, in: exportLayout))
        let resizedFrame = try XCTUnwrap(exportLayout.frame(of: from.id))
        XCTAssertEqual(exportGeometry.start.x, resizedFrame.minX + resizedFrame.width / 4, accuracy: 0.001)
        XCTAssertTrue(exportGeometry.contains(exportGeometry.midpoint, tolerance: 2))
        XCTAssertTrue(exportLayout.bounds.contains(exportGeometry.path.boundingBoxOfPath))
        let badge = MindMapRenderer.relationshipLabelRect(for: adjusted.label?.plain, geometry: exportGeometry, fontName: nil)
        XCTAssertEqual(badge.midX, exportGeometry.midpoint.x, accuracy: 0.001)
        XCTAssertEqual(badge.midY, exportGeometry.midpoint.y, accuracy: 0.001)
        XCTAssertTrue(exportLayout.bounds.contains(badge.insetBy(dx: -1, dy: -1)))

        let svg = SVGExporter.export(sheet: sheet, layout: exportLayout)
        let relationshipSVG = try XCTUnwrap(svg.components(separatedBy: "<!-- Relationships -->").last)
        XCTAssertTrue(relationshipSVG.contains(" C "))
        XCTAssertTrue(relationshipSVG.contains("stroke-dasharray=\"5,4\""))
        XCTAssertNotNil(PDFExporter.data(sheet: sheet, layout: exportLayout))
        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: exportLayout, scale: 2))
        try FileManager.default.createDirectory(at: artifactsDirectory, withIntermediateDirectories: true)
        try png.write(to: artifactsDirectory.appendingPathComponent("relationship-custom-attachments.png"))
    }

    func testRelationshipAndSummaryRenderToPNG() throws {
        let child1 = Topic("Main Topic 1")
        let child2 = Topic("Main Topic 2")
        let child3 = Topic("Main Topic 3")
        let child4 = Topic("Main Topic 4")
        let root = Topic("Central Topic", children: [child1, child2, child3, child4])

        let rel = Relationship(
            from: child1.id,
            to: child2.id,
            label: RichText("Relationship"),
            lineStyle: .curve,
            dashStyle: .dashed
        )
        let summaryTopic = Topic("Summary")
        let summary = Summary(topicIDs: [child3.id, child4.id], summaryTopic: summaryTopic)

        let sheet = Sheet(
            root: root,
            relationships: [rel],
            summaries: [summary]
        )

        let layout = TreeLayout().layout(
            sheet: sheet,
            measurer: CoreTextMeasurer()
        )

        XCTAssertNotNil(layout.summaryBrackets[summary.id])
        XCTAssertNotNil(layout.frames[summaryTopic.id])
        XCTAssertTrue(layout.summaryTopicIDs.contains(summaryTopic.id))
        XCTAssertNil(BranchGeometry.connector(to: summaryTopic.id, in: layout, style: .curve), "Summary topic root must NOT have a branch connector")
        let summaryBranchSide = MindMapRenderer.branchSide(of: summaryTopic.id, in: layout)
        XCTAssertEqual(summaryBranchSide, .left)

        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 2))
        let url = artifactsDirectory.appendingPathComponent("relationship-and-summary.png")
        try png.write(to: url)
        print("📸 Snapshot written to \(url.path)")
        XCTAssertGreaterThan(png.count, 5_000)

        let svg = SVGExporter.export(sheet: sheet, layout: layout)
        XCTAssertTrue(svg.contains("<!-- Summaries -->"))
        XCTAssertTrue(svg.contains("<!-- Relationships -->"))
        let nodesRange = try XCTUnwrap(svg.range(of: "<!-- Nodes -->"))
        let relsRange = try XCTUnwrap(svg.range(of: "<!-- Relationships -->"))
        XCTAssertTrue(relsRange.lowerBound > nodesRange.lowerBound, "Relationships must render after/on top of nodes")
    }

    func testSummaryTopicChildrenHaveBranchConnectors() throws {
        let child1 = Topic("Topic 1")
        let child2 = Topic("Topic 2")
        let root = Topic("Root", children: [child1, child2])
        let subSummary = Topic("Sub Summary")
        let summaryTopic = Topic("Summary", children: [subSummary])
        let summary = Summary(topicIDs: [child1.id, child2.id], summaryTopic: summaryTopic)
        let sheet = Sheet(root: root, summaries: [summary])
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())

        XCTAssertTrue(layout.summaryTopicIDs.contains(summaryTopic.id))
        XCTAssertFalse(layout.summaryTopicIDs.contains(subSummary.id))
        XCTAssertNil(BranchGeometry.connector(to: summaryTopic.id, in: layout, style: .curve))
        XCTAssertNotNil(BranchGeometry.connector(to: subSummary.id, in: layout, style: .curve), "Subtopics of summary topic should have branch connectors")
    }

    func testRelationshipSidesExcludeBranchConnection() throws {
        let grandchild = Topic("Grandchild 1")
        let child1 = Topic("Child 1", children: [grandchild])
        let root = Topic("Root", children: [child1])
        let sheet = Sheet(root: root)
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())

        // For child1 on the right of root, branch connects at left
        let child1Branch = MindMapRenderer.branchSide(of: child1.id, in: layout)
        XCTAssertEqual(child1Branch, .left)
        let child1Candidates = MindMapRenderer.candidateRelationshipSides(for: child1.id, in: layout)
        XCTAssertFalse(child1Candidates.contains(.left))
        XCTAssertTrue(child1Candidates.contains(.top))
        XCTAssertTrue(child1Candidates.contains(.bottom))
        XCTAssertTrue(child1Candidates.contains(.right))

        // Root has no branch connection, all 4 sides are available
        let rootCandidates = MindMapRenderer.candidateRelationshipSides(for: root.id, in: layout)
        XCTAssertEqual(rootCandidates.count, 4)
    }

    func testTopicTextAlignmentRenderingAndSnapshot() throws {
        let leftTopic = Topic(title: RichText("Left Aligned\nShort line"), style: TopicStyle(shape: .roundedRect, hasBorder: true, textAlignment: .left))
        let centerTopic = Topic(title: RichText("Center Aligned\nShort line"), style: TopicStyle(shape: .roundedRect, hasBorder: true, textAlignment: .center))
        let rightTopic = Topic(title: RichText("Right Aligned\nShort line"), style: TopicStyle(shape: .roundedRect, hasBorder: true, textAlignment: .right))
        let justifyTopic = Topic(title: RichText("Justified Topic Text With Multiple Words Spread Evenly Across Lines"), style: TopicStyle(shape: .roundedRect, hasBorder: true, textAlignment: .justified))

        let root = Topic("Alignment Demo", children: [leftTopic, centerTopic, rightTopic, justifyTopic])
        let sheet = Sheet(theme: .light, root: root)
        let measurer: TextMeasuring = CoreTextMeasurer()
        let layout = TreeLayout().layout(sheet: sheet, measurer: measurer)

        // Verify CoreTextBlock line origins for center and right
        let centerTitleRect = try XCTUnwrap(layout.titleRect(for: centerTopic, fontSize: 16, config: LayoutConfig(), measurer: measurer))
        let centerAttr = AttributedText.make(centerTopic.styledTitle, fontSize: 16, defaultColor: CGColor(gray: 0, alpha: 1), alignment: .center)
        let centerBlock = try XCTUnwrap(CoreTextBlock(centerAttr, in: centerTitleRect))
        var centerLineX: [CGFloat] = []
        centerBlock.forEachLine(verticalOffset: 0) { _, pos in centerLineX.append(pos.x) }
        XCTAssertEqual(centerLineX.count, 2)
        // Shorter second line should have origin x offset into the block
        XCTAssertGreaterThan(centerLineX[1], centerTitleRect.minX)

        let rightTitleRect = try XCTUnwrap(layout.titleRect(for: rightTopic, fontSize: 16, config: LayoutConfig(), measurer: measurer))
        let rightAttr = AttributedText.make(rightTopic.styledTitle, fontSize: 16, defaultColor: CGColor(gray: 0, alpha: 1), alignment: .right)
        let rightBlock = try XCTUnwrap(CoreTextBlock(rightAttr, in: rightTitleRect))
        var rightLineX: [CGFloat] = []
        rightBlock.forEachLine(verticalOffset: 0) { _, pos in rightLineX.append(pos.x) }
        XCTAssertEqual(rightLineX.count, 2)
        XCTAssertGreaterThan(rightLineX[1], rightTitleRect.minX + 10)

        // Snapshot PNG
        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 2))
        let url = artifactsDirectory.appendingPathComponent("topic-text-alignment.png")
        try png.write(to: url)
        print("📸 Snapshot written to \(url.path)")

        // SVG export test
        let svg = SVGExporter.export(sheet: sheet, layout: layout)
        XCTAssertTrue(svg.contains("Center Aligned"))
        XCTAssertTrue(svg.contains("Right Aligned"))
    }

    func testFishboneSummaryClearanceRendersToPNG() throws {
        let sub3 = Topic("Subtopic")
        let sub2 = Topic("Subtopic", children: [sub3])
        let sub1 = Topic("Subtopic", children: [sub2])
        let topic1 = Topic("Topic", children: [sub1]) // Rib 1 (UP)
        let topic2 = Topic("Topic")                   // Rib 2 (DOWN)
        let topic3 = Topic("Topic")                   // Rib 3 (UP)
        let root = Topic("Central Topic", children: [topic1, topic2, topic3])

        let sumChildren = (1...7).map { Topic("Subtopic \($0)") }
        let sumTopic = Topic("Summary", children: sumChildren)
        let summary = Summary(topicIDs: [topic1.id, sub1.id, sub2.id, sub3.id], summaryTopic: sumTopic)

        var sheet = Sheet(root: root, summaries: [summary])
        sheet.structure = .fishbone

        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())
        let topic3Frame = try XCTUnwrap(layout.frames[topic3.id])

        // Verify zero overlap between Rib 3 and any summary node
        for child in sumChildren {
            let childFrame = try XCTUnwrap(layout.frames[child.id])
            XCTAssertGreaterThanOrEqual(topic3Frame.minX, childFrame.maxX, "Rib 3 must be horizontally cleared from summary children")
        }

        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 2))
        let url = artifactsDirectory.appendingPathComponent("fishbone-summary-clearance.png")
        try png.write(to: url)
        print("📸 Snapshot written to \(url.path)")
        XCTAssertGreaterThan(png.count, 5_000)
    }

    func testBalancedTreeLeftSideSummaryRendersToPNG() throws {
        let rightTopic = Topic("Right Topic")
        let leftSub1 = Topic("Left Sub 1")
        let leftSub2 = Topic("Left Sub 2")
        let leftTopic = Topic("Left Topic", children: [leftSub1, leftSub2])
        let root = Topic("Central Topic", children: [rightTopic, leftTopic])
        let summaryTopic = Topic("Summary", children: [Topic("Child 1"), Topic("Child 2")])
        let summary = Summary(topicIDs: [leftSub1.id, leftSub2.id], summaryTopic: summaryTopic)

        var sheet = Sheet(root: root, summaries: [summary])
        sheet.structure = .logicBalanced

        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())
        let png = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 2))
        let url = artifactsDirectory.appendingPathComponent("balanced-summary-left.png")
        try png.write(to: url)
        print("📸 Snapshot written to \(url.path)")
        XCTAssertGreaterThan(png.count, 5_000)
    }

    private func createTestImagePNG(width: Int, height: Int, color: CGColor) -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(color)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.8))
        ctx.fillEllipse(in: CGRect(x: CGFloat(width) * 0.25, y: CGFloat(height) * 0.2, width: CGFloat(width) * 0.5, height: CGFloat(height) * 0.6))

        let image = ctx.makeImage()!
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
        return data as Data
    }
}
