import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Offscreen rendering used by tests, CI and the `Export PNG` command.
///
/// Producing a PNG from a headless process is how an AI coding agent (or a CI job) can
/// verify drawing changes without launching the GUI.
public enum BitmapRenderer {
    /// Snapshots can opt into expanded branch controls to match the interactive canvas.
    public static func image(
        sheet: Sheet,
        layout: LayoutResult,
        scale: CGFloat = 2,
        selectedTopicIDs: Set<UUID> = [],
        hiddenTextTopicIDs: Set<UUID> = [],
        selectedRelationshipID: UUID? = nil,
        editingRelationshipID: UUID? = nil,
        hoveredTopicID: UUID? = nil,
        hoveredNoteDisclosureID: UUID? = nil,
        showsExpandedTopicControls: Bool = false,
        resources: [String: Data] = [:]
    ) -> CGImage? {
        let bounds = layout.bounds
        guard bounds.width > 0, bounds.height > 0, scale > 0 else { return nil }

        let pixelWidth = Int((bounds.width * scale).rounded(.up))
        let pixelHeight = Int((bounds.height * scale).rounded(.up))
        guard pixelWidth > 0, pixelHeight > 0, pixelWidth < 40_000, pixelHeight < 40_000 else { return nil }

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

        // Map layout coordinates (y down, origin at bounds.origin) onto the bitmap
        // (y up, origin bottom-left).
        ctx.translateBy(x: 0, y: CGFloat(pixelHeight))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -bounds.minX, y: -bounds.minY)

        let renderer = MindMapRenderer(theme: sheet.theme, resources: resources)
        renderer.draw(
            sheet: sheet,
            layout: layout,
            selectedTopicIDs: selectedTopicIDs,
            hiddenTextTopicIDs: hiddenTextTopicIDs,
            selectedRelationshipID: selectedRelationshipID,
            editingRelationshipID: editingRelationshipID,
            hoveredTopicID: hoveredTopicID,
            hoveredNoteDisclosureID: hoveredNoteDisclosureID,
            showsExpandedTopicControls: showsExpandedTopicControls,
            in: ctx
        )

        return ctx.makeImage()
    }

    /// Exports the map, with optional interactive controls for on-screen snapshots.
    public static func pngData(
        sheet: Sheet,
        layout: LayoutResult,
        scale: CGFloat = 2,
        selectedTopicIDs: Set<UUID> = [],
        hiddenTextTopicIDs: Set<UUID> = [],
        selectedRelationshipID: UUID? = nil,
        editingRelationshipID: UUID? = nil,
        hoveredTopicID: UUID? = nil,
        hoveredNoteDisclosureID: UUID? = nil,
        showsExpandedTopicControls: Bool = false,
        resources: [String: Data] = [:]
    ) -> Data? {
        guard let image = image(
            sheet: sheet,
            layout: layout,
            scale: scale,
            selectedTopicIDs: selectedTopicIDs,
            hiddenTextTopicIDs: hiddenTextTopicIDs,
            selectedRelationshipID: selectedRelationshipID,
            editingRelationshipID: editingRelationshipID,
            hoveredTopicID: hoveredTopicID,
            hoveredNoteDisclosureID: hoveredNoteDisclosureID,
            showsExpandedTopicControls: showsExpandedTopicControls,
            resources: resources
        ) else { return nil }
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
