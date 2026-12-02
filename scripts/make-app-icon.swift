// Draws the placeholder app icon: a white serif "M" on the accent purple.
// Replace with a real icon later.
//   swift scripts/make-app-icon.swift Masthead/Assets.xcassets/AppIcon.appiconset
import AppKit
import CoreGraphics
import CoreText

let dir = URL(fileURLWithPath: CommandLine.arguments[1])

func render(_ px: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    // Opaque: App Store Connect rejects iOS icons with an alpha channel.
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(CGColor(srgbRed: 0.310, green: 0.243, blue: 0.902, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: px, height: px))

    let size = CGFloat(px) * 0.62
    let font = CTFontCreateWithName("Georgia-Bold" as CFString, size, nil)
    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: CGColor(gray: 1, alpha: 1)]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: "M", attributes: attributes))
    let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    ctx.textPosition = CGPoint(x: (CGFloat(px) - bounds.width) / 2 - bounds.minX,
                               y: (CGFloat(px) - bounds.height) / 2 - bounds.minY)
    CTLineDraw(line, ctx)

    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

var images: [[String: String]] = [["filename": "icon-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"]]
try render(1024).write(to: dir.appending(path: "icon-1024.png"))
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon-mac-\(points)@\(scale)x.png"
        try render(points * scale).write(to: dir.appending(path: name))
        images.append(["filename": name, "idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)"])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: dir.appending(path: "Contents.json"))
