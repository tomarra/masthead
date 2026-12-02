// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MediaKit",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [
        .library(name: "MediaKit", targets: ["MediaKit"]),
    ],
    targets: [
        // libwebp v1.5.0, vendored unmodified. See Sources/CWebP/VENDORED.md.
        .target(
            name: "CWebP",
            exclude: ["COPYING", "PATENTS", "VENDORED.md"],
            sources: ["src/dec", "src/dsp", "src/enc", "src/utils", "sharpyuv"],
            publicHeadersPath: "src/webp",
            cSettings: [
                .headerSearchPath("."),
                // Debug-built libwebp takes seconds per photo; optimize it even in Debug.
                .unsafeFlags(["-O2"], .when(configuration: .debug)),
            ]
        ),
        .target(
            name: "MediaKit",
            dependencies: ["CWebP"]
        ),
        .testTarget(
            name: "MediaKitTests",
            dependencies: ["MediaKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
