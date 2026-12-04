import Foundation
import GitHubKit
import SiteKit
import SyncEngine
import Testing
@testable import Masthead

@MainActor
@Suite("App model")
struct AppModelTests {
    /// A workspace on throwaway local stores, counting how many get made.
    @MainActor
    final class Factory {
        var made = 0
        func make(_ client: GitHubClient) -> Workspace {
            made += 1
            let root = URL.temporaryDirectory.appending(path: "app-model-tests-\(UUID().uuidString)")
            let library = Library(source: LocalPostSource(directory: root.appending(path: "_posts")),
                                  cache: BlobCache(directory: root.appending(path: "blobs")),
                                  store: PostIndexStore(url: root.appending(path: "index.json")))
            return Workspace(library: library,
                             drafts: Drafts(store: DraftStore(directory: root.appending(path: "drafts")), remote: nil),
                             site: SiteMaintenance(remote: nil),
                             linkHealth: LinkHealth(remote: nil),
                             activity: ActivityFeed(source: nil))
        }
    }

    func signedInModel(_ factory: Factory) async -> AppModel {
        let session = Session(store: InMemoryTokenStore(),
                              makeClient: { GitHubClient(token: $0, transport: StubTransport(), onUnauthorized: $1) })
        await session.signIn(token: SessionTests.token)
        return AppModel(session: session, makeWorkspace: { factory.make($0) })
    }

    @Test("Every window shares one workspace per sign-in")
    func oneWorkspace() async {
        let factory = Factory()
        let model = await signedInModel(factory)
        // Each window's root view asks for the workspace when it appears.
        model.startWorkspace()
        let first = model.workspace?.drafts
        model.startWorkspace()
        #expect(factory.made == 1)
        #expect(model.workspace?.drafts === first)
    }

    @Test("Signing out drops the workspace; signing in again makes a new one")
    func signOutAndIn() async {
        let factory = Factory()
        let model = await signedInModel(factory)
        model.startWorkspace()
        model.session.signOut()
        model.endWorkspace()
        #expect(model.workspace == nil)
        model.startWorkspace()
        #expect(model.workspace == nil, "no token, no workspace")
        await model.session.signIn(token: SessionTests.token)
        model.startWorkspace()
        #expect(factory.made == 2)
    }

    @Test("New Post from the menu makes a draft and shows Drafts")
    func newDraftFromMenu() async {
        let model = await signedInModel(Factory())
        model.startWorkspace()
        model.newDraft(.linkPost)
        #expect(model.workspace?.library.section == .drafts)
        #expect(model.workspace?.drafts.selectedDraft?.layout == .linkPost)
    }
}
