import Foundation

/// A small visual marker shown next to a topic title.
public enum Marker: Codable, Hashable, Sendable {
    /// Sequence numbers 0...20.
    case number(Int)
    /// Priority 1...9. 1 is the highest priority.
    case priority(Int)
    /// Task progress 0...8 (0 = not started, 8 = done).
    case progress(Int)
    case star
    case flag
    case question
    /// A preset emoji keeps status separate from the topic title.
    case symbol(Symbol)
    /// References an icon embedded in the sheet so the map stays portable.
    case custom(UUID)

    /// Stable document values let each preset travel between the canvas and export formats.
    public enum Symbol: String, Codable, Hashable, Sendable, CaseIterable {
        case check
        case waiting
        case attention
        case idea
        case smile

        /// Keeps the recognizable label for menus and exports that include marker descriptions.
        public var glyph: String {
            switch self {
            case .check: "✅"
            case .waiting: "⏳"
            case .attention: "⚠️"
            case .idea: "💡"
            case .smile: "🙂"
            }
        }
    }

    func sharesSlot(with other: Marker) -> Bool {
        switch (self, other) {
        case (.number, .number), (.priority, .priority), (.progress, .progress):
            true
        case (.number, .priority), (.priority, .number):
            true
        default:
            self == other
        }
    }
}

public extension Marker {
    /// Returns the vibrant color hex string for sequence/priority numbers 0...20.
    ///
    /// Smaller numbers are rendered with brighter, warmer, and more vivid colors
    /// to reflect higher visual prominence and priority, graduating down to cooler
    /// and more muted tones for larger numbers.
    static func numberColorHex(_ number: Int) -> String {
        switch number {
        case 0: return "#FF2D55"  // Vivid Crimson Red (Top urgency / 0)
        case 1: return "#FF3B30"  // Vivid Scarlet Red (Priority 1)
        case 2: return "#FF6B00"  // Vivid Red-Orange (Priority 2)
        case 3: return "#FA8C16"  // Vivid Tangerine (Priority 3)
        case 4: return "#E6A23C"  // Vivid Amber
        case 5: return "#F59E0B"  // Golden Amber
        case 6: return "#7CB305"  // Vivid Lime
        case 7: return "#52C41A"  // Vivid Leaf Green
        case 8: return "#27AE60"  // Vivid Emerald
        case 9: return "#08979C"  // Vivid Teal
        case 10: return "#009688" // Vivid Turquoise
        case 11: return "#0284C7" // Vivid Ocean Blue
        case 12: return "#2563EB" // Vivid Royal Blue
        case 13: return "#4F46E5" // Vivid Indigo
        case 14: return "#7C3AED" // Vivid Purple
        case 15: return "#9333EA" // Vivid Violet
        case 16: return "#C026D3" // Vivid Fuchsia / Magenta
        case 17: return "#64748B" // Slate Blue-Gray
        case 18: return "#78716C" // Muted Stone Gray
        case 19: return "#8A8A8E" // Medium Cool Gray
        case 20: return "#9E9E9E" // Soft Neutral Gray
        default: return "#3B82F6"
        }
    }

    var sortKey: Int {
        switch self {
        case .number(let value): return value
        case .priority(let value): return 100 + value
        case .progress(let value): return 200 + value
        case .star: return 300
        case .flag: return 301
        case .question: return 302
        case .symbol: return 303
        case .custom: return 304
        }
    }
}
