import Foundation
import GitHubKit
import Observation
import SiteKit
import SyncEngine

/// Link health: the link checker's open reports, the fixes picked for each broken link, and the one
/// `fix/links-<date>` PR they ride on.
///
/// Picked fixes wait on this device until "Open fix PR", which commits them all at once. After that,
/// new fixes add a commit to the same branch. Merging the PR closes the report issue.
@MainActor
@Observable
final class LinkHealth {
    private(set) var report: LinkHealthReport = .empty
    /// Fixes picked here and not yet committed.
    private(set) var staged: [LinkFix] = []
    /// The open fix PR's branch, from this device or another.
    private(set) var branch: LinkFixBranch?
    /// Links the branch already fixes, whichever device committed the fix.
    private(set) var fixedOnBranch: Set<BrokenLink.ID> = []
    private(set) var status: PublishStatus?
    /// File texts at the fix branch's head (or `main`), for Replace's context and Unlink's availability.
    private(set) var texts: [String: String] = [:]
    private(set) var isLoading = false
    private(set) var isWorking = false
    private(set) var hasLoaded = false
    var problem: String?
    /// "Run checker now" was tapped; the new report arrives when the run finishes.
    private(set) var checkerStartedAt: Date?

    private let fixer: LinkFixer?
    let archive: any ArchiveLookup
    private let now: @Sendable () -> Date

    init(remote: (any LinkHealthRemote)?, archive: any ArchiveLookup = WaybackArchive(), live: (any LiveCheck)? = nil,
         build: (any SiteBuildSource)? = nil, now: @escaping @Sendable () -> Date = { .now }) {
        fixer = remote.map { LinkFixer(remote: $0, live: live, build: build, now: now) }
        self.archive = archive
        self.now = now
    }

    var links: [BrokenLink] { report.links }

    /// The sidebar's badge: broken links in the open reports.
    var count: Int { report.links.count }

    /// `fix/links-2026-12-02`: the open PR's branch, or the one Open fix PR will make.
    var branchName: String { branch?.branch ?? fixer?.branchName() ?? LinkFixer.branchPrefix + PostDate.today().description }

    /// What's been decided for a link: picked here, committed from here, or found fixed on the branch.
    enum Resolution: Equatable {
        case staged(LinkFix)
        case committed(LinkFix?)
    }

    func resolution(of link: BrokenLink) -> Resolution? {
        if let fix = staged.first(where: { $0.id == link.id }) { return .staged(fix) }
        if let fix = branch?.applied.first(where: { $0.id == link.id }) { return .committed(fix) }
        if fixedOnBranch.contains(link.id) { return .committed(nil) }
        return nil
    }

    /// Whether Unlink applies: false for a front-matter value or an `<img src>`; nil while the file loads.
    func canUnlink(_ link: BrokenLink) -> Bool? {
        guard let text = texts[link.path] else { return nil }
        return LinkEditor.canUnlink(link.url, in: text)
    }

    // MARK: Loading

    /// Reads the open reports, an open fix PR, what it already fixes, and the files involved.
    func refresh() async {
        guard let fixer, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            report = try await fixer.report()
            if var existing = try await fixer.existingBranch() {
                // Keep this device's record of what it committed to the same branch.
                if let current = branch, current.branch == existing.branch { existing.applied = current.applied }
                branch = existing
            } else if status?.isMerged != true {
                branch = nil  // none yet, or closed elsewhere; a merged one stays to show its deploy
            }
            if let branch {
                fixedOnBranch = try await fixer.fixed(report.links, on: branch)
            } else {
                fixedOnBranch = []
            }
            staged.removeAll { fix in !report.links.contains { $0.id == fix.id } }
            await loadTexts()
            if checkerStartedAt != nil, let lastRun = report.lastRun, lastRun > checkerStartedAt! { checkerStartedAt = nil }
            problem = nil
            hasLoaded = true
        } catch {
            problem = Session.describe(error)
        }
        await refreshStatus()
    }

    private func loadTexts() async {
        guard let fixer else { return }
        let ref = branch?.headOid
        var loaded: [String: String] = [:]
        for path in Set(report.links.map(\.path)) {
            if let text = try? await fixer.text(of: path, at: ref) { loaded[path] = text }
        }
        texts = loaded
    }

    func refreshStatus() async {
        guard let fixer, let branch, branch.pullRequest != nil else {
            status = nil
            return
        }
        do {
            status = try await fixer.status(of: branch)
        } catch {
            problem = Session.describe(error)
        }
    }

    // MARK: Picking fixes

    func stage(_ fix: LinkFix) {
        staged.removeAll { $0.id == fix.id }
        staged.append(fix)
    }

    func unstage(_ link: BrokenLink) {
        staged.removeAll { $0.id == link.id }
    }

    /// The file's text with this link's fix applied, for Replace's preview.
    func preview(_ link: BrokenLink, replacingWith url: String) -> String? {
        guard let text = texts[link.path] else { return nil }
        return try? LinkEditor.replacing(link.url, with: url, in: text)
    }

    /// The Internet Archive's copy of the page from around the post's date.
    func suggestion(for link: BrokenLink, near date: Date?) async -> ArchiveSnapshot? {
        try? await archive.snapshot(of: link.url, near: date)
    }

    // MARK: The fix PR

    /// Commits the picked fixes to the fix branch (making it and the PR the first time).
    func openFixPullRequest() async {
        guard let fixer, !staged.isEmpty, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        let fixes = staged
        do {
            branch = try await fixer.apply(fixes, to: branch, closing: report.issues.map(\.number))
            staged.removeAll { fix in fixes.contains { $0.id == fix.id } }
            problem = nil
        } catch {
            problem = (error as? LocalizedError)?.errorDescription.flatMap { $0 } ?? Session.describe(error)
        }
        if let branch { fixedOnBranch = (try? await fixer.fixed(report.links, on: branch)) ?? fixedOnBranch }
        await loadTexts()
        await refreshStatus()
    }

    /// Squash-merges the fix PR; GitHub closes the report issue.
    func merge() async {
        guard let fixer, let branch, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            _ = try await fixer.merge(branch)
            problem = nil
        } catch {
            problem = Session.describe(error)
        }
        await refreshStatus()
    }

    /// Once the fix PR is merged and deployed, start fresh: the report closed with it.
    func finish() async {
        branch = nil
        status = nil
        fixedOnBranch = []
        await refresh()
    }

    /// Dispatches the Site Link Check workflow on `main`.
    func runChecker() async {
        guard let fixer, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await fixer.runChecker()
            checkerStartedAt = now()
            problem = nil
        } catch GitHubError.forbidden {
            problem = "GitHub refused to start the checker. Give the token Actions read and write access."
        } catch {
            problem = Session.describe(error)
        }
    }
}
