import Foundation
import Testing
@testable import CaptureKit

@Suite("Add to draft")
struct AppendAndDraftListTests {
    static let date = Date(timeIntervalSince1970: 1_796_000_000)

    @Test("appendTo round-trips as append_to")
    func appendToRoundTrips() throws {
        let store = tempStore()
        let target = UUID()
        let capture = PendingCapture(kind: .post, createdAt: Self.date,
                                     images: [.init(filename: "a.webp", alt: "A")], appendTo: target)
        try store.save(capture, images: ["a.webp": webp()])
        let text = try String(contentsOf: store.directory.appending(path: "\(capture.id.uuidString)/capture.json"), encoding: .utf8)
        #expect(text.contains("\"append_to\" : \"\(target.uuidString)\""))
        #expect(store.pending().first?.appendTo == target)
    }

    @Test("A capture without appendTo writes no key, and one written before it existed still decodes")
    func oldCapturesDecode() throws {
        let store = tempStore()
        let capture = PendingCapture(kind: .note, body: "Hi", createdAt: Self.date)
        try store.save(capture, images: [:])
        let text = try String(contentsOf: store.directory.appending(path: "\(capture.id.uuidString)/capture.json"), encoding: .utf8)
        #expect(!text.contains("append_to"))

        // A manifest exactly as the first CaptureKit wrote it.
        let id = UUID()
        let folder = store.directory.appending(path: id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("""
            {
              "body" : "",
              "created_at" : "2026-12-03T12:00:00Z",
              "id" : "\(id.uuidString)",
              "images" : [{ "alt" : "Snow", "caption" : "First snow", "filename" : "Snow.webp" }],
              "kind" : "note",
              "tags" : [ ]
            }
            """.utf8).write(to: folder.appending(path: "capture.json"))
        try webp().write(to: folder.appending(path: "Snow.webp"))
        let old = try #require(store.pending().first { $0.id == id })
        #expect(old.appendTo == nil)
        #expect(old.images == [.init(filename: "Snow.webp", alt: "Snow", caption: "First snow")])
    }

    @Test("The draft list round-trips, newest first")
    func draftListRoundTrip() throws {
        let list = DraftList(url: URL.temporaryDirectory.appending(path: "group-\(UUID().uuidString)/drafts.json"))
        #expect(list.read().isEmpty)
        let older = DraftSummary(id: UUID(), title: "Older", kind: .post, updatedAt: Self.date)
        let newer = DraftSummary(id: UUID(), title: nil, kind: .note, updatedAt: Self.date.addingTimeInterval(60))
        try list.write([older, newer])
        #expect(list.read() == [newer, older])

        let text = try String(contentsOf: list.url, encoding: .utf8)
        #expect(text.contains("\"updated_at\" : \"2026-11-30T"))

        try list.write([])
        #expect(list.read().isEmpty)
    }

    @Test("An entry the extension can't read is skipped, not the whole list")
    func draftListIsLenient() throws {
        let list = DraftList(url: URL.temporaryDirectory.appending(path: "group-\(UUID().uuidString)/drafts.json"))
        try FileManager.default.createDirectory(at: list.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let id = UUID()
        try Data("""
            [
              { "id" : "\(UUID().uuidString)", "kind" : "video", "updated_at" : "2026-12-03T12:00:00Z" },
              { "id" : "\(id.uuidString)", "kind" : "link_post", "title" : "Read", "updated_at" : "2026-12-03T11:00:00Z" }
            ]
            """.utf8).write(to: list.url)
        #expect(list.read().map(\.id) == [id])

        try Data("not json".utf8).write(to: list.url)
        #expect(list.read().isEmpty)
    }
}
