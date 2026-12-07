import Foundation
import GitHubKit
import SiteKit
import Testing
@testable import SyncEngine

struct AlwaysLive: LiveCheck {
    let live: Bool
    func isLive(_ url: URL) async -> Bool { live }
}

/// A site serving a fixed build stamp (or none).
struct StampedSite: SiteBuildSource {
    let sha: String?
    func currentBuild() async -> SiteBuild? { sha.map { SiteBuild(sha: $0) } }
}

@Suite("Publishing: checks, merge, deploy")
struct PublishTests {
    static let now = DraftSyncTests.now
    static let today = DraftSyncTests.today
    static let cspell = "{\n  \"words\": [\n    \"alpha\",\n    \"zulu\"\n  ]\n}\n"

    func publisher(_ github: InMemoryGitHub, live: Bool = true) -> Publisher {
        Publisher(remote: github, live: AlwaysLive(live: live), now: { Self.now })
    }

    /// A synced draft with its draft PR, dated `date`.
    func synced(_ github: InMemoryGitHub, date: PostDate = DraftSyncTests.today) async -> Draft {
        var draft = DraftSyncTests().draft(title: "Race Day", body: "Ran the race.")
        var post = draft.post!
        post.date = date
        draft.text = post.serialized()
        return await DraftSyncer(remote: github, now: { Self.now }).sync(draft)
    }

    static func run(_ id: Int, _ name: String, _ outcome: RunOutcome, notes: Int = 0) -> CheckRun {
        CheckRun(id: id, name: name, outcome: outcome, startedAt: Date(timeIntervalSince1970: 0),
                 completedAt: outcome == .pending ? nil : Date(timeIntervalSince1970: 41), annotationCount: notes)
    }

    @Test("Status before Publish: a draft PR, required checks first, CodeQL hidden unless it fails")
    func drafting() async throws {
        let github = InMemoryGitHub()
        let draft = await synced(github)
        let head = try #require(draft.remote?.headOid)
        github.setChecks([Self.run(1, "CodeQL", .success), Self.run(2, "Validate Spelling", .pending),
                          Self.run(3, "Validate PR Title", .success), Self.run(4, "Validate Build", .success)], on: head)
        let status = try #require(try await publisher(github).status(of: draft))
        #expect(status.stage == .drafting)
        #expect(status.checks.map(\.name) == ["Validate PR Title", "Validate Build", "Validate Spelling"])
        #expect(status.checks.first?.duration == 41)
    }

    @Test("cspell's words in this post are listed once each with their lines; other files' words are not")
    func spelling() async throws {
        let github = InMemoryGitHub()
        let draft = await synced(github)
        let head = try #require(draft.remote?.headOid), path = try #require(draft.remote?.path)
        github.setChecks([Self.run(7, "Validate Spelling", .failure, notes: 4), Self.run(8, "Validate Build", .success)], on: head,
                         annotations: [7: [
                            CheckAnnotation(path: ".github", line: 32, level: "failure", message: "3 spelling issues found in 2 of the 97 files checked."),
                            CheckAnnotation(path: path, line: 12, column: 4, level: "warning", message: "Unknown word (Nittany)"),
                            CheckAnnotation(path: path, line: 9, column: 1, level: "warning", message: "Unknown word (Nittany)"),
                            CheckAnnotation(path: "_posts/2020-01-01-Old.md", line: 3, level: "warning", message: "Unknown word (Elsewhere)"),
                         ]])
        let status = try #require(try await publisher(github).status(of: draft))
        #expect(status.stage == .checksFailing)
        #expect(status.spelling.map(\.issue.word) == ["Nittany"])
        #expect(status.spelling.first?.lines == [9, 12])
    }

    @Test("Failing checks' errors come with their file and line; the runner's exit-code line is dropped")
    func checkProblems() async throws {
        let github = InMemoryGitHub()
        let draft = await synced(github)
        let head = try #require(draft.remote?.headOid), path = try #require(draft.remote?.path)
        github.setChecks([Self.run(8, "Validate Build", .failure, notes: 3), Self.run(9, "Validate Posts", .failure, notes: 1),
                          Self.run(10, "Validate Spelling", .success)], on: head,
                         annotations: [
                            8: [
                                CheckAnnotation(path: path, line: 23, level: "failure", message: "Liquid error (line 15): undefined filter nosuchfilter"),
                                CheckAnnotation(path: ".github", line: 1, level: "failure", message: "The Jekyll build failed; see the log for details."),
                                CheckAnnotation(path: ".github", line: 1, level: "failure", message: "Process completed with exit code 1."),
                            ],
                            9: [CheckAnnotation(path: path, line: 9, level: "failure", message: "images/posts/x.webp doesn't exist")],
                         ])
        let status = try #require(try await publisher(github).status(of: draft))
        #expect(status.stage == .checksFailing)
        #expect(status.problems == [
            PublishStatus.Problem(check: "Validate Build", message: "Liquid error (line 15): undefined filter nosuchfilter", path: path, line: 23),
            PublishStatus.Problem(check: "Validate Build", message: "The Jekyll build failed; see the log for details."),
            PublishStatus.Problem(check: "Validate Posts", message: "images/posts/x.webp doesn't exist", path: path, line: 9),
        ])
    }

    @Test("Publish stamps today, renames the file, marks the PR ready, and queues auto-merge while checks run")
    func publishQueuesAutoMerge() async throws {
        let github = InMemoryGitHub()
        let draft = await synced(github, date: PostDate(year: 2026, month: 11, day: 20))
        #expect(draft.remote?.path == "_posts/2026-11-20-Race-Day.md")

        let published = await publisher(github).publish(draft, keepDate: false, mergeWhenGreen: true)
        #expect(published.syncError == nil)
        #expect(published.date == Self.today)
        #expect(published.post?.time == PostDate.stamp(now: Self.now).time)
        #expect(published.text.contains("date: \(Self.today) \(PostDate.stamp(now: Self.now).time)\n"))
        let path = "_posts/\(Self.today)-Race-Day.md"
        #expect(published.remote?.path == path)
        let branch = try #require(published.remote?.branch)
        #expect(github.files(on: branch)[path] != nil)
        #expect(github.files(on: branch)["_posts/2026-11-20-Race-Day.md"] == nil)
        let pr = try #require(github.pull(101))
        #expect(!pr.isDraft)
        #expect(pr.autoMergeEnabled)
        #expect(github.calls.contains("enableAutoMerge PR_101 feat: Race Day (#101)"))
        #expect(published.publishing?.mergeWhenGreen == true)

        // Checks pass, GitHub merges, the deploy runs, the page answers.
        let head = try #require(published.remote?.headOid)
        github.setChecks(Publisher.requiredChecks.enumerated().map { Self.run($0.offset, $0.element, .success) }, on: head)
        #expect(try await publisher(github).status(of: published)?.stage == .readyToMerge)
        let mergeSHA = try #require(github.fireAutoMerge(101))
        var status = try #require(try await publisher(github).status(of: published))
        #expect(status.stage == .merged)
        let noted = Publisher.noteMerge(status, on: published)
        #expect(noted.publishing?.mergeCommitSHA == mergeSHA)
        #expect(github.files(on: "main")[path] != nil)

        let run = WorkflowRun(id: 1, headSHA: mergeSHA, outcome: .pending, htmlURL: URL(string: "https://github.com/run/1")!)
        github.setDeploys([run], for: mergeSHA)
        #expect(try await publisher(github).status(of: noted)?.stage == .deploying)
        github.setDeploys([WorkflowRun(id: 1, headSHA: mergeSHA, outcome: .success, htmlURL: run.htmlURL)], for: mergeSHA)
        #expect(try await publisher(github, live: false).status(of: noted)?.stage == .deploying)
        status = try #require(try await publisher(github).status(of: noted))
        #expect(status.stage == .live)
        #expect(status.isLive)
    }

    @Test("A Publish that can't mark the PR ready records nothing, so Publish can be tried again")
    func failedReadyForReview() async throws {
        let github = InMemoryGitHub()
        let draft = await synced(github)
        github.failures["markReadyForReview"] = GitHubError.rateLimited(resetAt: Self.now)
        let failed = await publisher(github).publish(draft, keepDate: true, mergeWhenGreen: true)
        #expect(failed.syncError != nil)
        #expect(failed.publishing == nil)
        #expect(github.pull(101)?.isDraft == true)
        let status = try #require(try await publisher(github).status(of: failed))
        #expect(!status.isReadyForReview)
        #expect(status.stage == .drafting)

        let retried = await publisher(github).publish(failed, keepDate: true, mergeWhenGreen: true)
        #expect(retried.syncError == nil)
        #expect(retried.publishing?.mergeWhenGreen == true)
        #expect(github.pull(101)?.isDraft == false)
    }

    @Test("When auto-merge can't be turned on, the PR is still recorded as published, without it")
    func failedAutoMerge() async throws {
        let github = InMemoryGitHub()
        let draft = await synced(github)
        github.failures["enableAutoMerge"] = GitHubError.forbidden(message: "Auto-merge is off for this repository")
        let published = await publisher(github).publish(draft, keepDate: true, mergeWhenGreen: true)
        #expect(published.syncError != nil)
        #expect(github.pull(101)?.isDraft == false)
        #expect(published.publishing != nil)
        #expect(published.publishing?.mergeWhenGreen == false)
    }

    @Test("A PR GitHub still calls a draft counts as ready only just after Publish")
    func staleReadyRecord() async throws {
        let github = InMemoryGitHub()
        var draft = await synced(github)
        // Publish's record is a few seconds old: GitHub's REST read may lag, so trust the record.
        draft.publishing = Draft.Publishing(requestedAt: Self.now - 5, mergeWhenGreen: false)
        #expect(try await publisher(github).status(of: draft)?.isReadyForReview == true)
        // An old record on a PR that's still a draft (an earlier Publish failed): believe GitHub.
        draft.publishing = Draft.Publishing(requestedAt: Self.now - 3600, mergeWhenGreen: false)
        let status = try #require(try await publisher(github).status(of: draft))
        #expect(!status.isReadyForReview)
        #expect(status.stage == .drafting)
    }

    @Test("A deploy cancelled by a newer push counts as deployed once a later deploy succeeds")
    func supersededDeploy() async throws {
        let github = InMemoryGitHub()
        let draft = await synced(github)
        let published = await publisher(github).publish(draft, keepDate: true, mergeWhenGreen: false)
        let merged = try await publisher(github).merge(published)
        let sha = try #require(merged.publishing?.mergeCommitSHA)
        let url = URL(string: "https://github.com/run")!
        github.setDeploys([WorkflowRun(id: 5, headSHA: sha, outcome: .failure, htmlURL: url)], for: sha)
        #expect(try await publisher(github).status(of: merged)?.stage == .deployFailed)

        // An older success doesn't count; a newer one does.
        github.setDeploys([WorkflowRun(id: 4, headSHA: "older", outcome: .success, htmlURL: url)], for: "older")
        #expect(try await publisher(github).status(of: merged)?.stage == .deployFailed)
        github.setDeploys([WorkflowRun(id: 6, headSHA: "newer", outcome: .success, htmlURL: url)], for: "newer")
        let status = try #require(try await publisher(github).status(of: merged))
        #expect(status.stage == .live)
        #expect(status.deploy?.id == 6)
    }

    func publisher(_ github: InMemoryGitHub, stamp: String?, live: Bool = true) -> Publisher {
        Publisher(remote: github, live: AlwaysLive(live: live), build: StampedSite(sha: stamp), now: { Self.now })
    }

    /// A draft published and merged, with its merge commit.
    func merged(_ github: InMemoryGitHub) async throws -> (Draft, String) {
        let draft = await synced(github)
        let published = await publisher(github).publish(draft, keepDate: true, mergeWhenGreen: false)
        let merged = try await publisher(github).merge(published)
        return (merged, try #require(merged.publishing?.mergeCommitSHA))
    }

    @Test("The site's build stamp decides live: its own commit or a later one on main, whatever the runs say")
    func stampedLive() async throws {
        let github = InMemoryGitHub()
        let (draft, sha) = try await merged(github)
        let url = URL(string: "https://github.com/run")!
        // Pages cancelled this merge's run, and nothing later succeeded yet: the stamp still says it shipped.
        github.setDeploys([WorkflowRun(id: 5, headSHA: sha, outcome: .failure, htmlURL: url)], for: sha)
        #expect(try await publisher(github, stamp: sha).status(of: draft)?.stage == .live)

        // A later commit on main includes the merge.
        let later = github.push(to: "main", set: ["notes.txt": "later"])
        #expect(try await publisher(github, stamp: later).status(of: draft)?.stage == .live)
        // The page check still applies.
        #expect(try await publisher(github, stamp: later, live: false).status(of: draft)?.stage == .deploying)
    }

    @Test("Until the stamp shows the merge, a finished run is still deploying and a cancelled one waits on later runs")
    func stampedNotYet() async throws {
        let github = InMemoryGitHub()
        let before = try #require(github.head("main"))
        let (draft, sha) = try await merged(github)
        let url = URL(string: "https://github.com/run")!

        github.setDeploys([WorkflowRun(id: 5, headSHA: sha, outcome: .success, htmlURL: url)], for: sha)
        #expect(try await publisher(github, stamp: before).status(of: draft)?.stage == .deploying)

        // Cancelled with nothing after it: failed.
        github.setDeploys([WorkflowRun(id: 5, headSHA: sha, outcome: .failure, htmlURL: url)], for: sha)
        #expect(try await publisher(github, stamp: before).status(of: draft)?.stage == .deployFailed)
        // A later run still going will ship it.
        github.setDeploys([WorkflowRun(id: 6, headSHA: "newer", outcome: .pending, htmlURL: url)], for: "newer")
        let status = try #require(try await publisher(github, stamp: before).status(of: draft))
        #expect(status.stage == .deploying)
        #expect(status.deploy?.id == 6)
        // Even once that run succeeds, live waits for the stamp: it may not have deployed the merge.
        github.setDeploys([WorkflowRun(id: 6, headSHA: "newer", outcome: .success, htmlURL: url)], for: "newer")
        #expect(try await publisher(github, stamp: before).status(of: draft)?.stage == .deploying)
    }

    @Test("Without a stamp, the workflow runs decide, as before the site had one")
    func unstamped() async throws {
        let github = InMemoryGitHub()
        let (draft, sha) = try await merged(github)
        let url = URL(string: "https://github.com/run")!
        github.setDeploys([WorkflowRun(id: 5, headSHA: sha, outcome: .success, htmlURL: url)], for: sha)
        #expect(try await publisher(github, stamp: nil).status(of: draft)?.stage == .live)
        #expect(!github.calls.contains { $0.hasPrefix("compare") })
    }

    @Test("build.json parses; anything else is no stamp")
    func siteBuildParsing() {
        let sha = String(repeating: "ab", count: 20)
        let build = SiteBuild.parse(Data(#"{"sha":"\#(sha)","built_at":"2026-12-06T18:06:14Z"}"#.utf8))
        #expect(build?.sha == sha)
        #expect(build?.builtAt == Date(timeIntervalSince1970: 1_796_580_374))
        #expect(SiteBuild.parse(Data(#"{"sha":"\#(sha)"}"#.utf8))?.builtAt == nil)
        #expect(SiteBuild.parse(Data("<html>404</html>".utf8)) == nil)
        #expect(SiteBuild.parse(Data(#"{"sha":"main"}"#.utf8)) == nil)
    }

    @Test("With checks already green, merge when green merges right away")
    func greenMergesNow() async throws {
        let github = InMemoryGitHub()
        let draft = await synced(github)
        github.setChecks(Publisher.requiredChecks.enumerated().map { Self.run($0.offset, $0.element, .success) }, on: draft.remote!.headOid)
        // Kept date: nothing new to commit, so the green checks still apply. (Stamping the time is a new
        // commit, whose checks start over.)
        let published = await publisher(github).publish(draft, keepDate: true, mergeWhenGreen: true)
        #expect(published.syncError == nil)
        #expect(github.pull(101)?.state == .merged)
        #expect(published.publishing?.mergeCommitSHA == github.head("main"))
        #expect(github.calls.contains("mergePullRequest 101 feat: Race Day (#101)"))
        // Discarding a merged draft touches nothing on GitHub.
        let before = github.calls.count
        try await DraftSyncer(remote: github).discard(published)
        #expect(github.calls.count == before)
    }

    @Test("Keep original date leaves the file where it is; without merge when green nothing merges")
    func keepDate() async throws {
        let github = InMemoryGitHub()
        let draft = await synced(github, date: PostDate(year: 2026, month: 11, day: 20))
        let published = await publisher(github).publish(draft, keepDate: true, mergeWhenGreen: false)
        #expect(published.remote?.path == "_posts/2026-11-20-Race-Day.md")
        #expect(published.post?.time == nil)
        #expect(github.pull(101)?.isDraft == false)
        #expect(github.pull(101)?.autoMergeEnabled == false)
        #expect(published.publishing?.mergeWhenGreen == false)
        // Green checks, no auto-merge: ready for a merge by hand.
        github.setChecks(Publisher.requiredChecks.enumerated().map { Self.run($0.offset, $0.element, .success) }, on: published.remote!.headOid)
        let status = try #require(try await publisher(github).status(of: published))
        #expect(status.stage == .readyToMerge)
        #expect(status.isReadyForReview)
        let merged = try await publisher(github).merge(published)
        #expect(merged.publishing?.mergeCommitSHA == github.head("main"))
        #expect(github.calls.contains("mergePullRequest 101 feat: Race Day (#101)"))
    }

    @Test("A squash merge applies the branch's changes: main's own changes since it branched stay")
    func squashKeepsMainChanges() async throws {
        let github = InMemoryGitHub(main: ["_config.yml": "title: x\n"])
        let draft = await synced(github)
        try await github.markReadyForReview(pullRequestID: draft.remote!.pullRequest!.nodeID)
        // Something else merges to main meanwhile.
        github.push(to: "main", set: ["_config.yml": "title: y\n"])
        #expect(try await github.pullRequestFiles(number: 101) == [try #require(draft.remote?.path)])
        _ = try await publisher(github).merge(draft)
        #expect(github.files(on: "main")["_config.yml"] == "title: y\n")
        #expect(github.files(on: "main")[try #require(draft.remote?.path)] == draft.text)
    }

    @Test("Merging by hand refuses when the branch moved since this device last saw it")
    func mergeChecksHead() async throws {
        let github = InMemoryGitHub()
        let draft = await synced(github)
        try await github.markReadyForReview(pullRequestID: draft.remote!.pullRequest!.nodeID)
        github.push(to: draft.remote!.branch, set: ["x.txt": "other device"])
        await #expect(throws: GitHubError.http(status: 409, message: "Head branch was modified.")) {
            _ = try await publisher(github).merge(draft)
        }
        #expect(github.pull(101)?.state == .open)
    }

    @Test("Add to dictionary commits one lowercase line to cspell.json on the branch, and the next sync builds on it")
    func addToDictionary() async throws {
        let github = InMemoryGitHub(main: [CSpellDictionary.path: Self.cspell])
        var draft = await synced(github)
        draft = try await publisher(github).addToDictionary("Nittany", draft: draft)
        let branch = try #require(draft.remote?.branch)
        #expect(github.files(on: branch)[CSpellDictionary.path] == "{\n  \"words\": [\n    \"alpha\",\n    \"nittany\",\n    \"zulu\"\n  ]\n}\n")
        #expect(draft.remote?.headOid == github.head(branch))
        #expect(github.calls.contains("commit \(branch) Add nittany to the cspell dictionary"))

        draft.text += "More.\n"
        draft = await DraftSyncer(remote: github, now: { Self.now }).sync(draft)
        #expect(draft.syncError == nil)
        #expect(draft.conflict == nil)
        // Already there: no commit.
        let before = github.calls.count
        _ = try await publisher(github).addToDictionary("nittany", draft: draft)
        #expect(github.calls.count == before + 1)  // just the blob read
    }
}

@Suite("Editing a published post")
struct EditPostTests {
    static let path = "_posts/2025-10-22-Chicago-Marathon-Race-Report.md"
    static let text = "---\nlayout: post\ntitle: Chicago Marathon Race Report\ndate: 2025-10-22\n---\n\nIt was certianly a day.\n"

    func syncer(_ github: InMemoryGitHub) -> DraftSyncer {
        DraftSyncer(remote: github, now: { DraftSyncTests.now })
    }

    @Test("An unchanged edit stays on the device")
    func unchanged() async {
        let github = InMemoryGitHub(main: [Self.path: Self.text])
        let draft = Draft.editing(path: Self.path, text: Self.text)
        #expect(!draft.isDirty)
        let synced = await syncer(github).sync(draft)
        #expect(synced.remote == nil)
        #expect(github.calls.isEmpty)
    }

    @Test("A typo fix: edit/<slug> branch, one Update commit to the same file, fix: update <title>")
    func typoFix() async throws {
        let github = InMemoryGitHub(main: [Self.path: Self.text])
        var draft = Draft.editing(path: Self.path, text: Self.text)
        draft.text = Self.text.replacingOccurrences(of: "certianly", with: "certainly")
        let synced = await syncer(github).sync(draft)
        #expect(synced.syncError == nil)
        let branch = "edit/Chicago-Marathon-Race-Report"
        #expect(synced.remote?.branch == branch)
        #expect(github.files(on: branch)[Self.path] == draft.text)
        #expect(github.files(on: branch).count == 1)
        #expect(github.calls.contains("commit \(branch) Update 2025-10-22-Chicago-Marathon-Race-Report.md"))
        #expect(synced.remote?.pullRequest?.title == "fix: update Chicago Marathon Race Report")
        #expect(!synced.isDirty)
    }

    @Test("An edit begun before main changed shows both versions instead of reverting main's change")
    func staleBaseIsAConflict() async throws {
        let newer = Self.text.replacingOccurrences(of: "a day.", with: "a day. Updated elsewhere.")
        let github = InMemoryGitHub(main: [Self.path: newer])
        var draft = Draft.editing(path: Self.path, text: Self.text)
        draft.text = Self.text.replacingOccurrences(of: "certianly", with: "certainly")

        let conflicted = await syncer(github).sync(draft)
        #expect(conflicted.syncError == nil)
        #expect(conflicted.conflict?.text == newer)
        #expect(conflicted.editing?.text == newer)
        #expect(!github.calls.contains { $0.hasPrefix("commit") })
        #expect(conflicted.remote?.pullRequest == nil)

        // Using GitHub's version leaves nothing to commit or open a PR for.
        let theirs = await syncer(github).sync(DraftSyncer.useTheirs(conflicted))
        #expect(theirs.text == newer)
        #expect(theirs.syncError == nil)
        #expect(theirs.remote?.pullRequest == nil)

        // Keeping this device's version commits it, on purpose, and opens the PR.
        let mine = await syncer(github).sync(DraftSyncer.keepMine(conflicted))
        #expect(mine.syncError == nil)
        #expect(github.files(on: try #require(mine.remote?.branch))[Self.path] == draft.text)
        #expect(mine.remote?.pullRequest != nil)
    }

    @Test("An edit begun before main changed, but not touching it, takes main's text as its base")
    func staleBaseSameAsMain() async throws {
        let newer = Self.text.replacingOccurrences(of: "certianly", with: "certainly")
        let github = InMemoryGitHub(main: [Self.path: newer])
        var draft = Draft.editing(path: Self.path, text: Self.text)
        draft.text = newer  // the same fix, made on two devices
        let synced = await syncer(github).sync(draft)
        #expect(synced.conflict == nil)
        #expect(synced.syncError == nil)
        #expect(!synced.isDirty)
        #expect(synced.remote?.pullRequest == nil)
    }

    @Test("The file and URL never move: a new title or date keeps the published path")
    func pathLocked() async throws {
        var draft = Draft.editing(path: Self.path, text: Self.text)
        var post = try #require(draft.post)
        post.title = "A New Title"
        post.date = PostDate(year: 2026, month: 1, day: 1)
        draft.text = post.serialized()
        #expect(draft.path.repoPath == Self.path)
        #expect(draft.slug == "Chicago-Marathon-Race-Report")
        #expect(draft.pullRequestTitle == "fix: update A New Title")
        // Publishing an edit never stamps the date.
        let github = InMemoryGitHub(main: [Self.path: Self.text])
        let published = await Publisher(remote: github, now: { DraftSyncTests.now }).publish(draft, keepDate: false, mergeWhenGreen: false)
        #expect(published.post?.date == PostDate(year: 2026, month: 1, day: 1))
        #expect(published.remote?.path == Self.path)
    }

    @Test("An edit PR opened on another device is adopted as an edit")
    func adopt() async throws {
        let github = InMemoryGitHub(main: [Self.path: Self.text])
        var other = Draft.editing(path: Self.path, text: Self.text)
        other.text += "Postscript.\n"
        _ = await syncer(github).sync(other)
        let result = try await syncer(github).reconcile([])
        let adopted = try #require(result.adopted.first)
        #expect(adopted.editing == Draft.Origin(path: Self.path, text: Self.text))
        #expect(adopted.text == other.text)
        #expect(!adopted.isDirty)
    }
}
