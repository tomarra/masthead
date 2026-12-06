import Foundation
import GitHubKit
import SiteKit
import Testing
@testable import SyncEngine

@Suite("Site chores: maintenance edits on one chore PR")
struct SiteChoresTests {
    static let now = DraftSyncTests.now
    static let cspell = "{\n  \"words\": [\n    \"alpha\",\n    \"zulu\"\n  ]\n}\n"
    static let path = CSpellDictionary.path

    func chores(_ github: InMemoryGitHub) -> SiteChores {
        SiteChores(remote: github, now: { Self.now })
    }

    @Test("The first edit makes a chore branch from main, commits one line, and opens a ready PR")
    func firstEdit() async throws {
        let github = InMemoryGitHub(main: [Self.path: Self.cspell, "_config.yml": "title: x\n"])
        let applied = try await chores(github).apply(.addWord("Masthead"))
        let branch = "chore/site-\(PostDate.today(now: Self.now))"
        #expect(applied.pullRequest.headRef == branch)
        #expect(applied.pullRequest.title == "chore: update the spelling dictionary")
        #expect(applied.pullRequest.isDraft == false)
        #expect(applied.commit == github.head(branch))
        #expect(github.files(on: branch)[Self.path] == "{\n  \"words\": [\n    \"alpha\",\n    \"masthead\",\n    \"zulu\"\n  ]\n}\n")
        #expect(github.files(on: "main")[Self.path] == Self.cspell)
        #expect(github.calls.contains("commit \(branch) Add masthead to the cspell dictionary"))
        #expect(!github.calls.contains { $0.hasPrefix("commit main") })
    }

    @Test("A chore branch left empty by an earlier try is reused, not skipped for -2")
    func reusesEmptyBranch() async throws {
        let github = InMemoryGitHub(main: [Self.path: Self.cspell])
        let branch = "chore/site-\(PostDate.today(now: Self.now))"
        _ = try await github.createBranch(branch, from: try #require(github.head("main")))
        let applied = try await chores(github).apply(.addWord("beta"))
        #expect(applied.pullRequest.headRef == branch)
        #expect(github.branchNames.filter { $0.hasPrefix("chore/") } == [branch])
    }

    @Test("Later edits collect on the open chore PR; reads come from its branch")
    func collects() async throws {
        let github = InMemoryGitHub(main: [Self.path: Self.cspell])
        let chores = chores(github)
        let first = try await chores.apply(.addWord("beta"))
        let second = try await chores.apply(.removeWord("zulu"))
        #expect(second.pullRequest.number == first.pullRequest.number)
        #expect(github.branchNames.filter { $0.hasPrefix("chore/") }.count == 1)
        let pr = try #require(try await chores.openPullRequest())
        let files = try await chores.read([Self.path], pullRequest: pr)
        #expect(try CSpellDictionary(text: files[Self.path]!).words == ["alpha", "beta"])
        #expect(try await chores.readMain([Self.path])[Self.path] == Self.cspell)
        #expect(github.calls.filter { $0.hasPrefix("openPullRequest ") }.count == 1)
    }

    @Test("A duplicate on the PR's branch is refused; an edit that changes nothing commits nothing")
    func duplicates() async throws {
        let github = InMemoryGitHub(main: [Self.path: Self.cspell])
        let chores = chores(github)
        await #expect(throws: CSpellDictionary.Problem.alreadyThere("alpha")) { try await chores.apply(.addWord("ALPHA")) }
        #expect(github.branchNames == ["main"])  // no branch for a refused edit
        _ = try await chores.apply(.addWord("beta"))
        await #expect(throws: CSpellDictionary.Problem.alreadyThere("beta")) { try await chores.apply(.addWord("Beta")) }
        let same = SiteChores.Edit(headline: "Nothing", title: "chore: nothing", paths: [Self.path]) { $0 }
        let applied = try await chores.apply(same)
        #expect(applied.commit == nil)
        await #expect(throws: SiteChores.NothingToCommit()) { try await SiteChores(remote: InMemoryGitHub(main: [Self.path: Self.cspell])).apply(same) }
        #expect(throws: CSpellDictionary.Problem.severalWords) { try SiteChores.Edit.addWord("two words") }
    }

    @Test("When another commit lands first, the edit reruns on the newer text and keeps both")
    func staleHead() async throws {
        let github = InMemoryGitHub(main: [Self.path: Self.cspell])
        let chores = chores(github)
        let first = try await chores.apply(.addWord("beta"))
        let branch = first.pullRequest.headRef
        // Another device adds a word between this device's read and its commit.
        let racing = SiteChores.Edit(headline: "Add gamma", title: SiteChores.Edit.dictionaryTitle, paths: [Self.path]) { files in
            if github.files(on: branch)[Self.path]?.contains("delta") == false {
                let other = try CSpellDictionary(text: github.files(on: branch)[Self.path]!).add("delta")
                github.push(to: branch, set: [Self.path: other])
            }
            return [Self.path: try CSpellDictionary(text: files[Self.path]!).add("gamma")]
        }
        _ = try await chores.apply(racing)
        let words = try CSpellDictionary(text: github.files(on: branch)[Self.path]!).words
        #expect(words == ["alpha", "beta", "delta", "gamma", "zulu"])
        #expect(github.calls.filter { $0 == "commit \(branch) Add gamma" }.count == 2)
    }

    @Test("Another kind of edit on the same PR retitles it as site maintenance")
    func otherAreas() async throws {
        let github = InMemoryGitHub(main: [Self.path: Self.cspell, "_config.yml": "title: Old\n"])
        let chores = chores(github)
        _ = try await chores.apply(.addWord("beta"))
        let settings = SiteChores.Edit(headline: "Update the site title", title: "chore: update site settings", paths: ["_config.yml"]) {
            ["_config.yml": $0["_config.yml"]!.replacingOccurrences(of: "Old", with: "New")]
        }
        let applied = try await chores.apply(settings)
        #expect(applied.pullRequest.title == SiteChores.combinedTitle)
        #expect(github.files(on: applied.pullRequest.headRef)["_config.yml"] == "title: New\n")
        _ = try await chores.apply(.addWord("gamma"))
        #expect(github.pull(applied.pullRequest.number)?.title == SiteChores.combinedTitle)
    }

    @Test("A leftover branch with commits gets a suffix; post PRs aren't mistaken for the chore PR")
    func branchNames() async throws {
        let github = InMemoryGitHub(main: [Self.path: Self.cspell])
        let name = "chore/site-\(PostDate.today(now: Self.now))"
        _ = try await github.createBranch(name, from: InMemoryGitHub.mainOid)
        _ = github.push(to: name, set: ["notes.md": "Someone else's work\n"])
        _ = try await github.createBranch("post/2026-01-01-x", from: InMemoryGitHub.mainOid)
        _ = github.openPR(title: "feat: X", head: "post/2026-01-01-x")
        let chores = chores(github)
        #expect(try await chores.openPullRequest() == nil)
        let applied = try await chores.apply(.addWord("beta"))
        #expect(applied.pullRequest.headRef == "\(name)-2")
    }

    @Test("Status: checks, every file's cspell words, then merge and deploy, which counts as live")
    func statusAndMerge() async throws {
        let github = InMemoryGitHub(main: [Self.path: Self.cspell])
        let chores = chores(github)
        let pr = try await chores.apply(.addWord("beta")).pullRequest
        let head = try #require(github.head(pr.headRef))
        github.setChecks([PublishTests.run(1, "Validate Spelling", .failure, notes: 1), PublishTests.run(2, "Validate Build", .success),
                          PublishTests.run(3, "Validate PR Title", .success)], on: head,
                         annotations: [1: [CheckAnnotation(path: "_posts/2020-01-01-Old.md", line: 3, level: "warning", message: "Unknown word (Runna)")]])
        var status = try await chores.status(of: pr.number)
        #expect(status.stage == .checksFailing)
        #expect(status.spelling.map(\.issue.word) == ["Runna"])

        let fixed = try await chores.apply(.addWord("runna"))
        let newHead = try #require(fixed.commit)
        github.setChecks([PublishTests.run(4, "Validate Spelling", .success), PublishTests.run(5, "Validate Build", .success),
                          PublishTests.run(6, "Validate PR Title", .success)], on: newHead)
        status = try await chores.status(of: pr.number)
        #expect(status.stage == .readyToMerge)

        await #expect(throws: GitHubError.self) { try await chores.merge(pr, headSHA: head) }  // stale head
        let sha = try await chores.merge(pr, headSHA: newHead)
        #expect(github.files(on: "main")[Self.path]?.contains("\"runna\"") == true)
        #expect(github.calls.contains("mergePullRequest \(pr.number) chore: update the spelling dictionary (#\(pr.number))"))
        #expect(try await chores.openPullRequest() == nil)
        status = try await chores.status(of: pr.number)
        #expect(status.stage == .merged)
        github.setDeploys([WorkflowRun(id: 9, headSHA: sha, outcome: .success, htmlURL: URL(string: "https://github.com/run/9")!)], for: sha)
        status = try await chores.status(of: pr.number)
        #expect(status.stage == .live)

        // The next edit starts a new chore PR.
        let next = try await chores.apply(.addWord("gamma"))
        #expect(next.pullRequest.number != pr.number)
    }

    @Test("Merge when green: auto-merge while checks run, merge now when they've passed")
    func mergeWhenGreen() async throws {
        let github = InMemoryGitHub(main: [Self.path: Self.cspell])
        let chores = chores(github)
        let pr = try await chores.apply(.addWord("beta")).pullRequest
        let head = try #require(github.head(pr.headRef))
        github.setChecks([PublishTests.run(1, "Validate Spelling", .pending)], on: head)
        #expect(try await chores.mergeWhenGreen(pr) == nil)
        #expect(github.pull(pr.number)?.autoMergeEnabled == true)
        try await chores.cancelMergeWhenGreen(pr)
        #expect(github.pull(pr.number)?.autoMergeEnabled == false)
        github.setChecks([PublishTests.run(2, "Validate Spelling", .success)], on: head)
        #expect(try await chores.mergeWhenGreen(pr) != nil)
        #expect(github.pull(pr.number)?.state == .merged)
    }
}
