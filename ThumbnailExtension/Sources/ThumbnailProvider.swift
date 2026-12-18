import CoreGraphics
import Foundation
import ImageIO
import MindKit
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// Renders live miniature mind map thumbnails directly onto Finder document icons.
final class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(
        for request: QLFileThumbnailRequest,
        _ handler: @escaping (QLThumbnailReply?, Error?) -> Void
    ) {
        do {
            let reply = try Self.makeReply(for: request)
            handler(reply, nil)
        } catch {
            handler(nil, error)
        }
    }

    private enum ThumbnailError: Error {
        case unreadable
    }

    private static func makeReply(for request: QLFileThumbnailRequest) throws -> QLThumbnailReply {
        let archive = try Data(contentsOf: request.fileURL)
        let isXMind = request.fileURL.pathExtension.lowercased() == "xmind"

        if !isXMind {
            let package = try DocumentStore.readArchive(from: archive)
            if let sheet = package.document.firstSheet {
                if sheet.topicCount <= 500 {
                    if let vectorReply = renderSheetReply(sheet: sheet, resources: package.resources, request: request, showsAppBadge: true) {
                        return vectorReply
                    }
                }
                if let embedded = package.previewPNG,
                   let imageReply = renderEmbeddedImageReply(pngData: embedded, backgroundHex: sheet.theme.backgroundHex, request: request, showsAppBadge: true) {
                    return imageReply
                }
                if let vectorReply = renderSheetReply(sheet: sheet, resources: package.resources, request: request, showsAppBadge: true) {
                    return vectorReply
                }
            }
            throw ThumbnailError.unreadable
        }

        let thumbnailEntries = try ZipArchive.readEntries(from: archive, matching: { $0 == "Thumbnails/thumbnail.png" })
        if let embedded = thumbnailEntries["Thumbnails/thumbnail.png"],
           let imageReply = renderEmbeddedImageReply(pngData: embedded, backgroundHex: "#FFFFFF", request: request, showsAppBadge: false) {
            return imageReply
        }
        let imported = try XMindFormat.readWithReport(archiveData: archive)
        if let sheet = imported.document.firstSheet,
           let vectorReply = renderSheetReply(sheet: sheet, resources: imported.resources, request: request, showsAppBadge: false) {
            return vectorReply
        }
        throw ThumbnailError.unreadable
    }

    private static func renderSheetReply(
        sheet: Sheet,
        resources: [String: Data],
        request: QLFileThumbnailRequest,
        showsAppBadge: Bool
    ) -> QLThumbnailReply? {
        let layout = TreeLayout().layout(
            sheet: sheet,
            measurer: CoreTextMeasurer(fontName: sheet.theme.fontName)
        )
        let mapBounds = layout.bounds
        guard mapBounds.width > 0, mapBounds.height > 0 else { return nil }

        let contextSize = fittedThumbnailSize(
            contentSize: mapBounds.size,
            maximumSize: request.maximumSize,
            minimumSize: request.minimumSize
        )

        return QLThumbnailReply(contextSize: contextSize) { ctx in
            let pageRect = CGRect(origin: .zero, size: contextSize)
            let bgColor = HexColor.cgColor(sheet.theme.backgroundHex)
                ?? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
            ctx.saveGState()
            ctx.setFillColor(bgColor)
            ctx.fill(pageRect)

            let insetFraction: CGFloat = 0.08
            let usableW = max(1, contextSize.width * (1 - 2 * insetFraction))
            let usableH = max(1, contextSize.height * (1 - 2 * insetFraction))
            let fitScale = min(usableW / mapBounds.width, usableH / mapBounds.height)

            let drawnW = mapBounds.width * fitScale
            let drawnH = mapBounds.height * fitScale
            let offsetX = (contextSize.width - drawnW) / 2
            let offsetY = (contextSize.height - drawnH) / 2

            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.interpolationQuality = .high
            ctx.translateBy(x: offsetX, y: contextSize.height - offsetY)
            ctx.scaleBy(x: fitScale, y: -fitScale)
            ctx.translateBy(x: -mapBounds.minX, y: -mapBounds.minY)

            let renderer = MindMapRenderer(theme: sheet.theme, resources: resources)
            var snapshot = renderer.drawingSnapshot(sheet: sheet, layout: layout)
            snapshot.prepareText(in: mapBounds, using: renderer)
            renderer.draw(snapshot, in: ctx)
            ctx.restoreGState()

            if showsAppBadge {
                drawAppBadge(in: ctx, contextSize: contextSize)
            }
            return true
        }
    }

    private static func renderEmbeddedImageReply(
        pngData: Data,
        backgroundHex: String,
        request: QLFileThumbnailRequest,
        showsAppBadge: Bool
    ) -> QLThumbnailReply? {
        guard let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
              cgImage.width > 0, cgImage.height > 0 else { return nil }

        let imgSize = CGSize(width: cgImage.width, height: cgImage.height)
        let contextSize = fittedThumbnailSize(
            contentSize: imgSize,
            maximumSize: request.maximumSize,
            minimumSize: request.minimumSize
        )

        return QLThumbnailReply(contextSize: contextSize) { ctx in
            let pageRect = CGRect(origin: .zero, size: contextSize)
            let bgColor = HexColor.cgColor(backgroundHex)
                ?? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
            ctx.saveGState()
            ctx.setFillColor(bgColor)
            ctx.fill(pageRect)
            ctx.interpolationQuality = .high

            let usableW = max(1, contextSize.width * 0.88)
            let usableH = max(1, contextSize.height * 0.88)
            let scale = min(usableW / imgSize.width, usableH / imgSize.height)
            let drawW = imgSize.width * scale
            let drawH = imgSize.height * scale
            let drawRect = CGRect(
                x: (contextSize.width - drawW) / 2,
                y: (contextSize.height - drawH) / 2,
                width: drawW,
                height: drawH
            )
            ctx.draw(cgImage, in: drawRect)
            ctx.restoreGState()

            if showsAppBadge {
                drawAppBadge(in: ctx, contextSize: contextSize)
            }
            return true
        }
    }

    private static let appBadgeImage: CGImage? = {
        guard let url = Bundle(for: ThumbnailProvider.self).url(forResource: "AppIcon", withExtension: "icns"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        let count = CGImageSourceGetCount(source)
        var bestIndex: Int?
        var bestWidth = 0
        for index in 0..<count {
            guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Int else { continue }
            if width <= 256 && width > bestWidth {
                bestWidth = width
                bestIndex = index
            } else if bestIndex == nil {
                bestWidth = width
                bestIndex = index
            }
        }
        return bestIndex.flatMap { CGImageSourceCreateImageAtIndex(source, $0, nil) }
    }()

    /// Overlays the Mindrr app icon squircle in the bottom-right corner of `.mindx` thumbnails.
    private static func drawAppBadge(in ctx: CGContext, contextSize: CGSize) {
        guard let badge = appBadgeImage else { return }
        let minSide = min(contextSize.width, contextSize.height)
        // `icon_128x128@2x.png` has an 824/1024 visible squircle with 100/1024 shadow padding per side.
        let visibleSide = min(76, max(12, round(minSide * 0.26)))
        let imageSide = visibleSide * (1024.0 / 824.0)
        let pad = imageSide * (100.0 / 1024.0)
        let margin = max(2, round(minSide * 0.05))
        let badgeRect = CGRect(
            x: contextSize.width - margin - visibleSide - pad,
            y: margin - pad,
            width: imageSide,
            height: imageSide
        )
        ctx.saveGState()
        ctx.interpolationQuality = .high
        ctx.draw(badge, in: badgeRect)
        ctx.restoreGState()
    }

    private static func fittedThumbnailSize(
        contentSize: CGSize,
        maximumSize: CGSize,
        minimumSize: CGSize
    ) -> CGSize {
        let maxW = max(16, maximumSize.width)
        let maxH = max(16, maximumSize.height)
        let rawAspect = contentSize.height > 0 ? (contentSize.width / contentSize.height) : 0.78
        // Clamp between portrait document (0.76) and landscape card (1.28) for clean Finder icon proportions
        let clampedAspect = min(1.28, max(0.76, rawAspect))

        var width: CGFloat
        var height: CGFloat
        if maxW / maxH > clampedAspect {
            height = maxH
            width = floor(height * clampedAspect)
        } else {
            width = maxW
            height = floor(width / clampedAspect)
        }

        width = min(maxW, max(minimumSize.width, max(16, width)))
        height = min(maxH, max(minimumSize.height, max(16, height)))
        return CGSize(width: width, height: height)
    }
}
