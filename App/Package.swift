// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MapletDiagnosticsTests",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../MindKit")],
    targets: [
        .target(name: "MapletDiagnostics", path: "Sources/Diagnostics"),
        .target(name: "MindrrWindowBehavior", path: "Sources/WindowBehavior"),
        .target(
            name: "MindrrAutomation", dependencies: [.product(name: "MindKit", package: "MindKit")],
            path: "Sources/Automation"
        ),
        .testTarget(
            name: "MapletDiagnosticsTests",
            dependencies: ["MapletDiagnostics", "MindrrAutomation", "MindrrWindowBehavior", .product(name: "MindKit", package: "MindKit")],
            path: "Tests"
        )
    ]
)
