// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Clearstage",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Clearstage", targets: ["Clearstage"])],
    targets: [
        // Everything that inspects, changes or restores the workspace. No UI.
        .target(name: "ClearstageKit", path: "Sources/ClearstageKit"),
        // The SwiftUI/AppKit app.
        .executableTarget(name: "Clearstage", dependencies: ["ClearstageKit"], path: "Sources/Clearstage"),
        // Stand-in apps used for tests and the demo recording. Never shipped.
        .executableTarget(name: "Fixture", path: "Sources/Fixture"),
        .testTarget(name: "ClearstageKitTests", dependencies: ["ClearstageKit"], path: "Tests/ClearstageKitTests"),
    ]
)
