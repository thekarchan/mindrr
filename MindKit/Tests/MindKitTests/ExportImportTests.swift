import CoreGraphics
import Foundation
import ImageIO
import MindKit
import XCTest

final class ExportImportTests: XCTestCase {
    private var exportsDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("artifacts", isDirectory: true)
            .appendingPathComponent("exports", isDirectory: true)
    }

    private func makeTestSheet() -> Sheet {
        let root = Topic(
            title: RichText("跨格式互通测试"),
            children: [
                Topic(
                    title: RichText("矢量格式"),
                    children: [
                        Topic(title: RichText("PDF 输出"), note: "保持矢量排版与文字可选"),
                        Topic(title: RichText("SVG 渲染"), markers: [Marker.priority(1)]),
                    ]
                ),
                Topic(
                    title: RichText("文本大纲"),
                    children: [
                        Topic(title: RichText("Markdown 转换"), note: "支持多段落文字备注"),
                        Topic(title: RichText("OPML 结构"), markers: [Marker.star]),
                    ]
                ),
            ]
        )
        return Sheet(title: "互通画板", structure: .logicRight, theme: .nord, root: root)
    }

    func testPDFExportGeneratesValidVectorData() throws {
        let sheet = makeTestSheet()
        let layout = TreeLayout().layout(root: sheet.root, fontSize: 15, measurer: CoreTextMeasurer())

        let pdf = try XCTUnwrap(PDFExporter.data(sheet: sheet, layout: layout))
        XCTAssertGreaterThan(pdf.count, 2_000)

        // Verify PDF magic header "%PDF"
        let header = String(data: pdf.prefix(4), encoding: .utf8)
        XCTAssertEqual(header, "%PDF")

        try FileManager.default.createDirectory(at: exportsDirectory, withIntermediateDirectories: true)
        let fileURL = exportsDirectory.appendingPathComponent("map.pdf")
        try pdf.write(to: fileURL)
    }

    func testSVGExportProducesValidXML() throws {
        let sheet = makeTestSheet()
        let layout = TreeLayout().layout(root: sheet.root, fontSize: 15, measurer: CoreTextMeasurer())

        let svg = SVGExporter.export(sheet: sheet, layout: layout)
        XCTAssertTrue(svg.contains("<svg xmlns=\"http://www.w3.org/2000/svg\""))
        XCTAssertTrue(svg.contains("跨格式互通测试"))
        XCTAssertTrue(svg.contains("font-weight=\"bold\""))
        XCTAssertTrue(svg.contains("</svg>"))

        try FileManager.default.createDirectory(at: exportsDirectory, withIntermediateDirectories: true)
        let fileURL = exportsDirectory.appendingPathComponent("map.svg")
        try svg.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    func testPNGExportOptionsAndSubtree() throws {
        let sheet = makeTestSheet()
        let layout = TreeLayout().layout(root: sheet.root, fontSize: 15, measurer: CoreTextMeasurer())

        // 1. Standard PNG
        let png = try XCTUnwrap(PNGExporter.data(sheet: sheet, layout: layout, scale: 2))
        XCTAssertGreaterThan(png.count, 5_000)

        // 2. Transparent background PNG
        let transparentPNG = try XCTUnwrap(PNGExporter.data(sheet: sheet, layout: layout, scale: 2, transparentBackground: true))
        XCTAssertGreaterThan(transparentPNG.count, 5_000)

        // 3. Subtree only export
        let childID = sheet.root.children[0].id
        let subtreePNG = try XCTUnwrap(PNGExporter.data(sheet: sheet, layout: layout, scale: 2, subtopicID: childID))
        XCTAssertGreaterThan(subtreePNG.count, 3_000)

        try FileManager.default.createDirectory(at: exportsDirectory, withIntermediateDirectories: true)
        try png.write(to: exportsDirectory.appendingPathComponent("map.png"))
        try transparentPNG.write(to: exportsDirectory.appendingPathComponent("map-transparent.png"))
    }

    func testMarkdownRoundTrip() throws {
        let sheet = makeTestSheet()

        // 1. Headings format
        let mdHeadings = MarkdownFormat.export(topic: sheet.root, style: .headings)
        XCTAssertTrue(mdHeadings.contains("# 跨格式互通测试"))
        XCTAssertTrue(mdHeadings.contains("## 矢量格式"))
        XCTAssertTrue(mdHeadings.contains("保持矢量排版与文字可选"))

        let importedFromHeadings = try XCTUnwrap(MarkdownFormat.importText(mdHeadings))
        XCTAssertEqual(importedFromHeadings.title.plain, sheet.root.title.plain)
        XCTAssertEqual(importedFromHeadings.children.count, 2)
        XCTAssertEqual(importedFromHeadings.children[0].title.plain, "矢量格式")
        XCTAssertEqual(importedFromHeadings.children[0].children[0].note, "保持矢量排版与文字可选")

        // 2. List format
        let mdList = MarkdownFormat.export(topic: sheet.root, style: .list)
        XCTAssertTrue(mdList.contains("- 跨格式互通测试"))
        XCTAssertTrue(mdList.contains("  - 矢量格式"))

        let importedFromList = try XCTUnwrap(MarkdownFormat.importText(mdList))
        XCTAssertEqual(importedFromList.title.plain, sheet.root.title.plain)
        XCTAssertEqual(importedFromList.subtreeCount, sheet.root.subtreeCount)

        try FileManager.default.createDirectory(at: exportsDirectory, withIntermediateDirectories: true)
        try mdHeadings.write(to: exportsDirectory.appendingPathComponent("map.md"), atomically: true, encoding: .utf8)
    }

    func testOPMLRoundTrip() throws {
        var sheet = makeTestSheet()
        sheet.root.children[1].children[0].note = "第一段备注\n第二段备注"

        let opml = OPMLFormat.export(sheet: sheet)
        XCTAssertTrue(opml.contains("<opml version=\"2.0\">"))
        XCTAssertTrue(opml.contains("text=\"跨格式互通测试\""))
        XCTAssertTrue(opml.contains("_note=\"保持矢量排版与文字可选\""))

        let imported = try XCTUnwrap(OPMLFormat.importText(opml))
        XCTAssertEqual(imported.title.plain, sheet.root.title.plain)
        XCTAssertEqual(imported.subtreeCount, sheet.root.subtreeCount)
        XCTAssertEqual(imported.children[0].children[0].note, "保持矢量排版与文字可选")
        XCTAssertEqual(imported.children[1].children[0].note, "第一段备注\n第二段备注")

        try FileManager.default.createDirectory(at: exportsDirectory, withIntermediateDirectories: true)
        try opml.write(to: exportsDirectory.appendingPathComponent("map.opml"), atomically: true, encoding: .utf8)
    }

    func testPNGPDFAndSVGExportsIncludeEmbeddedTopicImages() throws {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 4))
        let imageData = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(imageData, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let pngBytes = imageData as Data

        let resourceName = "topic-photo.png"
        let resources = [resourceName: pngBytes]
        let root = Topic(
            title: RichText("Image Root"),
            children: [Topic(title: RichText("Child"))],
            image: TopicImage(resourceName: resourceName, width: 80, height: 40)
        )
        let sheet = Sheet(title: "Images", structure: .logicRight, theme: .light, root: root)
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer())

        let pngWithImages = try XCTUnwrap(PNGExporter.data(sheet: sheet, layout: layout, scale: 1, resources: resources))
        let pngWithoutImages = try XCTUnwrap(PNGExporter.data(sheet: sheet, layout: layout, scale: 1))
        XCTAssertNotEqual(pngWithImages, pngWithoutImages)

        let pdfWithImages = try XCTUnwrap(PDFExporter.data(sheet: sheet, layout: layout, resources: resources))
        let pdfWithoutImages = try XCTUnwrap(PDFExporter.data(sheet: sheet, layout: layout))
        XCTAssertNotEqual(pdfWithImages, pdfWithoutImages)

        let svgWithImages = SVGExporter.export(sheet: sheet, layout: layout, resources: resources)
        XCTAssertTrue(svgWithImages.contains("<image "))
        XCTAssertTrue(svgWithImages.contains("data:image/png;base64,\(pngBytes.base64EncodedString())"))

        let svgWithoutImages = SVGExporter.export(sheet: sheet, layout: layout)
        XCTAssertFalse(svgWithoutImages.contains("data:image/png;base64,"))
    }
}
