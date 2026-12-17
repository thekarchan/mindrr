import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Exports mind map sheets to PNG images with configurable scale, transparency, and subtree isolation.
///
/// Mind maps can span thousands of pixels. This exporter clamps memory usage and
/// supports transparent backgrounds for graphic design composition.
public enum PNGExporter {
    /// Generates PNG data for the given sheet.
    public static func data(
        sheet: Sheet,
        layout: LayoutResult,
        scale: CGFloat = 2,
        transparentBackground: Bool = false,
        subtopicID: UUID? = nil,
        resources: [String: Data] = [:]
    ) -> Data? {
        let exportSheet: Sheet
        let exportLayout: LayoutResult

        if let subtopicID, let subtree = sheet.topic(withID: subtopicID) {
            exportSheet = Sheet(
                title: subtree.title.plain,
                structure: sheet.structure,
                theme: sheet.theme,
                root: subtree
            )
            exportLayout = TreeLayout().layout(
                sheet: exportSheet,
                measurer: CoreTextMeasurer(fontName: sheet.theme.fontName)
            )
        } else {
            exportSheet = sheet
            exportLayout = layout
        }

        let bounds = exportLayout.bounds
        guard bounds.width > 0, bounds.height > 0, scale > 0 else { return nil }

        let pixelWidth = Int((bounds.width * scale).rounded(.up))
        let pixelHeight = Int((bounds.height * scale).rounded(.up))
        // Cap max dimensions to protect against OOM
        guard pixelWidth > 0, pixelHeight > 0, pixelWidth <= 32_768, pixelHeight <= 32_768 else { return nil }

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }

        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.interpolationQuality = .high

        // Map layout coordinates to bitmap
        ctx.translateBy(x: 0, y: CGFloat(pixelHeight))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -bounds.minX, y: -bounds.minY)

        var finalTheme = exportSheet.theme
        if transparentBackground {
            finalTheme.backgroundHex = "#00000000"
        }

        let renderer = MindMapRenderer(theme: finalTheme, resources: resources)
        renderer.draw(sheet: exportSheet, layout: exportLayout, in: ctx)

        guard let image = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
