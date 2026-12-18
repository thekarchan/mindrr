import CoreGraphics
import CoreText
import Foundation

/// Shares marker geometry between the canvas, the native picker, and vector exports.
public enum MarkerArtwork {
    static let size: CGFloat = 16

    struct Shape {
        let path: CGPath
        let color: CGColor
        let strokeWidth: CGFloat?
    }

    struct NumberLabel {
        let value: Int
        let line: CTLine
        let color: CGColor
        let fontSize: CGFloat
        let baseline: CGPoint
        let scale: CGFloat

        init(value: Int, color: CGColor) {
            let text = String(value)
            let fontSize: CGFloat = text.count == 1 ? 10.0 : 8.5
            let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, fontSize, nil)
                ?? CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
            let ink = CoreTextBlock.inkBounds(of: line)
            let scale = min(1, 9.8 / max(1, ink.width), 8.0 / max(1, ink.height))
            let center = MarkerArtwork.size / 2
            self.value = value
            self.line = line
            self.color = color
            self.fontSize = fontSize
            self.baseline = CGPoint(x: center - ink.midX * scale, y: center + ink.midY * scale)
            self.scale = scale
        }
    }

    /// Keeps marker artwork consistent wherever the app draws it in a y-down coordinate space.
    public static func draw(
        _ marker: Marker, in rect: CGRect, foreground: CGColor, background: CGColor, themeColor: CGColor? = nil, context: CGContext
    ) {
        let (shapes, number) = artwork(for: marker, foreground: foreground, background: background, themeColor: themeColor)
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / size, y: rect.height / size)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineDash(phase: 0, lengths: [])
        for shape in shapes {
            context.addPath(shape.path)
            if let width = shape.strokeWidth {
                context.setStrokeColor(shape.color)
                context.setLineWidth(width)
                context.strokePath()
            } else {
                context.setFillColor(shape.color)
                context.fillPath()
            }
        }
        if let number {
            context.translateBy(x: number.baseline.x, y: number.baseline.y)
            context.scaleBy(x: number.scale, y: -number.scale)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(number.line, context)
        }
        context.restoreGState()
    }

    static func artwork(
        for marker: Marker, foreground: CGColor, background: CGColor, themeColor: CGColor? = nil
    ) -> (shapes: [Shape], number: NumberLabel?) {
        if case .number(let value) = marker { return badge(value, background: background) }
        if case .priority(let value) = marker { return badge(value, background: background) }

        var shapes: [Shape] = []
        func stroke(_ path: CGPath, width: CGFloat = 1.45, color: CGColor? = nil) {
            shapes.append(Shape(path: path, color: color ?? foreground, strokeWidth: width))
        }
        func checkmark(color: CGColor? = nil) {
            stroke(polyline([(5.1, 8.1), (7.1, 10.2), (11, 6)]), width: 1.55, color: color)
        }

        switch marker {
        case .flag:
            let poleColor = HexColor.cgColor("#64748B") ?? foreground
            let flagRed = HexColor.cgColor("#EF4444") ?? foreground
            let flagBorder = HexColor.cgColor("#DC2626") ?? flagRed

            // Flag cloth
            let cloth = CGMutablePath()
            cloth.move(to: CGPoint(x: 3.0, y: 2.0))
            cloth.addQuadCurve(to: CGPoint(x: 8.2, y: 1.8), control: CGPoint(x: 5.6, y: 0.6))
            cloth.addQuadCurve(to: CGPoint(x: 13.8, y: 2.2), control: CGPoint(x: 11.0, y: 3.2))
            cloth.addLine(to: CGPoint(x: 13.8, y: 8.8))
            cloth.addQuadCurve(to: CGPoint(x: 8.2, y: 8.4), control: CGPoint(x: 11.0, y: 9.8))
            cloth.addQuadCurve(to: CGPoint(x: 3.0, y: 8.8), control: CGPoint(x: 5.6, y: 7.4))
            cloth.closeSubpath()
            shapes.append(Shape(path: cloth, color: flagRed, strokeWidth: nil))
            shapes.append(Shape(path: cloth, color: flagBorder, strokeWidth: 0.65))

            // Pole
            let pole = CGMutablePath()
            pole.move(to: CGPoint(x: 3.0, y: 1.8))
            pole.addLine(to: CGPoint(x: 3.0, y: 14.8))
            shapes.append(Shape(path: pole, color: poleColor, strokeWidth: 1.35))
            shapes.append(Shape(path: circle(x: 3.0, y: 1.8, radius: 0.9), color: poleColor, strokeWidth: nil))

        case .star:
            let starGold = HexColor.cgColor("#F59E0B") ?? foreground
            let starBorder = HexColor.cgColor("#D97706") ?? starGold
            let points = (0..<10).map { index -> (CGFloat, CGFloat) in
                let angle = CGFloat(index) * .pi / 5 - .pi / 2
                let radius: CGFloat = index.isMultiple(of: 2) ? 7.2 : 3.25
                return (8 + radius * cos(angle), 8.3 + radius * sin(angle))
            }
            let starPath = polyline(points, closed: true)
            shapes.append(Shape(path: starPath, color: starGold, strokeWidth: nil))
            shapes.append(Shape(path: starPath, color: starBorder, strokeWidth: 0.75))

        case .question:
            let indigo = HexColor.cgColor("#6366F1") ?? foreground
            let indigoBorder = HexColor.cgColor("#4F46E5") ?? indigo
            let disc = circle(radius: 7.4)
            shapes.append(Shape(path: disc, color: indigo, strokeWidth: nil))
            shapes.append(Shape(path: disc, color: indigoBorder, strokeWidth: 0.75))

            let mark = CGMutablePath()
            mark.move(to: CGPoint(x: 5.9, y: 5.7))
            mark.addCurve(to: CGPoint(x: 9.9, y: 5.8), control1: CGPoint(x: 6.2, y: 3.7), control2: CGPoint(x: 9.9, y: 3.7))
            mark.addQuadCurve(to: CGPoint(x: 8, y: 9.1), control: CGPoint(x: 9.9, y: 7.5))
            shapes.append(Shape(path: mark, color: CGColor(gray: 1, alpha: 1), strokeWidth: 1.45))
            shapes.append(Shape(path: circle(x: 8, y: 11.5, radius: 0.85), color: CGColor(gray: 1, alpha: 1), strokeWidth: nil))

        case .symbol(.check):
            let checkGreen = HexColor.cgColor("#10B981") ?? foreground
            let checkBorder = HexColor.cgColor("#059669") ?? checkGreen
            let disc = circle(radius: 7.4)
            shapes.append(Shape(path: disc, color: checkGreen, strokeWidth: nil))
            shapes.append(Shape(path: disc, color: checkBorder, strokeWidth: 0.75))
            checkmark(color: CGColor(gray: 1, alpha: 1))

        case .symbol(.waiting):
            let frameBlue = HexColor.cgColor("#0284C7") ?? foreground
            let sandGold = HexColor.cgColor("#F59E0B") ?? foreground

            let sand = CGMutablePath()
            sand.move(to: CGPoint(x: 4.8, y: 13.8))
            sand.addLine(to: CGPoint(x: 11.2, y: 13.8))
            sand.addLine(to: CGPoint(x: 8, y: 10.2))
            sand.closeSubpath()
            shapes.append(Shape(path: sand, color: sandGold, strokeWidth: nil))
            shapes.append(Shape(path: circle(x: 8, y: 8.5, radius: 0.6), color: sandGold, strokeWidth: nil))

            stroke(polyline([(2.8, 1.4), (13.2, 1.4)]), width: 1.5, color: frameBlue)
            stroke(polyline([(2.8, 14.6), (13.2, 14.6)]), width: 1.5, color: frameBlue)

            let glass = CGMutablePath()
            glass.move(to: CGPoint(x: 4.0, y: 1.7))
            glass.addQuadCurve(to: CGPoint(x: 8, y: 8), control: CGPoint(x: 3.7, y: 5.1))
            glass.addQuadCurve(to: CGPoint(x: 12.0, y: 14.3), control: CGPoint(x: 12.3, y: 10.9))
            glass.move(to: CGPoint(x: 12.0, y: 1.7))
            glass.addQuadCurve(to: CGPoint(x: 8, y: 8), control: CGPoint(x: 12.3, y: 5.1))
            glass.addQuadCurve(to: CGPoint(x: 4.0, y: 14.3), control: CGPoint(x: 3.7, y: 10.9))
            stroke(glass, width: 1.35, color: frameBlue)

        case .symbol(.attention):
            let amber = HexColor.cgColor("#F59E0B") ?? foreground
            let amberBorder = HexColor.cgColor("#D97706") ?? amber
            let darkInk = HexColor.cgColor("#1E293B") ?? foreground

            let triangle = polyline([(8, 1.4), (14.7, 14.2), (1.3, 14.2)], closed: true)
            shapes.append(Shape(path: triangle, color: amber, strokeWidth: nil))
            shapes.append(Shape(path: triangle, color: amberBorder, strokeWidth: 0.75))

            let mark = polyline([(8, 5.2), (8, 8.8)])
            shapes.append(Shape(path: mark, color: darkInk, strokeWidth: 1.6))
            shapes.append(Shape(path: circle(x: 8, y: 11.4, radius: 0.9), color: darkInk, strokeWidth: nil))

        case .symbol(.idea):
            let bulbYellow = HexColor.cgColor("#FBBF24") ?? foreground
            let bulbBorder = HexColor.cgColor("#D97706") ?? bulbYellow
            let baseColor = HexColor.cgColor("#64748B") ?? foreground

            let bulb = CGMutablePath()
            bulb.move(to: CGPoint(x: 5.6, y: 11.8))
            bulb.addCurve(to: CGPoint(x: 2.8, y: 5.6), control1: CGPoint(x: 5.6, y: 9.6), control2: CGPoint(x: 2.8, y: 8.6))
            bulb.addCurve(to: CGPoint(x: 13.2, y: 5.6), control1: CGPoint(x: 2.8, y: -0.3), control2: CGPoint(x: 13.2, y: -0.3))
            bulb.addCurve(to: CGPoint(x: 10.4, y: 11.8), control1: CGPoint(x: 13.2, y: 8.6), control2: CGPoint(x: 10.4, y: 9.6))
            bulb.closeSubpath()
            shapes.append(Shape(path: bulb, color: bulbYellow, strokeWidth: nil))
            shapes.append(Shape(path: bulb, color: bulbBorder, strokeWidth: 0.75))

            let base1 = polyline([(5.6, 12.8), (10.4, 12.8)])
            let base2 = polyline([(6.4, 14.5), (9.6, 14.5)])
            shapes.append(Shape(path: base1, color: baseColor, strokeWidth: 1.35))
            shapes.append(Shape(path: base2, color: baseColor, strokeWidth: 1.35))

        case .symbol(.smile):
            let faceYellow = HexColor.cgColor("#FBBF24") ?? foreground
            let faceBorder = HexColor.cgColor("#D97706") ?? faceYellow
            let darkInk = HexColor.cgColor("#1E293B") ?? foreground

            let disc = circle(radius: 7.4)
            shapes.append(Shape(path: disc, color: faceYellow, strokeWidth: nil))
            shapes.append(Shape(path: disc, color: faceBorder, strokeWidth: 0.75))

            shapes.append(Shape(path: circle(x: 5.7, y: 6.2, radius: 0.85), color: darkInk, strokeWidth: nil))
            shapes.append(Shape(path: circle(x: 10.3, y: 6.2, radius: 0.85), color: darkInk, strokeWidth: nil))

            let mouth = CGMutablePath()
            mouth.move(to: CGPoint(x: 5.5, y: 9.5))
            mouth.addQuadCurve(to: CGPoint(x: 10.5, y: 9.5), control: CGPoint(x: 8, y: 12.8))
            shapes.append(Shape(path: mouth, color: darkInk, strokeWidth: 1.35))

        case .progress(let value):
            let effectiveAccent = themeColor ?? HexColor.cgColor("#0FC082") ?? foreground
            let accentSRGB = SRGB(effectiveAccent)
            let bgSRGB = SRGB(background)
            let trackSurface = accentSRGB.over(bgSRGB, alpha: 0.20)
            let disc = circle(radius: 7.2)

            if value <= 0 {
                shapes.append(Shape(path: disc, color: trackSurface.cgColor, strokeWidth: nil))
                shapes.append(Shape(path: disc, color: effectiveAccent, strokeWidth: 1.15))
            } else if value >= 8 {
                shapes.append(Shape(path: circle(radius: 7.4), color: effectiveAccent, strokeWidth: nil))
                let checkColor = accentSRGB.luminance >= 0.75 ? CGColor(gray: 0, alpha: 1) : CGColor(gray: 1, alpha: 1)
                checkmark(color: checkColor)
            } else {
                shapes.append(Shape(path: disc, color: trackSurface.cgColor, strokeWidth: nil))
                shapes.append(Shape(path: disc, color: effectiveAccent.copy(alpha: 0.35) ?? effectiveAccent, strokeWidth: 0.85))

                let wedge = CGMutablePath()
                wedge.move(to: CGPoint(x: 8, y: 8))
                wedge.addArc(
                    center: CGPoint(x: 8, y: 8),
                    radius: 7.2,
                    startAngle: -CGFloat.pi / 2,
                    endAngle: -CGFloat.pi / 2 + CGFloat(value) * .pi / 4,
                    clockwise: false
                )
                wedge.closeSubpath()
                shapes.append(Shape(path: wedge, color: effectiveAccent, strokeWidth: nil))

                let arc = CGMutablePath()
                arc.addArc(
                    center: CGPoint(x: 8, y: 8),
                    radius: 7.2,
                    startAngle: -CGFloat.pi / 2,
                    endAngle: -CGFloat.pi / 2 + CGFloat(value) * .pi / 4,
                    clockwise: false
                )
                shapes.append(Shape(path: arc, color: effectiveAccent, strokeWidth: 1.25))
            }

        case .number, .priority, .custom:
            break
        }
        return (shapes, nil)
    }

    private struct NumberLabelKey: Hashable {
        let value: Int
        let isLight: Bool
    }

    private static let numberLabelLock = NSLock()
    private static var numberLabelCache: [NumberLabelKey: NumberLabel] = [:]
    private static let badgeDiscPath: CGPath = circle(radius: 7.4)

    private static func cachedNumberLabel(value: Int, isLight: Bool) -> NumberLabel {
        let key = NumberLabelKey(value: value, isLight: isLight)
        numberLabelLock.lock()
        if let cached = numberLabelCache[key] {
            numberLabelLock.unlock()
            return cached
        }
        numberLabelLock.unlock()
        let ink = CGColor(gray: isLight ? 1 : 0, alpha: 1)
        let label = NumberLabel(value: value, color: ink)
        numberLabelLock.lock()
        if numberLabelCache.count >= 256 { numberLabelCache.removeAll(keepingCapacity: true) }
        numberLabelCache[key] = label
        numberLabelLock.unlock()
        return label
    }

    private static func badge(_ value: Int, background: CGColor) -> (shapes: [Shape], number: NumberLabel?) {
        let accent = HexColor.cgColor(Marker.numberColorHex(value)) ?? CGColor(gray: 0.5, alpha: 1)
        let surface = SRGB(accent).over(SRGB(background), alpha: 0.42)
        let lightContrast = 1.05 / (surface.luminance + 0.05)
        let darkContrast = (surface.luminance + 0.05) / 0.05
        let isLight = lightContrast >= darkContrast
        let disc = badgeDiscPath
        return ([
            Shape(path: disc, color: surface.cgColor, strokeWidth: nil),
            Shape(path: disc, color: accent, strokeWidth: 0.85)
        ], cachedNumberLabel(value: value, isLight: isLight))
    }

    private static func circle(x: CGFloat = 8, y: CGFloat = 8, radius: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2), transform: nil)
    }

    private static func polyline(_ points: [(CGFloat, CGFloat)], closed: Bool = false) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        if closed { path.closeSubpath() }
        return path
    }
}
