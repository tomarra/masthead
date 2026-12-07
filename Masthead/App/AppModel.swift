import CaptureKit
import Foundation
import GitHubKit
import Observation
import SiteKit
import SyncEngine

/// What every window shares: the session, and once signed in, one library, one set of drafts and one
/// site. Each window used to make its own, so a second window ran a second sync of the same drafts.
@MainActor
@Observable
final class AppModel {
    let session: Session
    /// Nil until signed in (or in demo mode).
    private(set) var workspace: Workspace?
    /// True when the workspace reads demo posts and needs no sign-in.
    private(set) var isDemo = false
    /// A `masthead://` link waiting for the main window, such as one opened before sign-in finished.
    var link: MastheadLink?
    /// A draft whose Publish screen a menu or context menu asked for; its editor opens it and clears this.
    var publishRequest: Draft.ID?
    /// Brings the main window back (Mac), for the Dock menu, which has no SwiftUI environment.
    var openMainWindow: (() -> Void)?
    /// A word to select in a draft's editor, from Publish's "Fix in Editor" in its own window.
    var fixRequest: FixRequest?

    struct FixRequest: Equatable {
        let draft: Draft.ID
        let word: String
    }

    /// "Checks passed" and "Live on tomarra.com" as published posts move along.
    let notifier = PublishNotifier()

    private let makeWorkspace: @MainActor (GitHubClient) -> Workspace

    init(session: Session, makeWorkspace: @escaping @MainActor (GitHubClient) -> Workspace = Workspace.live) {
        self.session = session
        self.makeWorkspace = makeWorkspace
        #if DEBUG
        if let library = DemoMode.library() {
            workspace = Workspace(library: library, drafts: DemoMode.drafts(), site: DemoMode.site(),
                                  linkHealth: DemoMode.linkHealth(), activity: ActivityFeed(source: InMemoryGitHub()))
            isDemo = true
        }
        #endif
        notifier.open = { [weak self] link in self?.link = link }
        if let workspace { watchPublishing(workspace.drafts) }
    }

    /// Makes the workspace for the signed-in token, once per sign-in.
    func startWorkspace() {
        guard workspace == nil, let client = session.client() else { return }
        let made = makeWorkspace(client)
        workspace = made
        watchPublishing(made.drafts)
    }

    private func watchPublishing(_ drafts: Drafts) {
        drafts.onStatus = { [notifier] draft, status in notifier.observe(draft, status) }
    }

    /// iOS background app refresh: checks on posts still on their way to live, and asks for another
    /// refresh while any are. Often runs in a freshly launched app, so it signs in first.
    func refreshPublishingInBackground() async {
        if case .checking = session.state { await session.restore() }
        startWorkspace()
        guard let drafts = workspace?.drafts else { return }
        await drafts.refreshPublishing()
        #if os(iOS)
        notifier.scheduleRefresh(inFlight: !drafts.inFlight.isEmpty)
        #endif
    }

    /// Drops the workspace after signing out, so a new token never talks through the old client.
    func endWorkspace() {
        guard !isDemo else { return }
        // Edits wait half a second before saving: write them before the drafts go.
        workspace?.drafts.flushSaves()
        workspace = nil
    }

    /// Starts a draft from a menu and shows it in Drafts.
    func newDraft(_ layout: PostLayout) {
        guard let workspace else { return }
        workspace.drafts.create(layout)
        workspace.library.section = .drafts
    }
}

/// The signed-in models, made together and dropped together.
@MainActor
struct Workspace {
    let library: Library
    let drafts: Drafts
    let site: SiteMaintenance
    let linkHealth: LinkHealth
    let activity: ActivityFeed

    /// Talks to GitHub with the signed-in token, and shares drafts with the extensions.
    static func live(_ client: GitHubClient) -> Workspace {
        Workspace(library: Library(source: client),
                  drafts: Drafts(remote: client, captures: .shared(), draftList: .shared()),
                  site: SiteMaintenance(remote: client, build: URLSessionSiteBuild()),
                  linkHealth: LinkHealth(remote: client, build: URLSessionSiteBuild()),
                  activity: ActivityFeed(source: client))
    }
}

/// Scene identifiers, for `openWindow`.
enum AppScene {
    static let main = "main"
    static let draft = "draft"
    static let publish = "publish"
}
