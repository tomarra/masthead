// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "GitHubKit",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [
        .library(name: "GitHubKit", targets: ["GitHubKit"]),
    ],
    targets: [
        .target(name: "GitHubKit"),
        .testTarget(
            name: "GitHubKitTests",
            dependencies: ["GitHubKit"],
            resources: [.copy("Recordings")]
        ),
    ]
)
