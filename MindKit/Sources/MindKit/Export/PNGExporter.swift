import CoreGraphics
import CoreText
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
        watermarkText: String? = nil,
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
        // Cap max dimensions and total pixels (100M px ≈ 400 MB RGBA) to protect against OOM
        guard pixelWidth > 0, pixelHeight > 0,
              pixelWidth <= 32_768, pixelHeight <= 32_768,
              pixelWidth * pixelHeight <= 100_000_000 else { return nil }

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

        if let watermarkText {
            drawSubtleWatermark(text: watermarkText, in: bounds, theme: exportSheet.theme, context: ctx)
        }

        guard let image = ctx.makeImage() else { return nil }
        return ImportedMarkerIcon.encodePNG(image)
    }

    /// Computes the tight layout-space bounding box of the selected topics (including any visible
    /// folded badges, connecting branches, summaries, and relationships between selected topics),
    /// expanded outward by `padding` points on every side.
    public static func selectionBounds(
        sheet: Sheet,
        layout: LayoutResult,
        selectedTopicIDs: Set<UUID>,
        padding: CGFloat = 10
    ) -> CGRect? {
        let includedIDs = selectedTopicIDs.filter { layout.frames[$0] != nil }
        guard !includedIDs.isEmpty else { return nil }

        var contentRect = CGRect.null
        for id in includedIDs {
            if let frame = layout.frames[id] {
                contentRect = contentRect.union(frame)
            }
            if let disclosure = layout.topicDisclosure(for: id), disclosure.hiddenChildCount > 0 {
                contentRect = contentRect.union(disclosure.rect)
            }
        }

        let halfLineWidth = max(1, CGFloat(sheet.theme.lineWidth) / 2)
        for id in includedIDs {
            guard let parentID = layout.parents[id], includedIDs.contains(parentID),
                  let connector = BranchGeometry.connector(to: id, in: layout, style: sheet.theme.branchStyle) else {
                continue
            }
            let pathBox = connector.path.boundingBoxOfPath
            if !pathBox.isNull, !pathBox.isEmpty {
                contentRect = contentRect.union(pathBox.insetBy(dx: -halfLineWidth, dy: -halfLineWidth))
            }
        }

        for summary in sheet.summaries {
            guard includedIDs.contains(summary.summaryTopic.id),
                  summary.topicIDs.contains(where: { includedIDs.contains($0) }),
                  let bracketRect = layout.summaryBrackets[summary.id] else { continue }
            contentRect = contentRect.union(bracketRect)
        }

        for relationship in sheet.relationships {
            guard includedIDs.contains(relationship.from),
                  includedIDs.contains(relationship.to),
                  let geometry = MindMapRenderer.relationshipGeometry(for: relationship, in: layout) else {
                continue
            }
            let relBox = geometry.path.boundingBoxOfPath
            if !relBox.isNull {
                contentRect = contentRect.union(relBox.insetBy(dx: -6, dy: -6))
            }
        }

        guard !contentRect.isNull, contentRect.width > 0, contentRect.height > 0 else { return nil }
        let safePadding = max(0, padding)
        return contentRect.insetBy(dx: -safePadding, dy: -safePadding)
    }

    /// Generates PNG data for only the selected topics in their existing layout, expanded by
    /// `padding` points from the content and clipped to rounded corners (`cornerRadius` points).
    public static func selectionData(
        sheet: Sheet,
        layout: LayoutResult,
        selectedTopicIDs: Set<UUID>,
        scale: CGFloat = 2,
        padding: CGFloat = 10,
        cornerRadius: CGFloat = 12,
        transparentBackground: Bool = false,
        watermarkText: String? = nil,
        resources: [String: Data] = [:]
    ) -> Data? {
        let includedIDs = selectedTopicIDs.filter { layout.frames[$0] != nil }
        guard !includedIDs.isEmpty, scale > 0,
              let exportRect = selectionBounds(
                sheet: sheet,
                layout: layout,
                selectedTopicIDs: includedIDs,
                padding: padding
              ) else { return nil }

        let pixelWidth = Int((exportRect.width * scale).rounded(.up))
        let pixelHeight = Int((exportRect.height * scale).rounded(.up))
        guard pixelWidth > 0, pixelHeight > 0,
              pixelWidth <= 32_768, pixelHeight <= 32_768,
              pixelWidth * pixelHeight <= 100_000_000 else { return nil }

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

        // Center any sub-pixel rounding remainder so all four rounded corners stay symmetric.
        let renderWidth = CGFloat(pixelWidth) / scale
        let renderHeight = CGFloat(pixelHeight) / scale
        let renderRect = CGRect(
            x: exportRect.minX - (renderWidth - exportRect.width) / 2,
            y: exportRect.minY - (renderHeight - exportRect.height) / 2,
            width: renderWidth,
            height: renderHeight
        )

        ctx.translateBy(x: 0, y: CGFloat(pixelHeight))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -renderRect.minX, y: -renderRect.minY)

        let effectiveRadius = max(0, min(cornerRadius, min(renderRect.width, renderRect.height) / 2))
        if effectiveRadius > 0 {
            let roundedPath = CGPath(
                roundedRect: renderRect,
                cornerWidth: effectiveRadius,
                cornerHeight: effectiveRadius,
                transform: nil
            )
            ctx.addPath(roundedPath)
            ctx.clip()
        }

        var finalTheme = sheet.theme
        if transparentBackground {
            finalTheme.backgroundHex = "#00000000"
        }

        let renderer = MindMapRenderer(theme: finalTheme, resources: resources)
        renderer.draw(
            sheet: sheet,
            layout: layout,
            includedTopicIDs: includedIDs,
            in: ctx
        )

        if let watermarkText {
            drawSubtleWatermark(text: watermarkText, in: renderRect, theme: sheet.theme, context: ctx)
        }

        guard let image = ctx.makeImage() else { return nil }
        return encodePNG(image, scale: scale)
    }

    /// Draws a low-visibility tiled diagonal watermark across `rect` in layout coordinates.
    private static func drawSubtleWatermark(
        text rawText: String,
        in rect: CGRect,
        theme: Theme,
        context ctx: CGContext
    ) {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, rect.width > 0, rect.height > 0 else { return }

        let baseColor = HexColor.cgColor(theme.textHex) ?? CGColor(gray: 0.15, alpha: 1)
        let watermarkColor = baseColor.copy(alpha: 0.035) ?? CGColor(gray: 0.15, alpha: 0.035)
        let attributed = AttributedText.make(
            RichText(text),
            fontSize: 13,
            defaultColor: watermarkColor,
            fontName: theme.fontName
        )
        let line = CTLineCreateWithAttributedString(attributed)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let lineHeight = max(14, ascent + descent)
        guard lineWidth > 0 else { return }

        let stepX = max(120, lineWidth + 48)
        let stepY = max(64, lineHeight + 48)
        let halfDiag = hypot(rect.width, rect.height) / 2 + max(stepX, stepY)

        ctx.saveGState()
        ctx.translateBy(x: rect.midX, y: rect.midY)
        ctx.rotate(by: -25 * .pi / 180)

        var row = 0
        var y = -halfDiag
        while y <= halfDiag {
            let xOffset = (row % 2 == 0) ? 0 : (stepX / 2)
            var x = -halfDiag - stepX + xOffset
            while x <= halfDiag {
                ctx.saveGState()
                ctx.translateBy(x: x, y: y)
                ctx.scaleBy(x: 1, y: -1)
                ctx.textMatrix = .identity
                ctx.textPosition = .zero
                CTLineDraw(line, ctx)
                ctx.restoreGState()
                x += stepX
            }
            y += stepY
            row += 1
        }
        ctx.restoreGState()
    }

    private static func encodePNG(_ image: CGImage, scale: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let dpi = 72.0 * Double(scale)
        let properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
        ]
        CGImageDestinationAddImage(writer, image, properties as CFDictionary)
        return CGImageDestinationFinalize(writer) ? data as Data : nil
    }
}
