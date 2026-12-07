import CaptureKit
import Foundation
import SiteKit
import SyncEngine
import Testing
@testable import Masthead

@MainActor
@Suite("Add to draft from the Photos extension")
struct AddToDraftImportTests {
    static let webp = CaptureImportTests.webp
    static let later = CaptureImportTests.captured.addingTimeInterval(3600)

    /// A saved post draft with some text and one image already.
    static func existingDraft(in drafts: Drafts) throws -> Draft.ID {
        let id = drafts.create(.post)
        drafts.setText("---\nlayout: post\ntitle: Trip\ndate: 2026-12-03\n---\n\nDay one.\n", for: id)
        drafts.flushSaves()
        return id
    }

    @Test("Images are appended to the draft's body in the site's form, and it syncs")
    func appends() async throws {
        let (drafts, github, store, captures) = CaptureImportTests.setup()
        let id = try Self.existingDraft(in: drafts)
        let before = try #require(drafts.draft(id))

        let capture = PendingCapture(kind: .post, body: "  Day two.  ", createdAt: Self.later, images: [
            .init(filename: "IMG_0042.webp", alt: "The lake", caption: "Calm water"),
            .init(filename: "IMG_0043.webp", alt: "Dinner"),
        ], appendTo: id)
        try captures.save(capture, images: ["IMG_0042.webp": Self.webp, "IMG_0043.webp": Self.webp])

        #expect(drafts.importCaptures() == [id])
        let after = try #require(drafts.draft(id))
        #expect(drafts.drafts.count == 1, "no new draft")
        #expect(after.text == before.text + """

            Day two.

            ![The lake]({{site.baseurl}}/images/posts/IMG_0042.webp)
            _Calm water_

            ![Dinner]({{site.baseurl}}/images/posts/IMG_0043.webp)

            """)
        #expect(after.images == before.images + ["IMG_0042.webp", "IMG_0043.webp"])
        #expect(after.imagesToCommit == ["IMG_0042.webp", "IMG_0043.webp"])
        #expect(store.loadAll().first { $0.id == id }?.text == after.text, "saved before the capture is removed")
        #expect(drafts.imageFiles(for: id)["IMG_0043.webp"].map { try? Data(contentsOf: $0) } == Self.webp)
        #expect(captures.pending().isEmpty)

        await drafts.syncAllDirty()
        let synced = try #require(drafts.draft(id))
        #expect(github.files(on: synced.branchName)["images/posts/IMG_0042.webp"] != nil)
        #expect(github.files(on: synced.branchName)[synced.path.repoPath] == after.text)
    }

    @Test("An image name the draft already uses gets a free one")
    func renamesClashes() throws {
        let (drafts, _, _, captures) = CaptureImportTests.setup()
        let id = try Self.existingDraft(in: drafts)
        let first = PendingCapture(kind: .post, images: [.init(filename: "Shot.webp", alt: "One")], appendTo: id)
        try captures.save(first, images: ["Shot.webp": Self.webp])
        drafts.importCaptures()
        let second = PendingCapture(kind: .post, images: [.init(filename: "Shot.webp", alt: "Two")], appendTo: id)
        try captures.save(second, images: ["Shot.webp": Self.webp])
        drafts.importCaptures()

        let draft = try #require(drafts.draft(id))
        #expect(draft.images == ["Shot.webp", "Shot-2.webp"])
        #expect(draft.body.hasSuffix("![One]({{site.baseurl}}/images/posts/Shot.webp)\n\n![Two]({{site.baseurl}}/images/posts/Shot-2.webp)\n"))
    }

    @Test("A capture the app quit before removing isn't appended a second time")
    func appendsOnce() throws {
        let (drafts, _, store, captures) = CaptureImportTests.setup()
        let id = try Self.existingDraft(in: drafts)
        let capture = PendingCapture(kind: .post, body: "Day two.", images: [.init(filename: "Lake.webp", alt: "Lake")], appendTo: id)
        try captures.save(capture, images: ["Lake.webp": Self.webp])
        #expect(drafts.importCaptures() == [id])
        let once = try #require(drafts.draft(id))
        #expect(once.appendedCaptures == [capture.id])

        // The draft was saved but the capture survived, as if the app quit in between.
        try captures.save(capture, images: ["Lake.webp": Self.webp])
        #expect(drafts.importCaptures().isEmpty)
        #expect(drafts.draft(id)?.text == once.text)
        #expect(drafts.draft(id)?.images == once.images)
        #expect(captures.pending().isEmpty, "the leftover capture is cleared")
        #expect(store.loadAll().first { $0.id == id }?.appendedCaptures == [capture.id], "saved with the draft")
    }

    @Test("When the draft is gone, the photos become a new post instead")
    func fallsBackToNewPost() throws {
        let (drafts, _, _, captures) = CaptureImportTests.setup()
        let capture = PendingCapture(kind: .note, createdAt: CaptureImportTests.captured,
                                     images: [.init(filename: "IMG_0042.webp", alt: "The lake")], appendTo: UUID())
        try captures.save(capture, images: ["IMG_0042.webp": Self.webp])

        #expect(drafts.importCaptures() == [capture.id])
        let draft = try #require(drafts.draft(capture.id))
        #expect(draft.layout == .post)
        #expect(draft.body == "\n![The lake]({{site.baseurl}}/images/posts/IMG_0042.webp)\n")
        #expect(draft.images == ["IMG_0042.webp"])
        #expect(captures.pending().isEmpty)
    }

    @Test("A missing image leaves the draft and the capture as they were")
    func failedAppend() throws {
        let (drafts, _, store, captures) = CaptureImportTests.setup()
        let id = try Self.existingDraft(in: drafts)
        let before = try #require(drafts.draft(id))
        let capture = PendingCapture(kind: .post, createdAt: Self.later,
                                     images: [.init(filename: "a.webp"), .init(filename: "b.webp")], appendTo: id)
        try captures.save(capture, images: ["a.webp": Self.webp, "b.webp": Self.webp])
        try FileManager.default.removeItem(at: captures.directory.appending(path: "\(capture.id.uuidString)/b.webp"))

        #expect(drafts.importCaptures().isEmpty)
        #expect(drafts.draft(id) == before)
        #expect(store.loadAll().first { $0.id == id } == before)
        #expect(captures.pending() == [capture])
        #expect(drafts.captureProblem != nil)
    }

    @Test("A capture from before appendTo existed still imports as a new draft")
    func oldCapture() throws {
        let (drafts, _, _, captures) = CaptureImportTests.setup()
        let id = UUID()
        let folder = captures.directory.appending(path: id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"id":"\#(id.uuidString)","kind":"note","body":"Old","created_at":"2026-12-03T20:32:00Z","images":[],"tags":[]}"#.utf8)
            .write(to: folder.appending(path: "capture.json"))
        #expect(drafts.importCaptures() == [id])
        #expect(drafts.draft(id)?.layout == .micro)
    }

    @Test("The app keeps the shared draft list current, newest first, without published drafts")
    func writesDraftList() async throws {
        let list = DraftList(url: URL.temporaryDirectory.appending(path: "group-\(UUID().uuidString)/drafts.json"))
        let store = DraftStore(directory: URL.temporaryDirectory.appending(path: "drafts-\(UUID().uuidString)"))
        let clock = Clock(CaptureImportTests.captured)
        let older = Draft.new(layout: .micro, now: clock.now)
        try store.save(older)

        let drafts = Drafts(store: store, remote: InMemoryGitHub(), draftList: list, saveDelay: .milliseconds(10),
                            live: StubLive(), build: nil, now: { clock.now })
        #expect(list.read().map(\.id) == [older.id], "written at launch")
        #expect(list.read().first?.kind == .note)

        clock.now = Self.later
        let id = drafts.create(.linkPost)
        drafts.setText("---\nlayout: link_post\ntitle: A Link\nlink_url: https://example.com\ndate: 2026-12-03\n---\n\nWorth reading.\n", for: id)
        drafts.flushSaves()
        let summaries = list.read()
        #expect(summaries.map(\.id) == [id, older.id])
        #expect(summaries.first?.kind == .linkPost)
        #expect(summaries.first?.title == "A Link")
        #expect(summaries.first?.updatedAt == Self.later)

        // Changes outside flushSaves, such as a delete, are written after the save delay.
        await drafts.delete(older.id)
        try await Task.sleep(for: .milliseconds(200))
        #expect(list.read().map(\.id) == [id])
    }
}

/// A test clock the drafts' `now` closure reads.
private final class Clock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}
