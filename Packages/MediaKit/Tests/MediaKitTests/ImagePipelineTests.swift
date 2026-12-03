import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import MediaKit

@Suite("Image pipeline")
struct ImagePipelineTests {
    /// A 4032×3024 HEIC like an iPhone photo: GPS, camera EXIF, and orientation 6 (rotate 90° to display).
    static func gpsTaggedHEIC() throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "gps-tagged", withExtension: "heic", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    @Test("The HEIC fixture really carries GPS and camera metadata")
    func fixtureHasMetadata() throws {
        let props = try Self.properties(of: Self.gpsTaggedHEIC())
        let gps = try #require(props[kCGImagePropertyGPSDictionary] as? [CFString: Any])
        #expect(gps[kCGImagePropertyGPSLatitude] != nil)
        #expect(props[kCGImagePropertyOrientation] as? Int == 6)
        #expect((props[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] != nil)
    }

    @Test("A GPS-tagged HEIC comes out as WebP with no metadata")
    func stripsMetadata() throws {
        let input = try Self.gpsTaggedHEIC()
        let result = try ImagePipeline.process(input)

        // Only image-data chunks: no EXIF, XMP or ICCP.
        let chunks = try #require(WebPContainer.chunkIDs(in: result.webPData))
        #expect(Set(chunks).isSubset(of: ["VP8 ", "VP8L", "VP8X", "ALPH"]), "chunks: \(chunks)")
        #expect(!chunks.contains("EXIF") && !chunks.contains("XMP ") && !chunks.contains("ICCP"))

        // And ImageIO, reading it back, finds nothing either.
        let props = try Self.properties(of: result.webPData)
        #expect(props[kCGImagePropertyGPSDictionary] == nil)
        #expect(props[kCGImagePropertyTIFFDictionary] == nil)
        #expect((props[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] == nil)
        #expect((props[kCGImagePropertyOrientation] as? Int ?? 1) == 1)

        #expect(result.kind == .photo)
        #expect(result.originalType == UTType.heic.identifier)
        #expect(result.webPData.count < input.count * 4, "a 2400 px WebP shouldn't balloon")
    }

    @Test("Reading from a file gives the same metadata-free WebP as reading its bytes")
    func processesFile() throws {
        let url = try #require(Bundle.module.url(forResource: "gps-tagged", withExtension: "heic", subdirectory: "Fixtures"))
        let fromFile = try ImagePipeline.process(contentsOf: url)
        let fromData = try ImagePipeline.process(Self.gpsTaggedHEIC())
        // Same image, not same bytes: ImageIO may decode HEIC a little differently from a URL than
        // from data (the iOS simulator decodes HEVC in software), so compare pixels within tolerance.
        #expect(fromFile.pixelWidth == fromData.pixelWidth && fromFile.pixelHeight == fromData.pixelHeight)
        let difference = try Self.meanAbsoluteDifference(Self.decode(fromFile.webPData), Self.decode(fromData.webPData))
        #expect(difference < 1.0, "mean per-channel difference \(difference)")
        #expect(fromFile.originalByteCount == fromData.originalByteCount)
        #expect(fromFile.originalType == UTType.heic.identifier)
        #expect(try Self.properties(of: fromFile.webPData)[kCGImagePropertyGPSDictionary] == nil)

        let missing = URL.temporaryDirectory.appending(path: "missing-\(UUID().uuidString).heic")
        #expect(throws: ImagePipelineError.unreadableImage) { try ImagePipeline.process(contentsOf: missing) }
    }

    @Test("Orientation is applied and the long edge is capped at 2400 px")
    func orientsAndDownscales() throws {
        let result = try ImagePipeline.process(Self.gpsTaggedHEIC())
        // 4032×3024 landscape pixels with orientation 6 display as portrait.
        #expect(result.pixelWidth == 1800)
        #expect(result.pixelHeight == 2400)

        let decoded = try Self.decode(result.webPData)
        #expect(decoded.width == 1800 && decoded.height == 2400)
    }

    @Test("Small images are never upscaled")
    func noUpscale() throws {
        let png = try Self.makeImage(width: 640, height: 480, type: .png, opaque: true)
        let result = try ImagePipeline.process(png)
        #expect(result.pixelWidth == 640 && result.pixelHeight == 480)
    }

    @Test("The long-edge cap is adjustable")
    func customCap() throws {
        let result = try ImagePipeline.process(Self.gpsTaggedHEIC(), maxLongEdge: 1200)
        #expect(max(result.pixelWidth, result.pixelHeight) == 1200)
    }

    @Test("PNGs are screenshots at quality 88; camera formats are photos at 82")
    func qualityByKind() throws {
        #expect(ImageKind.photo.webPQuality == 82)
        #expect(ImageKind.screenshot.webPQuality == 88)
        let png = try ImagePipeline.process(Self.makeImage(width: 300, height: 200, type: .png, opaque: true))
        #expect(png.kind == .screenshot)
        let jpeg = try ImagePipeline.process(Self.makeImage(width: 300, height: 200, type: .jpeg, opaque: true))
        #expect(jpeg.kind == .photo)
    }

    @Test("Transparency survives; opaque images get no alpha chunk")
    func alpha() throws {
        let clear = try ImagePipeline.process(Self.makeImage(width: 200, height: 200, type: .png, opaque: false))
        #expect(WebPContainer.chunkIDs(in: clear.webPData)?.contains("ALPH") == true)
        let decoded = try Self.decode(clear.webPData)
        #expect(decoded.alphaInfo != .none && decoded.alphaInfo != .noneSkipLast)

        let opaque = try ImagePipeline.process(Self.makeImage(width: 200, height: 200, type: .png, opaque: true))
        #expect(WebPContainer.chunkIDs(in: opaque.webPData) == ["VP8 "])
    }

    @Test("Garbage input throws")
    func unreadable() {
        #expect(throws: ImagePipelineError.unreadableImage) {
            try ImagePipeline.process(Data("not an image".utf8))
        }
    }

    @Test("The chunk reader rejects non-WebP data")
    func chunkReader() {
        #expect(WebPContainer.chunkIDs(in: Data("RIFF....WAVE".utf8)) == nil)
        #expect(WebPContainer.chunkIDs(in: Data()) == nil)
    }

    // MARK: Helpers

    static func properties(of data: Data) throws -> [CFString: Any] {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }

    /// Mean absolute difference per 8-bit channel between two images of the same size, drawn as sRGB RGBA.
    static func meanAbsoluteDifference(_ a: CGImage, _ b: CGImage) throws -> Double {
        try #require(a.width == b.width && a.height == b.height)
        func pixels(_ image: CGImage) throws -> [UInt8] {
            var buffer = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            try buffer.withUnsafeMutableBytes { raw in
                let context = try #require(CGContext(
                    data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ))
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            return buffer
        }
        let (pa, pb) = (try pixels(a), try pixels(b))
        var total = 0
        for i in pa.indices { total += abs(Int(pa[i]) - Int(pb[i])) }
        return Double(total) / Double(pa.count)
    }

    static func decode(_ data: Data) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.webP.identifier)
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    static func makeImage(width: Int, height: Int, type: UTType, opaque: Bool) throws -> Data {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: alpha.rawValue
        ))
        if !opaque { context.clear(CGRect(x: 0, y: 0, width: width, height: height)) }
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: opaque ? 1 : 0.5))
        context.fill(CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        let image = try #require(context.makeImage())

        let out = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest))
        return out as Data
    }
}
