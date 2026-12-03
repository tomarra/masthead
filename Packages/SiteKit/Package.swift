// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SiteKit",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [
        .library(name: "SiteKit", targets: ["SiteKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "6.0.0"),
    ],
    targets: [
        .target(
            name: "SiteKit",
            dependencies: ["Yams"]
        ),
        .testTarget(
            name: "SiteKitTests",
            dependencies: ["SiteKit"],
            path: "Tests",
            sources: ["SiteKitTests"],
            // A copy of the site's _posts/ and sitemap; refresh with scripts/update-site-fixtures.sh.
            // LinkReports: "Link Checker Report" issue bodies (see its README).
            resources: [.copy("Fixtures"), .copy("LinkReports")]
        ),
    ]
)
