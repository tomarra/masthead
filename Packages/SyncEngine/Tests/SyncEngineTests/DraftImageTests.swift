import Foundation
import GitHubKit
import SiteKit
import Testing
@testable import SyncEngine

/// Image bytes keyed by filename, for tests.
struct ImageBox: DraftImageSource {
    var files: [String: Data]
    func imageData(_ filename: String, for id: Draft.ID) throws -> Data {
        guard let data = files[filename] else { throw CocoaError(.fileNoSuchFile) }
        return data
    }
}

@Suite("Draft images sync with the post")
struct DraftImageTests {
    static let now = DraftSyncTests.now
    static let today = DraftSyncTests.today
    static let bytes = Data("webp bytes".utf8)

    func syncer(_ github: InMemoryGitHub, _ files: [String: Data] = ["Bike.webp": bytes]) -> DraftSyncer {
        DraftSyncer(remote: github, images: ImageBox(files: files), now: { Self.now })
    }

    func draft(body: String, images: [String] = ["Bike.webp"]) -> Draft {
        var draft = DraftSyncTests().draft(title: "Race Day", body: body)
        draft.images = images
        return draft
    }

    var branch: String { "post/\(Self.today)-Race-Day" }

    @Test("A referenced image is committed in the same commit as the post")
    func committedWithPost() async {
        let github = InMemoryGitHub()
        let synced = await syncer(github).sync(draft(body: PostImage.markdown(filename: "Bike.webp", alt: "Bike")))
        #expect(synced.syncError == nil)
        #expect(github.files(on: branch)["images/posts/Bike.webp"] == "webp bytes")
        #expect(github.calls.filter { $0.hasPrefix("commit") }.count == 1)
        #expect(synced.syncedImages == ["Bike.webp"])
        #expect(!synced.isDirty)
    }

    @Test("An image the text doesn't use stays on the device")
    func unreferencedStaysLocal() async {
        let github = InMemoryGitHub()
        let synced = await syncer(github).sync(draft(body: "No pictures yet."))
        #expect(github.files(on: branch).keys.contains { $0.hasPrefix("images/") } == false)
        #expect(synced.syncedImages.isEmpty)
        #expect(!synced.isDirty)
    }

    @Test("Adding an image reference makes a synced draft dirty; removing it deletes the file next sync")
    func addThenRemove() async {
        let github = InMemoryGitHub()
        var draft = await syncer(github).sync(draft(body: "Text."))
        draft.text = draft.text.replacingOccurrences(of: "Text.", with: "Text.\n\n![Bike](/images/posts/Bike.webp)")
        #expect(draft.isDirty)
        draft = await syncer(github).sync(draft)
        #expect(github.files(on: branch)["images/posts/Bike.webp"] != nil)

        draft.text = draft.text.replacingOccurrences(of: "\n\n![Bike](/images/posts/Bike.webp)", with: "")
        #expect(draft.imagesToRemove == ["Bike.webp"])
        #expect(draft.isDirty)
        draft = await syncer(github).sync(draft)
        #expect(github.files(on: branch)["images/posts/Bike.webp"] == nil)
        #expect(draft.syncedImages.isEmpty)
        #expect(!draft.isDirty)
    }

    @Test("A new image never replaces one already on the site")
    func existingOnSite() async {
        let github = InMemoryGitHub(main: ["images/posts/Bike.webp": "published"])
        let synced = await syncer(github).sync(draft(body: "![Bike](/images/posts/Bike.webp)"))
        #expect(synced.syncError?.contains("already has an image named Bike.webp") == true)
        #expect(!github.calls.contains { $0.hasPrefix("commit") })
        #expect(synced.isDirty)
    }

    @Test("An image whose bytes are gone fails the sync instead of committing without it")
    func missingBytes() async {
        let github = InMemoryGitHub()
        let synced = await syncer(github, [:]).sync(draft(body: "![Bike](/images/posts/Bike.webp)"))
        #expect(synced.syncError?.contains("missing") == true)
        #expect(!github.calls.contains { $0.hasPrefix("commit") })
    }

    @Test("Images published elsewhere are referenced, not committed or deleted")
    func publishedImagesLeftAlone() async {
        let github = InMemoryGitHub(main: ["images/posts/Old.webp": "old"])
        var draft = await syncer(github).sync(draft(body: "![Old](/images/posts/Old.webp)", images: []))
        #expect(draft.syncedImages.isEmpty)
        draft.text = draft.text.replacingOccurrences(of: "![Old](/images/posts/Old.webp)", with: "Gone.")
        draft = await syncer(github).sync(draft)
        #expect(github.files(on: branch)["images/posts/Old.webp"] == "old")
    }

    @Test("Another device's images are picked up from the PR's files")
    func reconcileImages() async throws {
        let github = InMemoryGitHub()
        let mine = await syncer(github).sync(draft(body: "Text."))
        let path = try #require(mine.remote?.path)
        let theirText = mine.text.replacingOccurrences(of: "Text.", with: "![Run](/images/posts/Run.webp)")
        github.push(to: branch, set: [path: theirText, "images/posts/Run.webp": "run"])

        let result = try await syncer(github).reconcile([mine])
        let updated = try #require(result.updated.first)
        #expect(updated.text == theirText)
        #expect(updated.syncedImages == ["Run.webp"])
        #expect(!updated.isDirty)
    }

    @Test("A closed PR's unsynced draft commits its images again on the next branch")
    func closedPullRequestRecommitsImages() async throws {
        let github = InMemoryGitHub()
        var draft = await syncer(github).sync(draft(body: PostImage.markdown(filename: "Bike.webp", alt: "Bike")))
        #expect(draft.syncedImages == ["Bike.webp"])
        draft.text += "Unsynced.\n"
        github.setState(try #require(draft.remote?.pullRequest?.number), .closed)
        try await github.deleteBranch(try #require(draft.remote?.branch))

        let local = try #require(try await syncer(github).reconcile([draft]).updated.first)
        #expect(local.remote == nil)
        #expect(local.syncedImages.isEmpty)
        let resynced = await syncer(github).sync(local)
        #expect(resynced.syncError == nil)
        #expect(github.files(on: try #require(resynced.remote?.branch))["images/posts/Bike.webp"] == "webp bytes")
    }

    @Test("Drafts saved before images existed still load")
    func oldDraftDecodes() throws {
        let json = #"{"createdAt":0,"id":"6F0B1E7C-2C8B-4C69-9D5A-1E1F7D3C2B10","text":"---\nlayout: post\n---\n","updatedAt":0}"#
        let draft = try JSONDecoder().decode(Draft.self, from: Data(json.utf8))
        #expect(draft.images.isEmpty)
        #expect(draft.syncedImages.isEmpty)
    }

    @Test("The store keeps image bytes beside the draft and deletes them with it")
    func store() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DraftStore(directory: dir)
        var draft = draft(body: "x")
        try store.save(draft)
        try store.saveImage(Self.bytes, filename: "Bike.webp", for: draft.id)
        #expect(try store.imageData("Bike.webp", for: draft.id) == Self.bytes)
        #expect(store.imageFileURL("Bike.webp", for: draft.id) != nil)
        #expect(throws: (any Error).self) { try store.saveImage(Self.bytes, filename: "../x.webp", for: draft.id) }
        draft.images = ["Bike.webp"]
        try store.save(draft)
        #expect(store.loadAll().first?.images == ["Bike.webp"])
        try store.delete(draft.id)
        #expect(store.imageFileURL("Bike.webp", for: draft.id) == nil)
        #expect(store.loadAll().isEmpty)
    }
}
