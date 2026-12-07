import CaptureKit
import Foundation
import SiteKit
import SyncEngine
import Testing
@testable import Masthead

@MainActor
@Suite("Captures from the extensions")
struct CaptureImportTests {
    /// 2026-12-03 14:32 in Chicago, the site's timezone.
    static let captured = Date(timeIntervalSince1970: 1_796_329_920)
    static let webp = Data("RIFF\0\0\0\0WEBPVP8 bytes".utf8)

    static func setup(draftDirectory: URL? = nil) -> (Drafts, InMemoryGitHub, DraftStore, CaptureStore) {
        let captures = CaptureStore(directory: URL.temporaryDirectory.appending(path: "captures-\(UUID().uuidString)"))
        let store = DraftStore(directory: draftDirectory ?? URL.temporaryDirectory.appending(path: "drafts-\(UUID().uuidString)"))
        let github = InMemoryGitHub()
        let drafts = Drafts(store: store, remote: github, captures: captures, saveDelay: .milliseconds(10),
                            live: StubLive(), build: nil)
        return (drafts, github, store, captures)
    }

    @Test("A link capture becomes a saved draft in the house style, then syncs to a draft PR")
    func linkPost() async throws {
        let (drafts, github, store, captures) = Self.setup()
        let capture = PendingCapture(kind: .linkPost, title: " A Good Read ", linkURL: "https://example.com/read",
                                     body: "\n> The quote.\n\nMy take.\n\n", tags: ["Apple", "apple", "Software Dev"],
                                     createdAt: Self.captured)
        try captures.save(capture, images: [:])

        #expect(drafts.importCaptures() == [capture.id])
        let draft = try #require(drafts.draft(capture.id))
        #expect(draft.text == """
            ---
            layout: link_post
            title: A Good Read
            link_url: https://example.com/read
            date: 2026-12-03
            tags: apple softwaredev
            ---

            > The quote.

            My take.

            """)
        #expect(draft.createdAt == Self.captured)
        #expect(store.loadAll().map(\.id) == [capture.id])
        #expect(captures.pending().isEmpty)

        await drafts.refresh()
        #expect(drafts.draft(capture.id)?.remote?.pullRequest != nil)
        #expect(github.files(on: draft.branchName)["_posts/2026-12-03-A-Good-Read.md"] == draft.text)
    }

    @Test("A note with only a photo gets the time slug, and its image is added to the body")
    func photoNote() async throws {
        let (drafts, github, _, captures) = Self.setup()
        let capture = PendingCapture(kind: .note, title: "ignored", createdAt: Self.captured,
                                     images: [.init(filename: "IMG 0001.webp", alt: "Snow", caption: "First snow")])
        try captures.save(capture, images: ["IMG 0001.webp": Self.webp])

        drafts.importCaptures()
        let draft = try #require(drafts.draft(capture.id))
        #expect(draft.layout == .micro)
        #expect(draft.title == nil)
        #expect(draft.slug == "1432")
        #expect(draft.images == ["IMG-0001.webp"])
        #expect(draft.body == "\n![Snow]({{site.baseurl}}/images/posts/IMG-0001.webp)\n_First snow_\n")
        #expect(drafts.imageFiles(for: capture.id)["IMG-0001.webp"].map { try? Data(contentsOf: $0) } == Self.webp)

        await drafts.refresh()
        #expect(github.files(on: draft.branchName)["images/posts/IMG-0001.webp"] != nil)
    }

    @Test("An image the body already references isn't added twice")
    func referencedImage() throws {
        let (drafts, _, _, captures) = Self.setup()
        let body = "Look:\n\n" + PostImage.markdown(filename: "Shot.webp", alt: "A shot") + "\n\nNice."
        let capture = PendingCapture(kind: .post, title: "Shots", body: body, createdAt: Self.captured,
                                     images: [.init(filename: "Shot.webp")])
        try captures.save(capture, images: ["Shot.webp": Self.webp])
        drafts.importCaptures()
        #expect(drafts.draft(capture.id)?.body == "\n" + body + "\n")
        #expect(drafts.draft(capture.id)?.imagesToCommit == ["Shot.webp"])
    }

    @Test("A capture that can't be saved stays for the next try")
    func failedImport() throws {
        // A file where the drafts folder should be, so saving a draft fails.
        let blocked = URL.temporaryDirectory.appending(path: "blocked-\(UUID().uuidString)")
        try Data().write(to: blocked)
        let (drafts, _, _, captures) = Self.setup(draftDirectory: blocked)
        let capture = PendingCapture(kind: .note, body: "Keep me", createdAt: Self.captured)
        try captures.save(capture, images: [:])

        #expect(drafts.importCaptures().isEmpty)
        #expect(drafts.drafts.isEmpty)
        #expect(captures.pending() == [capture])
        #expect(drafts.captureProblem != nil)
    }

    @Test("A capture whose image is missing stays, and nothing half-imported is left behind")
    func missingImage() throws {
        let (drafts, _, store, captures) = Self.setup()
        let capture = PendingCapture(kind: .post, title: "Broken", createdAt: Self.captured,
                                     images: [.init(filename: "a.webp")])
        try captures.save(capture, images: ["a.webp": Self.webp])
        try FileManager.default.removeItem(at: captures.directory.appending(path: "\(capture.id.uuidString)/a.webp"))

        #expect(drafts.importCaptures().isEmpty)
        #expect(captures.pending() == [capture])
        #expect(store.loadAll().isEmpty)
        #expect(store.imageFileURL("a.webp", for: capture.id) == nil)
    }

    @Test("A capture already imported is only removed, not imported twice")
    func alreadyImported() throws {
        let (drafts, _, _, captures) = Self.setup()
        let capture = PendingCapture(kind: .note, body: "Once", createdAt: Self.captured)
        try captures.save(capture, images: [:])
        drafts.importCaptures()
        // As if the app quit between saving the draft and removing the capture.
        try captures.save(capture, images: [:])
        #expect(drafts.importCaptures().isEmpty)
        #expect(drafts.drafts.count == 1)
        #expect(captures.pending().isEmpty)
    }

    @Test("masthead:// links open a captured draft or start a blank one")
    func links() throws {
        let (drafts, _, _, captures) = Self.setup()
        let capture = PendingCapture(kind: .note, body: "Open me", createdAt: Self.captured)
        try captures.save(capture, images: [:])
        drafts.open(try #require(MastheadLink(url: MastheadLink.draft(capture.id).url)))
        #expect(drafts.selection == capture.id)

        drafts.open(.new(.note))
        #expect(drafts.selectedDraft?.layout == .micro)
        #expect(drafts.selection != capture.id)
    }
}
