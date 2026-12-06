import Foundation
import GitHubKit
import SiteKit
import Testing
@testable import SyncEngine

@Suite("Link health: reports, fixes on one branch, one PR")
struct LinkFixerTests {
    static let now = DraftSyncTests.now
    static let branch = "fix/links-\(PostDate.today(now: now))"

    static let photos = "_posts/2014-08-11-Photo-Backups.md"
    static let github = "_posts/2011-06-22-GitHub-for-Mac.md"
    static let photosText = "---\nlayout: post\ntitle: \"Photo Backups\"\ndate: 2014-08-11\n---\n\nI use [Backblaze](http://old.test/bb) daily.\n"
    static let githubText = "---\nlayout: post\ntitle: \"GitHub for Mac\"\ndate: 2011-06-22\n---\n\n[GitHub for Mac](https://github.com/apps/desktop)\n\n[Tower](https://www.git-tower.com/)\n"
    static let ignoreText = ".*localhost.*\n# Persistent timeouts\nhttp://www\\.codeyear\\.com/\n"

    static let body = """
    ## Errors per input

    ### Errors in _posts/2014-08-11-Photo-Backups.md

    * [404] <http://old.test/bb> (at 7:19) | Not Found

    ### Timeouts in _posts/2011-06-22-GitHub-for-Mac.md

    * [TIMEOUT] <https://github.com/apps/desktop> (at 7:18) | Request timed out
    * [ERR] <https://www.git-tower.com/> (at 9:9) | Network error
    """

    static func issue(_ number: Int, body: String = Self.body, title: String = "Link Checker Report", daysAgo: Double = 4) -> GitHubIssue {
        GitHubIssue(number: number, title: title, htmlURL: URL(string: "https://github.com/tomarra/tomarra.github.io/issues/\(number)")!,
              body: body, createdAt: now.addingTimeInterval(-daysAgo * 86_400), labels: ["report", "automated issue"])
    }

    func setUp() -> (InMemoryGitHub, LinkFixer) {
        let github = InMemoryGitHub(main: [Self.photos: Self.photosText, Self.github: Self.githubText, ".lycheeignore": Self.ignoreText])
        github.addIssue(Self.issue(101))
        return (github, LinkFixer(remote: github, now: { Self.now }))
    }

    // MARK: Reading

    @Test("Open reports become broken links; other labelled issues and closed reports don't")
    func report() async throws {
        let (github, fixer) = setUp()
        github.addIssue(Self.issue(90, title: "Something else"))
        github.addIssue(GitHubIssue(number: 80, title: "Link Checker Report", state: .closed, htmlURL: URL(string: "https://x.test")!,
                              body: Self.body, createdAt: Self.now, labels: ["automated issue"]))
        let report = try await fixer.report()
        #expect(report.issues.map(\.number) == [101])
        #expect(report.links.map(\.url) == ["http://old.test/bb", "https://github.com/apps/desktop", "https://www.git-tower.com/"])
        #expect(report.links.map(\.status) == [.http(404), .timeout, .error])
        #expect(report.lastRun == Self.now.addingTimeInterval(-4 * 86_400))
    }

    @Test("A clean run closes the report: no broken links, and the last run comes from its recorded time")
    func cleanRun() async throws {
        let github = InMemoryGitHub(main: [Self.photos: Self.photosText])
        let fixer = LinkFixer(remote: github, now: { Self.now })
        let checked = "2026-12-06T18:21:38Z"
        github.addIssue(GitHubIssue(number: 101, title: "Link Checker Report", state: .closed, htmlURL: URL(string: "https://x.test")!,
                                    body: "No broken links in 194 checked.\n\n```json\n{\"version\":1,\"checked_at\":\"\(checked)\",\"total\":194,\"links\":[]}\n```\n",
                                    createdAt: Self.now.addingTimeInterval(-30 * 86_400), labels: ["automated issue"]))
        let report = try await fixer.report()
        #expect(report.issues.isEmpty)
        #expect(report.links.isEmpty)
        #expect(report.lastRun == (try Date(checked, strategy: .iso8601)))
    }

    @Test("Two open reports: links appear once, from the newest")
    func twoReports() async throws {
        let (github, fixer) = setUp()
        github.addIssue(Self.issue(95, body: "### Errors in a.md\n\n* [500] <http://old.test/bb> | x\n\n### Errors in \(Self.github)\n\n* [404] <https://github.com/apps/desktop> | old\n", daysAgo: 11))
        let report = try await fixer.report()
        #expect(report.issues.map(\.number) == [101, 95])
        #expect(report.links.count == 4)
        #expect(report.links.filter { $0.url == "https://github.com/apps/desktop" }.map(\.detail) == ["Request timed out"])
    }

    @Test("Run checker now dispatches site_link_check.yaml on main")
    func runChecker() async throws {
        let (github, fixer) = setUp()
        try await fixer.runChecker()
        #expect(github.dispatched == ["site_link_check.yaml"])
        #expect(github.calls.last == "dispatchWorkflow site_link_check.yaml main")
    }

    // MARK: Fixing

    @Test("All three actions land in one commit on fix/links-<date>, and one fix: PR closes the report")
    func onePullRequest() async throws {
        let (github, fixer) = setUp()
        let links = try await fixer.report().links
        let fixes = [
            LinkFix(link: links[0], action: .replace(with: "https://web.archive.org/web/2014/http://old.test/bb")),
            LinkFix(link: links[1], action: .unlink),
            LinkFix(link: links[2], action: .ignore),
        ]
        let state = try await fixer.apply(fixes, to: nil, closing: [101])
        #expect(state.branch == Self.branch)
        let files = github.files(on: Self.branch)
        #expect(files[Self.photos] == Self.photosText.replacingOccurrences(of: "(http://old.test/bb)", with: "(https://web.archive.org/web/2014/http://old.test/bb)"))
        #expect(files[Self.github] == Self.githubText.replacingOccurrences(of: "[GitHub for Mac](https://github.com/apps/desktop)", with: "GitHub for Mac"))
        #expect(files[".lycheeignore"] == Self.ignoreText + "^https://www\\.git-tower\\.com/$\n")

        let commits = github.calls.filter { $0.hasPrefix("commit ") }
        #expect(commits == ["commit \(Self.branch) Repair 3 broken links"])
        let pr = try #require(state.pullRequest)
        #expect(pr.title == "fix: repair broken links")
        #expect(github.pull(pr.number)?.isDraft == false)
        let body = try #require(github.body(ofPullRequest: pr.number))
        #expect(body.hasPrefix("Closes #101\n\n"))
        #expect(body.contains("- Unlinked https://github.com/apps/desktop in \(Self.github)"))
        #expect(state.headOid == github.head(Self.branch))
        #expect(state.applied == fixes)
    }

    @Test("Later fixes add a commit to the same branch and PR, sending the head they expect")
    func addingLater() async throws {
        let (github, fixer) = setUp()
        let links = try await fixer.report().links
        let first = try await fixer.apply([LinkFix(link: links[0], action: .unlink)], to: nil, closing: [101])
        let second = try await fixer.apply([LinkFix(link: links[2], action: .unlink)], to: first, closing: [101])
        #expect(second.branch == first.branch)
        #expect(second.pullRequest == first.pullRequest)
        #expect(github.calls.filter { $0.hasPrefix("openPullRequest ") }.count == 1)
        #expect(github.calls.filter { $0.hasPrefix("createBranch") }.count == 1)
        let files = github.files(on: Self.branch)
        #expect(files[Self.photos]?.contains("I use Backblaze daily.") == true)
        #expect(files[Self.github]?.contains("\nTower\n") == true)
        #expect(second.applied.count == 2)
        // Both fixed, the other not.
        let fixed = try await fixer.fixed(links, on: second)
        #expect(fixed == [links[0].id, links[2].id])
    }

    @Test("Fixes added later list themselves on the PR, and a newer report is closed by it too")
    func laterFixesUpdateThePullRequest() async throws {
        let (github, fixer) = setUp()
        let links = try await fixer.report().links
        let first = try await fixer.apply([LinkFix(link: links[0], action: .unlink)], to: nil, closing: [101])
        let number = try #require(first.pullRequest?.number)
        let second = try await fixer.apply([LinkFix(link: links[2], action: .unlink)], to: first, closing: [101, 102])
        let body = try #require(github.body(ofPullRequest: number))
        #expect(body.hasPrefix("Closes #102\nCloses #101\n"))
        #expect(body.components(separatedBy: "Closes #101").count == 2, "not added twice")
        #expect(body.contains(LinkFixer.describe(LinkFix(link: links[0], action: .unlink))))
        #expect(body.hasSuffix(LinkFixer.describe(LinkFix(link: links[2], action: .unlink))))

        // Nothing new: the description is left alone.
        let updates = github.calls.filter { $0.hasPrefix("updatePullRequestBody") }.count
        _ = try await fixer.apply([LinkFix(link: links[2], action: .unlink)], to: second, closing: [101, 102])
        #expect(github.calls.filter { $0.hasPrefix("updatePullRequestBody") }.count == updates)
    }

    @Test("Closing keywords already in the description count, however they're written")
    func existingClosingKeywords() {
        #expect(LinkFixer.updatedPullRequestBody("fixes #7\nResolves #8", fixes: [], closing: [7, 8]) == nil)
        #expect(LinkFixer.updatedPullRequestBody("", fixes: [], closing: [3]) == "Closes #3")
    }

    @Test("Another device pushed to the branch: the edits are rebuilt on its head, keeping its change")
    func staleHead() async throws {
        let (github, fixer) = setUp()
        let links = try await fixer.report().links
        let first = try await fixer.apply([LinkFix(link: links[0], action: .unlink)], to: nil, closing: [101])
        github.push(to: Self.branch, set: [Self.github: Self.githubText + "\nAdded elsewhere.\n"])
        let second = try await fixer.apply([LinkFix(link: links[2], action: .ignore)], to: first, closing: [101])
        #expect(second.headOid == github.head(Self.branch))
        #expect(github.files(on: Self.branch)[Self.github]?.hasSuffix("Added elsewhere.\n") == true)
        #expect(github.files(on: Self.branch)[".lycheeignore"]?.hasSuffix("^https://www\\.git-tower\\.com/$\n") == true)
    }

    @Test("A fix PR opened on another device is picked up instead of a second one")
    func adoptsOpenPullRequest() async throws {
        let (github, fixer) = setUp()
        let links = try await fixer.report().links
        let other = LinkFixer(remote: github, now: { Self.now.addingTimeInterval(-86_400) })
        let elsewhere = try await other.apply([LinkFix(link: links[0], action: .unlink)], to: nil, closing: [101])
        let here = try await fixer.apply([LinkFix(link: links[1], action: .unlink)], to: nil, closing: [101])
        #expect(here.branch == elsewhere.branch)
        #expect(here.pullRequest?.number == elsewhere.pullRequest?.number)
        #expect(github.calls.filter { $0.hasPrefix("openPullRequest ") }.count == 1)
    }

    @Test("Today's branch name taken (an old, closed fix): the next one is -2")
    func branchTaken() async throws {
        let (github, fixer) = setUp()
        _ = try await github.createBranch(Self.branch, from: InMemoryGitHub.mainOid)
        let links = try await fixer.report().links
        let state = try await fixer.apply([LinkFix(link: links[0], action: .unlink)], to: nil, closing: [101])
        #expect(state.branch == Self.branch + "-2")
    }

    @Test("Fixes for links already gone change nothing, and open no PR")
    func nothingToChange() async throws {
        let (github, fixer) = setUp()
        let gone = BrokenLink(path: Self.photos, url: "https://not-in-the-post.test/", status: .http(404))
        await #expect(throws: LinkFixer.FixError.nothingToChange) {
            _ = try await fixer.apply([LinkFix(link: gone, action: .unlink)], to: nil, closing: [101])
        }
        // Ignoring a URL that's already in .lycheeignore is nothing too.
        let ignored = BrokenLink(path: Self.photos, url: "http://www.codeyear.com/", status: .timeout)
        await #expect(throws: LinkFixer.FixError.nothingToChange) {
            _ = try await fixer.apply([LinkFix(link: ignored, action: .ignore)], to: nil, closing: [101])
        }
        #expect(!github.calls.contains { $0.hasPrefix("commit") || $0.hasPrefix("openPullRequest ") })
    }

    // MARK: Status and merge

    @Test("The fix PR's checks, merge and deploy reuse Publish's status; merging closes the report")
    func statusAndMerge() async throws {
        let (github, fixer) = setUp()
        let links = try await fixer.report().links
        let state = try await fixer.apply([LinkFix(link: links[0], action: .unlink)], to: nil, closing: [101])
        github.setChecks([PublishTests.run(1, "Validate PR Title", .success), PublishTests.run(2, "Validate Build", .success),
                          PublishTests.run(3, "Validate Spelling", .success)], on: state.headOid)
        let ready = try #require(try await fixer.status(of: state))
        #expect(ready.stage == .readyToMerge)
        #expect(ready.checks.map(\.name) == Publisher.requiredChecks)

        let sha = try #require(try await fixer.merge(state))
        #expect(github.calls.contains("mergePullRequest \(state.pullRequest!.number) fix: repair broken links (#\(state.pullRequest!.number))"))
        #expect(github.issue(101)?.state == .closed)
        #expect(try await fixer.report().links.isEmpty)

        let merged = try #require(try await fixer.status(of: state))
        #expect(merged.stage == .merged)
        github.setDeploys([WorkflowRun(id: 9, headSHA: sha, outcome: .success, htmlURL: URL(string: "https://x.test")!)], for: sha)
        #expect(try await fixer.status(of: state)?.stage == .live)
    }

    @Test("A merge refuses a head that moved since this device saw it")
    func mergeStale() async throws {
        let (github, fixer) = setUp()
        let links = try await fixer.report().links
        let state = try await fixer.apply([LinkFix(link: links[0], action: .unlink)], to: nil, closing: [101])
        github.push(to: state.branch, set: ["x.md": "x"])
        await #expect(throws: GitHubError.http(status: 409, message: "Head branch was modified.")) {
            _ = try await fixer.merge(state)
        }
    }
}

@Suite("Internet Archive suggestions")
struct ArchiveLookupTests {
    static func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")!)
    }

    @Test("The closest snapshot, as https, with its time (recorded Wayback response)")
    func available() throws {
        let snapshot = try #require(try WaybackAvailability.parse(Self.fixture("wayback-available")))
        #expect(snapshot.url.absoluteString == "https://web.archive.org/web/20250130112008/https://jekyllthemes.io/theme/joseph-blog-jekyll-theme")
        #expect(snapshot.timestamp == (try Date("2025-01-30T11:20:08Z", strategy: .iso8601)))
    }

    @Test("No snapshot")
    func none() throws {
        #expect(try WaybackAvailability.parse(Self.fixture("wayback-none")) == nil)
        #expect(try WaybackAvailability.parse(Data(#"{"archived_snapshots":{"closest":{"status":"404","available":true,"url":"http://web.archive.org/x"}}}"#.utf8)) == nil)
    }

    @Test("The request asks for the URL near the post's date")
    func request() throws {
        let date = try Date("2014-08-11T12:00:00Z", strategy: .iso8601)
        let request = WaybackAvailability.request(for: "http://old.test/a?b=c&d", near: date)
        let components = try #require(URLComponents(url: request.url!, resolvingAgainstBaseURL: false))
        #expect(components.host == "archive.org")
        #expect(components.path == "/wayback/available")
        #expect(components.queryItems == [URLQueryItem(name: "url", value: "http://old.test/a?b=c&d"), URLQueryItem(name: "timestamp", value: "20140811")])
    }
}

@Suite("Matching broken links to posts")
struct LinkMatchingTests {
    @Test("Links from a real report find their posts in the index; layouts and pages don't")
    func matching() throws {
        let posts = [
            ("_posts/2025-01-26-New-Website-Design.md", "---\nlayout: post\ntitle: New Website Design\ndate: 2025-01-26\n---\n\nHi.\n"),
            ("_posts/2011-06-22-GitHub-for-Mac.md", "---\nlayout: post\ntitle: \"GitHub for Mac\"\ndate: 2011-06-22\n---\n\nHi.\n"),
        ].compactMap { IndexedPost(path: $0.0, blobOid: "b", text: $0.1) }
        let index = PostIndex(treeOid: "t", posts: posts, updatedAt: .now)
        let body = """
        ### Timeouts in _includes/footer.html

        * [TIMEOUT] <https://jekyllthemes.io/developers/artem-sheludko> (at 16:22) | Request timed out

        ### Timeouts in _posts/2025-01-26-New-Website-Design.md

        * [TIMEOUT] <https://jekyllthemes.io/theme/joseph-blog-jekyll-theme> (at 13:182) | Request timed out

        ### Errors in ./_posts/2011-06-22-GitHub-for-Mac.md

        * [404] <https://github.com/apps/desktop> | Not Found

        ### Errors in 2011-06-22-GitHub-for-Mac.md

        * [404] <https://www.git-tower.com/> | Not Found

        ### Errors in about.md

        * [403] [https://pcpartpicker.com/b/dkp8TW](https://pcpartpicker.com/b/dkp8TW) | Forbidden
        """
        let links = LinkCheckReport.brokenLinks(in: body)
        #expect(links.map { index.post(for: $0)?.title } == [nil, "New Website Design", "GitHub for Mac", "GitHub for Mac", nil])
        #expect(index.post(for: links[1])?.date == PostDate(year: 2025, month: 1, day: 26))
    }
}
