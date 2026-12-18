import CoreGraphics
import Foundation
import ImageIO
import MindKit
import Quartz
import UniformTypeIdentifiers

/// Returns a fitted map image so Finder can size and display the complete preview.
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let archive = try Data(contentsOf: request.fileURL)
        guard let png = try Self.previewPNG(from: archive, isXMind: request.fileURL.pathExtension.lowercased() == "xmind"),
              let size = Self.imageSize(of: png) else {
            throw PreviewError.unavailable
        }

        return QLPreviewReply(dataOfContentType: .png, contentSize: size) { _ in png }
    }

    private enum PreviewError: LocalizedError {
        case unavailable

        var errorDescription: String? { String(localized: "Could not generate preview") }
    }

    private static func previewPNG(from archive: Data, isXMind: Bool) throws -> Data? {
        if !isXMind {
            let package = try DocumentStore.readArchive(from: archive)
            let sheet = package.document.firstSheet
            // Older Mindrr versions saved every structure as a rightward preview.
            if let sheet, sheet.structure != .logicRight, let rendered = renderPreview(of: sheet, resources: package.resources) {
                return rendered
            }
            if let embedded = package.previewPNG, imageSize(of: embedded) != nil {
                return embedded
            }
            return sheet.flatMap { renderPreview(of: $0, resources: package.resources) }
        }

        let thumbnailEntries = try ZipArchive.readEntries(from: archive, matching: { $0 == "Thumbnails/thumbnail.png" })
        if let embedded = thumbnailEntries["Thumbnails/thumbnail.png"], imageSize(of: embedded) != nil {
            return embedded
        }
        let imported = try XMindFormat.readWithReport(archiveData: archive)
        return imported.document.firstSheet.flatMap { renderPreview(of: $0, resources: imported.resources) }
    }

    private static func renderPreview(of sheet: Sheet, resources: [String: Data]) -> Data? {
        let layout = TreeLayout().layout(
            sheet: sheet,
            measurer: CoreTextMeasurer(fontName: sheet.theme.fontName)
        )
        let dimension = max(layout.bounds.width, layout.bounds.height)
        guard dimension > 0 else { return nil }
        return BitmapRenderer.pngData(sheet: sheet, layout: layout, scale: min(2, 1200 / dimension), resources: resources)
    }

    private static func imageSize(of png: Data) -> CGSize? {
        guard let image = CGImageSourceCreateWithData(png as CFData, nil),
              CGImageSourceGetType(image) == UTType.png.identifier as CFString,
              let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat,
              width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }
}
