import CoreGraphics
import Foundation

/// Colors are stored as hex strings in the model and converted at draw time.
public enum HexColor {
    /// Parses `#RGB`, `#RRGGBB` and `#RRGGBBAA` (the `#` is optional).
    /// Returns `nil` for malformed input so callers can fall back to a theme color.
    public static func cgColor(_ hex: String) -> CGColor? {
        var string = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if string.hasPrefix("#") { string.removeFirst() }

        func component(_ range: Range<Int>, scale: Int) -> CGFloat? {
            let chars = Array(string)
            guard chars.count >= range.upperBound else { return nil }
            let slice = String(chars[range])
            guard let value = UInt8(slice, radix: 16) else { return nil }
            return CGFloat(value) / CGFloat(scale)
        }

        switch string.count {
        case 3:
            let chars = Array(string)
            guard chars.allSatisfy({ $0.isHexDigit }) else { return nil }
            let r = CGFloat(Int(String(chars[0]), radix: 16) ?? 0) / 15
            let g = CGFloat(Int(String(chars[1]), radix: 16) ?? 0) / 15
            let b = CGFloat(Int(String(chars[2]), radix: 16) ?? 0) / 15
            return CGColor(srgbRed: r, green: g, blue: b, alpha: 1)
        case 6, 8:
            guard string.allSatisfy({ $0.isHexDigit }) else { return nil }
            let chars = Array(string)
            func byte(_ index: Int) -> CGFloat {
                CGFloat(Int(String(chars[index * 2 ... index * 2 + 1]), radix: 16) ?? 0) / 255
            }
            let alpha = string.count == 8 ? byte(3) : 1
            return CGColor(srgbRed: byte(0), green: byte(1), blue: byte(2), alpha: alpha)
        default:
            return nil
        }
    }
}
