import Foundation
import GitHubKit
import Observation
import SiteKit
import SyncEngine

/// The open `chore/` PR that site maintenance edits collect on, shared by the Site section's screens.
///
/// A screen describes its change as a `SiteChores.Edit` and calls `apply(_:)`; this keeps the PR, its
/// checks and the merge in one place so the dictionary, tags, pages and settings all land on the same PR.
@MainActor
@Observable
final class SiteMaintenance {
    /// The open chore PR, or the one merged from here until its deploy finishes. Nil: no maintenance pending.
    private(set) var pullRequest: PullRequest?
    private(set) var status: PublishStatus?
    private(set) var isWorking = false
    private(set) var isRefreshing = false
    /// Why the last read, edit or merge failed.
    var problem: String?
    /// Bumped after each committed edit or merge, so screens reread their files.
    private(set) var revision = 0

    /// Uncommitted edits in Manage Site › Pages and Settings, kept across screen switches.
    struct SettingsEdits {
        let base: String
        let settings: [String: String]
        let social: [SiteConfiguration.SocialLink]
    }
    var pageEdits: [String: String] = [:]
    var settingsEdits: SettingsEdits?

    let chores: SiteChores?
    let source: (any PostSource)?
    let remote: (any DraftRemote)?

    /// Site › Dictionary's word list.
    @ObservationIgnored private(set) lazy var dictionary = SiteDictionary(maintenance: self)

    /// `remote` nil: nothing to edit (no sign-in).
    init(remote: (any DraftRemote)?, build: (any SiteBuildSource)? = nil, now: @escaping @Sendable () -> Date = { .now }) {
        self.remote = remote
        source = remote as? any PostSource
        chores = remote.map { SiteChores(remote: $0, build: build, now: now) }
    }

    /// The PR is open and edits go onto it.
    var hasOpenPullRequest: Bool { pullRequest?.state == .open }

    /// Finds the open chore PR and reads its checks. Keeps a merged PR on screen until it's live.
    func refresh() async {
        guard let chores, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            if let open = try await chores.openPullRequest() {
                pullRequest = open
            } else if let shown = pullRequest {
                // Merged (or closed) since: follow it to the deploy, then let it go.
                let latest = try await chores.status(of: shown.number)
                status = latest
                pullRequest = latest.stage == .live || latest.stage == .closed ? nil : latest.pullRequest
                if pullRequest == nil { status = nil }
                problem = nil
                return
            }
            if let pullRequest {
                status = try await chores.status(of: pullRequest.number)
                self.pullRequest = status?.pullRequest
            } else {
                status = nil
            }
            problem = nil
        } catch {
            problem = Session.describe(error)
        }
    }

    /// Commits an edit to the chore PR, opening it if needed. Returns whether it landed.
    @discardableResult
    func apply(_ edit: SiteChores.Edit) async -> Bool {
        guard let chores, !isWorking else { return false }
        isWorking = true
        defer { isWorking = false }
        do {
            let applied = try await chores.apply(edit)
            pullRequest = applied.pullRequest
            revision += 1
            problem = nil
        } catch {
            problem = Self.describe(error)
            return false
        }
        isWorking = false
        await refresh()
        return true
    }

    /// Squash-merges now, when the checks are green.
    func merge() async {
        guard let chores, let pr = status?.pullRequest ?? pullRequest, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            _ = try await chores.merge(pr, headSHA: pr.headSHA)
            revision += 1
            problem = nil
        } catch {
            problem = Session.describe(error)
        }
        isWorking = false
        await refresh()
    }

    /// Turns GitHub auto-merge on or off; on merges now when the checks already passed.
    func setMergeWhenGreen(_ on: Bool) async {
        guard let chores, let pr = status?.pullRequest ?? pullRequest, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            if on {
                if try await chores.mergeWhenGreen(pr) != nil { revision += 1 }
            } else {
                try await chores.cancelMergeWhenGreen(pr)
            }
            problem = nil
        } catch {
            problem = Session.describe(error)
        }
        isWorking = false
        await refresh()
    }

    func applyAssets(additions: [FileAddition], deletions: [String], expectedHead: String) async -> Bool {
        guard let chores, !isWorking else { return false }
        isWorking = true
        defer { isWorking = false }
        do {
            let result = try await chores.applyAssets(additions: additions, deletions: deletions, expectedHead: expectedHead)
            pullRequest = result.pullRequest
            revision += 1
            problem = nil
        } catch {
            problem = Self.describe(error)
            return false
        }
        isWorking = false
        await refresh()
        return true
    }

    static func describe(_ error: any Error) -> String {
        switch error {
        case let error as CSpellDictionary.Problem: error.localizedDescription
        case let error as SiteChores.NothingToCommit: error.localizedDescription
        case let error as SiteChores.AssetProblem: error.localizedDescription
        case let error as ReviewedEditProblem: error.localizedDescription
        case GitHubError.staleHead: "Other changes kept landing on the maintenance PR. Try again."
        default: Session.describe(error)
        }
    }
}
