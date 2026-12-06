// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MindKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "MindKit", targets: ["MindKit"]),
    ],
    targets: [
        .target(name: "MindKit"),
        .testTarget(name: "MindKitTests", dependencies: ["MindKit"]),
    ]
)
