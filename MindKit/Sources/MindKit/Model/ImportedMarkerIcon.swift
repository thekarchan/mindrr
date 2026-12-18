import CoreGraphics
import Foundation
import ImageIO

/// Carries a normalized copy of the icon independently of its source file or shared palette.
public struct ImportedMarkerIcon: Codable, Hashable, Identifiable, Sendable {
    public struct ArtworkKey: Hashable, Sendable {
        public let pngData: Data
        public let tintHex: String?
    }

    private struct CacheKey: Hashable {
        let id: UUID
        let tintHex: String?
        let byteCount: Int
    }

    private static let cacheLock = NSLock()
    private static var imageCache: [CacheKey: CGImage] = [:]
    private static let cacheLimit = 512

    public let id: UUID
    public internal(set) var name: String
    public let pngData: Data
    public var tintHex: String?

    public var artworkKey: ArtworkKey { ArtworkKey(pngData: pngData, tintHex: tintHex) }

    /// Keeps the original image available so a custom tint can be cleared.
    public init(id: UUID = UUID(), name: String, pngData: Data, tintHex: String? = nil) {
        self.id = id
        self.name = name
        self.pngData = pngData
        self.tintHex = tintHex
    }

    /// Gives the canvas and the palette the same alpha-preserving, tinted image.
    public func image() -> CGImage? {
        let key = CacheKey(id: id, tintHex: tintHex, byteCount: pngData.count)
        Self.cacheLock.lock()
        if let cached = Self.imageCache[key] {
            Self.cacheLock.unlock()
            return cached
        }
        Self.cacheLock.unlock()

        guard let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              CGImageSourceGetType(source) as String? == "public.png",
              let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = metadata[kCGImagePropertyPixelWidth] as? Int, (1...256).contains(width),
              let height = metadata[kCGImagePropertyPixelHeight] as? Int, (1...256).contains(height),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }

        let result: CGImage
        if let tint = tintHex.flatMap(HexColor.cgColor),
           let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
           let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                   bytesPerRow: 0, space: colorSpace,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            let bounds = CGRect(x: 0, y: 0, width: width, height: height)
            context.draw(decoded, in: bounds)
            context.setBlendMode(.sourceIn)
            context.setFillColor(tint)
            context.fill(bounds)
            result = context.makeImage() ?? decoded
        } else {
            result = decoded
        }

        Self.cacheLock.lock()
        if Self.imageCache.count >= Self.cacheLimit { Self.imageCache.removeAll(keepingCapacity: true) }
        Self.imageCache[key] = result
        Self.cacheLock.unlock()
        return result
    }

    /// Embeds the final appearance in exports without referencing the palette folder.
    public func renderedPNG() -> Data? {
        guard let image = image() else { return nil }
        if tintHex == nil { return pngData }
        return Self.encodePNG(image)
    }

    /// Shared PNG encoding helper used across exporters and icon rendering.
    public static func encodePNG(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(writer, image, nil)
        return CGImageDestinationFinalize(writer) ? data as Data : nil
    }
}
