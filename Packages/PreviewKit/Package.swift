// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PreviewKit",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [
        .library(name: "PreviewKit", targets: ["PreviewKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", from: "0.9.0"),
        .package(path: "../SiteKit"),
    ],
    targets: [
        .target(
            name: "PreviewKit",
            dependencies: [
                .product(name: "Markdown", package: "swift-markdown"),
                "SiteKit",
            ]
        ),
        .testTarget(
            name: "PreviewKitTests",
            dependencies: ["PreviewKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
