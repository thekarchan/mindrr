import CoreGraphics
import Foundation

/// Exports a sheet to a scalable vector PDF document.
///
/// Mind maps are frequently printed or embedded into vector publishing workflows.
/// Vector PDF retains crystal-clear line quality at any zoom level and preserves
/// searchable, selectable text without rasterization artifacts.
public enum PDFExporter {
    /// Generates vector PDF bytes for the given sheet layout.
    public static func data(
        sheet: Sheet,
        layout: LayoutResult,
        transparentBackground: Bool = false,
        resources: [String: Data] = [:]
    ) -> Data? {
        let bounds = layout.bounds
        guard bounds.width > 0, bounds.height > 0 else { return nil }

        let pdfData = NSMutableData()
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData) else { return nil }

        var mediaBox = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return nil }

        ctx.beginPDFPage(nil)

        // Map layout space (y down, origin at bounds.origin) onto PDF space (y up)
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -bounds.minX, y: -bounds.minY)

        var exportSheet = sheet
        if transparentBackground {
            exportSheet.theme.backgroundHex = "#00000000"
        }

        let renderer = MindMapRenderer(theme: exportSheet.theme, resources: resources)
        renderer.draw(sheet: sheet, layout: layout, in: ctx)

        ctx.endPDFPage()
        ctx.closePDF()

        return pdfData as Data
    }
}
