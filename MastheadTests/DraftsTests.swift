import CoreGraphics
import Foundation
import ImageIO
import GitHubKit
import SiteKit
import SyncEngine
import Testing
@testable import Masthead

@MainActor
@Suite("Drafts")
struct DraftsTests {
    static func drafts(_ github: InMemoryGitHub = InMemoryGitHub(), directory: URL? = nil,
                       idleDelay: Duration = .seconds(60)) -> (Drafts, InMemoryGitHub, DraftStore) {
        let store = DraftStore(directory: directory ?? URL.temporaryDirectory.appending(path: "drafts-tests-\(UUID().uuidString)"))
        return (Drafts(store: store, remote: github, idleDelay: idleDelay, saveDelay: .milliseconds(10)), github, store)
    }

    static func titled(_ title: String, in drafts: Drafts, _ id: Draft.ID) {
        var post = try! Post(parsing: drafts.draft(id)!.text)
        post.title = title
        post.body = "\nFirst paragraph.\n"
        drafts.setText(post.serialized(), for: id)
    }

    @Test("A new draft is selected and saved, but only syncs once it has content")
    func create() async throws {
        let (drafts, github, store) = Self.drafts()
        let id = drafts.create(.post)
        #expect(drafts.selection == id)
        #expect(store.loadAll().map(\.id) == [id])
        await drafts.sync(id)
        #expect(github.calls.isEmpty)

        Self.titled("Hello", in: drafts, id)
        await drafts.sync(id)
        let draft = try #require(drafts.draft(id))
        #expect(draft.remote?.pullRequest?.number == 101)
        #expect(!draft.isDirty)
        // What's on disk matches, so a relaunch keeps the PR link.
        #expect(store.loadAll().first?.remote == draft.remote)
    }

    @Test("Edits are written to disk shortly after typing")
    func autosave() async throws {
        let (drafts, _, store) = Self.drafts()
        let id = drafts.create(.post)
        drafts.setText("---\nlayout: post\n---\n\nHi\n", for: id)
        drafts.flushSaves()
        #expect(store.loadAll().first?.text == "---\nlayout: post\n---\n\nHi\n")
    }

    @Test("A pause in typing syncs on its own")
    func idleSync() async throws {
        let (drafts, github, _) = Self.drafts(idleDelay: .milliseconds(20))
        let id = drafts.create(.post)
        Self.titled("Idle", in: drafts, id)
        for _ in 0..<100 where drafts.draft(id)?.remote?.pullRequest == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(drafts.draft(id)?.remote?.pullRequest != nil)
        #expect(github.calls.contains { $0.hasPrefix("openPullRequest") })
    }

    @Test("Refresh adopts drafts from other devices and drops merged ones")
    func refresh() async throws {
        let github = InMemoryGitHub()
        let (other, _, _) = Self.drafts(github)
        let fromIPad = other.create(.post)
        Self.titled("From The iPad", in: other, fromIPad)
        await other.sync(fromIPad)

        let (mac, _, _) = Self.drafts(github)
        await mac.refresh()
        #expect(mac.drafts.map(\.title) == ["From The iPad"])

        github.setState(101, .merged)
        await mac.refresh()
        #expect(mac.drafts.isEmpty)
    }

    @Test("Deleting a synced draft closes its PR so it doesn't come back")
    func delete() async throws {
        let (drafts, github, store) = Self.drafts()
        let id = drafts.create(.post)
        Self.titled("Bye", in: drafts, id)
        await drafts.sync(id)
        await drafts.delete(id)
        #expect(drafts.drafts.isEmpty)
        #expect(drafts.selection == nil)
        #expect(store.loadAll().isEmpty)
        #expect(github.pull(101)?.state == .closed)
        await drafts.refresh()
        #expect(drafts.drafts.isEmpty)
    }

    @Test("Without a remote, drafts stay local")
    func offline() async throws {
        let store = DraftStore(directory: URL.temporaryDirectory.appending(path: "drafts-tests-\(UUID().uuidString)"))
        let drafts = Drafts(store: store, remote: nil)
        let id = drafts.create(.linkPost)
        Self.titled("Local", in: drafts, id)
        await drafts.sync(id)
        #expect(!drafts.canSync)
        #expect(drafts.draft(id)?.remote == nil)
    }
}

@MainActor
@Suite("Draft images")
struct DraftImagesTests {
    /// A 3000×2000 PNG, so the pipeline has to downscale it.
    static func png() -> Data {
        let context = CGContext(data: nil, width: 3000, height: 2000, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 3000, height: 2000))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    @Test("An added image is WebP on disk, previews locally, and commits once the text uses it")
    func addAndSync() async throws {
        let (drafts, github, _) = DraftsTests.drafts()
        let id = drafts.create(.post)
        DraftsTests.titled("Race Day", in: drafts, id)

        let name = try await drafts.addImage(Self.png(), suggestedName: nil, to: id)
        #expect(name == "Race-Day.webp")
        let file = try #require(drafts.imageFiles(for: id)[name])
        let bytes = try Data(contentsOf: file)
        #expect(bytes.prefix(4) == Data("RIFF".utf8))

        // Not referenced yet: the sync leaves it on the device.
        await drafts.sync(id)
        let branch = try #require(drafts.draft(id)?.remote?.branch)
        #expect(github.files(on: branch)["images/posts/\(name)"] == nil)

        let text = drafts.draft(id)!.text + "\n" + PostImage.markdown(filename: name, alt: "Finish") + "\n"
        drafts.setText(text, for: id)
        await drafts.sync(id)
        #expect(github.files(on: branch)["images/posts/\(name)"] == String(decoding: bytes, as: UTF8.self))
        #expect(drafts.draft(id)?.isDirty == false)

        // A second image gets its own name.
        let second = try await drafts.addImage(Self.png(), suggestedName: "Finish Line", to: id)
        #expect(second == "Finish-Line.webp")
        let third = try await drafts.addImage(Self.png(), suggestedName: nil, to: id)
        #expect(third == "Race-Day-2.webp")
    }

    @Test("A cancelled image is forgotten; one the text uses is kept")
    func discard() async throws {
        let (drafts, _, _) = DraftsTests.drafts()
        let id = drafts.create(.post)
        DraftsTests.titled("Notes", in: drafts, id)
        let unused = try await drafts.addImage(Self.png(), suggestedName: "unused", to: id)
        drafts.discardImage(unused, from: id)
        #expect(drafts.draft(id)?.images == [])

        let used = try await drafts.addImage(Self.png(), suggestedName: "used", to: id)
        drafts.setText(drafts.draft(id)!.text + "![](/images/posts/\(used))\n", for: id)
        drafts.discardImage(used, from: id)
        #expect(drafts.draft(id)?.images == [used])
    }

    @Test("Something that isn't an image is refused")
    func notAnImage() async {
        let (drafts, _, _) = DraftsTests.drafts()
        let id = drafts.create(.post)
        await #expect(throws: (any Error).self) { try await drafts.addImage(Data("nope".utf8), suggestedName: nil, to: id) }
        #expect(drafts.draft(id)?.images == [])
    }
}
