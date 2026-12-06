import CaptureKit
import Foundation
import ImageIO
import MediaKit
import Testing
import UniformTypeIdentifiers

private final class BundleToken {}

@Suite("Photos share extension")
struct SharedPhotosTests {
    static let now = Date(timeIntervalSince1970: 1_796_329_920)

    /// MediaKit's 4032×3024 HEIC fixture with GPS, camera EXIF and orientation 6.
    static func fixtureURL() throws -> URL {
        try #require(Bundle(for: BundleToken.self).url(forResource: "gps-tagged", withExtension: "heic"))
    }

    static func properties(of data: Data) throws -> [CFString: Any] {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }

    @Test("A photo offering RAW and a rendition is read as the rendition")
    func prefersRendition() throws {
        let dng = try #require(UTType("com.adobe.raw-image"))
        #expect(SharedPhotos.preferredType(among: [dng, .heic]) == .heic)
        #expect(SharedPhotos.preferredType(among: [dng, .jpeg]) == .jpeg)
        #expect(SharedPhotos.preferredType(among: [.data, .png]) == .png)
        #expect(SharedPhotos.preferredType(among: [dng]) == dng)
        #expect(SharedPhotos.preferredType(among: [.data]) == .image)
    }

    @Test("A shared GPS-tagged HEIC becomes a saved WebP capture with no metadata")
    func sharedPhotoBecomesCapture() throws {
        let url = try Self.fixtureURL()
        #expect(try Self.properties(of: Data(contentsOf: url))[kCGImagePropertyGPSDictionary] != nil)

        let processed = try SharedPhotos.convert(fileAt: url)
        var photo = SharedPhoto(filename: SharedPhotos.filename(suggested: "IMG_0042.HEIC", taken: []), processed: processed)
        photo.alt = " Snow on the deck "
        photo.caption = "First snow"
        #expect(photo.filename == "IMG_0042.webp")
        #expect(photo.pixelWidth == 1800 && photo.pixelHeight == 2400)
        #expect(photo.sizeSummary.hasSuffix("WebP") && photo.sizeSummary.contains("HEIC"))

        let (capture, images) = SharedPhotos.capture(for: .newPost, title: "  Snow  ", text: "", photos: [photo], now: Self.now)
        let store = CaptureStore(directory: URL.temporaryDirectory.appending(path: "captures-\(UUID().uuidString)"))
        try store.save(capture, images: images)

        let saved = try #require(store.pending().first)
        #expect(saved.kind == .post && saved.title == "Snow" && saved.appendTo == nil)
        #expect(saved.images == [.init(filename: "IMG_0042.webp", alt: "Snow on the deck", caption: "First snow")])

        let webP = try store.imageData("IMG_0042.webp", for: saved.id)
        let chunks = try #require(WebPContainer.chunkIDs(in: webP))
        #expect(Set(chunks).isSubset(of: ["VP8 ", "VP8L", "VP8X", "ALPH"]), "chunks: \(chunks)")
        let props = try Self.properties(of: webP)
        #expect(props[kCGImagePropertyGPSDictionary] == nil)
        #expect(props[kCGImagePropertyTIFFDictionary] == nil)
        #expect((props[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] == nil)
        #expect(CGImageSourceGetType(try #require(CGImageSourceCreateWithData(webP as CFData, nil))) as String? == UTType.webP.identifier)
    }

    @Test("A photo shared as data, not a file, converts the same way")
    func sharedAsData() throws {
        let data = try Data(contentsOf: Self.fixtureURL())
        #expect(try SharedPhotos.convert(data: data).webPData == SharedPhotos.convert(fileAt: Self.fixtureURL()).webPData)
    }

    @Test("Loading from an item provider converts inside the provider's callback")
    func loadsFromItemProvider() async throws {
        let provider = try #require(NSItemProvider(contentsOf: Self.fixtureURL()))
        let processed = try await SharedPhotos.load(provider)
        #expect(processed.pixelWidth == 1800)
        #expect(try Self.properties(of: processed.webPData)[kCGImagePropertyGPSDictionary] == nil)
    }

    @Test("Something that isn't an image is refused")
    func notAnImage() async throws {
        let provider = NSItemProvider(item: Data("hello".utf8) as NSData, typeIdentifier: UTType.png.identifier)
        await #expect(throws: (any Error).self) { try await SharedPhotos.load(provider) }
    }

    @Test("A note with only photos has no title or text, so the app gives it the time slug")
    func note() throws {
        let photo = SharedPhoto(filename: "a.webp", processed: try SharedPhotos.convert(fileAt: Self.fixtureURL()))
        let (capture, images) = SharedPhotos.capture(for: .newNote, title: "ignored", text: "", photos: [photo], now: Self.now)
        #expect(capture.kind == .note && capture.title == nil && capture.body.isEmpty)
        #expect(capture.images == [.init(filename: "a.webp", alt: "", caption: nil)])
        #expect(images.keys.sorted() == ["a.webp"])
        #expect(capture.createdAt == Self.now)
    }

    @Test("Add to draft is a post capture pointing at the draft, so it can fall back to a new post")
    func addToDraft() throws {
        let target = UUID()
        let photo = SharedPhoto(filename: "a.webp", processed: try SharedPhotos.convert(fileAt: Self.fixtureURL()))
        let (capture, _) = SharedPhotos.capture(for: .draft(target), title: "ignored", text: "More:", photos: [photo])
        #expect(capture.appendTo == target)
        #expect(capture.kind == .post && capture.title == nil && capture.body == "More:")
    }

    @Test("Filenames come from the shared name, cleaned and unique")
    func filenames() {
        #expect(SharedPhotos.filename(suggested: "IMG_1234", taken: []) == "IMG_1234.webp")
        #expect(SharedPhotos.filename(suggested: "IMG_1234.HEIC", taken: ["img_1234.webp"]) == "IMG_1234-2.webp")
        #expect(SharedPhotos.filename(suggested: "Beach day (1).jpg", taken: []) == "Beach-day-1.webp")
        #expect(SharedPhotos.filename(suggested: "v1.2 notes", taken: []) == "v1.2-notes.webp")
        #expect(SharedPhotos.filename(suggested: nil, taken: ["photo.webp", "photo-2.webp"]) == "photo-3.webp")
        #expect(SharedPhotos.filename(suggested: "../..", taken: []) == "photo.webp")
    }
}
