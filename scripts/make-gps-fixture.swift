// Regenerates Packages/MediaKit/Tests/MediaKitTests/Fixtures/gps-tagged.heic:
// a 4032×3024 synthetic HEIC with GPS (Apple Park, a public landmark), camera EXIF and orientation 6.
//   swift scripts/make-gps-fixture.swift Packages/MediaKit/Tests/MediaKitTests/Fixtures/gps-tagged.heic
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let w = 4032, h = 3024
let space = CGColorSpace(name: CGColorSpace.displayP3)!
let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let gradient = CGGradient(colorsSpace: space, colors: [
    CGColor(red: 0.1, green: 0.4, blue: 0.8, alpha: 1), CGColor(red: 0.95, green: 0.7, blue: 0.2, alpha: 1),
] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: w, y: h), options: [])
ctx.setFillColor(CGColor(red: 0.9, green: 0.1, blue: 0.2, alpha: 1))
ctx.fillEllipse(in: CGRect(x: 300, y: 300, width: 900, height: 900))

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.heic.identifier as CFString, 1, nil)!
let properties: [CFString: Any] = [
    kCGImageDestinationLossyCompressionQuality: 0.3,
    kCGImagePropertyOrientation: 6,
    kCGImagePropertyGPSDictionary: [
        kCGImagePropertyGPSLatitude: 37.3349, kCGImagePropertyGPSLatitudeRef: "N",
        kCGImagePropertyGPSLongitude: 122.0090, kCGImagePropertyGPSLongitudeRef: "W",
        kCGImagePropertyGPSAltitude: 30.0,
    ],
    kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Apple", kCGImagePropertyTIFFModel: "Test Camera"],
    kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:01:01 12:00:00"],
]
CGImageDestinationAddImage(dest, ctx.makeImage()!, properties as CFDictionary)
precondition(CGImageDestinationFinalize(dest))
