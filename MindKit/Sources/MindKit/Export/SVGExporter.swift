import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Exports a laid-out sheet to a self-contained Scalable Vector Graphics (SVG) document.
///
/// SVG output allows users to embed mind maps directly in websites, documentation,
/// or tools like Figma and Illustrator without third-party converter utilities.
public enum SVGExporter {
    /// Generates SVG XML text for the given sheet.
    public static func export(
        sheet: Sheet,
        layout: LayoutResult,
        transparentBackground: Bool = false,
        resources: [String: Data] = [:]
    ) -> String {
        let bounds = layout.bounds
        let width = max(1, bounds.width)
        let height = max(1, bounds.height)

        var svg = """
        <?xml version="1.0" encoding="UTF-8"?>
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 \(format(width)) \(format(height))" width="\(format(width))" height="\(format(height))">
        <style>
          text { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif; font-synthesis-style: none; }
        </style>

        """

        let offsetX = bounds.minX
        let offsetY = bounds.minY

        // 1. Background
        if !transparentBackground {
            svg += """
            <rect width="100%" height="100%" fill="\(sheet.theme.backgroundHex)" />

            """
        }

        // 2. Connector Branches
        svg += "<!-- Branches -->\n<g fill=\"none\" stroke-linecap=\"butt\" stroke-linejoin=\"round\">\n"
        for rootID in layout.centralTopicIDs {
            guard let spine = BranchGeometry.spine(in: layout, rootID: rootID) else { continue }
            let data = pathData(spine, offsetX: offsetX, offsetY: offsetY)
            svg += "  <path d=\"\(data)\" stroke=\"\(sheet.theme.textHex)\" stroke-width=\"\(sheet.theme.lineWidth)\" />\n"
        }
        for (index, id) in layout.order.enumerated() {
            guard let connector = BranchGeometry.connector(to: id, in: layout, style: sheet.theme.branchStyle) else { continue }
            let color = sheet.theme.branchHex(at: layout.branchIndices[id] ?? 0)
            let data = pathData(connector.path, offsetX: offsetX, offsetY: offsetY)
            let clip = connector.clip.offsetBy(dx: -offsetX, dy: -offsetY)
            let clipID = "branch-gap-\(index)"
            svg += "  <clipPath id=\"\(clipID)\"><rect x=\"\(format(clip.minX))\" y=\"\(format(clip.minY))\" width=\"\(format(clip.width))\" height=\"\(format(clip.height))\" fill=\"white\" /></clipPath>\n"
            svg += "  <path d=\"\(data)\" stroke=\"\(color)\" stroke-width=\"\(sheet.theme.lineWidth)\" clip-path=\"url(#\(clipID))\" />\n"
        }
        svg += "</g>\n\n"

        // 3. Summaries (Brackets)
        if !sheet.summaries.isEmpty {
            svg += "<!-- Summaries -->\n<g fill=\"none\" stroke=\"\(sheet.theme.selectionColorHex)\" stroke-width=\"2\" stroke-linecap=\"round\" stroke-linejoin=\"round\">\n"
            for summary in sheet.summaries {
                guard let bracketRect = layout.summaryBrackets[summary.id],
                      let summaryFrame = layout.frames[summary.summaryTopic.id] else { continue }
                let path = MindMapRenderer.summaryBracketPath(bracketRect: bracketRect, summaryFrame: summaryFrame)
                let data = pathData(path, offsetX: offsetX, offsetY: offsetY)
                svg += "  <path d=\"\(data)\" />\n"
            }
            svg += "</g>\n\n"
        }

        // 4. Nodes, Markers, and Text
        let topics = sheet.outlinedTopics()
        let config = LayoutConfig()
        let measurer = CoreTextMeasurer(fontName: sheet.theme.fontName)

        svg += "<!-- Nodes -->\n<g>\n"
        let summaryTopicIDs = Set(sheet.summaries.map(\.summaryTopic.id))
        var embeddedMarkers: [UUID: String] = [:]
        var embeddedImages: [String: String] = [:]
        for id in layout.order {
            guard let outlined = topics[id], let rawFrame = layout.frames[id] else { continue }
            let topic = outlined.topic
            let frame = CGRect(
                x: rawFrame.minX - offsetX,
                y: rawFrame.minY - offsetY,
                width: rawFrame.width,
                height: rawFrame.height
            )

            let isSummary = summaryTopicIDs.contains(topic.id)
            let colors = TopicColors(topic: topic, theme: sheet.theme, isSummary: isSummary)
            let fillHex = colors.fill.map { SRGB($0).hex } ?? "none"
            let fillOpacity = colors.fill?.alpha ?? 1

            let outline = outlined.outline
            let border = outline.borderColor(in: sheet.theme)
            let radius: CGFloat
            switch outline.shape {
            case .capsule: radius = frame.height / 2
            case .rectangle, .underline: radius = 0
            case .roundedRect: radius = CGFloat(sheet.theme.cornerRadius)
            }
            let stroke = outline.shape == .underline ? "none" : (border ?? "none")
            let strokeWidth = (isSummary && !sheet.theme.hasNodeBorder) ? "1.5" : "1"
            svg += "  <rect x=\"\(format(frame.minX))\" y=\"\(format(frame.minY))\" width=\"\(format(frame.width))\" height=\"\(format(frame.height))\" rx=\"\(format(radius))\" ry=\"\(format(radius))\" fill=\"\(fillHex)\" fill-opacity=\"\(fillOpacity)\" stroke=\"\(stroke)\" stroke-width=\"\(strokeWidth)\" />\n"
            if outline.shape == .underline, let border {
                let y = format(frame.maxY - 1)
                svg += "  <line x1=\"\(format(frame.minX))\" y1=\"\(y)\" x2=\"\(format(frame.maxX))\" y2=\"\(y)\" stroke=\"\(border)\" stroke-width=\"2\" />\n"
            }

            if let imageInfo = topic.image,
               let rawImageRect = layout.imageRect(for: topic, nodePaddingX: config.nodePaddingX, nodePaddingY: config.nodePaddingY) {
                let imageRect = rawImageRect.offsetBy(dx: -offsetX, dy: -offsetY)
                if embeddedImages[imageInfo.resourceName] == nil,
                   let data = resources[imageInfo.resourceName],
                   let dataURI = embeddedImageDataURI(from: data) {
                    embeddedImages[imageInfo.resourceName] = dataURI
                }
                if let dataURI = embeddedImages[imageInfo.resourceName] {
                    let clipID = "topic-image-\(id.uuidString)"
                    svg += "  <clipPath id=\"\(clipID)\"><rect x=\"\(format(imageRect.minX))\" y=\"\(format(imageRect.minY))\" width=\"\(format(imageRect.width))\" height=\"\(format(imageRect.height))\" rx=\"4\" ry=\"4\" /></clipPath>\n"
                    svg += "  <image x=\"\(format(imageRect.minX))\" y=\"\(format(imageRect.minY))\" width=\"\(format(imageRect.width))\" height=\"\(format(imageRect.height))\" preserveAspectRatio=\"none\" clip-path=\"url(#\(clipID))\" href=\"\(dataURI)\" />\n"
                } else {
                    svg += "  <rect x=\"\(format(imageRect.minX))\" y=\"\(format(imageRect.minY))\" width=\"\(format(imageRect.width))\" height=\"\(format(imageRect.height))\" rx=\"4\" ry=\"4\" fill=\"#EBEBEB\" stroke=\"#BFBFBF\" stroke-width=\"1\" />\n"
                }
            }

            let fontSize = layout.fontSize(for: topic, fallback: sheet.theme)
            let content = TopicContentLayout(topic: topic, fontSize: fontSize)
            let rects = content.textRects(for: topic, in: frame, config: config, measurer: measurer)
            let styledTitle = topic.styledTitle
            let attributedTitle = AttributedText.make(
                styledTitle, fontSize: fontSize, defaultColor: colors.text,
                fontName: sheet.theme.fontName, alignment: topic.textAlignment
            )
            let title = CoreTextBlock(attributedTitle, in: rects.title)
            let note: CoreTextBlock?
            let noteColor = colors.noteText
            if let value = content.note, let rect = rects.note {
                let attributedNote = AttributedText.make(
                    RichText(value), fontSize: content.noteFontSize, defaultColor: noteColor,
                    fontName: sheet.theme.fontName, alignment: topic.textAlignment
                )
                note = CoreTextBlock(attributedNote, in: rect)
            } else {
                note = nil
            }
            let verticalOffset = note.flatMap { title?.centeringOffset(endingWith: $0) } ?? 0

            let firstLineCenter = (title?.firstLineCenterY ?? rects.title.midY) + verticalOffset
            for (index, marker) in topic.markers.enumerated() {
                let position = content.markerOrigin(at: index, before: rects.title, centeredAt: firstLineCenter)
                let scale = String(format: "%.4f", content.markerSize / MarkerArtwork.size)
                svg += "  <g transform=\"translate(\(format(position.x)) \(format(position.y))) scale(\(scale))\">\n"
                if case .custom(let id) = marker {
                    if embeddedMarkers[id] == nil, let data = sheet.markerIcons?[id]?.renderedPNG() {
                        embeddedMarkers[id] = data.base64EncodedString()
                    }
                    if let encoded = embeddedMarkers[id] {
                        svg += "  <image width=\"16\" height=\"16\" href=\"data:image/png;base64,\(encoded)\" />\n"
                    }
                } else {
                    svg += renderMarker(marker, colors: colors)
                }
                svg += "  </g>\n"
            }

            if let title {
                let runs = styledTitle.runs.filter { !$0.text.isEmpty }
                svg += renderText(
                    title, fontSize: fontSize, color: colors.text, verticalOffset: verticalOffset,
                    bold: !runs.isEmpty && runs.allSatisfy(\.bold)
                )
            }
            if let note {
                svg += renderText(
                    note, fontSize: content.noteFontSize, color: noteColor, verticalOffset: verticalOffset
                )
            }
        }
        svg += "</g>\n\n"

        // 5. Relationships (Arrows) - highest layer on top of nodes
        if !sheet.relationships.isEmpty {
            svg += "<!-- Relationships -->\n<g fill=\"none\" stroke=\"\(sheet.theme.selectionColorHex)\" stroke-width=\"2\" stroke-linecap=\"round\" stroke-linejoin=\"round\">\n"
            for rel in sheet.relationships {
                guard let geometry = MindMapRenderer.relationshipGeometry(for: rel, in: layout) else { continue }
                let data = pathData(geometry.path, offsetX: offsetX, offsetY: offsetY)
                let color = rel.colorHex ?? sheet.theme.selectionColorHex
                svg += "  <path d=\"\(data)\" stroke=\"\(color)\" stroke-dasharray=\"5,4\" />\n"
            }
            svg += "</g>\n"
        }
        svg += "</svg>\n"

        return svg
    }

    private static func pathData(_ path: CGPath, offsetX: CGFloat, offsetY: CGFloat) -> String {
        func coordinates(_ point: CGPoint) -> String {
            "\(format(point.x - offsetX)) \(format(point.y - offsetY))"
        }

        var commands: [String] = []
        path.applyWithBlock { pointer in
            let element = pointer.pointee
            let points = element.points
            switch element.type {
            case .moveToPoint: commands.append("M \(coordinates(points[0]))")
            case .addLineToPoint: commands.append("L \(coordinates(points[0]))")
            case .addQuadCurveToPoint: commands.append("Q \(coordinates(points[0])) \(coordinates(points[1]))")
            case .addCurveToPoint:
                commands.append("C \(coordinates(points[0])), \(coordinates(points[1])), \(coordinates(points[2]))")
            case .closeSubpath: commands.append("Z")
            @unknown default: break
            }
        }
        return commands.joined(separator: " ")
    }

    private static func renderText(
        _ block: CoreTextBlock,
        fontSize: CGFloat,
        color: CGColor,
        verticalOffset: CGFloat,
        bold: Bool = false
    ) -> String {
        var svg = ""
        let textHex = SRGB(color).hex
        let weight = bold ? " font-weight=\"bold\"" : ""
        block.forEachStyledLine(verticalOffset: verticalOffset) { segments, position in
            let visible = segments.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
            let hasItalic = visible.contains(where: \.italic)
            let allItalic = hasItalic && visible.allSatisfy(\.italic)
            let style = allItalic ? " font-style=\"italic\"" : ""
            let content: String
            if !hasItalic || allItalic {
                content = escapeXML(segments.map(\.text).joined())
            } else {
                content = segments.map { segment in
                    let escaped = escapeXML(segment.text)
                    if segment.italic && !segment.text.trimmingCharacters(in: .whitespaces).isEmpty {
                        return "<tspan font-style=\"italic\">\(escaped)</tspan>"
                    }
                    return escaped
                }.joined()
            }
            svg += "  <text xml:space=\"preserve\" x=\"\(format(position.x))\" y=\"\(format(position.y))\" font-size=\"\(format(fontSize))\"\(weight)\(style) fill=\"\(textHex)\" fill-opacity=\"\(color.alpha)\">\(content)</text>\n"
        }
        return svg
    }

    private static func renderMarker(_ marker: Marker, colors: TopicColors) -> String {
        let (shapes, number) = MarkerArtwork.artwork(for: marker, foreground: colors.text, background: colors.backdrop, themeColor: colors.themeColor)
        var svg = ""
        if case .symbol(let symbol) = marker {
            svg += "  <title>\(escapeXML(symbol.glyph))</title>\n"
        }
        for shape in shapes {
            let path = pathData(shape.path, offsetX: 0, offsetY: 0)
            let color = SRGB(shape.color).hex
            if let width = shape.strokeWidth {
                svg += "  <path d=\"\(path)\" fill=\"none\" stroke=\"\(color)\" stroke-width=\"\(width)\" stroke-opacity=\"\(shape.color.alpha)\" stroke-linecap=\"round\" stroke-linejoin=\"round\" />\n"
            } else {
                svg += "  <path d=\"\(path)\" fill=\"\(color)\" fill-opacity=\"\(shape.color.alpha)\" />\n"
            }
        }
        if let number {
            let color = SRGB(number.color).hex
            let scale = String(format: "%.4f", number.scale)
            svg += "  <text transform=\"translate(\(format(number.baseline.x)) \(format(number.baseline.y))) scale(\(scale))\" font-size=\"\(number.fontSize)\" font-weight=\"bold\" fill=\"\(color)\">\(number.value)</text>\n"
        }
        return svg
    }

    private static func embeddedImageDataURI(from data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String? else {
            return nil
        }
        switch type {
        case "public.png":
            return "data:image/png;base64,\(data.base64EncodedString())"
        case "public.jpeg":
            return "data:image/jpeg;base64,\(data.base64EncodedString())"
        case "com.compuserve.gif":
            return "data:image/gif;base64,\(data.base64EncodedString())"
        case "org.webmproject.webp":
            return "data:image/webp;base64,\(data.base64EncodedString())"
        default:
            guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let encoded = ImportedMarkerIcon.encodePNG(cgImage) else { return nil }
            return "data:image/png;base64,\(encoded.base64EncodedString())"
        }
    }

    private static func format(_ value: CGFloat) -> String {
        format(Double(value))
    }

    private static func format(_ value: Double) -> String {
        guard value.isFinite else { return "0.0" }
        let scaled = (value * 10.0).rounded()
        if scaled == 0 { return value.sign == .minus ? "-0.0" : "0.0" }
        let negative = scaled < 0
        let absScaled = Int64(abs(scaled))
        let whole = absScaled / 10
        let frac = absScaled % 10
        return negative ? "-\(whole).\(frac)" : "\(whole).\(frac)"
    }

    private static func escapeXML(_ string: String) -> String {
        var result = ""
        result.reserveCapacity(string.utf8.count)
        for ch in string {
            switch ch {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&apos;"
            default: result.append(ch)
            }
        }
        return result
    }
}
