import AppKit
import CoreText

// Finder places its live icons at (192, 229) and (512, 229) in this 704x384 canvas.
let width = 704
let height = 384

func color(_ hex: UInt32) -> CGColor {
    CGColor(
        red: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: 1
    )
}

func drawText(_ text: String, font: NSFont, color: CGColor, baseline: CGFloat, in context: CGContext) {
    let line = CTLineCreateWithAttributedString(NSAttributedString(
        string: text,
        attributes: [.font: font, .foregroundColor: color]
    ))
    let textWidth = CTLineGetTypographicBounds(line, nil, nil, nil)
    context.textPosition = CGPoint(x: (CGFloat(width) - textWidth) / 2, y: baseline)
    CTLineDraw(line, context)
}

func render(scale: Int) throws -> Data {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
              data: nil, width: width * scale, height: height * scale, bitsPerComponent: 8,
              bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
          ),
          let gradient = CGGradient(
              colorsSpace: space,
              colors: [color(0xFCFDFF), color(0xF1F5F9)] as CFArray,
              locations: [0.0, 1.0]
          )
    else { throw CocoaError(.fileWriteUnknown) }
    context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))

    context.drawLinearGradient(
        gradient, start: CGPoint(x: CGFloat(width) / 2, y: CGFloat(height)), end: CGPoint(x: CGFloat(width) / 2, y: 0),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // Align the arrow with the centers of the live Finder icons.
    context.setStrokeColor(color(0x2563EB))
    context.setLineWidth(3.0)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.move(to: CGPoint(x: 288, y: 155))
    context.addLine(to: CGPoint(x: 414, y: 155))
    context.move(to: CGPoint(x: 402, y: 166))
    context.addLine(to: CGPoint(x: 416, y: 155))
    context.addLine(to: CGPoint(x: 402, y: 144))
    context.strokePath()

    let wordmark = NSFont.systemFont(ofSize: 36, weight: .bold)
    drawText("Mindrr", font: wordmark, color: color(0x0F172A), baseline: 298, in: context)
    drawText(
        String(localized: "Drag Mindrr to Applications"),
        font: NSFont.systemFont(ofSize: 15, weight: .medium),
        color: color(0x64748B),
        baseline: 266,
        in: context
    )

    guard let image = context.makeImage(),
          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw CocoaError(.fileWriteUnknown) }
    return png
}

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try render(scale: 1).write(to: output.appendingPathComponent("background.png"))
try render(scale: 2).write(to: output.appendingPathComponent("background@2x.png"))
