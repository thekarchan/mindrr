import SwiftUI

/// Three crops of the US English Magic Keyboard (USB–C), using a common
/// scale and the keycap bounds and legend positions from Apple's top view.
struct OnboardingKeyboardView: View {
    let step: OnboardingStep
    let pressed: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let scale: CGFloat = 0.62

    var body: some View {
        let keys = Keycap.crops[step.rawValue]
        let bounds = keys.reduce(CGRect.null) { $0.union($1.bounds) }
        ZStack(alignment: .topLeading) {
            ForEach(keys.indices, id: \.self) { index in
                let key = keys[index]
                let face = colorScheme == .dark ? Color.black : .white
                let ink = colorScheme == .dark ? Color.white : .black
                let capPressed = key.target && pressed && !reduceMotion
                let targetFill = ink.opacity(key.target && pressed && reduceMotion ? 0.72 : 1)
                ZStack {
                    RoundedRectangle(cornerRadius: 3.4)
                        .fill(key.target ? targetFill : face)
                    RoundedRectangle(cornerRadius: 3.4)
                        .strokeBorder(ink.opacity(key.target ? 1 : 0.42), lineWidth: 0.75)
                    ForEach(key.legends) { legend in
                        Text(verbatim: legend.text)
                            .font(.system(size: legend.size * scale))
                            .foregroundStyle(key.target ? face : ink.opacity(0.8))
                            .position(x: legend.x * scale, y: legend.y * scale)
                    }
                }
                .frame(width: key.bounds.width * scale, height: key.bounds.height * scale)
                .scaleEffect(capPressed ? 0.94 : 1)
                .offset(y: capPressed ? 2 : 0)
                .animation(capPressed || reduceMotion ? nil : .easeOut(duration: 0.18), value: capPressed)
                .position(x: (key.bounds.midX - bounds.minX) * scale, y: (key.bounds.midY - bounds.minY) * scale)
            }
        }
        .frame(width: bounds.width * scale, height: bounds.height * scale)
        .id(step)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct Keycap {
    struct Legend: Identifiable {
        let text: String
        let x: CGFloat
        let y: CGFloat
        let size: CGFloat

        var id: String { text }

        init(_ text: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat = 19) {
            self.text = text
            self.x = x
            self.y = y
            self.size = size
        }
    }

    let bounds: CGRect
    let legends: [Legend]
    let target: Bool

    init(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ legends: [Legend], target: Bool = false) {
        bounds = CGRect(x: x, y: y, width: width, height: 61)
        self.legends = legends
        self.target = target
    }

    static let crops: [[Keycap]] = [
        [
            Keycap(45, 506, 101, [.init("⇥", 18, 45)], target: true),
            Keycap(156, 506, 63, [.init("Q", 31.5, 31)]),
            Keycap(229, 506, 63, [.init("W", 31.5, 31)]),
            Keycap(45, 577, 119, [.init("·", 14, 14, size: 24), .init("⇪", 18, 44)]),
            Keycap(174, 577, 63, [.init("A", 31.5, 31)])
        ],
        [
            Keycap(961, 506, 64, [.init("}", 32, 18), .init("]", 32, 43)]),
            Keycap(1035, 506, 63, [.init("|", 31.5, 18), .init("\\", 31.5, 43)]),
            Keycap(907, 577, 63, [.init("\"", 31.5, 18), .init("'", 31.5, 43)]),
            Keycap(980, 577, 118, [.init("↩", 100, 44)], target: true),
            Keycap(943, 648, 155, [.init("⇧", 137, 44)])
        ],
        [
            Keycap(174, 577, 63, [.init("A", 31.5, 31)]),
            Keycap(247, 577, 63, [.init("S", 31.5, 31)], target: true),
            Keycap(211, 648, 63, [.init("Z", 31.5, 31)]),
            Keycap(284, 648, 63, [.init("X", 31.5, 31)]),
            Keycap(266, 720, 81, [.init("⌘", 17, 17), .init("command", 38, 45, size: 13)], target: true)
        ]
    ]
}
