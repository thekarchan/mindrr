import AppKit
import CoreGraphics
import Foundation

/// Draws the understated neutral mind-map glyph centered inside `rect` (1024x1024 space).
func drawMindMapEmblem(
    in ctx: CGContext,
    scale: CGFloat,
    centerOffsetX: CGFloat = 0,
    centerOffsetY: CGFloat,
    emblemScale: CGFloat,
    rootColor: CGColor,
    branchColor: CGColor,
    leafColor: CGColor
) {
    ctx.saveGState()
    ctx.translateBy(x: (512 + centerOffsetX) * scale, y: (512 + centerOffsetY) * scale)
    ctx.scaleBy(x: scale * emblemScale, y: scale * emblemScale)

    let rootRect = CGRect(x: -235, y: -56, width: 156, height: 112)
    let rootPath = CGPath(roundedRect: rootRect, cornerWidth: 42, cornerHeight: 42, transform: nil)

    let leafWidth: CGFloat = 122
    let leafHeight: CGFloat = 60
    let leafX: CGFloat = 108
    let leafOffsetsY: [CGFloat] = [118, 0, -118]

    let startX = rootRect.maxX - 8
    ctx.saveGState()
    ctx.setStrokeColor(branchColor)
    ctx.setLineWidth(26)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    for targetY in leafOffsetsY {
        let endX = leafX + 8
        let midX = (startX + endX) * 0.5
        let path = CGMutablePath()
        path.move(to: CGPoint(x: startX, y: 0))
        path.addCurve(
            to: CGPoint(x: endX, y: targetY),
            control1: CGPoint(x: midX, y: 0),
            control2: CGPoint(x: midX, y: targetY)
        )
        ctx.addPath(path)
    }
    ctx.strokePath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.setFillColor(rootColor)
    ctx.addPath(rootPath)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.setFillColor(leafColor)
    for targetY in leafOffsetsY {
        let leafRect = CGRect(
            x: leafX,
            y: targetY - leafHeight / 2,
            width: leafWidth,
            height: leafHeight
        )
        let leafPath = CGPath(
            roundedRect: leafRect,
            cornerWidth: leafHeight / 2,
            cornerHeight: leafHeight / 2,
            transform: nil
        )
        ctx.addPath(leafPath)
    }
    ctx.fillPath()
    ctx.restoreGState()

    ctx.restoreGState()
}

let appSquircleURL = URL(fileURLWithPath: "artifacts/icon-light-squircle.png")
guard let appSquircleNS = NSImage(contentsOf: appSquircleURL),
      let appSquircleCG = appSquircleNS.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fatalError("Missing artifacts/icon-light-squircle.png")
}

/// Renders the transparent badge artwork used by `MindrrDocumentBadge.iconset`.
func renderBadgePNG(pixelDimension: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelDimension,
        pixelsHigh: pixelDimension,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    ctx.draw(appSquircleCG, in: CGRect(x: 0, y: 0, width: pixelDimension, height: pixelDimension))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

/// Renders `MindrrDocument.icns` with a crisp document sheet and bottom-right Mindrr app icon badge.
func renderDocumentIconPNG(pixelDimension: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelDimension,
        pixelsHigh: pixelDimension,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    let s = CGFloat(pixelDimension) / 1024.0
    let isCompact = pixelDimension <= 64

    ctx.saveGState()
    ctx.scaleBy(x: s, y: s)

    // Shift the page slightly top-left at compact list-view sizes so the bottom-right Mindrr badge stands out clearly.
    let left: CGFloat = isCompact ? 116 : 172
    let right: CGFloat = isCompact ? 764 : 804
    let bottom: CGFloat = isCompact ? 132 : 112
    let top: CGFloat = isCompact ? 948 : 936
    let radius: CGFloat = isCompact ? 64 : 52
    let fold: CGFloat = isCompact ? 188 : 176

    let pagePath = CGMutablePath()
    pagePath.move(to: CGPoint(x: left + radius, y: bottom))
    pagePath.addLine(to: CGPoint(x: right - radius, y: bottom))
    pagePath.addArc(tangent1End: CGPoint(x: right, y: bottom), tangent2End: CGPoint(x: right, y: bottom + radius), radius: radius)
    pagePath.addLine(to: CGPoint(x: right, y: top - fold))
    pagePath.addLine(to: CGPoint(x: right - fold, y: top))
    pagePath.addLine(to: CGPoint(x: left + radius, y: top))
    pagePath.addArc(tangent1End: CGPoint(x: left, y: top), tangent2End: CGPoint(x: left, y: top - radius), radius: radius)
    pagePath.addLine(to: CGPoint(x: left, y: bottom + radius))
    pagePath.addArc(tangent1End: CGPoint(x: left, y: bottom), tangent2End: CGPoint(x: left + radius, y: bottom), radius: radius)
    pagePath.closeSubpath()

    // Soft neutral drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -14 * s),
        blur: 28 * s,
        color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.16)
    )
    ctx.setFillColor(CGColor(srgbRed: 0.980, green: 0.984, blue: 0.988, alpha: 1.0))
    ctx.addPath(pagePath)
    ctx.fillPath()
    ctx.restoreGState()

    // Subtle vertical paper gradient (#FFFFFF -> #F2F4F7)
    ctx.saveGState()
    ctx.addPath(pagePath)
    ctx.clip()
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let gradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(srgbRed: 0.995, green: 0.996, blue: 0.998, alpha: 1.0),
            CGColor(srgbRed: 0.945, green: 0.952, blue: 0.962, alpha: 1.0)
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: (left + right) * 0.5, y: top),
        end: CGPoint(x: (left + right) * 0.5, y: bottom),
        options: []
    )
    ctx.restoreGState()

    // Folded corner flap
    let flapRadius: CGFloat = 34
    let flapPath = CGMutablePath()
    flapPath.move(to: CGPoint(x: right - fold, y: top))
    flapPath.addLine(to: CGPoint(x: right - fold, y: top - fold + flapRadius))
    flapPath.addArc(
        tangent1End: CGPoint(x: right - fold, y: top - fold),
        tangent2End: CGPoint(x: right - fold + flapRadius, y: top - fold),
        radius: flapRadius
    )
    flapPath.addLine(to: CGPoint(x: right, y: top - fold))
    flapPath.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: -2 * s, height: -4 * s),
        blur: 10 * s,
        color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.08)
    )
    ctx.setFillColor(CGColor(srgbRed: 0.910, green: 0.918, blue: 0.932, alpha: 1.0))
    ctx.addPath(flapPath)
    ctx.fillPath()
    ctx.restoreGState()

    // Crisp page border (slightly stronger at compact 16/32px sizes for list-view legibility)
    ctx.saveGState()
    ctx.setStrokeColor(CGColor(srgbRed: 0.74, green: 0.77, blue: 0.82, alpha: 1.0))
    ctx.setLineWidth(isCompact ? 18 : 7)
    ctx.addPath(pagePath)
    ctx.strokePath()
    ctx.restoreGState()

    ctx.restoreGState()

    // Mind-map emblem inside the document sheet
    let pageCenterOffsetX = ((left + right) * 0.5) - 512
    drawMindMapEmblem(
        in: ctx,
        scale: s,
        centerOffsetX: pageCenterOffsetX - (isCompact ? 20 : 12),
        centerOffsetY: isCompact ? 64 : 54,
        emblemScale: isCompact ? 0.78 : 0.82,
        rootColor: CGColor(srgbRed: 0.42, green: 0.46, blue: 0.53, alpha: 1.0),
        branchColor: CGColor(srgbRed: 0.52, green: 0.56, blue: 0.63, alpha: 1.0),
        leafColor: CGColor(srgbRed: 0.58, green: 0.62, blue: 0.69, alpha: 1.0)
    )

    // Bottom-right Mindrr app squircle badge (icon-light-squircle has 824/1024 visible squircle + 100/1024 shadow margin)
    let visibleBadge: CGFloat = isCompact ? 500 : 372
    let badgeImageSide = visibleBadge * (1024.0 / 824.0)
    let badgePad = badgeImageSide * (100.0 / 1024.0)
    let targetRight: CGFloat = isCompact ? 956 : 924
    let targetBottom: CGFloat = isCompact ? 52 : 56
    let badgeRect = CGRect(
        x: (targetRight - visibleBadge - badgePad) * s,
        y: (targetBottom - badgePad) * s,
        width: badgeImageSide * s,
        height: badgeImageSide * s
    )
    ctx.draw(appSquircleCG, in: badgeRect)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let sizes: [(String, String, String, Int)] = [
    ("16x16", "1x", "16x16", 16),
    ("16x16", "2x", "16x16@2x", 32),
    ("32x32", "1x", "32x32", 32),
    ("32x32", "2x", "32x32@2x", 64),
    ("128x128", "1x", "128x128", 128),
    ("128x128", "2x", "128x128@2x", 256),
    ("256x256", "1x", "256x256", 256),
    ("256x256", "2x", "256x256@2x", 512),
    ("512x512", "1x", "512x512", 512),
    ("512x512", "2x", "512x512@2x", 1024)
]

// 1. Generate MindrrDocumentBadge.iconset inside Assets.xcassets
let badgeIconsetDir = URL(fileURLWithPath: "App/Resources/Assets.xcassets/MindrrDocumentBadge.iconset")
try? FileManager.default.removeItem(at: badgeIconsetDir)
try FileManager.default.createDirectory(at: badgeIconsetDir, withIntermediateDirectories: true)

var badgeImagesJSON: [[String: Any]] = []
for (size, scale, suffix, dim) in sizes {
    let fileName = "icon_\(suffix).png"
    try renderBadgePNG(pixelDimension: dim).write(to: badgeIconsetDir.appendingPathComponent(fileName))
    badgeImagesJSON.append([
        "idiom": "mac",
        "size": size,
        "scale": scale,
        "filename": fileName
    ])
}
let badgeContents: [String: Any] = [
    "images": badgeImagesJSON,
    "info": ["author": "xcode", "version": 1]
]
let badgeJSON = try JSONSerialization.data(withJSONObject: badgeContents, options: [.prettyPrinted, .sortedKeys])
try badgeJSON.write(to: badgeIconsetDir.appendingPathComponent("Contents.json"))
print("Generated App/Resources/Assets.xcassets/MindrrDocumentBadge.iconset")

// 2. Generate MindrrDocument.icns with bottom-right Mindrr badge
let tempDocIconset = URL(fileURLWithPath: "/tmp/MindrrDocument.iconset")
try? FileManager.default.removeItem(at: tempDocIconset)
try FileManager.default.createDirectory(at: tempDocIconset, withIntermediateDirectories: true)

for (_, _, suffix, dim) in sizes {
    let fileName = "icon_\(suffix).png"
    try renderDocumentIconPNG(pixelDimension: dim).write(to: tempDocIconset.appendingPathComponent(fileName))
}

let icnsOut = URL(fileURLWithPath: "App/Resources/MindrrDocument.icns")
let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tempDocIconset.path, "-o", icnsOut.path]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else {
    fatalError("iconutil failed with status \(proc.terminationStatus)")
}
print("Generated App/Resources/MindrrDocument.icns with bottom-right Mindrr badge")
