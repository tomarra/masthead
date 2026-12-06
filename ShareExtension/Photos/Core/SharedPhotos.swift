import CaptureKit
import CoreGraphics
import Foundation
import ImageIO
import MediaKit
import UniformTypeIdentifiers

/// One shared photo after MediaKit's pipeline: WebP, downscaled, metadata gone. The original is
/// never kept, only these bytes.
struct SharedPhoto: Identifiable, Sendable {
    let id = UUID()
    /// A bare `.webp` name from the photo's own name, unique among the shared photos.
    var filename: String
    let webP: Data
    let pixelWidth: Int
    let pixelHeight: Int
    let originalByteCount: Int
    let originalType: String?
    var alt = ""
    var caption = ""

    init(filename: String, processed: ProcessedImage) {
        self.filename = filename
        webP = processed.webPData
        pixelWidth = processed.pixelWidth
        pixelHeight = processed.pixelHeight
        originalByteCount = processed.originalByteCount
        originalType = processed.originalType
    }

    /// "4.8 MB HEIC → 410 KB WebP", as the app's image cards say it.
    var sizeSummary: String {
        let format = ByteCountFormatStyle(style: .file)
        let type = originalType.flatMap(UTType.init)?.preferredFilenameExtension?.uppercased() ?? "Image"
        return "\(originalByteCount.formatted(format)) \(type) → \(webP.count.formatted(format)) WebP"
    }
}

/// Where the shared photos go.
enum PhotoDestination: Hashable, Sendable {
    case newPost
    case newNote
    /// "Add to draft …": an existing local draft, from the app's `DraftList`.
    case draft(UUID)
}

enum SharedPhotos {
    /// Converts the image at `url` (an item provider's temporary copy) to site-ready WebP. Reads it
    /// from disk as ImageIO needs it and decodes only the downscaled size, so a 48 MP HEIC never
    /// sits in memory at full resolution. Everything it allocates is freed when it returns.
    static func convert(fileAt url: URL, maxLongEdge: Int = ImagePipeline.defaultMaxLongEdge) throws -> ProcessedImage {
        try autoreleasepool { try ImagePipeline.process(contentsOf: url, maxLongEdge: maxLongEdge) }
    }

    /// For providers with no file to hand over, such as an edited screenshot.
    static func convert(data: Data, maxLongEdge: Int = ImagePipeline.defaultMaxLongEdge) throws -> ProcessedImage {
        try autoreleasepool { try ImagePipeline.process(data, maxLongEdge: maxLongEdge) }
    }

    /// A free `.webp` filename from a shared item's suggested name (`IMG_1234` or `IMG_1234.HEIC`):
    /// only letters, digits, `-`, `_` and `.`, and not already in `taken`, ignoring case. The app
    /// keeps it as the site filename when it's free there too.
    static func filename(suggested: String?, taken: Set<String>) -> String {
        var stem = suggested ?? ""
        let ext = (stem as NSString).pathExtension.lowercased()
        if !ext.isEmpty, UTType(filenameExtension: ext)?.conforms(to: .image) == true {
            stem = (stem as NSString).deletingPathExtension
        }
        let cleaned = String(stem.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" })
        var base = cleaned.split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
        base = base.trimmingCharacters(in: CharacterSet(charactersIn: ".-_"))
        if base.isEmpty { base = "photo" }
        let lowered = Set(taken.map { $0.lowercased() })
        var candidate = "\(base).webp"
        var n = 2
        while lowered.contains(candidate.lowercased()) {
            candidate = "\(base)-\(n).webp"
            n += 1
        }
        return candidate
    }

    private static let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._")

    /// The capture to save and its image bytes, keyed by filename, for `CaptureStore.save`.
    ///
    /// A note has no title and, with no text, takes SiteKit's time slug (`1432`). "Add to draft …"
    /// is a `.post` capture with `appendTo` set, so it becomes a new post if that draft is gone.
    static func capture(
        for destination: PhotoDestination,
        title: String,
        text: String,
        photos: [SharedPhoto],
        now: Date = .now
    ) -> (capture: PendingCapture, images: [String: Data]) {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let images = photos.map { photo in
            PendingCapture.Image(
                filename: photo.filename,
                alt: photo.alt.trimmingCharacters(in: .whitespacesAndNewlines),
                caption: Self.nonEmpty(photo.caption)
            )
        }
        let capture = switch destination {
        case .newPost:
            PendingCapture(kind: .post, title: trimmedTitle.isEmpty ? nil : trimmedTitle, body: text, createdAt: now, images: images)
        case .newNote:
            PendingCapture(kind: .note, body: text, createdAt: now, images: images)
        case .draft(let id):
            PendingCapture(kind: .post, body: text, createdAt: now, images: images, appendTo: id)
        }
        var data: [String: Data] = [:]
        for photo in photos { data[photo.filename] = photo.webP }
        return (capture, data)
    }

    private static func nonEmpty(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// A small preview for the composer, decoded from the WebP at thumbnail size.
    static func thumbnail(of webP: Data, maxPixelSize: Int = 240) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(webP as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

extension SharedPhotos {
    enum LoadError: Error {
        case notAnImage
    }

    /// Loads one shared item and converts it, inside the provider's callback, so the system's
    /// temporary copy is read once and nothing but the WebP outlives the call. Call it for one
    /// item at a time: each conversion peaks at a few tens of megabytes, and the share extension
    /// has about 120. Runs on the caller's actor; the conversion itself runs on the provider's queue.
    nonisolated(nonsending) static func load(_ provider: NSItemProvider, maxLongEdge: Int = ImagePipeline.defaultMaxLongEdge) async throws -> ProcessedImage {
        let type = preferredType(among: provider.registeredContentTypes)
        do {
            return try await withCheckedThrowingContinuation { continuation in
                _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                    guard let url else { return continuation.resume(throwing: FileUnavailable(underlying: error)) }
                    continuation.resume(with: Result { try convert(fileAt: url, maxLongEdge: maxLongEdge) })
                }
            }
        } catch let unavailable as FileUnavailable {
            // Some apps share an image only as data, such as a screenshot straight from markup. Only
            // then: a file that failed to convert would fail the same way as data, after loading the
            // whole original (a 75 MB ProRAW, say) into the extension's ~120 MB.
            return try await withCheckedThrowingContinuation { continuation in
                _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, loadError in
                    guard let data else { return continuation.resume(throwing: loadError ?? unavailable.underlying ?? LoadError.notAnImage) }
                    continuation.resume(with: Result { try convert(data: data, maxLongEdge: maxLongEdge) })
                }
            }
        }
    }

    /// No file to read: the cue to ask for the data instead.
    private struct FileUnavailable: Error {
        let underlying: (any Error)?
    }

    /// The image type to read: a HEIC, JPEG or PNG rendition before RAW, which takes a full RAW
    /// render to decode at any size.
    static func preferredType(among types: [UTType]) -> UTType {
        let images = types.filter { $0.conforms(to: .image) }
        let ready: [UTType] = [.heic, .heif, .jpeg, .png]
        return images.first { type in ready.contains { type.conforms(to: $0) } }
            ?? images.first { !$0.conforms(to: .rawImage) }
            ?? images.first ?? .image
    }
}
