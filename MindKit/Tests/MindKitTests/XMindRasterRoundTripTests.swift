import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import MindKit

final class XMindRasterRoundTripTests: XCTestCase {
    private func makeImage(type: CFString = "public.png" as CFString) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 4))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func testRasterImagesSurviveImportNativeSaveAndXMindExport() throws {
        let png = try makeImage()
        let json = """
        [{"title":"Images","rootTopic":{"title":"Root","children":{"attached":[
          {"title":"First","image":{"src":"xap:resources/red.png","width":120,"height":60}},
          {"title":"Second","image":{"src":"xap:resources/red.png","width":80}},
          {"title":"Unsupported","image":{"src":"xap:resources/art.svg"}}
        ]}}}]
        """
        let original = try ZipArchive.create(entries: [
            .init(path: "content.json", data: Data(json.utf8)),
            .init(path: "resources/red.png", data: png),
            .init(path: "resources/art.svg", data: Data("<svg/>".utf8))
        ])
        let imported = try XMindFormat.readWithReport(archiveData: original)
        XCTAssertEqual(imported.skippedImages, 1)
        XCTAssertEqual(imported.resources.count, 1)
        let topics = try XCTUnwrap(imported.document.firstSheet?.root.children)
        let first = try XCTUnwrap(topics[0].image)
        let second = try XCTUnwrap(topics[1].image)
        XCTAssertEqual(first.resourceName, second.resourceName)
        XCTAssertEqual(first.width, 120)
        XCTAssertEqual(first.height, 60)
        XCTAssertEqual(second.width, 80)
        XCTAssertEqual(second.height, 40)
        XCTAssertEqual(imported.resources[first.resourceName], png)
        XCTAssertNil(topics[2].image)

        let sheet = try XCTUnwrap(imported.document.firstSheet)
        let layout = TreeLayout().layout(sheet: sheet, measurer: FixedWidthMeasurer())
        let withImage = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 1, resources: imported.resources))
        let withoutImage = try XCTUnwrap(BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: 1))
        XCTAssertNotEqual(withImage, withoutImage)

        let nativeBytes = try DocumentStore.makeArchive(document: imported.document, resources: imported.resources)
        let native = try DocumentStore.readArchive(from: nativeBytes)
        XCTAssertEqual(native.resources[first.resourceName], png)
        let xmind = try XMindFormat.write(document: native.document, resources: native.resources)
        let entries = try ZipArchive.readEntries(from: xmind)
        XCTAssertEqual(entries["resources/image-0.png"], png)
        let reimported = try XMindFormat.readWithReport(archiveData: xmind)
        let restored = try XCTUnwrap(reimported.document.firstSheet?.root.children.first?.image)
        XCTAssertEqual(reimported.resources[restored.resourceName], png)
        XCTAssertEqual(restored.width, first.width)
        XCTAssertEqual(restored.height, first.height)
        XCTAssertEqual(reimported.skippedImages, 0)
        XCTAssertThrowsError(try XMindFormat.write(document: native.document))
    }

    func testUnsupportedAndMissingImagesAreReportedWithoutFetchingExternalData() throws {
        let jpeg = try makeImage(type: "public.jpeg" as CFString)
        let json = """
        [{"rootTopic":{"title":"Root","children":{"attached":[
          {"title":"External","image":{"src":"https://example.com/image.png"}},
          {"title":"Traversal","image":{"src":"xap:resources/../outside.png"}},
          {"title":"Missing","image":{"src":"xap:resources/missing.png"}},
          {"title":"Invalid","image":{"src":"xap:resources/bad.png"}},
          {"title":"JPEG","image":{"src":"xap:resources/photo.jpg","height":40}}
        ]}}}]
        """
        let bytes = try ZipArchive.create(entries: [
            .init(path: "content.json", data: Data(json.utf8)),
            .init(path: "resources/bad.png", data: Data("not an image".utf8)),
            .init(path: "resources/photo.jpg", data: jpeg)
        ])
        let result = try XMindFormat.readWithReport(archiveData: bytes)
        XCTAssertEqual(result.skippedImages, 4)
        XCTAssertEqual(result.resources.count, 1)
        let image = try XCTUnwrap(result.document.firstSheet?.root.children.last?.image)
        XCTAssertEqual(image.width, 80)
        XCTAssertEqual(image.height, 40)
        XCTAssertEqual(result.resources[image.resourceName], jpeg)
    }

    func testLegacyXMindXMLAndAdditionalRasterFormatsImportImages() throws {
        let gif = try makeImage(type: "com.compuserve.gif" as CFString)
        let modernJSON = """
        [{"rootTopic":{"title":"Root","children":{"attached":[
          {"title":"GIF","image":{"src":"xap:resources/anim.gif","width":64,"height":32}}
        ]}}}]
        """
        let modernArchive = try ZipArchive.create(entries: [
            .init(path: "content.json", data: Data(modernJSON.utf8)),
            .init(path: "resources/anim.gif", data: gif)
        ])
        let modernResult = try XMindFormat.readWithReport(archiveData: modernArchive)
        XCTAssertEqual(modernResult.skippedImages, 0)
        let gifTopicImage = try XCTUnwrap(modernResult.document.firstSheet?.root.children.first?.image)
        XCTAssertEqual(gifTopicImage.width, 64)
        XCTAssertEqual(gifTopicImage.height, 32)
        XCTAssertNotNil(modernResult.resources[gifTopicImage.resourceName])

        let png = try makeImage(type: "public.png" as CFString)
        let legacyXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <xmap-content xmlns="urn:xmind:xmap:xmlns:content:2.0" xmlns:xhtml="http://www.w3.org/1999/xhtml" xmlns:svg="http://www.w3.org/2000/svg">
          <sheet><title>Legacy</title><topic><title>Root</title>
            <xhtml:img xhtml:src="xap:attachments/pic.png" svg:width="100" svg:height="50"/>
          </topic></sheet>
        </xmap-content>
        """
        let legacyArchive = try ZipArchive.create(entries: [
            .init(path: "content.xml", data: Data(legacyXML.utf8)),
            .init(path: "attachments/pic.png", data: png)
        ])
        let legacyResult = try XMindFormat.readWithReport(archiveData: legacyArchive)
        XCTAssertEqual(legacyResult.skippedImages, 0)
        let legacyImage = try XCTUnwrap(legacyResult.document.firstSheet?.root.image)
        XCTAssertEqual(legacyImage.width, 100)
        XCTAssertEqual(legacyImage.height, 50)
        XCTAssertEqual(legacyResult.resources[legacyImage.resourceName], png)
    }
}
