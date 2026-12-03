// swift-tools-version: 6.2
import PackageDescription

// The hand-off between the extensions (share, widget, App Intents) and the app. Foundation only:
// no UI, no network, no Keychain, so an extension can link it and stay small.
let package = Package(
    name: "CaptureKit",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [
        .library(name: "CaptureKit", targets: ["CaptureKit"]),
    ],
    targets: [
        .target(name: "CaptureKit"),
        .testTarget(name: "CaptureKitTests", dependencies: ["CaptureKit"]),
    ]
)
