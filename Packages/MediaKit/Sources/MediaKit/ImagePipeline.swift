import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What an image is, which decides the WebP quality the site's pre-commit hook uses.
public enum ImageKind: Sendable, Equatable {
    /// JPEG, HEIC and other camera formats.
    case photo
    /// PNG and other lossless sources, usually screenshots.
    case screenshot

    /// WebP quality, matching the site's pre-commit hook.
    public var webPQuality: Float {
        switch self {
        case .photo: 82
        case .screenshot: 88
        }
    }

    init(sourceType: String?) {
        guard let sourceType, let type = UTType(sourceType) else {
            self = .photo
            return
        }
        self = type.conforms(to: .png) || type.conforms(to: .gif) || type.conforms(to: .bmp) ? .screenshot : .photo
    }
}

public struct ProcessedImage: Sendable {
    /// The encoded WebP file. Holds pixels only: no EXIF, GPS, XMP or ICC chunk.
    public let webPData: Data
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let kind: ImageKind
    public let originalByteCount: Int
    /// The source's uniform type identifier, such as `public.heic`.
    public let originalType: String?
}

public enum ImagePipelineError: Error, Equatable {
    case unreadableImage
    case renderFailed
    case encodeFailed
}

/// Turns any image ImageIO can read into a site-ready WebP: oriented, sRGB, downscaled, metadata-free.
public enum ImagePipeline {
    public static let defaultMaxLongEdge = 2400

    public static func process(_ data: Data, maxLongEdge: Int = defaultMaxLongEdge) throws -> ProcessedImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { throw ImagePipelineError.unreadableImage }
        return try process(source, originalByteCount: data.count, maxLongEdge: maxLongEdge)
    }

    /// Like `process(_:maxLongEdge:)`, but reads the file as ImageIO needs it instead of loading it
    /// whole first, so a share extension never holds the original's bytes as well as its pixels.
    /// Only the downscaled image is ever decoded.
    public static func process(contentsOf url: URL, maxLongEdge: Int = defaultMaxLongEdge) throws -> ProcessedImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { throw ImagePipelineError.unreadableImage }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return try process(source, originalByteCount: size, maxLongEdge: maxLongEdge)
    }

    private static func process(_ source: CGImageSource, originalByteCount: Int, maxLongEdge: Int) throws -> ProcessedImage {
        guard CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { throw ImagePipelineError.unreadableImage }

        let sourceType = CGImageSourceGetType(source) as String?
        let kind = ImageKind(sourceType: sourceType)

        // The thumbnail API applies EXIF orientation and downscales in one decode, and never upscales
        // when the target size is clamped to the source's own long edge.
        let targetLongEdge = min(maxLongEdge, max(width, height))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: targetLongEdge,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        // Scoped so the decoded image is freed before libwebp allocates its own buffers.
        let pixels = try autoreleasepool { () throws -> SRGBPixels in
            guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                throw ImagePipelineError.unreadableImage
            }
            return try SRGBPixels(decoded)
        }
        let webP = try WebPEncoder.encode(pixels, quality: kind.webPQuality)
        return ProcessedImage(
            webPData: webP,
            pixelWidth: pixels.width,
            pixelHeight: pixels.height,
            kind: kind,
            originalByteCount: originalByteCount,
            originalType: sourceType
        )
    }
}

/// 8-bit sRGB RGBA pixels, not premultiplied, as libwebp expects.
struct SRGBPixels {
    static let bandHeight = 128

    let width: Int
    let height: Int
    let bytesPerRow: Int
    var rgba: [UInt8]

    init(_ image: CGImage) throws {
        width = image.width
        height = image.height
        bytesPerRow = width * 4
        rgba = [UInt8](repeating: 0, count: bytesPerRow * height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw ImagePipelineError.renderFailed }

        // Core Graphics only renders premultiplied RGBA; undo that below for any translucent pixels.
        // Drawn a band of rows at a time: converting a whole Display P3 photo to sRGB in one draw
        // takes a temporary copy twice its size, which a share extension can't afford. The pixels
        // come out the same either way.
        let (width, height, bytesPerRow) = (width, height, bytesPerRow)
        let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let base = buffer.baseAddress else { return false }
            var top = 0
            while top < height {
                let rows = min(Self.bandHeight, height - top)
                let ok = autoreleasepool { () -> Bool in
                    guard let band = image.cropping(to: CGRect(x: 0, y: top, width: width, height: rows)),
                          let context = CGContext(
                              data: base + top * bytesPerRow, width: width, height: rows, bitsPerComponent: 8,
                              bytesPerRow: bytesPerRow, space: space,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                          ) else { return false }
                    context.interpolationQuality = .high
                    context.draw(band, in: CGRect(x: 0, y: 0, width: width, height: rows))
                    return true
                }
                guard ok else { return false }
                top += rows
            }
            return true
        }
        guard drawn else { throw ImagePipelineError.renderFailed }

        let hasAlpha = switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: false
        default: true
        }
        if hasAlpha { unpremultiply() }
    }

    private mutating func unpremultiply() {
        rgba.withUnsafeMutableBufferPointer { p in
            var i = 0
            while i < p.count {
                let a = Int(p[i + 3])
                if a != 0 && a != 255 {
                    for c in 0..<3 {
                        p[i + c] = UInt8(min(255, (Int(p[i + c]) * 255 + a / 2) / a))
                    }
                }
                i += 4
            }
        }
    }
}
