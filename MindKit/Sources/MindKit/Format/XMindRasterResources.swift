import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

/// Keeps supported embedded images separate from the topic tree and reports the rest.
final class XMindRasterResources {
    private struct CachedResource {
        let name: String
        let pixelWidth: Double
        let pixelHeight: Double
    }

    private let entries: [String: Data]
    private var cachedByPath: [String: CachedResource] = [:]
    private(set) var resources: [String: Data] = [:]
    private(set) var skippedImages = 0

    init(entries: [String: Data]) { self.entries = entries }

    static func fileExtension(for data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let type = CGImageSourceGetType(source) as String? else { return nil }
        if type == "public.png" { return "png" }
        if type == "public.jpeg" { return "jpg" }
        return nil
    }

    private static let supportedTranscodeTypes: Set<String> = [
        "org.webmproject.webp",
        "com.compuserve.gif",
        "public.tiff",
        "com.microsoft.bmp",
        "public.heic",
        "public.heif"
    ]

    func image(from raw: Any?) -> TopicImage? {
        guard let image = raw as? [String: Any], let source = image["src"] as? String, !source.isEmpty else { return nil }
        let givenWidth = (image["width"] as? NSNumber)?.doubleValue
        let givenHeight = (image["height"] as? NSNumber)?.doubleValue
        return self.image(source: source, givenWidth: givenWidth, givenHeight: givenHeight)
    }

    func image(source: String, givenWidth: Double?, givenHeight: Double?) -> TopicImage? {
        guard source.hasPrefix("xap:resources/") || source.hasPrefix("xap:attachments/") else {
            skippedImages += 1
            return nil
        }
        let path = String(source.dropFirst("xap:".count))
        guard !path.split(separator: "/").contains(".."), let resource = load(path) else {
            skippedImages += 1
            return nil
        }
        let ratio = resource.pixelWidth / resource.pixelHeight
        func valid(_ value: Double?) -> Double? {
            guard let value, value.isFinite, value > 0 else { return nil }
            return value
        }
        let width: Double
        let height: Double
        switch (valid(givenWidth), valid(givenHeight)) {
        case let (w?, h?): width = w; height = h
        case let (w?, nil): width = w; height = w / ratio
        case let (nil, h?): width = h * ratio; height = h
        case (nil, nil): width = min(240, max(80, resource.pixelWidth)); height = width / ratio
        }
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { skippedImages += 1; return nil }
        return TopicImage(resourceName: resource.name, width: width, height: height)
    }

    private func load(_ path: String) -> CachedResource? {
        if let cached = cachedByPath[path] { return cached }
        guard let data = entries[path], let decoder = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatusAtIndex(decoder, 0) == .statusComplete,
              let type = CGImageSourceGetType(decoder) as String?,
              type == "public.png" || type == "public.jpeg" || Self.supportedTranscodeTypes.contains(type),
              let metadata = CGImageSourceCopyPropertiesAtIndex(decoder, 0, nil) as? [CFString: Any],
              let pixelWidth = metadata[kCGImagePropertyPixelWidth] as? Double,
              let pixelHeight = metadata[kCGImagePropertyPixelHeight] as? Double,
              pixelWidth.isFinite, pixelHeight.isFinite, pixelWidth > 0, pixelHeight > 0 else { return nil }
        var storedData = data
        var storedExtension = type == "public.png" ? "png" : "jpg"
        var displayedWidth = pixelWidth
        var displayedHeight = pixelHeight
        let orientation = (metadata[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let needsTranscode = type != "public.png" && type != "public.jpeg"
        if needsTranscode || (2...8).contains(orientation) {
            // Avoid allocating an unbounded bitmap while transcoding or applying EXIF orientation.
            guard pixelWidth <= 16_384, pixelHeight <= 16_384, pixelWidth * pixelHeight <= 64_000_000 else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(max(pixelWidth, pixelHeight)),
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let normalized = CGImageSourceCreateThumbnailAtIndex(decoder, 0, options as CFDictionary) else { return nil }
            let output = NSMutableData()
            guard let encoder = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(encoder, normalized, nil)
            guard CGImageDestinationFinalize(encoder) else { return nil }
            storedData = output as Data
            storedExtension = "png"
            displayedWidth = Double(normalized.width)
            displayedHeight = Double(normalized.height)
        }
        let hash = SHA256.hash(data: storedData).map { String(format: "%02x", $0) }.joined()
        let name = "\(hash).\(storedExtension)"
        let cached = CachedResource(name: name, pixelWidth: displayedWidth, pixelHeight: displayedHeight)
        cachedByPath[path] = cached
        resources[name] = storedData
        return cached
    }
}
