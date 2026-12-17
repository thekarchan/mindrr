import AppKit
import MindKit

/// Vector pagination and print view for mind maps.
///
/// Draws mind maps directly into `NSPrintOperation` context using Core Graphics vectors,
/// ensuring crisp resolution on physical printers and vector fidelity in exported PDFs.
final class MindrrPrintView: NSView {

    private let sheet: Sheet
    private let layout: LayoutResult
    private let printInfo: NSPrintInfo
    private let resources: [String: Data]

    init(sheet: Sheet, layout: LayoutResult, printInfo: NSPrintInfo, resources: [String: Data] = [:]) {
        self.sheet = sheet
        self.layout = layout
        self.printInfo = printInfo
        self.resources = resources

        let pageBounds = printInfo.imageablePageBounds
        let printableWidth = max(100, pageBounds.width)
        let printableHeight = max(100, pageBounds.height)

        let mapWidth = max(100, layout.bounds.width)
        let mapHeight = max(100, layout.bounds.height)

        let scale = min(printableWidth / mapWidth, printableHeight / mapHeight, 1.0)
        let scaledWidth = mapWidth * scale
        let scaledHeight = mapHeight * scale

        super.init(frame: NSRect(x: 0, y: 0, width: scaledWidth, height: scaledHeight))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        range.pointee = NSRange(location: 1, length: 1)
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect {
        bounds
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }

        context.saveGState()

        // White background for paper printing
        context.setFillColor(NSColor.white.cgColor)
        context.fill(bounds)

        let scale = min(bounds.width / layout.bounds.width, bounds.height / layout.bounds.height)
        let offsetX = (bounds.width - layout.bounds.width * scale) / 2
        let offsetY = (bounds.height - layout.bounds.height * scale) / 2

        // Flip to layout space (y-down)
        context.translateBy(x: offsetX, y: bounds.height - offsetY)
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -layout.bounds.minX, y: -layout.bounds.minY)

        let renderer = MindMapRenderer(theme: sheet.theme, fontName: sheet.theme.fontName, resources: resources)
        renderer.draw(sheet: sheet, layout: layout, in: context)

        context.restoreGState()
    }
}
