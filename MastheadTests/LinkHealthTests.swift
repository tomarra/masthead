import Foundation
import GitHubKit
import SiteKit
import SyncEngine
import Testing
@testable import Masthead

/// A Wayback Machine that never touches the network.
struct FakeArchive: ArchiveLookup {
    let snapshot: ArchiveSnapshot?
    func snapshot(of url: String, near date: Date?) async throws -> ArchiveSnapshot? { snapshot }
}

@MainActor
@Suite("Link health screen model")
struct LinkHealthTests {
    nonisolated static let now = Date(timeIntervalSince1970: 1_796_245_200)
    static let post = "_posts/2011-06-22-GitHub-for-Mac.md"
    static let linkPost = "_posts/2025-01-29-DeepSeek-OpenAI.md"
    static let postText = "---\nlayout: post\ntitle: \"GitHub for Mac\"\ndate: 2011-06-22\n---\n\n[GitHub for Mac](https://github.com/apps/desktop)\n\n[Tower](https://www.git-tower.com/)\n"
    static let linkPostText = "---\nlayout: link_post\ntitle: DeepSeek\nlink_url: https://www.theverge.com/x\ndate: 2025-01-29\n---\n\nHm.\n"

    static func setUp() -> (InMemoryGitHub, LinkHealth) {
        let github = InMemoryGitHub(main: [post: postText, linkPost: linkPostText, ".lycheeignore": ".*localhost.*\n"])
        github.addIssue(GitHubIssue(number: 101, title: "Link Checker Report", htmlURL: URL(string: "https://github.com/i/101")!, body: """
        ### Errors in \(post)

        * [404] <https://github.com/apps/desktop> (at 7:18) | Not Found
        * [ERR] <https://www.git-tower.com/> (at 9:9) | Network error

        ### Errors in \(linkPost)

        * [410] <https://www.theverge.com/x> (at 4:11) | Gone
        """, createdAt: now, labels: ["report", "automated issue"]))
        let archive = FakeArchive(snapshot: ArchiveSnapshot(url: URL(string: "https://web.archive.org/web/2011/https://github.com/apps/desktop")!, timestamp: nil))
        return (github, LinkHealth(remote: github, archive: archive, now: { now }))
    }

    @Test("Refresh reads the report, the files, and which links can be unlinked")
    func refresh() async throws {
        let (_, health) = Self.setUp()
        await health.refresh()
        #expect(health.count == 3)
        #expect(health.links.map(\.status) == [.http(404), .error, .http(410)])
        #expect(health.canUnlink(health.links[0]) == true)
        #expect(health.canUnlink(health.links[2]) == false)  // link_url
        #expect(health.branchName == "fix/links-\(PostDate.today(now: Self.now))")
        #expect(health.problem == nil)
    }

    @Test("Picked fixes wait locally, then Open fix PR commits them all to one branch and PR")
    func openFixPullRequest() async throws {
        let (github, health) = Self.setUp()
        await health.refresh()
        let links = health.links
        let suggestion = try #require(await health.suggestion(for: links[0], near: nil))
        health.stage(LinkFix(link: links[0], action: .replace(with: suggestion.url.absoluteString)))
        health.stage(LinkFix(link: links[1], action: .unlink))
        health.stage(LinkFix(link: links[2], action: .ignore))
        health.unstage(links[2])
        #expect(health.staged.count == 2)
        #expect(health.resolution(of: links[0]) == .staged(health.staged[0]))
        #expect(!github.calls.contains { $0.hasPrefix("commit") })

        await health.openFixPullRequest()
        #expect(health.problem == nil)
        #expect(health.staged.isEmpty)
        let branch = try #require(health.branch)
        #expect(branch.pullRequest?.title == "fix: repair broken links")
        #expect(github.body(ofPullRequest: branch.pullRequest!.number)?.hasPrefix("Closes #101") == true)
        #expect(github.files(on: branch.branch)[Self.post]
                == "---\nlayout: post\ntitle: \"GitHub for Mac\"\ndate: 2011-06-22\n---\n\n[GitHub for Mac](https://web.archive.org/web/2011/https://github.com/apps/desktop)\n\nTower\n")
        if case .committed(let fix) = health.resolution(of: links[1]) { #expect(fix?.pastTense == "Unlinked") } else { Issue.record("not committed") }
        #expect(health.resolution(of: links[2]) == nil)
        #expect(health.status?.stage == .checksRunning)

        // A later fix rides on the same PR.
        health.stage(LinkFix(link: links[2], action: .ignore))
        await health.openFixPullRequest()
        #expect(health.branch?.pullRequest?.number == branch.pullRequest?.number)
        #expect(github.files(on: branch.branch)[".lycheeignore"] == ".*localhost.*\n^https://www\\.theverge\\.com/x$\n")
        #expect(github.calls.filter { $0.hasPrefix("openPullRequest ") }.count == 1)
    }

    @Test("A fix PR from another device is found on refresh, and what it fixed shows as in PR")
    func pickedUpFromElsewhere() async throws {
        let (github, health) = Self.setUp()
        let other = LinkFixer(remote: github, now: { Self.now })
        let links = try await other.report().links
        _ = try await other.apply([LinkFix(link: links[1], action: .unlink)], to: nil, closing: [101])
        await health.refresh()
        #expect(health.branch?.pullRequest != nil)
        #expect(health.resolution(of: health.links[1]) == .committed(nil))
        #expect(health.resolution(of: health.links[0]) == nil)
    }

    @Test("Merging closes the report; Done clears the screen")
    func mergeAndFinish() async throws {
        let (github, health) = Self.setUp()
        await health.refresh()
        health.stage(LinkFix(link: health.links[1], action: .unlink))
        await health.openFixPullRequest()
        let head = try #require(health.branch?.headOid)
        github.setChecks([CheckRun(id: 1, name: "Validate Build", outcome: .success)], on: head)
        await health.refreshStatus()
        #expect(health.status?.stage == .readyToMerge)
        await health.merge()
        #expect(health.status?.isMerged == true)
        await health.refresh()
        #expect(health.count == 0)
        #expect(health.branch != nil)  // kept to show the deploy
        await health.finish()
        #expect(health.branch == nil)
    }

    @Test("Run checker now dispatches the workflow; a refused token says which permission to add")
    func runChecker() async throws {
        let (github, health) = Self.setUp()
        await health.runChecker()
        #expect(github.dispatched == ["site_link_check.yaml"])
        #expect(health.checkerStartedAt == Self.now)
        github.failures["dispatchWorkflow"] = GitHubError.forbidden(message: "Resource not accessible by personal access token")
        await health.runChecker()
        #expect(health.problem?.contains("Actions") == true)
    }
}
