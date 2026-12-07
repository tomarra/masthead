import Foundation
import GitHubKit
import SiteKit

/// Whether a published post's page is up: the permalink answers 200.
public protocol LiveCheck: Sendable {
    func isLive(_ url: URL) async -> Bool
}

/// Everything the Publish screen shows about a draft's PR, read in one go.
public struct PublishStatus: Hashable, Sendable {
    public enum Stage: String, Hashable, Sendable {
        /// Still a draft PR; Publish hasn't been tapped.
        case drafting
        case checksRunning
        case checksFailing
        /// Ready, checks green, waiting for a merge (by hand, or auto-merge about to fire).
        case readyToMerge
        case merged
        case deploying
        case deployFailed
        case live
        /// Closed without merging.
        case closed
    }

    public struct Check: Hashable, Sendable, Identifiable {
        public let name: String
        public let outcome: RunOutcome
        public let duration: TimeInterval?
        public let url: URL?
        public var id: String { name }
    }

    /// A word cspell flagged in this post, with the lines it's on.
    public struct Spelling: Hashable, Sendable, Identifiable {
        public let issue: SpellingIssue
        public let lines: [Int]
        public var id: String { issue.word }
    }

    /// One error a failing check reported, such as a Liquid error from Validate Build or a missing
    /// image from Validate Posts, with the file and line when the check gave them.
    public struct Problem: Hashable, Sendable, Identifiable {
        public let check: String
        public let message: String
        /// The repo file, such as `_posts/2026-12-03-Race.md`; nil when the check didn't name one.
        public let path: String?
        public let line: Int?
        public var id: String { "\(check) \(path ?? "") \(line ?? 0) \(message)" }

        public init(check: String, message: String, path: String? = nil, line: Int? = nil) {
            self.check = check
            self.message = message
            self.path = path
            self.line = line
        }

        /// GitHub files an annotation that names no file under `.github`, line 1.
        init(check: String, annotation: CheckAnnotation) {
            let located = !annotation.path.isEmpty && annotation.path != ".github"
            self.init(check: check, message: annotation.message,
                      path: located ? annotation.path : nil, line: located ? annotation.line : nil)
        }
    }

    public let pullRequest: PullRequest
    public let checks: [Check]
    public let spelling: [Spelling]
    /// Errors from failing checks other than spelling, in check order: what broke the build, a post's
    /// front matter, and so on.
    public let problems: [Problem]
    public let deploy: WorkflowRun?
    /// The permalink answered 200 after the deploy.
    public let isLive: Bool
    public let stage: Stage
    /// Out of draft. Publish's own record counts too: GitHub's REST reads lag the GraphQL change a few seconds.
    public let isReadyForReview: Bool

    public var isMerged: Bool { pullRequest.state == .merged }
    public var failingChecks: [Check] { checks.filter { $0.outcome == .failure } }
}

/// Publish, merge and deploy: from a draft PR to a live page.
public struct Publisher: Sendable {
    let remote: any DraftRemote
    let syncer: DraftSyncer
    let live: (any LiveCheck)?
    let build: (any SiteBuildSource)?
    let base: String
    let now: @Sendable () -> Date

    /// The checks the `main` ruleset requires; shown first, in this order.
    public static let requiredChecks = ["Validate PR Title", "Validate Build", "Validate Spelling"]
    public static let deployWorkflow = "jekyll_deploy.yml"
    /// How long after Publish a PR GitHub still reports as a draft counts as ready: REST reads lag the
    /// GraphQL change by a few seconds. Past it, GitHub is believed, so a draft stuck by an earlier
    /// failed Publish shows Publish again.
    static let readyLag: TimeInterval = 60

    public init(remote: any DraftRemote, images: (any DraftImageSource)? = nil, live: (any LiveCheck)? = nil,
                build: (any SiteBuildSource)? = nil, base: String = Site.defaultBranch,
                now: @escaping @Sendable () -> Date = { .now }) {
        self.remote = remote
        syncer = DraftSyncer(remote: remote, images: images, base: base, now: now)
        self.live = live
        self.build = build
        self.base = base
        self.now = now
    }

    // MARK: Status

    public func status(of draft: Draft) async throws -> PublishStatus? {
        guard let number = draft.remote?.pullRequest?.number else { return nil }
        return try await status(pullRequest: number, spellingPath: draft.remote?.path ?? draft.path.repoPath,
                                isPublishing: draft.publishing.map { now().timeIntervalSince($0.requestedAt) < Self.readyLag } ?? false,
                                livePath: String(draft.path.permalink.dropFirst()))
    }

    /// The status of any PR to `main`: its checks, the words cspell flagged in `spellingPath` (or in
    /// every file when nil), build errors, and after the merge its deploy and, given `livePath`, whether
    /// that page answers. `isPublishing` counts a draft PR as ready (Publish's own record).
    func status(pullRequest number: Int, spellingPath: String?, isPublishing: Bool, livePath: String?) async throws -> PublishStatus {
        let pr = try await remote.pullRequest(number: number)

        // The latest run of each check on the PR's head. Required ones first, then other Validate checks,
        // then anything else only when it fails (CodeQL and the like are noise otherwise).
        var latest: [String: CheckRun] = [:]
        for run in try await remote.checkRuns(ref: pr.headSHA) where (latest[run.name]?.id ?? .min) < run.id {
            latest[run.name] = run
        }
        let ordered = latest.values.sorted { a, b in
            let ia = Self.requiredChecks.firstIndex(of: a.name) ?? .max, ib = Self.requiredChecks.firstIndex(of: b.name) ?? .max
            return ia != ib ? ia < ib : a.name < b.name
        }
        .filter { Self.requiredChecks.contains($0.name) || $0.name.hasPrefix("Validate") || $0.outcome == .failure }
        let checks = ordered.map { run in
            PublishStatus.Check(name: run.name, outcome: run.outcome,
                                duration: zip2(run.startedAt, run.completedAt).map { $1.timeIntervalSince($0) }, url: run.htmlURL)
        }

        var spelling: [PublishStatus.Spelling] = []
        var problems: [PublishStatus.Problem] = []
        for run in ordered where run.outcome == .failure && run.annotationCount > 0 {
            let notes = try await remote.annotations(checkRunID: run.id)
            if run.name == "Validate Spelling" {
                var lines: [String: (SpellingIssue, [Int])] = [:]
                var order: [String] = []
                for note in notes where spellingPath == nil || note.path == spellingPath {
                    guard let issue = SpellingIssue(annotation: note.message) else { continue }
                    if lines[issue.word] == nil { order.append(issue.word); lines[issue.word] = (issue, []) }
                    lines[issue.word]!.1.append(note.line)
                }
                spelling = order.map { PublishStatus.Spelling(issue: lines[$0]!.0, lines: lines[$0]!.1.sorted()) }
            } else {
                // The runner's own "Process completed with exit code 1" says nothing the check's name doesn't.
                problems += notes.filter { $0.level == "failure" && !$0.message.hasPrefix("Process completed with exit code") }
                    .map { PublishStatus.Problem(check: run.name, annotation: $0) }
            }
        }

        var deploy: WorkflowRun?
        // The deploy's outcome as far as this merge goes: from the site's build stamp when it has
        // one, otherwise from the workflow runs.
        var deployed: RunOutcome?
        var isLive = false
        if pr.state == .merged, let sha = pr.mergeCommitSHA {
            deploy = try await remote.workflowRuns(workflowFile: Self.deployWorkflow, headSHA: sha).first
            switch await shipped(sha) {
            case true?:
                deployed = .success
            case false?:
                // Not on the site yet. Pages cancels a queued deploy when a newer push to main arrives,
                // so a failed run only means failed when no later run is still going to ship it.
                if let failed = deploy, failed.outcome == .failure {
                    let later = try await remote.recentWorkflowRuns(workflowFile: Self.deployWorkflow, count: 10)
                        .filter { $0.id > failed.id && $0.outcome != .failure }.max { $0.id < $1.id }
                    if let later { deploy = later }
                }
                // A finished run whose build the stamp doesn't show yet is still on its way.
                deployed = deploy?.outcome == .success ? .pending : deploy?.outcome
            case nil:
                if let failed = deploy, failed.outcome == .failure {
                    // No stamp to ask: a later deploy builds all of main, so one that succeeded after
                    // this run shipped this commit too.
                    let later = try await remote.recentWorkflowRuns(workflowFile: Self.deployWorkflow, count: 10)
                        .filter { $0.id > failed.id && $0.outcome == .success }.max { $0.id < $1.id }
                    if let later { deploy = later }
                }
                deployed = deploy?.outcome
            }
            if deployed == .success {
                if let live, let livePath {
                    isLive = await live.isLive(Site.url.appending(path: livePath))
                } else if livePath == nil {
                    isLive = true  // no page to wait for: deployed is live
                }
            }
        }

        let isDraft = pr.isDraft && !isPublishing
        let stage: PublishStatus.Stage = switch pr.state {
        case .closed: .closed
        case .merged:
            switch deployed {
            case .success: isLive ? .live : .deploying
            case .failure: .deployFailed
            default: deploy == nil ? .merged : .deploying
            }
        case .open:
            if checks.contains(where: { $0.outcome == .failure }) { .checksFailing }
            else if checks.isEmpty || checks.contains(where: { $0.outcome == .pending }) { isDraft ? .drafting : .checksRunning }
            else { isDraft ? .drafting : .readyToMerge }
        }
        return PublishStatus(pullRequest: pr, checks: checks, spelling: spelling, problems: problems,
                             deploy: deploy, isLive: isLive, stage: stage, isReadyForReview: !isDraft)
    }

    /// Whether the live site was built from `sha` or a later commit on `main`; nil when the site has
    /// no build stamp or GitHub can't say.
    func shipped(_ sha: String) async -> Bool? {
        guard let build, let stamp = await build.currentBuild() else { return nil }
        if stamp.sha == sha { return true }
        guard let comparison = try? await remote.compare(base: sha, head: stamp.sha) else { return nil }
        return comparison.headIncludesBase
    }

    // MARK: Publish

    /// Stamps the date and time now (unless `keepDate`, and never for an edit), syncs (which renames the
    /// file when the date changed), marks the PR ready for review, and turns on auto-merge when asked.
    /// A failure is recorded on the returned draft, like a sync's.
    public func publish(_ draft: Draft, keepDate: Bool, mergeWhenGreen: Bool) async -> Draft {
        var draft = draft
        if !keepDate, !draft.isEdit, var post = draft.post {
            let stamp = PostDate.stamp(now: now())
            post.date = stamp.date
            post.time = stamp.time
            let text = post.serialized()
            if text != draft.text {
                draft.text = text
                draft.updatedAt = now()
            }
        }
        draft = await syncer.sync(draft)
        guard draft.syncError == nil, draft.conflict == nil, let pr = draft.remote?.pullRequest else { return draft }
        do {
            let current = try await remote.pullRequest(number: pr.number)
            if current.isDraft {
                try await remote.markReadyForReview(pullRequestID: pr.nodeID)
            }
            // Recorded only once the PR is out of draft: the Publish screen treats this record as
            // "ready", and keeps offering Publish until it exists.
            draft.publishing = Draft.Publishing(requestedAt: now(), mergeWhenGreen: false)
            if mergeWhenGreen {
                try await enableAutoMerge(&draft, pullRequest: current)
                draft.publishing?.mergeWhenGreen = true
            }
        } catch {
            draft.syncError = DraftSyncer.describe(error)
        }
        return draft
    }

    /// Turns "merge when green" on or off for a published draft.
    public func setMergeWhenGreen(_ on: Bool, for draft: Draft) async -> Draft {
        var draft = draft
        guard let pr = draft.remote?.pullRequest, draft.publishing != nil else { return draft }
        do {
            if on {
                let current = try await remote.pullRequest(number: pr.number)
                try await enableAutoMerge(&draft, pullRequest: current)
            } else {
                try await remote.disableAutoMerge(pullRequestID: pr.nodeID)
            }
            draft.publishing?.mergeWhenGreen = on
            draft.syncError = nil
        } catch {
            draft.syncError = DraftSyncer.describe(error)
        }
        return draft
    }

    /// GitHub won't queue auto-merge for a PR that can merge right now, so merge it then.
    private func enableAutoMerge(_ draft: inout Draft, pullRequest pr: PullRequest) async throws {
        do {
            try await remote.enableAutoMerge(pullRequestID: pr.nodeID, commitHeadline: Self.commitTitle(pr))
        } catch GitHubError.pullRequestIsClean {
            draft = try await merge(draft)
        }
    }

    /// Squash-merges now, as long as nothing was pushed since the head this device last saw.
    public func merge(_ draft: Draft) async throws -> Draft {
        guard let state = draft.remote, let ref = state.pullRequest else { return draft }
        var draft = draft
        let sha = try await merge(pullRequest: ref.number, expectedHead: state.headOid, branch: state.branch)
        if draft.publishing == nil { draft.publishing = Draft.Publishing(requestedAt: now(), mergeWhenGreen: false) }
        draft.publishing?.mergeCommitSHA = sha
        return draft
    }

    /// Squash-merges any pull request with its title as the commit, as long as its head is still
    /// `expectedHead`, then deletes `branch`. Returns the merge commit's sha.
    public func merge(pullRequest number: Int, expectedHead: String, branch: String) async throws -> String {
        let pr = try await remote.pullRequest(number: number)
        let sha = try await remote.mergePullRequest(number: pr.number, commitTitle: Self.commitTitle(pr), sha: expectedHead)
        // The repo deletes merged branches; this covers it being switched off.
        try? await remote.deleteBranch(branch)
        return sha
    }

    /// Records a merge seen in a status read (auto-merge, or the web).
    public static func noteMerge(_ status: PublishStatus, on draft: Draft) -> Draft {
        guard status.isMerged, let sha = status.pullRequest.mergeCommitSHA, draft.publishing?.mergeCommitSHA != sha else { return draft }
        var draft = draft
        if draft.publishing == nil { draft.publishing = Draft.Publishing(requestedAt: draft.updatedAt, mergeWhenGreen: false) }
        draft.publishing?.mergeCommitSHA = sha
        return draft
    }

    /// `feat: Title (#101)`: the PR title, as the squash commit on `main`.
    static func commitTitle(_ pr: PullRequest) -> String {
        "\(pr.title) (#\(pr.number))"
    }

    // MARK: Spelling

    /// Adds a word, in lowercase, to `.vscode/cspell.json` on the draft's branch, so the spelling check
    /// passes on the next run. Returns the draft with the new head.
    public func addToDictionary(_ word: String, draft: Draft) async throws -> Draft {
        guard var state = draft.remote else { return draft }
        var draft = draft
        guard let text = try await remote.blob(ref: state.headOid, path: CSpellDictionary.path)?.text else {
            throw GitHubError.unexpectedResponse("\(CSpellDictionary.path) is missing")
        }
        guard let updated = try CSpellDictionary(text: text).adding(word) else { return draft }  // already there
        let commit = try await remote.commit(
            to: state.branch, expectedHeadOid: state.headOid, headline: "Add \(word.lowercased()) to the cspell dictionary", body: nil,
            additions: [FileAddition(path: CSpellDictionary.path, text: updated)], deletions: []
        )
        state.headOid = commit.oid
        draft.remote = state
        return draft
    }
}

private func zip2<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
    guard let a, let b else { return nil }
    return (a, b)
}
