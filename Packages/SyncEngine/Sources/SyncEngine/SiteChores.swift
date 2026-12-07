import Foundation
import GitHubKit
import SiteKit

/// Site maintenance edits (the dictionary, and later tags, pages and settings) collect as commits on one
/// open `chore/` PR until it's merged, the way several small fixes would by hand.
///
/// A feature describes its change as a ``SiteChores/Edit``: the files it reads and a function from their
/// current text to their new text. ``apply(_:)`` finds the open chore PR (or makes the branch and PR on
/// the first edit), reads those files from the PR's head, runs the function and commits the result with
/// `expectedHeadOid`. When another edit moved the branch first, it reads again and reruns the function on
/// the newer text, so edits from several screens or devices stack instead of overwriting each other.
public struct SiteChores: Sendable {
    let remote: any DraftRemote
    let base: String
    let now: @Sendable () -> Date
    let publisher: Publisher

    public static let branchPrefix = "chore/"
    /// The PR's title once edits of more than one kind share it.
    public static let combinedTitle = "chore: site maintenance"
    static let pullRequestBody = "Site maintenance from Masthead. Edits collect on this PR until it's merged."
    /// Tries at an edit when other commits keep landing first.
    static let attempts = 3

    public init(remote: any DraftRemote, build: (any SiteBuildSource)? = nil, base: String = Site.defaultBranch,
                now: @escaping @Sendable () -> Date = { .now }) {
        self.remote = remote
        self.base = base
        self.now = now
        publisher = Publisher(remote: remote, build: build, base: base, now: now)
    }

    /// One maintenance change.
    public struct Edit: Sendable {
        /// The commit's headline, such as "Add masthead to the cspell dictionary".
        public var headline: String
        /// The PR title when this edit opens the chore PR, such as "chore: update the spelling dictionary".
        public var title: String
        /// The files `change` reads.
        public var paths: [String]
        /// From the files' current text (a missing file is absent) to the files to write. Files left out,
        /// or returned unchanged, aren't committed. Throw to refuse the edit, such as a word that's
        /// already in the dictionary on the PR's branch.
        public var change: @Sendable ([String: String]) throws -> [String: String]

        public init(headline: String, title: String, paths: [String], change: @escaping @Sendable ([String: String]) throws -> [String: String]) {
            self.headline = headline
            self.title = title
            self.paths = paths
            self.change = change
        }
    }

    /// What ``apply(_:)`` did.
    public struct Applied: Hashable, Sendable {
        public let pullRequest: PullRequest
        /// The new head; nil when the edit changed nothing and nothing was committed.
        public let commit: String?
    }

    // MARK: Reading

    /// The open chore PR to `main`, if there is one: the newest whose branch starts with `chore/`.
    public func openPullRequest() async throws -> PullRequest? {
        try await remote.openPullRequests(base: base)
            .filter { $0.headRef.hasPrefix(Self.branchPrefix) && $0.baseRef == base }
            .max { $0.number < $1.number }
    }

    /// Files as they'll be once the chore PR merges: from its head when one is open, else from `main`.
    /// Missing files are absent.
    public func read(_ paths: [String], pullRequest: PullRequest?) async throws -> [String: String] {
        let ref = pullRequest?.headRef ?? base
        var files: [String: String] = [:]
        for path in paths {
            if let text = try await remote.blob(ref: ref, path: path)?.text { files[path] = text }
        }
        return files
    }

    /// Files on `main`, to show what the chore PR changes.
    public func readMain(_ paths: [String]) async throws -> [String: String] {
        try await read(paths, pullRequest: nil)
    }

    // MARK: Editing

    /// Commits `edit` to the open chore PR, opening one (branch `chore/site-<date>`) when none is open.
    public func apply(_ edit: Edit) async throws -> Applied {
        var attempt = 0
        while true {
            attempt += 1
            do {
                return try await applyOnce(edit)
            } catch GitHubError.staleHead where attempt < Self.attempts {
                continue  // someone committed first: read their version and run the edit again
            }
        }
    }

    private func applyOnce(_ edit: Edit) async throws -> Applied {
        let open = try await openPullRequest()
        // The branch's head now, not the PR's (GitHub's PR reads can lag a push).
        let head = try await remote.branchHead(open?.headRef ?? base)
        var current: [String: String] = [:]
        for path in edit.paths {
            if let text = try await remote.blob(ref: head, path: path)?.text { current[path] = text }
        }
        let changed = try edit.change(current).filter { current[$0.key] != $0.value }
        guard !changed.isEmpty else {
            guard let open else { throw NothingToCommit() }
            return Applied(pullRequest: open, commit: nil)
        }
        let additions = changed.keys.sorted().map { FileAddition(path: $0, text: changed[$0]!) }

        if var pr = open {
            let commit = try await remote.commit(to: pr.headRef, expectedHeadOid: head, headline: edit.headline, body: nil,
                                                 additions: additions, deletions: [])
            if pr.title != edit.title, pr.title != Self.combinedTitle {
                pr = try await remote.updatePullRequest(number: pr.number, title: Self.combinedTitle)
            }
            return Applied(pullRequest: pr, commit: commit.oid)
        }

        let branch = try await createBranch(from: head)
        let commit = try await remote.commit(to: branch, expectedHeadOid: head, headline: edit.headline, body: nil,
                                             additions: additions, deletions: [])
        let pr: PullRequest
        do {
            pr = try await remote.openPullRequest(title: edit.title, head: branch, base: base, body: Self.pullRequestBody, draft: false)
        } catch GitHubError.pullRequestExists {
            guard let existing = try await remote.openPullRequests(base: base).first(where: { $0.headRef == branch }) else {
                throw GitHubError.pullRequestExists
            }
            pr = existing
        }
        return Applied(pullRequest: pr, commit: commit.oid)
    }

    /// The edit left every file as it was and there's no chore PR to report.
    public struct NothingToCommit: Error, Equatable, LocalizedError {
        public var errorDescription: String? { "That change is already on the site." }
    }

    /// `chore/site-2026-12-03`, then `-2` … when a branch of that name is left over.
    func createBranch(from head: String) async throws -> String {
        let name = "\(Self.branchPrefix)site-\(PostDate.today(now: now()))"
        for attempt in 1...DraftSyncer.branchAttempts {
            let branch = attempt == 1 ? name : "\(name)-\(attempt)"
            do {
                _ = try await remote.createBranch(branch, from: head)
                return branch
            } catch GitHubError.branchExists {
                // Left by an earlier try whose response was lost, or whose commit failed: still at
                // `head` with nothing on it, so take it rather than leave it behind and add another.
                if (try? await remote.branchHead(branch)) == head { return branch }
                continue
            }
        }
        throw GitHubError.branchExists
    }

    // MARK: Status and merge

    /// Checks, merge and deploy for a chore PR, open or merged. cspell's words from every file count,
    /// and a successful deploy counts as live.
    public func status(of number: Int) async throws -> PublishStatus {
        try await publisher.status(pullRequest: number, spellingPath: nil, isPublishing: false, livePath: nil)
    }

    /// Squash-merges now, as long as the head is still `headSHA`. Returns the merge commit.
    public func merge(_ pr: PullRequest, headSHA: String) async throws -> String {
        let sha = try await remote.mergePullRequest(number: pr.number, commitTitle: Publisher.commitTitle(pr), sha: headSHA)
        try? await remote.deleteBranch(pr.headRef)
        return sha
    }

    /// Merges when the required checks pass, through GitHub auto-merge; merges now when they already have.
    /// Returns the merge commit when it merged now.
    @discardableResult
    public func mergeWhenGreen(_ pr: PullRequest) async throws -> String? {
        do {
            try await remote.enableAutoMerge(pullRequestID: pr.nodeID, commitHeadline: Publisher.commitTitle(pr))
            return nil
        } catch GitHubError.pullRequestIsClean {
            return try await merge(pr, headSHA: try await remote.branchHead(pr.headRef))
        }
    }

    public func cancelMergeWhenGreen(_ pr: PullRequest) async throws {
        try await remote.disableAutoMerge(pullRequestID: pr.nodeID)
    }
}

// MARK: Dictionary

extension SiteChores.Edit {
    public static let dictionaryTitle = "chore: update the spelling dictionary"

    /// Adds a word, lowercase, to `.vscode/cspell.json`.
    public static func addWord(_ word: String) throws(CSpellDictionary.Problem) -> SiteChores.Edit {
        let word = try CSpellDictionary.normalized(word)
        return dictionary(headline: "Add \(word) to the cspell dictionary") { try $0.add(word) }
    }

    /// Removes a word (in any case) from `.vscode/cspell.json`.
    public static func removeWord(_ word: String) -> SiteChores.Edit {
        dictionary(headline: "Remove \(word.lowercased()) from the cspell dictionary") { try $0.remove(word) }
    }

    /// Rewrites a word that predates the lowercase rule in lowercase.
    public static func lowercaseWord(_ word: String) -> SiteChores.Edit {
        dictionary(headline: "Lowercase \(word) in the cspell dictionary") { try $0.lowercasing(word) }
    }

    private static func dictionary(headline: String, _ change: @escaping @Sendable (CSpellDictionary) throws -> String) -> SiteChores.Edit {
        let path = CSpellDictionary.path
        return SiteChores.Edit(headline: headline, title: dictionaryTitle, paths: [path]) { files in
            guard let text = files[path] else { throw GitHubError.unexpectedResponse("\(path) is missing") }
            return [path: try change(try CSpellDictionary(text: text))]
        }
    }
}
