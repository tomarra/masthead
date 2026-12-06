import Foundation
import GitHubKit
import SiteKit

/// The GitHub calls drafts need. `GitHubClient` in the app; a fake in tests.
public protocol DraftRemote: Sendable {
    func branchHead(_ branch: String) async throws -> String
    func createBranch(_ branch: String, from sha: String) async throws -> String
    func commit(to branch: String, expectedHeadOid: String, headline: String, body: String?,
                additions: [FileAddition], deletions: [String]) async throws -> Commit
    func openPullRequest(title: String, head: String, base: String, body: String?, draft: Bool) async throws -> PullRequest
    func updatePullRequest(number: Int, title: String) async throws -> PullRequest
    func closePullRequest(number: Int) async throws -> PullRequest
    func deleteBranch(_ branch: String) async throws
    func openPullRequests(base: String) async throws -> [PullRequest]
    func pullRequest(number: Int) async throws -> PullRequest
    func pullRequestFiles(number: Int) async throws -> [String]
    func blob(ref: String, path: String) async throws -> Blob?
    // Publishing
    func checkRuns(ref: String) async throws -> [CheckRun]
    func annotations(checkRunID: Int) async throws -> [CheckAnnotation]
    func markReadyForReview(pullRequestID: String) async throws
    func enableAutoMerge(pullRequestID: String, commitHeadline: String) async throws
    func disableAutoMerge(pullRequestID: String) async throws
    func mergePullRequest(number: Int, commitTitle: String, sha: String) async throws -> String
    func workflowRuns(workflowFile: String, headSHA: String) async throws -> [WorkflowRun]
    func recentWorkflowRuns(workflowFile: String, count: Int) async throws -> [WorkflowRun]
    func compare(base: String, head: String) async throws -> CommitComparison
}

extension GitHubClient: DraftRemote {}

/// Turns drafts into branches, commits and draft PRs, and brings in changes made on other devices.
///
/// `sync` never throws: a failure is recorded on the returned draft, along with whatever steps
/// succeeded first (a created branch, a landed commit), so nothing is repeated next time.
public struct DraftSyncer: Sendable {
    let remote: any DraftRemote
    let images: (any DraftImageSource)?
    let base: String
    let now: @Sendable () -> Date

    public init(remote: any DraftRemote, images: (any DraftImageSource)? = nil, base: String = Site.defaultBranch,
                now: @escaping @Sendable () -> Date = { .now }) {
        self.remote = remote
        self.images = images
        self.base = base
        self.now = now
    }

    public enum SyncError: Error, Equatable, LocalizedError {
        /// A new image's filename is already used on the site; committing would replace that file.
        case imageExistsOnSite(String)
        case imageMissing(String)
        /// A published post already has this file; committing would overwrite it.
        case postExistsOnSite(String)

        public var errorDescription: String? {
            switch self {
            case .postExistsOnSite(let path): "A published post already uses \(path). Change this draft's URL slug in the inspector so it doesn't replace that post."
            case .imageExistsOnSite(let name): "The site already has an image named \(name). Remove it from the draft and add it again to get a new name."
            case .imageMissing(let name): "The image \(name) is missing from this device. Remove it from the draft and add it again."
            }
        }
    }

    static let pullRequestBody = "Drafted in Masthead."
    /// Branch names to try when `post/<date>-<slug>` is taken: `-2` … `-9`.
    static let branchAttempts = 9

    // MARK: Sync

    /// Creates the branch on first sync, commits when there's something new, opens or renames the draft PR.
    public func sync(_ draft: Draft) async -> Draft {
        var draft = draft
        guard draft.conflict == nil, draft.syncBlocker == nil else { return draft }
        // An edit makes no branch until it changes something.
        if draft.isEdit, draft.remote == nil, !draft.isDirty { return draft }
        do {
            if draft.remote == nil {
                let state = try await createBranch(for: draft)
                draft.remote = state
                if let editing = draft.editing {
                    // The branch starts as main, which already has the published file. Main may have
                    // moved on since editing began (an edit merged from another device), so its file
                    // is the base, and one that differs from the text editing began with is a conflict
                    // rather than something to overwrite.
                    let onMain = try await remote.blob(ref: state.headOid, path: editing.path)?.text ?? editing.text
                    draft.remote?.path = editing.path
                    draft.editing?.text = onMain
                    draft.syncedText = onMain
                    if onMain != editing.text, onMain != draft.text {
                        draft.conflict = Draft.Conflict(text: onMain, headOid: state.headOid, path: editing.path)
                        draft.syncError = nil
                        return draft
                    }
                }
            }
            if draft.isDirty {
                try await commit(&draft)
            }
            try await ensurePullRequest(&draft)
            draft.syncedAt = now()
            draft.syncError = nil
        } catch GitHubError.staleHead {
            do {
                try await loadConflict(into: &draft)
            } catch {
                draft.syncError = Self.describe(error)
            }
        } catch {
            draft.syncError = Self.describe(error)
        }
        return draft
    }

    private func createBranch(for draft: Draft) async throws -> Draft.Remote {
        let head = try await remote.branchHead(base)
        let name = draft.branchName
        for attempt in 1...Self.branchAttempts {
            let branch = attempt == 1 ? name : "\(name)-\(attempt)"
            do {
                _ = try await remote.createBranch(branch, from: head)
                return Draft.Remote(branch: branch, headOid: head)
            } catch GitHubError.branchExists {
                continue
            }
        }
        throw GitHubError.branchExists
    }

    private func commit(_ draft: inout Draft) async throws {
        guard var state = draft.remote else { return }
        let path = draft.path
        let deletions = state.path.flatMap { $0 == path.repoPath ? nil : [$0] } ?? []
        let headline = switch (state.path, deletions.isEmpty) {
        case (nil, _): "Add \(path.filename)"
        case (_, true): "Update \(path.filename)"
        case (_, false): "Rename to \(path.filename)"
        }
        // A new post's file (or a rename, such as Publish's new date) must not replace a published one.
        if !draft.isEdit, state.path != path.repoPath,
           try await remote.blob(ref: base, path: path.repoPath) != nil {
            throw SyncError.postExistsOnSite(path.repoPath)
        }
        let text = draft.text
        let synced = Set(draft.syncedImages)
        let newImages = draft.imagesToCommit.filter { !synced.contains($0) }
        let removedImages = draft.imagesToRemove
        var additions = [FileAddition(path: path.repoPath, text: text)]
        for name in newImages {
            // A new image must not replace one a published post uses.
            if try await remote.blob(ref: base, path: PostImage.repoPath(name)) != nil {
                throw SyncError.imageExistsOnSite(name)
            }
            guard let data = try? images?.imageData(name, for: draft.id) else { throw SyncError.imageMissing(name) }
            additions.append(FileAddition(path: PostImage.repoPath(name), contents: data))
        }
        let commit = try await remote.commit(
            to: state.branch, expectedHeadOid: state.headOid, headline: headline, body: nil,
            additions: additions, deletions: deletions + removedImages.map(PostImage.repoPath)
        )
        state.headOid = commit.oid
        state.path = path.repoPath
        draft.remote = state
        draft.syncedText = text
        draft.syncedImages = synced.subtracting(removedImages).union(newImages).sorted()
    }

    private func ensurePullRequest(_ draft: inout Draft) async throws {
        guard var state = draft.remote, state.path != nil else { return }
        // An edit branch with no commit yet has nothing to compare; GitHub would refuse the PR.
        if state.pullRequest == nil, let editing = draft.editing, draft.syncedText == editing.text { return }
        let title = draft.pullRequestTitle
        if let pr = state.pullRequest {
            guard pr.title != title else { return }
            state.pullRequest = .init(try await remote.updatePullRequest(number: pr.number, title: title))
        } else {
            let pr: PullRequest
            do {
                pr = try await remote.openPullRequest(title: title, head: state.branch, base: base, body: Self.pullRequestBody, draft: true)
            } catch GitHubError.pullRequestExists {
                // Opened by an earlier sync whose response never arrived.
                guard let existing = try await remote.openPullRequests(base: base).first(where: { $0.headRef == state.branch }) else {
                    throw GitHubError.pullRequestExists
                }
                pr = existing
            }
            state.pullRequest = .init(pr)
            if pr.title != title {
                state.pullRequest = .init(try await remote.updatePullRequest(number: pr.number, title: title))
            }
        }
        draft.remote = state
    }

    /// The branch moved under us. If GitHub already has exactly this text, just catch up; otherwise
    /// keep GitHub's version beside ours for the compare view.
    private func loadConflict(into draft: inout Draft) async throws {
        guard var state = draft.remote else { return }
        let head = try await remote.branchHead(state.branch)
        let files = try await branchFiles(state, head: head)
        let theirs = try await remote.blob(ref: head, path: files.post)?.text ?? ""
        let theirImages = files.images ?? draft.syncedImages
        if theirs == draft.text, files.post == draft.path.repoPath,
           Set(draft.imagesToCommit).isSubset(of: theirImages), draft.imagesToRemove.allSatisfy({ !theirImages.contains($0) }) {
            state.headOid = head
            state.path = files.post
            draft.remote = state
            draft.syncedText = theirs
            draft.syncedImages = theirImages
            draft.syncError = nil
            draft.syncedAt = now()
        } else {
            draft.conflict = Draft.Conflict(text: theirs, headOid: head, path: files.post, images: files.images)
        }
    }

    // MARK: Conflicts

    /// Overwrite GitHub's version with this device's on the next sync.
    public static func keepMine(_ draft: Draft) -> Draft {
        guard let conflict = draft.conflict, var state = draft.remote else { return draft }
        var draft = draft
        state.headOid = conflict.headOid
        state.path = conflict.path
        draft.remote = state
        draft.syncedText = conflict.text
        draft.syncedImages = conflict.images ?? draft.syncedImages
        draft.conflict = nil
        draft.syncError = nil
        return draft
    }

    /// Drop this device's edits and take GitHub's version.
    public static func useTheirs(_ draft: Draft, now: Date = .now) -> Draft {
        guard let conflict = draft.conflict else { return draft }
        var draft = draft
        draft.adopt(text: conflict.text, headOid: conflict.headOid, path: conflict.path, images: conflict.images ?? draft.syncedImages)
        draft.updatedAt = now
        draft.syncError = nil
        return draft
    }

    // MARK: Other devices

    public enum Removal: Hashable, Sendable {
        /// The PR merged: the post is published.
        case merged
        /// The PR was closed without merging, from another device or the web.
        case closed
    }

    public struct Reconciliation: Sendable {
        /// Drafts that changed: newer text from GitHub, or a PR opened elsewhere.
        public var updated: [Draft] = []
        /// Drafts whose PR is no longer open.
        public var removed: [Draft.ID: Removal] = [:]
        /// Draft PRs opened on another device that this one hadn't seen.
        public var adopted: [Draft] = []
        /// Why a PR couldn't be read, one per PR skipped; the rest of the refresh still applies.
        public var failures: [String] = []
    }

    /// Compares local drafts with the open `post/` PRs on GitHub.
    ///
    /// A draft with no local edits takes GitHub's newer text. One with local edits is left alone, so
    /// its next sync hits the stale head and shows the compare view. A closed PR removes the draft
    /// unless it has unsynced edits, which become a fresh local draft instead of being lost; a merged
    /// one with unsynced edits becomes an edit of the published post.
    public func reconcile(_ drafts: [Draft]) async throws -> Reconciliation {
        let open = try await remote.openPullRequests(base: base).filter { Self.isDraftBranch($0.headRef) }
        let byBranch = Dictionary(open.map { ($0.headRef, $0) }, uniquingKeysWith: { a, _ in a })
        var result = Reconciliation()

        for draft in drafts {
            guard let state = draft.remote else { continue }
            do {
                try await reconcile(draft, state: state, open: byBranch[state.branch], into: &result)
            } catch where Self.isAboutOnePullRequest(error) {
                result.failures.append("\(state.pullRequest.map { "#\($0.number)" } ?? state.branch): \(Self.describe(error))")
            }
        }

        let known = Set(drafts.compactMap(\.remote?.branch))
        for pr in open where !known.contains(pr.headRef) {
            do {
                if let draft = try await adopt(pr) { result.adopted.append(draft) }
            } catch where Self.isAboutOnePullRequest(error) {
                result.failures.append("#\(pr.number): \(Self.describe(error))")
            }
        }
        return result
    }

    /// A failure reading one PR, which the refresh skips. Being offline, rate limited or refused would
    /// fail every PR the same way, so those end the refresh instead.
    static func isAboutOnePullRequest(_ error: any Error) -> Bool {
        switch error {
        case GitHubError.notFound, GitHubError.unexpectedResponse, GitHubError.http, GitHubError.graphQL: true
        default: false
        }
    }

    /// One local draft against its PR: `pr` when it's open against `base`, else looked up by number.
    private func reconcile(_ draft: Draft, state: Draft.Remote, open pr: PullRequest?, into result: inout Reconciliation) async throws {
        if let pr {
            var updated = draft
            if state.pullRequest?.number != pr.number || state.pullRequest?.title != pr.title {
                updated.remote?.pullRequest = .init(pr)
            }
            if pr.headSHA != state.headOid, !draft.isDirty, draft.conflict == nil {
                let files = try await branchFiles(state, head: pr.headSHA, pullRequest: pr.number)
                if let text = try await remote.blob(ref: pr.headSHA, path: files.post)?.text {
                    updated.adopt(text: text, headOid: pr.headSHA, path: files.post, images: files.images ?? draft.syncedImages)
                    updated.updatedAt = now()
                }
            }
            if updated != draft { result.updated.append(updated) }
        } else if let number = state.pullRequest?.number {
            let pr = try await remote.pullRequest(number: number)
            switch pr.state {
            case .open:
                return  // retargeted away from main; leave it be
            case .merged:
                // Typed here after the last sync, and merged elsewhere: keep those edits as an edit of
                // the published post. One published from here keeps its record until it's dismissed;
                // the app moves its edits out when it sees the merge.
                if draft.publishing == nil, let edit = draft.editAfterMerge(now: now()) {
                    result.updated.append(edit)
                } else {
                    result.removed[draft.id] = .merged
                }
            case .closed where draft.isDirty:
                var local = draft
                local.remote = nil
                local.syncedText = nil
                local.syncedAt = nil
                local.conflict = nil
                // Those images were on the closed branch; the next one starts from main without them.
                local.syncedImages = []
                local.publishing = nil
                result.updated.append(local)
            case .closed:
                result.removed[draft.id] = .closed
            }
        }
    }

    /// A draft for a PR opened on another device, or nil when its branch has no post file.
    private func adopt(_ pr: PullRequest) async throws -> Draft? {
        let state = Draft.Remote(branch: pr.headRef, headOid: pr.headSHA, pullRequest: .init(pr))
        // No post file on the branch (only images so far, say): nothing to adopt yet.
        guard let files = try? await branchFiles(state, head: pr.headSHA, pullRequest: pr.number),
              let text = try await remote.blob(ref: pr.headSHA, path: files.post)?.text
        else { return nil }
        var draft = Draft(text: text, createdAt: now(), remote: state)
        if pr.headRef.hasPrefix("edit/") {
            // The published version is the one on main.
            let published = try await remote.blob(ref: base, path: files.post)?.text ?? text
            draft.editing = Draft.Origin(path: files.post, text: published)
        }
        draft.adopt(text: text, headOid: pr.headSHA, path: files.post, images: files.images ?? [])
        draft.syncedAt = now()
        return draft
    }

    /// Branches the app makes for posts: new ones and edits.
    static func isDraftBranch(_ name: String) -> Bool {
        name.hasPrefix("post/") || name.hasPrefix("edit/")
    }

    /// Closes the draft's PR and deletes its branch, for a draft the user discards.
    public func discard(_ draft: Draft) async throws {
        // A merged draft's PR is done and GitHub deleted its branch.
        guard let state = draft.remote, draft.publishing?.mergeCommitSHA == nil else { return }
        if let pr = state.pullRequest {
            _ = try await remote.closePullRequest(number: pr.number)
        }
        try await remote.deleteBranch(state.branch)
    }

    /// The post file on a branch and the `images/posts/` files it adds: from the PR's file list when
    /// there is one, else the post where it was last seen and nil images (unknown).
    private func branchFiles(_ state: Draft.Remote, head: String, pullRequest: Int? = nil) async throws -> (post: String, images: [String]?) {
        if let number = pullRequest ?? state.pullRequest?.number {
            let files = try await remote.pullRequestFiles(number: number)
            let images = files.filter { $0.hasPrefix(PostImage.directory + "/") }
                .map { String($0.dropFirst(PostImage.directory.count + 1)) }.sorted()
            if let post = files.first(where: { PostPath(path: $0) != nil && $0.hasPrefix(PostPath.directory + "/") }) {
                return (post, images)
            }
            if let path = state.path { return (path, images) }
        }
        guard let path = state.path else { throw GitHubError.unexpectedResponse("no post file on \(state.branch)") }
        return (path, nil)
    }

    static func describe(_ error: any Error) -> String {
        switch error {
        case GitHubError.unauthorized: "GitHub didn't accept the token."
        case GitHubError.forbidden(let message): "GitHub refused: \(message)"
        case GitHubError.rateLimited: "GitHub's rate limit was hit; syncing will try again later."
        case GitHubError.branchExists: "Every branch name for this post is taken."
        case GitHubError.http(let status, let message): "GitHub error \(status): \(message)"
        case GitHubError.graphQL(let messages): messages.joined(separator: "\n")
        case let error as URLError: "Couldn't reach GitHub: \(error.localizedDescription)"
        default: error.localizedDescription
        }
    }
}

extension Draft {
    /// Takes a version from GitHub as the current text, already synced.
    mutating func adopt(text: String, headOid: String, path: String, images branchImages: [String]) {
        self.text = text
        syncedText = text
        syncedImages = branchImages
        remote?.headOid = headOid
        remote?.path = path
        conflict = nil
        // Follow the title unless the file's slug says otherwise.
        let fileSlug = PostPath(path: path)?.slug
        customSlug = nil
        if let fileSlug, fileSlug != slug { customSlug = fileSlug }
    }
}
