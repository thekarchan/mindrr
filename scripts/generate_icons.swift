import AppKit
import QuartzCore

/// Generates macOS standard squircle app icons with drop shadow from master 1024x1024 artwork.
/// When `backgroundGradient` is provided, draws that vertical gradient behind the artwork
/// (used for transparent foreground marks like `icon-master-light.png`).
func renderMasterSquircle(sourceImage: NSImage, backgroundGradient: (NSColor, NSColor)? = nil) -> NSImage {
    guard let cgImage = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        fatalError("Failed to acquire CGImage from source")
    }

    let size = CGSize(width: 1024, height: 1024)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                pixelsWide: Int(size.width),
                                pixelsHigh: Int(size.height),
                                bitsPerSample: 8,
                                samplesPerPixel: 4,
                                hasAlpha: true,
                                isPlanar: false,
                                colorSpaceName: .deviceRGB,
                                bytesPerRow: 0,
                                bitsPerPixel: 0)!

    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context

    let root = CALayer()
    root.frame = CGRect(x: 0, y: 0, width: 1024, height: 1024)

    // Standard macOS squircle is 824x824 centered in 1024x1024 canvas
    let squircleRect = CGRect(x: 100, y: 100, width: 824, height: 824)

    // 1. Ambient soft shadow
    let ambientShadow = CALayer()
    ambientShadow.frame = squircleRect
    ambientShadow.backgroundColor = NSColor.black.cgColor
    ambientShadow.cornerRadius = 185.4
    ambientShadow.cornerCurve = .continuous
    ambientShadow.shadowColor = NSColor.black.cgColor
    ambientShadow.shadowOpacity = 0.25
    ambientShadow.shadowOffset = CGSize(width: 0, height: -20)
    ambientShadow.shadowRadius = 24
    root.addSublayer(ambientShadow)

    // 2. Direct key shadow
    let keyShadow = CALayer()
    keyShadow.frame = squircleRect
    keyShadow.backgroundColor = NSColor.black.cgColor
    keyShadow.cornerRadius = 185.4
    keyShadow.cornerCurve = .continuous
    keyShadow.shadowColor = NSColor.black.cgColor
    keyShadow.shadowOpacity = 0.15
    keyShadow.shadowOffset = CGSize(width: 0, height: -6)
    keyShadow.shadowRadius = 6
    root.addSublayer(keyShadow)

    // 3. Masked squircle content
    let contentLayer = CALayer()
    contentLayer.frame = squircleRect
    contentLayer.cornerRadius = 185.4
    contentLayer.cornerCurve = .continuous
    contentLayer.masksToBounds = true

    if let (topColor, bottomColor) = backgroundGradient {
        let bgLayer = CAGradientLayer()
        bgLayer.frame = CGRect(x: 0, y: 0, width: 824, height: 824)
        bgLayer.colors = [topColor.cgColor, bottomColor.cgColor]
        bgLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        bgLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        contentLayer.addSublayer(bgLayer)
    }

    let imageLayer = CALayer()
    imageLayer.frame = CGRect(x: 0, y: 0, width: 824, height: 824)
    imageLayer.contents = cgImage
    contentLayer.addSublayer(imageLayer)

    // 4. Subtle 1px inner rim for depth / crisp contrast
    let rimLayer = CALayer()
    rimLayer.frame = CGRect(x: 0, y: 0, width: 824, height: 824)
    rimLayer.cornerRadius = 185.4
    rimLayer.cornerCurve = .continuous
    rimLayer.borderWidth = 1.0
    rimLayer.borderColor = NSColor(white: 1.0, alpha: 0.12).cgColor
    contentLayer.addSublayer(rimLayer)

    root.addSublayer(contentLayer)
    root.render(in: context.cgContext)

    NSGraphicsContext.restoreGraphicsState()

    let image = NSImage(size: size)
    image.addRepresentation(rep)
    return image
}

func resizedPNGData(image: NSImage, pixelDimension: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                pixelsWide: pixelDimension,
                                pixelsHigh: pixelDimension,
                                bitsPerSample: 8,
                                samplesPerPixel: 4,
                                hasAlpha: true,
                                isPlanar: false,
                                colorSpaceName: .deviceRGB,
                                bytesPerRow: 0,
                                bitsPerPixel: 0)!

    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.interpolationQuality = .high

    image.draw(in: CGRect(x: 0, y: 0, width: pixelDimension, height: pixelDimension),
               from: CGRect(origin: .zero, size: image.size),
               operation: .copy,
               fraction: 1.0)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let lightMasterURL = URL(fileURLWithPath: "artifacts/icon-master-light.png")

guard let lightMaster = NSImage(contentsOf: lightMasterURL) else {
    fatalError("Missing master icon file artifacts/icon-master-light.png")
}

print("Rendering squircle masters from icon-master-light.png...")
let lightSquircle = renderMasterSquircle(
    sourceImage: lightMaster,
    backgroundGradient: (
        NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
        NSColor(srgbRed: 0.94, green: 0.94, blue: 0.95, alpha: 1.0)
    )
)
let darkSquircle = renderMasterSquircle(
    sourceImage: lightMaster,
    backgroundGradient: (
        NSColor(srgbRed: 0.22, green: 0.22, blue: 0.23, alpha: 1.0),
        NSColor(srgbRed: 0.10, green: 0.10, blue: 0.11, alpha: 1.0)
    )
)

try! resizedPNGData(image: lightSquircle, pixelDimension: 1024)
    .write(to: URL(fileURLWithPath: "artifacts/icon-light-squircle.png"))
try! resizedPNGData(image: darkSquircle, pixelDimension: 1024)
    .write(to: URL(fileURLWithPath: "artifacts/icon-dark-squircle.png"))

// 1. Update AppIconDark.imageset
let darkDir = URL(fileURLWithPath: "App/Resources/Assets.xcassets/AppIconDark.imageset")
try! resizedPNGData(image: darkSquircle, pixelDimension: 1024)
    .write(to: darkDir.appendingPathComponent("icon_dark_1024.png"))
try! resizedPNGData(image: darkSquircle, pixelDimension: 512)
    .write(to: darkDir.appendingPathComponent("icon_dark_512.png"))
print("Updated AppIconDark.imageset")

// 2. Update AppIconLight.imageset
let lightDir = URL(fileURLWithPath: "App/Resources/Assets.xcassets/AppIconLight.imageset")
try! resizedPNGData(image: lightSquircle, pixelDimension: 1024)
    .write(to: lightDir.appendingPathComponent("icon_light_1024.png"))
try! resizedPNGData(image: lightSquircle, pixelDimension: 512)
    .write(to: lightDir.appendingPathComponent("icon_light_512.png"))
print("Updated AppIconLight.imageset")

// 3. Update AppIcon.appiconset
let appIconSetDir = URL(fileURLWithPath: "App/Resources/Assets.xcassets/AppIcon.appiconset")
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

let tempIconsetDir = URL(fileURLWithPath: "/tmp/MindrrAppIcon.iconset")
try? FileManager.default.removeItem(at: tempIconsetDir)
try! FileManager.default.createDirectory(at: tempIconsetDir, withIntermediateDirectories: true)

// Clean old files in AppIcon.appiconset
if let items = try? FileManager.default.contentsOfDirectory(atPath: appIconSetDir.path) {
    for item in items where item.hasSuffix(".png") {
        try? FileManager.default.removeItem(at: appIconSetDir.appendingPathComponent(item))
    }
}

var appIconJsonImages: [[String: Any]] = []

for (size, scale, suffix, dim) in sizes {
    let fileName = "icon_\(suffix).png"
    let lightData = resizedPNGData(image: lightSquircle, pixelDimension: dim)
    try! lightData.write(to: appIconSetDir.appendingPathComponent(fileName))
    try! lightData.write(to: tempIconsetDir.appendingPathComponent(fileName))
    
    appIconJsonImages.append([
        "idiom": "mac",
        "size": size,
        "scale": scale,
        "filename": fileName
    ])
}

let appIconContents: [String: Any] = [
    "images": appIconJsonImages,
    "info": [
        "author": "xcode",
        "version": 1
    ]
]
let jsonData = try! JSONSerialization.data(withJSONObject: appIconContents, options: [.prettyPrinted, .sortedKeys])
try! jsonData.write(to: appIconSetDir.appendingPathComponent("Contents.json"))
print("Updated AppIcon.appiconset")

// 4. Update App/Resources/AppIcon.icns (used by ThumbnailExtension and DMG volume icon)
let icnsOutputURL = URL(fileURLWithPath: "App/Resources/AppIcon.icns")
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", tempIconsetDir.path, "-o", icnsOutputURL.path]
try! process.run()
process.waitUntilExit()
if process.terminationStatus == 0 {
    print("Updated App/Resources/AppIcon.icns successfully")
} else {
    print("iconutil failed with code \(process.terminationStatus)")
}

// 5. Update App/Resources/AppIcon.icon (Icon Composer layered bundle using icon_light + system-adaptive background)
let iconBundleDir = URL(fileURLWithPath: "App/Resources/AppIcon.icon")
let iconAssetsDir = iconBundleDir.appendingPathComponent("Assets")
try? FileManager.default.removeItem(at: iconAssetsDir)
try! FileManager.default.createDirectory(at: iconAssetsDir, withIntermediateDirectories: true)
try! Data(contentsOf: lightMasterURL).write(to: iconAssetsDir.appendingPathComponent("icon_light.png"))

let iconComposerJSON: [String: Any] = [
    "fill": "system-light",
    "groups": [
        [
            "layers": [
                [
                    "glass": true,
                    "image-name": "icon_light.png",
                    "name": "icon_light"
                ]
            ],
            "shadow": [
                "kind": "neutral",
                "opacity": 0.35
            ],
            "translucency": [
                "enabled": true,
                "value": 0.15
            ]
        ]
    ],
    "supported-platforms": [
        "squares": ["macOS"]
    ]
]
let iconComposerData = try! JSONSerialization.data(withJSONObject: iconComposerJSON, options: [.prettyPrinted, .sortedKeys])
try! iconComposerData.write(to: iconBundleDir.appendingPathComponent("icon.json"))
print("Updated App/Resources/AppIcon.icon (icon_light + system-light adaptive background)")
