#if DEBUG
import Foundation
import GitHubKit

/// Branches, commits and pull requests in memory, with GitHub's rules for stale heads and duplicates.
/// Debug builds only: for tests, and for demo mode's drafts.
public final class InMemoryGitHub: LinkHealthRemote, ActivitySource, @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private var branches: [String: String] = [:]   // name → head oid
    private var trees: [String: [String: String]] = [:]  // oid → path → text
    private var bases: [String: String] = [:]  // branch → the oid it was made from
    private var parents: [String: String] = [:]  // oid → the head it was committed on top of
    private var prs: [Int: PullRequest] = [:]
    private var nextNumber = 101
    private var counter = 0
    public private(set) var calls: [String] = []
    private var checks: [String: [CheckRun]] = [:]  // head sha → runs
    private var notes: [Int: [CheckAnnotation]] = [:]  // check run id → annotations
    private var deploys: [String: [WorkflowRun]] = [:]  // merge sha → runs
    private var autoMerge: Set<Int> = []
    private var mergeCommits: [Int: String] = [:]
    private var mergedDates: [Int: Date] = [:]
    public private(set) var reruns: [Int] = []
    private var bodies: [Int: String] = [:]  // PR number → body
    private var issueList: [GitHubIssue] = []
    /// Workflow files dispatched, in order.
    public private(set) var dispatched: [String] = []
    /// Thrown by the next call whose name starts with the key, then cleared.
    public var failures: [String: any Error] = [:]

    public static let mainOid = String(repeating: "a", count: 40)

    public init(main files: [String: String] = [:]) {
        branches["main"] = Self.mainOid
        trees[Self.mainOid] = files
    }

    // MARK: Test helpers

    public func head(_ branch: String) -> String? { lock.withLock { branches[branch] } }
    public func files(on branch: String) -> [String: String] { lock.withLock { branches[branch].flatMap { trees[$0] } ?? [:] } }
    public func pull(_ number: Int) -> PullRequest? { lock.withLock { prs[number] }.map(refreshed) }
    public var branchNames: [String] { lock.withLock { branches.keys.sorted() } }

    /// Another device (or the web) commits to a branch.
    @discardableResult
    public func push(to branch: String, set files: [String: String], delete: [String] = []) -> String {
        lock.withLock {
            var tree = trees[branches[branch]!]!
            for (path, text) in files { tree[path] = text }
            for path in delete { tree[path] = nil }
            return store(tree, on: branch)
        }
    }

    public func setState(_ number: Int, _ state: PullRequest.State) {
        lock.withLock { update(number) { $0.state = state } }
    }

    /// CI reports these check runs for a commit (the PR's head).
    public func setChecks(_ runs: [CheckRun], on sha: String, annotations: [Int: [CheckAnnotation]] = [:]) {
        lock.withLock {
            checks[sha] = runs
            notes.merge(annotations) { _, new in new }
        }
    }

    /// The deploy workflow reports these runs for a merge commit.
    public func setDeploys(_ runs: [WorkflowRun], for sha: String) {
        lock.withLock { deploys[sha] = runs }
    }

    /// GitHub's auto-merge firing: merges an open PR that has auto-merge on.
    @discardableResult
    public func fireAutoMerge(_ number: Int) -> String? {
        lock.withLock {
            guard autoMerge.contains(number), let pr = prs[number], pr.state == .open else { return nil }
            return merge(pr)
        }
    }

    /// An issue, such as the link checker's report, as GitHub Actions would open it.
    public func addIssue(_ issue: GitHubIssue) {
        lock.withLock { issueList.append(issue) }
    }

    public func issue(_ number: Int) -> GitHubIssue? { lock.withLock { issueList.first { $0.number == number } } }

    /// A PR's description, as opened.
    public func body(ofPullRequest number: Int) -> String? { lock.withLock { bodies[number] } }

    /// Opens a PR as if from another device: a draft unless `draft` is false.
    public func openPR(title: String, head: String, draft: Bool = true) -> PullRequest {
        lock.withLock { makePR(title: title, head: head, draft: draft) }
    }

    // MARK: DraftRemote

    private func record(_ call: String) throws {
        try lock.withLock {
            calls.append(call)
            if let key = failures.keys.first(where: { call.hasPrefix($0) }) {
                let error = failures.removeValue(forKey: key)!
                throw error
            }
        }
    }

    public func branchHead(_ branch: String) async throws -> String {
        try record("branchHead \(branch)")
        guard let head = head(branch) else { throw GitHubError.notFound }
        return head
    }

    public func createBranch(_ branch: String, from sha: String) async throws -> String {
        try record("createBranch \(branch)")
        return try lock.withLock {
            guard branches[branch] == nil else { throw GitHubError.branchExists }
            branches[branch] = sha
            bases[branch] = sha
            return sha
        }
    }

    public func commit(to branch: String, expectedHeadOid: String, headline: String, body: String?,
                additions: [FileAddition], deletions: [String]) async throws -> Commit {
        try record("commit \(branch) \(headline)")
        return try lock.withLock {
            guard let head = branches[branch] else { throw GitHubError.notFound }
            guard head == expectedHeadOid else {
                throw GitHubError.staleHead(message: "Expected branch to point to \"\(expectedHeadOid)\" but it did not.")
            }
            var tree = trees[head]!
            for path in deletions { tree[path] = nil }
            for file in additions { tree[file.path] = String(decoding: file.contents, as: UTF8.self) }
            let oid = store(tree, on: branch)
            return Commit(oid: oid, url: URL(string: "https://github.com/commit/\(oid)")!)
        }
    }

    public func openPullRequest(title: String, head: String, base: String, body: String?, draft: Bool) async throws -> PullRequest {
        try record("openPullRequest \(title)")
        return try lock.withLock {
            if prs.values.contains(where: { $0.headRef == head && $0.state == .open }) { throw GitHubError.pullRequestExists }
            // GitHub refuses a PR for a branch with nothing on it.
            if let tip = branches[head], tip == bases[head] {
                throw GitHubError.http(status: 422, message: "No commits between \(base) and \(head)")
            }
            let pr = makePR(title: title, head: head, draft: draft)
            bodies[pr.number] = body
            return pr
        }
    }

    public func pullRequestBody(number: Int) async throws -> String? {
        try record("pullRequestBody \(number)")
        return lock.withLock { bodies[number] }
    }

    public func updatePullRequestBody(number: Int, body: String) async throws {
        try record("updatePullRequestBody \(number)")
        lock.withLock { bodies[number] = body }
    }

    public func updatePullRequest(number: Int, title: String) async throws -> PullRequest {
        try record("updatePullRequest \(number) \(title)")
        return lock.withLock {
            update(number) { $0.title = title }
            return refreshed(prs[number]!)
        }
    }

    public func closePullRequest(number: Int) async throws -> PullRequest {
        try record("closePullRequest \(number)")
        setState(number, .closed)
        return pull(number)!
    }

    public func deleteBranch(_ branch: String) async throws {
        try record("deleteBranch \(branch)")
        lock.withLock {
            branches.removeValue(forKey: branch)
            // GitHub closes the open PRs whose head branch is deleted.
            for pr in prs.values where pr.headRef == branch && pr.state == .open { update(pr.number) { $0.state = .closed } }
        }
    }

    public func openPullRequests(base: String) async throws -> [PullRequest] {
        try record("openPullRequests")
        return lock.withLock { prs.values.filter { $0.state == .open }.sorted { $0.number > $1.number } }.map(refreshed)
    }

    public func pullRequest(number: Int) async throws -> PullRequest {
        try record("pullRequest \(number)")
        guard let pr = pull(number) else { throw GitHubError.notFound }
        return pr
    }

    public func pullRequestFiles(number: Int) async throws -> [String] {
        try record("pullRequestFiles \(number)")
        return lock.withLock {
            let pr = prs[number]!
            let head = branches[pr.headRef].flatMap { trees[$0] } ?? [:]
            // Against the merge base, as GitHub compares: changes made to main since don't count.
            let base = trees[bases[pr.headRef] ?? Self.mainOid] ?? [:]
            let changed = head.filter { base[$0.key] != $0.value }.keys
            let removed = base.keys.filter { head[$0] == nil }
            return Set(changed).union(removed).sorted()
        }
    }

    public func blob(ref: String, path: String) async throws -> Blob? {
        try record("blob \(path)")
        return lock.withLock {
            let oid = branches[ref] ?? ref
            return trees[oid]?[path].map { Blob(oid: "b", byteSize: $0.utf8.count, text: $0) }
        }
    }

    public func checkRuns(ref: String) async throws -> [CheckRun] {
        try record("checkRuns \(ref)")
        return lock.withLock { checks[ref] ?? [] }
    }

    public func annotations(checkRunID: Int) async throws -> [CheckAnnotation] {
        try record("annotations \(checkRunID)")
        return lock.withLock { notes[checkRunID] ?? [] }
    }

    public func markReadyForReview(pullRequestID: String) async throws {
        try record("markReadyForReview \(pullRequestID)")
        lock.withLock {
            guard let number = prs.values.first(where: { $0.nodeID == pullRequestID })?.number else { return }
            update(number) { $0.isDraft = false }
        }
    }

    public func enableAutoMerge(pullRequestID: String, commitHeadline: String) async throws {
        try record("enableAutoMerge \(pullRequestID) \(commitHeadline)")
        try lock.withLock {
            guard let pr = prs.values.first(where: { $0.nodeID == pullRequestID }) else { throw GitHubError.notFound }
            // GitHub refuses auto-merge when the PR could merge now: every check on its head passed.
            let runs = checks[refreshed(pr).headSHA] ?? []
            if !runs.isEmpty, runs.allSatisfy({ $0.outcome == .success || $0.outcome == .neutral }) {
                throw GitHubError.pullRequestIsClean
            }
            autoMerge.insert(pr.number)
        }
    }

    public func disableAutoMerge(pullRequestID: String) async throws {
        try record("disableAutoMerge \(pullRequestID)")
        lock.withLock {
            if let number = prs.values.first(where: { $0.nodeID == pullRequestID })?.number { autoMerge.remove(number) }
        }
    }

    public func mergePullRequest(number: Int, commitTitle: String, sha: String) async throws -> String {
        try record("mergePullRequest \(number) \(commitTitle)")
        return try lock.withLock {
            guard let pr = prs[number], pr.state == .open else { throw GitHubError.http(status: 405, message: "Pull Request is not mergeable") }
            guard !pr.isDraft else { throw GitHubError.http(status: 405, message: "Pull Request is still a draft") }
            guard refreshed(pr).headSHA == sha else { throw GitHubError.http(status: 409, message: "Head branch was modified.") }
            return merge(pr)
        }
    }

    public func workflowRuns(workflowFile: String, headSHA: String) async throws -> [WorkflowRun] {
        try record("workflowRuns \(workflowFile) \(headSHA)")
        return lock.withLock { deploys[headSHA] ?? [] }
    }

    public func issues(labels: [String], state: GitHubIssue.State) async throws -> [GitHubIssue] {
        try record("issues \(labels.joined(separator: ","))")
        return lock.withLock {
            issueList.filter { issue in
                Set(labels).isSubset(of: issue.labels) && (state == .all || issue.state == state)
            }
            .sorted { $0.createdAt > $1.createdAt }
        }
    }

    public func recentlyClosedPullRequests(base: String, count: Int) async throws -> [PullRequest] {
        try record("recentlyClosedPullRequests")
        return lock.withLock { prs.values.filter { $0.state != .open }.sorted { $0.number > $1.number }.prefix(count) }.map(refreshed)
    }

    public func recentWorkflowRuns(workflowFile: String, count: Int) async throws -> [WorkflowRun] {
        try record("recentWorkflowRuns \(workflowFile)")
        return lock.withLock { Array(deploys.values.joined().sorted { $0.id > $1.id }.prefix(count)) }
    }

    public func compare(base: String, head: String) async throws -> CommitComparison {
        try record("compare \(base) \(head)")
        return lock.withLock {
            func reaches(_ from: String, _ target: String) -> Bool {
                var oid: String? = from
                while let current = oid {
                    if current == target { return true }
                    oid = parents[current]
                }
                return false
            }
            if base == head { return .identical }
            if reaches(head, base) { return .ahead }
            if reaches(base, head) { return .behind }
            return .diverged
        }
    }

    public func rerunFailedJobs(runID: Int) async throws {
        try record("rerunFailedJobs \(runID)")
        lock.withLock { reruns.append(runID) }
    }

    public func dispatchWorkflow(_ workflowFile: String, ref: String) async throws {
        try record("dispatchWorkflow \(workflowFile) \(ref)")
        lock.withLock { dispatched.append(workflowFile) }
    }

    // MARK: Private (call with the lock held)

    /// Squash-merges: main takes the branch's changes since its base (main's own changes since stay),
    /// and the branch is deleted.
    private func merge(_ pr: PullRequest) -> String {
        let head = branches[pr.headRef] ?? pr.headSHA
        let headTree = trees[head] ?? [:]
        var tree: [String: String]
        if let base = bases[pr.headRef].flatMap({ trees[$0] }) {
            tree = trees[branches["main"]!] ?? [:]
            for (path, text) in headTree where base[path] != text { tree[path] = text }
            for path in base.keys where headTree[path] == nil { tree[path] = nil }
        } else {
            tree = headTree  // a branch made outside the fake: no base to diff against
        }
        let oid = store(tree, on: "main")
        branches.removeValue(forKey: pr.headRef)
        mergeCommits[pr.number] = oid
        mergedDates[pr.number] = Date()
        autoMerge.remove(pr.number)
        update(pr.number) { $0.state = .merged; $0.headSHA = head }
        // GitHub closes the issues a merged PR's description says it closes.
        let closed = Set((bodies[pr.number] ?? "").matches(of: /(?i)\b(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?) #(\d+)/).compactMap { Int($0.output.1) })
        issueList = issueList.map { issue in
            guard closed.contains(issue.number) else { return issue }
            return GitHubIssue(number: issue.number, nodeID: issue.nodeID, title: issue.title, state: .closed, htmlURL: issue.htmlURL,
                         body: issue.body, createdAt: issue.createdAt, updatedAt: issue.updatedAt, labels: issue.labels)
        }
        return oid
    }

    private struct MutablePR {
        var title: String, state: PullRequest.State, isDraft: Bool, headSHA: String
    }

    private func update(_ number: Int, _ change: (inout MutablePR) -> Void) {
        guard let pr = prs[number] else { return }
        var m = MutablePR(title: pr.title, state: pr.state, isDraft: pr.isDraft, headSHA: pr.headSHA)
        change(&m)
        prs[number] = PullRequest(number: pr.number, nodeID: pr.nodeID, htmlURL: pr.htmlURL, title: m.title, state: m.state,
                                  isDraft: m.isDraft, headRef: pr.headRef, headSHA: m.headSHA, baseRef: pr.baseRef)
    }

    private func store(_ tree: [String: String], on branch: String) -> String {
        counter += 1
        let oid = String(format: "%040x", counter)
        trees[oid] = tree
        if let previous = branches[branch] { parents[oid] = previous }
        branches[branch] = oid
        return oid
    }

    private func makePR(title: String, head: String, draft: Bool = true) -> PullRequest {
        let number = nextNumber
        nextNumber += 1
        let pr = PullRequest(number: number, nodeID: "PR_\(number)", htmlURL: URL(string: "https://github.com/pull/\(number)")!,
                             title: title, isDraft: draft, headRef: head, headSHA: branches[head] ?? "", baseRef: "main")
        prs[number] = pr
        return pr
    }

    /// The PR with its branch's current head, auto-merge and merge commit, as GitHub reports it.
    private func refreshed(_ pr: PullRequest) -> PullRequest {
        lock.withLock {
            PullRequest(number: pr.number, nodeID: pr.nodeID, htmlURL: pr.htmlURL, title: pr.title, state: pr.state,
                        isDraft: pr.isDraft, headRef: pr.headRef, headSHA: branches[pr.headRef] ?? pr.headSHA, baseRef: pr.baseRef,
                        mergeCommitSHA: pr.state == .merged ? mergeCommits[pr.number] : nil, autoMergeEnabled: autoMerge.contains(pr.number),
                        mergedAt: pr.state == .merged ? mergedDates[pr.number] : nil)
        }
    }
}
#endif
