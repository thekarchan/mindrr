import CoreGraphics
import Foundation

/// Colors are stored as hex strings in the model and converted at draw time.
public enum HexColor {
    private static let lock = NSLock()
    private static var cache: [String: CGColor?] = [:]
    private static let cacheLimit = 2_048

    /// Parses `#RGB`, `#RRGGBB` and `#RRGGBBAA` (the `#` is optional).
    /// Returns `nil` for malformed input so callers can fall back to a theme color.
    public static func cgColor(_ hex: String) -> CGColor? {
        lock.lock()
        if let cached = cache[hex] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let parsed = parse(hex)
        lock.lock()
        if cache.count >= cacheLimit { cache.removeAll(keepingCapacity: true) }
        cache[hex] = parsed
        lock.unlock()
        return parsed
    }

    private static func parse(_ hex: String) -> CGColor? {
        let string = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        var bytes = Array(string.utf8)
        if bytes.first == 0x23 { bytes.removeFirst() } // '#'

        func nibble(_ byte: UInt8) -> CGFloat? {
            switch byte {
            case 0x30...0x39: CGFloat(byte - 0x30)
            case 0x41...0x46: CGFloat(byte - 0x41 + 10)
            case 0x61...0x66: CGFloat(byte - 0x61 + 10)
            default: nil
            }
        }

        switch bytes.count {
        case 3:
            guard let r = nibble(bytes[0]), let g = nibble(bytes[1]), let b = nibble(bytes[2]) else { return nil }
            return CGColor(srgbRed: r / 15, green: g / 15, blue: b / 15, alpha: 1)
        case 6, 8:
            func channel(_ index: Int) -> CGFloat? {
                guard let hi = nibble(bytes[index * 2]), let lo = nibble(bytes[index * 2 + 1]) else { return nil }
                return (hi * 16 + lo) / 255
            }
            guard let r = channel(0), let g = channel(1), let b = channel(2) else { return nil }
            let alpha: CGFloat
            if bytes.count == 8 {
                guard let a = channel(3) else { return nil }
                alpha = a
            } else {
                alpha = 1
            }
            return CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
        default:
            return nil
        }
    }
}
