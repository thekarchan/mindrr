import AppKit
import MindKit

/// Converts local static SVGs into bounded transparent artwork for the native canvas.
enum MarkerIconImporter {
    struct Batch: Sendable {
        var packName: String?
        var icons: [ImportedMarkerIcon] = []
        var skipped = 0
        var limit = 8192
    }

    static func load(_ input: MarkerImportInput) throws -> [Batch] {
        switch input {
        case .svg(let data):
            var batch = Batch()
            append(data, named: String(localized: "SVG Icon"), to: &batch)
            return [batch]
        case .files(let urls):
            var standalone = Batch()
            var packs: [Batch] = []
            var remaining = standalone.limit
            for url in urls {
                let batch = try loadFile(url, limit: remaining)
                remaining -= batch.icons.count
                if batch.packName == nil {
                    standalone.icons.append(contentsOf: batch.icons)
                    standalone.skipped += batch.skipped
                } else {
                    packs.append(batch)
                }
            }
            return [standalone] + packs
        }
    }

    private static func loadFile(_ url: URL, limit: Int) throws -> Batch {
        var batch = Batch(limit: limit)
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
            batch.packName = url.lastPathComponent
            guard let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                                                             options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return batch }
            let supportedExts = ["svg", "png", "jpg", "jpeg", "webp"]
            for case let file as URL in files where supportedExts.contains(file.pathExtension.lowercased()) {
                let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                if file.pathExtension.lowercased() == "svg" {
                    readIcon(file, into: &batch)
                } else {
                    readRasterIcon(file, into: &batch)
                }
            }
        } else if url.pathExtension.lowercased() == "zip" {
            batch.packName = url.deletingPathExtension().lastPathComponent
            let data = try read(url, limit: 64 * 1024 * 1024)
            let entries = try ZipArchive.readEntries(from: data, maximumEntryBytes: 1024 * 1024,
                                                     maximumTotalBytes: 64 * 1024 * 1024) {
                let lower = $0.lowercased()
                return (lower.hasSuffix(".svg") || lower.hasSuffix(".png") || lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") || lower.hasSuffix(".webp"))
                    && !$0.split(separator: "/").contains { $0.hasPrefix(".") || $0 == "__MACOSX" }
            }
            for (path, fileData) in entries.sorted(by: { $0.key < $1.key }) {
                let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
                let ext = (path as NSString).pathExtension.lowercased()
                if ext == "svg" {
                    append(fileData, named: name, to: &batch)
                } else {
                    appendRaster(fileData, named: name, to: &batch)
                }
            }
        } else if ["png", "jpg", "jpeg", "webp"].contains(url.pathExtension.lowercased()) {
            readRasterIcon(url, into: &batch)
        } else if url.pathExtension.lowercased() == "svg" {
            readIcon(url, into: &batch)
        }
        return batch
    }

    private static func readRasterIcon(_ url: URL, into batch: inout Batch) {
        guard let data = try? read(url, limit: 16 * 1024 * 1024) else { batch.skipped += 1; return }
        appendRaster(data, named: url.deletingPathExtension().lastPathComponent, to: &batch)
    }

    private static func appendRaster(_ data: Data, named name: String, to batch: inout Batch) {
        guard batch.icons.count < batch.limit,
              let image = NSImage(data: data),
              let png = rasterize(image) else {
            batch.skipped += 1
            return
        }
        batch.icons.append(ImportedMarkerIcon(name: name, pngData: png))
    }

    private static func readIcon(_ url: URL, into batch: inout Batch) {
        guard let data = try? read(url, limit: 256 * 1024) else { batch.skipped += 1; return }
        append(data, named: url.deletingPathExtension().lastPathComponent, to: &batch)
    }

    private static func read(_ url: URL, limit: Int) throws -> Data {
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        guard let size = values.fileSize, size <= limit else { throw CocoaError(.fileReadTooLarge) }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= limit else { throw CocoaError(.fileReadTooLarge) }
        return data
    }

    private static func append(_ data: Data, named name: String, to batch: inout Batch) {
        guard batch.icons.count < batch.limit, let safe = StaticMarkerSVG.normalizedData(data),
              let image = NSImage(data: safe), let png = rasterize(image) else {
            batch.skipped += 1
            return
        }
        batch.icons.append(ImportedMarkerIcon(name: name, pngData: png))
    }

    private static func rasterize(_ image: NSImage) -> Data? {
        let side = 128
        guard image.size.width > 0, image.size.height > 0,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        let canvas = CGRect(x: 0, y: 0, width: side, height: side)
        let scale = CGFloat(side) / max(image.size.width, image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let frame = CGRect(x: canvas.midX - size.width / 2, y: canvas.midY - size.height / 2,
                           width: size.width, height: size.height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        graphics.cgContext.clear(canvas)
        image.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])
    }
}
