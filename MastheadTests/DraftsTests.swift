import Foundation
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
