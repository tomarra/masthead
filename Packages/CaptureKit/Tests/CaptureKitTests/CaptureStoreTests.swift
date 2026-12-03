import Foundation
import Testing
@testable import CaptureKit

/// The smallest thing that passes the WebP check.
func webp(_ tag: String = "") -> Data {
    Data("RIFF\0\0\0\0WEBPVP8 \(tag)".utf8)
}

func tempStore() -> CaptureStore {
    CaptureStore(directory: URL.temporaryDirectory.appending(path: "captures-\(UUID().uuidString)", directoryHint: .isDirectory))
}

@Suite("Capture store")
struct CaptureStoreTests {
    static let date = Date(timeIntervalSince1970: 1_796_000_000)

    @Test("A capture and its images round-trip")
    func roundTrip() throws {
        let store = tempStore()
        let capture = PendingCapture(
            kind: .linkPost, title: "A Page", linkURL: "https://example.com/a", body: "> Quoted\n\nMy take.",
            tags: ["apple", "software"], createdAt: Self.date,
            images: [.init(filename: "Shot.webp", alt: "A screenshot", caption: "Look")]
        )
        try store.save(capture, images: ["Shot.webp": webp("shot")])
        #expect(store.pending() == [capture])
        #expect(try store.imageData("Shot.webp", for: capture.id) == webp("shot"))

        try store.remove(capture.id)
        #expect(store.pending().isEmpty)
        // Removing again is fine: another process may have got there first.
        try store.remove(capture.id)
    }

    @Test("The manifest uses snake_case keys and ISO 8601 dates")
    func manifest() throws {
        let store = tempStore()
        let capture = PendingCapture(kind: .note, body: "Hi", createdAt: Self.date)
        try store.save(capture, images: [:])
        let text = try String(contentsOf: store.directory.appending(path: "\(capture.id.uuidString)/capture.json"), encoding: .utf8)
        #expect(text.contains("\"created_at\" : \"2026-11-30T"))
        #expect(text.contains("\"kind\" : \"note\""))
    }

    @Test("A manifest without optional fields decodes")
    func minimalManifest() throws {
        let store = tempStore()
        let id = UUID()
        let folder = store.directory.appending(path: id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"id":"\#(id.uuidString)","kind":"post","created_at":"2026-12-03T12:00:00Z","future_field":1}"#.utf8)
            .write(to: folder.appending(path: "capture.json"))
        let capture = try #require(store.pending().first)
        #expect(capture.id == id)
        #expect(capture.body.isEmpty && capture.tags.isEmpty && capture.images.isEmpty)
    }

    @Test("Bad image files are refused before anything is written")
    func validation() throws {
        let store = tempStore()
        func save(_ names: [String], _ data: [String: Data]) throws {
            try store.save(PendingCapture(kind: .post, images: names.map { .init(filename: $0) }), images: data)
        }
        #expect(throws: CaptureStore.Problem.invalidImageFilename("../x.webp")) { try save(["../x.webp"], ["../x.webp": webp()]) }
        #expect(throws: CaptureStore.Problem.invalidImageFilename("photo.jpg")) { try save(["photo.jpg"], ["photo.jpg": webp()]) }
        #expect(throws: CaptureStore.Problem.invalidImageFilename("A.webp")) { try save(["a.webp", "A.webp"], ["a.webp": webp(), "A.webp": webp()]) }
        #expect(throws: CaptureStore.Problem.imagesDontMatch) { try save(["a.webp"], [:]) }
        #expect(throws: CaptureStore.Problem.imagesDontMatch) { try save([], ["a.webp": webp()]) }
        #expect(throws: CaptureStore.Problem.notWebP("a.webp")) { try save(["a.webp"], ["a.webp": Data("\u{89}PNG".utf8)]) }
        #expect(store.pending().isEmpty)
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: store.directory.appending(path: ".staging").path())) ?? []
        #expect(leftovers.isEmpty)
    }

    @Test("Saving the same id again replaces the capture")
    func replace() throws {
        let store = tempStore()
        var capture = PendingCapture(kind: .note, body: "First", createdAt: Self.date)
        try store.save(capture, images: [:])
        capture.body = "Second"
        try store.save(capture, images: [:])
        #expect(store.pending().map(\.body) == ["Second"])
    }

    @Test("Lists oldest first and ignores folders that aren't captures")
    func listing() throws {
        let store = tempStore()
        let later = PendingCapture(kind: .note, body: "Later", createdAt: Self.date.addingTimeInterval(60))
        let earlier = PendingCapture(kind: .note, body: "Earlier", createdAt: Self.date)
        try store.save(later, images: [:])
        try store.save(earlier, images: [:])
        try FileManager.default.createDirectory(at: store.directory.appending(path: "not-a-uuid"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: store.directory.appending(path: UUID().uuidString), withIntermediateDirectories: true)
        #expect(store.pending().map(\.body) == ["Earlier", "Later"])
    }

    @Test("Concurrent saves, lists and removes only ever see whole captures")
    func concurrency() async throws {
        let store = tempStore()
        let count = 40
        let captures = (0..<count).map { i in
            PendingCapture(kind: .post, title: "Post \(i)", body: String(repeating: "word ", count: 2000),
                           createdAt: Self.date.addingTimeInterval(Double(i)),
                           images: [.init(filename: "a.webp"), .init(filename: "b.webp")])
        }
        let removed = try await withThrowingTaskGroup(of: Int.self) { group in
            for capture in captures {
                group.addTask {
                    try store.save(capture, images: ["a.webp": webp(capture.title!), "b.webp": webp(capture.title!)])
                    return 0
                }
            }
            // Readers race the writers: everything they see must be complete, with its images.
            for _ in 0..<8 {
                group.addTask {
                    var removed = 0
                    for _ in 0..<20 {
                        for capture in store.pending() {
                            #expect(captures.contains(capture))
                            if let data = try? store.imageData("b.webp", for: capture.id) {
                                #expect(data == webp(capture.title!))
                            } else {
                                // Only because another reader removed it meanwhile.
                                #expect(!store.pending().contains(capture))
                            }
                            if capture.createdAt < Self.date.addingTimeInterval(10) {
                                try store.remove(capture.id)
                                removed += 1
                            }
                        }
                    }
                    return removed
                }
            }
            return try await group.reduce(0, +)
        }
        let left = store.pending()
        #expect(left.allSatisfy { captures.contains($0) })
        #expect(left.count >= count - 10)
        #expect(removed >= 0)
        for capture in left { try store.remove(capture.id) }
        #expect(store.pending().isEmpty)
    }

    @Test("Saving posts the Darwin notification")
    func notification() async throws {
        let store = tempStore()
        let changes = CaptureNotifications.changes()
        let heard = Task {
            for await _ in changes { return true }
            return false
        }
        // Let the observer register before saving.
        try await Task.sleep(for: .milliseconds(50))
        try store.save(PendingCapture(kind: .note, body: "Ping"), images: [:])
        let timeout = Task {
            try await Task.sleep(for: .seconds(5))
            heard.cancel()
        }
        #expect(await heard.value)
        timeout.cancel()
    }
}

@Suite("masthead:// links")
struct MastheadLinkTests {
    @Test("Links round-trip through their URL")
    func roundTrip() {
        let id = UUID()
        for link in [MastheadLink.draft(id), .new(.note), .new(.post), .new(.linkPost)] {
            #expect(MastheadLink(url: link.url) == link)
        }
        #expect(MastheadLink.new(.note).url.absoluteString == "masthead://new/note")
        #expect(MastheadLink.draft(id).url.absoluteString == "masthead://draft/\(id.uuidString)")
    }

    @Test("Other URLs aren't links")
    func rejects() {
        for text in ["https://draft/x", "masthead://draft/nope", "masthead://new/essay", "masthead://other/note",
                     "masthead://new", "masthead://new/note/extra"] {
            #expect(MastheadLink(url: URL(string: text)!) == nil, "\(text)")
        }
    }
}
