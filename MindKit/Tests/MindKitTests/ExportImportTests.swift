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

    func testSelectionPNGExportHas10ptPaddingRoundedCornersAndNoDanglingBranches() throws {
        let sheet = makeTestSheet()
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer(fontName: sheet.theme.fontName))

        // Empty selection returns nil
        XCTAssertNil(PNGExporter.selectionData(sheet: sheet, layout: layout, selectedTopicIDs: []))

        // Select a non-root branch and its two children (excluding the sheet root)
        let branchTopic = sheet.root.children[0]
        let selectedIDs = Set([branchTopic.id]).union(branchTopic.children.map(\.id))

        let bounds = try XCTUnwrap(
            PNGExporter.selectionBounds(sheet: sheet, layout: layout, selectedTopicIDs: selectedIDs, padding: 10)
        )
        let branchFrame = try XCTUnwrap(layout.frames[branchTopic.id])
        let childFrames = branchTopic.children.compactMap { layout.frames[$0.id] }
        let contentUnion = childFrames.reduce(branchFrame) { $0.union($1) }
        XCTAssertEqual(bounds.minX, contentUnion.minX - 10, accuracy: 0.5)
        XCTAssertEqual(bounds.maxX, contentUnion.maxX + 10, accuracy: 0.5)
        XCTAssertEqual(bounds.minY, contentUnion.minY - 10, accuracy: 0.5)
        XCTAssertEqual(bounds.maxY, contentUnion.maxY + 10, accuracy: 0.5)

        let scale: CGFloat = 2
        let png = try XCTUnwrap(
            PNGExporter.selectionData(
                sheet: sheet,
                layout: layout,
                selectedTopicIDs: selectedIDs,
                scale: scale,
                padding: 10,
                cornerRadius: 12
            )
        )

        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        XCTAssertEqual(props?[kCGImagePropertyDPIWidth] as? Double ?? 0, 144, accuracy: 1)
        XCTAssertEqual(props?[kCGImagePropertyDPIHeight] as? Double ?? 0, 144, accuracy: 1)

        XCTAssertEqual(image.width, Int((bounds.width * scale).rounded(.up)))
        XCTAssertEqual(image.height, Int((bounds.height * scale).rounded(.up)))

        // Decode RGBA pixels to verify rounded corners and clean padding
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        func pixel(x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
            let offset = (y * width + x) * 4
            return (pixels[offset], pixels[offset + 1], pixels[offset + 2], pixels[offset + 3])
        }

        // All 4 extreme corners must be transparent due to rounded corners
        XCTAssertEqual(pixel(x: 0, y: 0).a, 0)
        XCTAssertEqual(pixel(x: width - 1, y: 0).a, 0)
        XCTAssertEqual(pixel(x: 0, y: height - 1).a, 0)
        XCTAssertEqual(pixel(x: width - 1, y: height - 1).a, 0)

        // Top-center inside the 10pt margin must be opaque background (Nord #2E3440 -> 46, 52, 64)
        let topMid = pixel(x: width / 2, y: 4)
        XCTAssertEqual(topMid.a, 255)
        XCTAssertEqual(Int(topMid.r), 0x2E, accuracy: 2)
        XCTAssertEqual(Int(topMid.g), 0x34, accuracy: 2)
        XCTAssertEqual(Int(topMid.b), 0x40, accuracy: 2)

        // Left-middle inside the 10pt margin (where root->branch line would enter if not filtered)
        // must also be clean opaque background with no dangling branch line
        let branchMidYPixel = Int(((branchFrame.midY - bounds.minY) * scale).rounded())
        let leftMargin = pixel(x: 4, y: branchMidYPixel)
        XCTAssertEqual(leftMargin.a, 255)
        XCTAssertEqual(Int(leftMargin.r), 0x2E, accuracy: 2)
        XCTAssertEqual(Int(leftMargin.g), 0x34, accuracy: 2)
        XCTAssertEqual(Int(leftMargin.b), 0x40, accuracy: 2)
    }

    func testSubtleWatermarkProducesLowContrastDiffAndPreservesRoundedCorners() throws {
        let sheet = makeTestSheet()
        let layout = TreeLayout().layout(sheet: sheet, measurer: CoreTextMeasurer(fontName: sheet.theme.fontName))
        let branchTopic = sheet.root.children[0]
        let selectedIDs = Set([branchTopic.id]).union(branchTopic.children.map(\.id))

        let plainPNG = try XCTUnwrap(
            PNGExporter.selectionData(sheet: sheet, layout: layout, selectedTopicIDs: selectedIDs, scale: 2)
        )
        let whitespacePNG = try XCTUnwrap(
            PNGExporter.selectionData(sheet: sheet, layout: layout, selectedTopicIDs: selectedIDs, scale: 2, watermarkText: "   ")
        )
        let watermarkedPNG = try XCTUnwrap(
            PNGExporter.selectionData(sheet: sheet, layout: layout, selectedTopicIDs: selectedIDs, scale: 2, watermarkText: "内部资料")
        )

        func decodeRGBA(_ data: Data) throws -> (width: Int, height: Int, pixels: [UInt8]) {
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
            let ctx = try XCTUnwrap(CGContext(
                data: &pixels,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return (image.width, image.height, pixels)
        }

        let plain = try decodeRGBA(plainPNG)
        let whitespace = try decodeRGBA(whitespacePNG)
        let marked = try decodeRGBA(watermarkedPNG)

        XCTAssertEqual(plain.pixels, whitespace.pixels)
        XCTAssertEqual(plain.width, marked.width)
        XCTAssertEqual(plain.height, marked.height)

        // Rounded corners must stay transparent even with watermark enabled
        XCTAssertEqual(marked.pixels[3], 0)

        // Watermark should subtly shift pixels without high-contrast visual intrusion
        var changedPixels = 0
        var maxChannelDelta = 0
        for i in stride(from: 0, to: plain.pixels.count, by: 4) {
            let dr = abs(Int(plain.pixels[i]) - Int(marked.pixels[i]))
            let dg = abs(Int(plain.pixels[i + 1]) - Int(marked.pixels[i + 1]))
            let db = abs(Int(plain.pixels[i + 2]) - Int(marked.pixels[i + 2]))
            let delta = max(dr, max(dg, db))
            if delta > 0 {
                changedPixels += 1
                maxChannelDelta = max(maxChannelDelta, delta)
            }
        }
        XCTAssertGreaterThan(changedPixels, 100)
        XCTAssertLessThanOrEqual(maxChannelDelta, 16)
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
