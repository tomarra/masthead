// swift-tools-version: 6.2
import PackageDescription

// swift-markdown is added when this package's real work starts (M1/M2).
let package = Package(
    name: "PreviewKit",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [
        .library(name: "PreviewKit", targets: ["PreviewKit"]),
    ],
    targets: [
        .target(name: "PreviewKit"),
        .testTarget(name: "PreviewKitTests", dependencies: ["PreviewKit"]),
    ]
)
