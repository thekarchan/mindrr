import AppKit
import UniformTypeIdentifiers

enum MarkerImportInput: Sendable {
    case files([URL])
    case svg(Data)

    static let svgSizeLimit = 256 * 1024

    @MainActor
    static func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { url in
            ["svg", "zip", "png", "jpg", "jpeg", "webp"].contains(url.pathExtension.lowercased())
                || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
    }

    @MainActor
    static func read(from pasteboard: NSPasteboard) -> Self? {
        let urls = fileURLs(from: pasteboard)
        if !urls.isEmpty { return .files(urls) }
        let svg = NSPasteboard.PasteboardType(UTType.svg.identifier)
        if let data = pasteboard.data(forType: svg), data.count <= svgSizeLimit { return .svg(data) }
        if let text = pasteboard.string(forType: .string), text.utf8.count <= svgSizeLimit, text.contains("<svg") {
            return .svg(Data(text.utf8))
        }
        return nil
    }
}

/// Makes the entire marker area a drop target while keeping its native controls interactive.
final class MarkerDropView: NSView {
    private let receive: (MarkerImportInput) -> Bool

    init(content: NSView, receive: @escaping (MarkerImportInput) -> Bool) {
        self.receive = receive
        super.init(frame: .zero)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        registerForDraggedTypes([.fileURL, .string, .init(UTType.svg.identifier)])
        wantsLayer = true
        layer?.cornerRadius = 8
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard MarkerImportInput.read(from: sender.draggingPasteboard) != nil else { return [] }
        layer?.borderWidth = 1
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.borderColor = NSColor.controlAccentColor.cgColor }
        return .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { layer?.borderWidth = 0 }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        MarkerImportInput.read(from: sender.draggingPasteboard) != nil
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        layer?.borderWidth = 0
        guard let input = MarkerImportInput.read(from: sender.draggingPasteboard) else { return false }
        return receive(input)
    }
}
