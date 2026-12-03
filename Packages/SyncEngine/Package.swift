// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SyncEngine",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [
        .library(name: "SyncEngine", targets: ["SyncEngine"]),
    ],
    dependencies: [
        .package(path: "../SiteKit"),
        .package(path: "../GitHubKit"),
    ],
    targets: [
        .target(name: "SyncEngine", dependencies: ["SiteKit", "GitHubKit"]),
        .testTarget(name: "SyncEngineTests", dependencies: ["SyncEngine"], resources: [.copy("Fixtures")]),
    ]
)
