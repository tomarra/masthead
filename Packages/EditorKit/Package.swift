// swift-tools-version: 6.2
import PackageDescription

// swift-markdown is added when this package's real work starts (M1/M2).
let package = Package(
    name: "EditorKit",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [
        .library(name: "EditorKit", targets: ["EditorKit"]),
    ],
    targets: [
        .target(name: "EditorKit"),
        .testTarget(name: "EditorKitTests", dependencies: ["EditorKit"]),
    ]
)
