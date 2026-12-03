#if DEBUG
import Foundation
import GitHubKit

/// Branches, commits and pull requests in memory, with GitHub's rules for stale heads and duplicates.
/// Debug builds only: for tests, and for demo mode's drafts.
public final class InMemoryGitHub: DraftRemote, @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private var branches: [String: String] = [:]   // name → head oid
    private var trees: [String: [String: String]] = [:]  // oid → path → text
    private var prs: [Int: PullRequest] = [:]
    private var nextNumber = 101
    private var counter = 0
    public private(set) var calls: [String] = []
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
        lock.withLock {
            let pr = prs[number]!
            prs[number] = PullRequest(number: pr.number, nodeID: pr.nodeID, htmlURL: pr.htmlURL, title: pr.title, state: state,
                                      isDraft: pr.isDraft, headRef: pr.headRef, headSHA: pr.headSHA, baseRef: pr.baseRef)
        }
    }

    /// Opens a PR as if from another device.
    public func openPR(title: String, head: String) -> PullRequest {
        lock.withLock { makePR(title: title, head: head) }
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
            return makePR(title: title, head: head)
        }
    }

    public func updatePullRequest(number: Int, title: String) async throws -> PullRequest {
        try record("updatePullRequest \(number) \(title)")
        return lock.withLock {
            let pr = prs[number]!
            prs[number] = PullRequest(number: number, nodeID: pr.nodeID, htmlURL: pr.htmlURL, title: title, state: pr.state,
                                      isDraft: pr.isDraft, headRef: pr.headRef, headSHA: pr.headSHA, baseRef: pr.baseRef)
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
        _ = lock.withLock { branches.removeValue(forKey: branch) }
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
            let main = trees[Self.mainOid]!
            return head.filter { main[$0.key] != $0.value }.keys.sorted()
        }
    }

    public func blob(ref: String, path: String) async throws -> Blob? {
        try record("blob \(path)")
        return lock.withLock {
            let oid = branches[ref] ?? ref
            return trees[oid]?[path].map { Blob(oid: "b", byteSize: $0.utf8.count, text: $0) }
        }
    }

    // MARK: Private (call with the lock held)

    private func store(_ tree: [String: String], on branch: String) -> String {
        counter += 1
        let oid = String(format: "%040x", counter)
        trees[oid] = tree
        branches[branch] = oid
        return oid
    }

    private func makePR(title: String, head: String) -> PullRequest {
        let number = nextNumber
        nextNumber += 1
        let pr = PullRequest(number: number, nodeID: "PR_\(number)", htmlURL: URL(string: "https://github.com/pull/\(number)")!,
                             title: title, isDraft: true, headRef: head, headSHA: branches[head] ?? "", baseRef: "main")
        prs[number] = pr
        return pr
    }

    /// The PR with its branch's current head, as GitHub reports it.
    private func refreshed(_ pr: PullRequest) -> PullRequest {
        let head = lock.withLock { branches[pr.headRef] }
        return PullRequest(number: pr.number, nodeID: pr.nodeID, htmlURL: pr.htmlURL, title: pr.title, state: pr.state,
                           isDraft: pr.isDraft, headRef: pr.headRef, headSHA: head ?? pr.headSHA, baseRef: pr.baseRef)
    }
}
#endif
