import Foundation
import GitHubKit
import SiteKit

/// The GitHub calls Link health needs on top of the drafts' ones. `GitHubClient` in the app; a fake in tests.
public protocol LinkHealthRemote: DraftRemote {
    func issues(labels: [String], state: GitHubIssue.State) async throws -> [GitHubIssue]
    func dispatchWorkflow(_ workflowFile: String, ref: String) async throws
    func pullRequestBody(number: Int) async throws -> String?
    func updatePullRequestBody(number: Int, body: String) async throws
}

extension GitHubClient: LinkHealthRemote {}

/// The open "Link Checker Report" issues, split into broken links.
public struct LinkHealthReport: Hashable, Sendable, Codable {
    /// Open reports, newest first. Usually one: the site keeps a single report up to date.
    public let issues: [GitHubIssue]
    /// Every broken link across them, once each; the newest report's entry wins.
    public let links: [BrokenLink]
    /// When the checker last ran, from the newest report's recorded time; nil in caches from before.
    private let checkedAt: Date?

    /// `closed`: reports closed since, which still record when the checker ran (a clean run closes
    /// the report).
    public init(issues: [GitHubIssue], closed: [GitHubIssue] = []) {
        self.issues = issues.sorted { $0.createdAt > $1.createdAt }
        var seen = Set<String>()
        var links: [BrokenLink] = []
        for issue in self.issues {
            for link in LinkCheckReport.brokenLinks(in: issue.body) where seen.insert(link.id).inserted {
                links.append(link)
            }
        }
        self.links = links
        checkedAt = (issues + closed).compactMap { LinkCheckReport.MachineReadable(body: $0.body)?.checkedAt }.max()
    }

    public static let empty = LinkHealthReport(issues: [])

    /// When the checker last ran: the time the newest report records, or for older reports, when the
    /// newest open one was opened (the last run that found something).
    public var lastRun: Date? { checkedAt ?? issues.first?.createdAt }
}

/// What to do about one broken link.
public struct LinkFix: Hashable, Sendable, Codable, Identifiable {
    public enum Action: Hashable, Sendable, Codable {
        /// Swap the URL for another, such as an Internet Archive copy.
        case replace(with: String)
        /// Keep the words, drop the link.
        case unlink
        /// Add the URL to `.lycheeignore`.
        case ignore
    }

    public let link: BrokenLink
    public let action: Action
    public var id: String { link.id }

    public init(link: BrokenLink, action: Action) {
        self.link = link
        self.action = action
    }

    /// "Replaced", "Unlinked", "Ignored".
    public var pastTense: String {
        switch action {
        case .replace: "Replaced"
        case .unlink: "Unlinked"
        case .ignore: "Ignored"
        }
    }
}

/// The `fix/links-<date>` branch and its PR.
public struct LinkFixBranch: Hashable, Sendable, Codable {
    public var branch: String
    /// The head this device last saw; every commit sends it as `expectedHeadOid`.
    public var headOid: String
    public var pullRequest: Draft.PullRequestRef?
    /// The fixes committed to the branch from this device, for the table's labels.
    public var applied: [LinkFix]

    public init(branch: String, headOid: String, pullRequest: Draft.PullRequestRef? = nil, applied: [LinkFix] = []) {
        self.branch = branch
        self.headOid = headOid
        self.pullRequest = pullRequest
        self.applied = applied
    }
}

/// Link health: reads the link checker's reports, applies fixes as minimal text edits on one
/// `fix/links-<date>` branch, and opens one `fix:` PR that closes the reports when merged.
public struct LinkFixer: Sendable {
    let remote: any LinkHealthRemote
    let base: String
    let now: @Sendable () -> Date
    public let publisher: Publisher

    public static let branchPrefix = "fix/links-"
    public static let pullRequestTitle = "fix: repair broken links"
    /// Branch names to try when today's is taken: `-2` … `-9`.
    static let branchAttempts = 9

    public init(remote: any LinkHealthRemote, live: (any LiveCheck)? = nil, build: (any SiteBuildSource)? = nil,
                base: String = Site.defaultBranch, now: @escaping @Sendable () -> Date = { .now }) {
        self.remote = remote
        self.base = base
        self.now = now
        publisher = Publisher(remote: remote, live: live, build: build, base: base, now: now)
    }

    public enum FixError: Error, Equatable, LocalizedError {
        /// None of the fixes changed anything: every link was already gone.
        case nothingToChange

        public var errorDescription: String? {
            switch self {
            case .nothingToChange: "Those links are already gone from the site, so there's nothing to commit."
            }
        }
    }

    // MARK: Reading

    /// The open "Link Checker Report" issues, and when the checker last ran (a clean run closes the
    /// report, so closed ones count for that).
    public func report() async throws -> LinkHealthReport {
        let reports = try await remote.issues(labels: [LinkCheckReport.issueLabel], state: .all)
            .filter { $0.title == LinkCheckReport.issueTitle }
        return LinkHealthReport(issues: reports.filter { $0.state == .open },
                                closed: reports.filter { $0.state == .closed }.prefix(5).map { $0 })
    }

    /// An open link-fix PR, from this device or another, to keep adding to.
    public func existingBranch() async throws -> LinkFixBranch? {
        let open = try await remote.openPullRequests(base: base)
        guard let pr = open.filter({ $0.headRef.hasPrefix(Self.branchPrefix) }).max(by: { $0.number < $1.number }) else { return nil }
        return LinkFixBranch(branch: pr.headRef, headOid: pr.headSHA, pullRequest: .init(pr))
    }

    /// A file's text at `ref` (`main` or the fix branch's head); nil when it doesn't exist.
    public func text(of path: String, at ref: String? = nil) async throws -> String? {
        try await remote.blob(ref: ref ?? base, path: path)?.text
    }

    /// Starts the link checker on `main`. It opens a new report if it finds anything.
    public func runChecker() async throws {
        try await remote.dispatchWorkflow(LinkCheckReport.workflowFile, ref: base)
    }

    // MARK: Fixing

    /// `fix/links-2026-12-02`, dated today in the site's timezone.
    public func branchName() -> String {
        Self.branchPrefix + PostDate.today(now: now()).description
    }

    /// Commits `fixes` to the fix branch (creating it from `main` the first time) in one commit, then
    /// opens the PR, which closes `closing` when merged. Each edit is a minimal text edit on the file as
    /// it is on the branch, so fixes from earlier commits stay. A link already gone is skipped.
    public func apply(_ fixes: [LinkFix], to branch: LinkFixBranch?, closing: [Int]) async throws -> LinkFixBranch {
        var state: LinkFixBranch
        var changed: [String: String]
        var current = branch
        if current == nil { current = try await existingBranch() }
        if let branch = current {
            state = branch
            do {
                changed = try await edits(fixes, at: state.headOid)
                if !changed.isEmpty { try await commit(changed, fixes: fixes, to: &state) }
            } catch GitHubError.staleHead {
                // Another device pushed to the branch: build the edits again on its head.
                state.headOid = try await remote.branchHead(state.branch)
                changed = try await edits(fixes, at: state.headOid)
                if !changed.isEmpty { try await commit(changed, fixes: fixes, to: &state) }
            }
        } else {
            // Work out the edits before making a branch, so a no-op leaves nothing behind.
            let head = try await remote.branchHead(base)
            changed = try await edits(fixes, at: head)
            guard !changed.isEmpty else { throw FixError.nothingToChange }
            state = try await createBranch(from: head)
            try await commit(changed, fixes: fixes, to: &state)
        }
        state.applied.removeAll { applied in fixes.contains { $0.id == applied.id } }
        state.applied += fixes

        if state.pullRequest == nil {
            let body = Self.pullRequestBody(fixes: fixes, closing: closing)
            let pr: PullRequest
            do {
                pr = try await remote.openPullRequest(title: Self.pullRequestTitle, head: state.branch, base: base, body: body, draft: false)
            } catch GitHubError.pullRequestExists {
                guard let existing = try await remote.openPullRequests(base: base).first(where: { $0.headRef == state.branch }) else {
                    throw GitHubError.pullRequestExists
                }
                pr = existing
            }
            state.pullRequest = .init(pr)
        } else if let pr = state.pullRequest {
            // A report that arrived after the PR opened is closed by it too, and the new fixes are listed.
            let body = try await remote.pullRequestBody(number: pr.number) ?? ""
            if let updated = Self.updatedPullRequestBody(body, fixes: fixes, closing: closing) {
                try await remote.updatePullRequestBody(number: pr.number, body: updated)
            }
        }
        return state
    }

    /// The new text of each file the fixes change, read at `ref`.
    func edits(_ fixes: [LinkFix], at ref: String) async throws -> [String: String] {
        var texts: [String: String] = [:]
        var original: [String: String] = [:]
        func load(_ path: String) async throws -> String? {
            if let text = texts[path] { return text }
            guard let text = try await remote.blob(ref: ref, path: path)?.text else { return nil }
            original[path] = text
            texts[path] = text
            return text
        }

        for fix in fixes {
            switch fix.action {
            case .replace(let url):
                guard let text = try await load(fix.link.path) else { continue }
                texts[fix.link.path] = (try? LinkEditor.replacing(fix.link.url, with: url, in: text)) ?? text
            case .unlink:
                guard let text = try await load(fix.link.path) else { continue }
                texts[fix.link.path] = (try? LinkEditor.unlinking(fix.link.url, in: text)) ?? text
            case .ignore:
                let path = LinkCheckReport.ignoreFile
                let text = try await load(path) ?? ""
                if original[path] == nil { original[path] = "" }
                if LycheeIgnore.ignores(fix.link.url, in: text) { continue }
                texts[path] = LycheeIgnore.adding(fix.link.url, to: text) ?? text
            }
        }
        return texts.filter { original[$0.key] != $0.value }
    }

    private func createBranch(from head: String) async throws -> LinkFixBranch {
        let name = branchName()
        for attempt in 1...Self.branchAttempts {
            let branch = attempt == 1 ? name : "\(name)-\(attempt)"
            do {
                _ = try await remote.createBranch(branch, from: head)
                return LinkFixBranch(branch: branch, headOid: head)
            } catch GitHubError.branchExists {
                continue
            }
        }
        throw GitHubError.branchExists
    }

    private func commit(_ files: [String: String], fixes: [LinkFix], to state: inout LinkFixBranch) async throws {
        let count = fixes.count
        let headline = count == 1 ? "Repair a broken link" : "Repair \(count) broken links"
        let body = fixes.map(Self.describe).joined(separator: "\n")
        let commit = try await remote.commit(
            to: state.branch, expectedHeadOid: state.headOid, headline: headline, body: body,
            additions: files.keys.sorted().map { FileAddition(path: $0, text: files[$0]!) }, deletions: []
        )
        state.headOid = commit.oid
    }

    static func describe(_ fix: LinkFix) -> String {
        switch fix.action {
        case .replace(let url): "- Replaced \(fix.link.url) with \(url) in \(fix.link.path)"
        case .unlink: "- Unlinked \(fix.link.url) in \(fix.link.path)"
        case .ignore: "- Ignored \(fix.link.url) in \(LinkCheckReport.ignoreFile)"
        }
    }

    /// `Closes #101`, then what changed. GitHub closes the report when the PR merges.
    static func pullRequestBody(fixes: [LinkFix], closing: [Int]) -> String {
        let closes = closing.sorted().map { "Closes #\($0)" }.joined(separator: "\n")
        let changes = fixes.map(describe).joined(separator: "\n")
        return [closes, "Broken links from the link checker, fixed in Masthead:", changes]
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// The links already fixed on the branch: gone from their file, or matched by its `.lycheeignore`.
    /// Covers fixes pushed from another device, which `applied` doesn't know about.
    public func fixed(_ links: [BrokenLink], on branch: LinkFixBranch) async throws -> Set<BrokenLink.ID> {
        var texts: [String: String?] = [:]
        func text(_ path: String) async throws -> String? {
            if let cached = texts[path] { return cached }
            let loaded = try await remote.blob(ref: branch.headOid, path: path)?.text
            texts[path] = loaded
            return loaded
        }
        let ignore = try await text(LinkCheckReport.ignoreFile) ?? ""
        var result = Set<BrokenLink.ID>()
        for link in links {
            if LycheeIgnore.ignores(link.url, in: ignore) {
                result.insert(link.id)
            } else if let file = try await text(link.path), LinkEditor.occurrences(of: link.url, in: file).isEmpty {
                result.insert(link.id)
            }
        }
        return result
    }

    /// `body` with a `Closes #N` line for each report it doesn't close yet, at the top, and a line for
    /// each fix it doesn't list, at the end. Nil when it already has them all.
    static func updatedPullRequestBody(_ body: String, fixes: [LinkFix], closing: [Int]) -> String? {
        let closed = Set(body.matches(of: /(?i)\b(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?)\s+#(\d+)/).compactMap { Int($0.output.1) })
        let closes = Array(Set(closing).subtracting(closed)).sorted().map { "Closes #\($0)" }
        var listed = Set(body.split(separator: "\n").map(String.init))
        let changes = fixes.map(describe).filter { listed.insert($0).inserted }
        guard !closes.isEmpty || !changes.isEmpty else { return nil }
        var result = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !closes.isEmpty { result = closes.joined(separator: "\n") + (result.isEmpty ? "" : "\n" + result) }
        if !changes.isEmpty { result += (result.isEmpty ? "" : "\n") + changes.joined(separator: "\n") }
        return result
    }

    // MARK: Status and merge

    /// Checks, merge and deploy for the fix PR, as the Publish screen shows them.
    public func status(of branch: LinkFixBranch) async throws -> PublishStatus? {
        guard let pr = branch.pullRequest else { return nil }
        return try await publisher.status(pullRequest: pr.number, spellingPath: nil, isPublishing: true, livePath: nil)
    }

    /// Squash-merges the fix PR, which closes the reports. Returns the merge commit's sha.
    public func merge(_ branch: LinkFixBranch) async throws -> String? {
        guard let pr = branch.pullRequest else { return nil }
        return try await publisher.merge(pullRequest: pr.number, expectedHead: branch.headOid, branch: branch.branch)
    }
}

extension PostIndex {
    /// The post a broken link was found in: by repo path, or by filename when lychee printed the path
    /// differently. Nil for pages, layouts and includes.
    public func post(for link: BrokenLink) -> IndexedPost? {
        if let post = posts.first(where: { $0.path == link.path }) { return post }
        let filename = link.path.split(separator: "/").last.map(String.init) ?? link.path
        guard filename.hasSuffix(".md") else { return nil }
        return posts.first { $0.filename == filename }
    }
}
