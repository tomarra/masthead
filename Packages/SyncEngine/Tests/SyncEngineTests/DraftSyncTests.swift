import Foundation
import GitHubKit
import SiteKit
import Testing
@testable import SyncEngine

@Suite("Drafts sync to branches and draft PRs")
struct DraftSyncTests {
    /// 2 Dec 2026, mid-afternoon in Chicago.
    static let now = Date(timeIntervalSince1970: 1_796_245_200)
    static let today = PostDate.today(now: now)

    func syncer(_ github: InMemoryGitHub) -> DraftSyncer {
        DraftSyncer(remote: github, now: { Self.now })
    }

    func draft(title: String, body: String = "First paragraph.") -> Draft {
        var draft = Draft.new(layout: .post, now: Self.now)
        var post = try! Post(parsing: draft.text)
        post.title = title
        post.body = "\n" + body + "\n"
        draft.text = post.serialized()
        return draft
    }

    @Test("A new draft is a post in the site's style, dated today")
    func newDraft() {
        let draft = Draft.new(layout: .post, now: Self.now)
        #expect(draft.text == "---\nlayout: post\ndate: \(Self.today)\n---\n\n")
        #expect(!draft.hasContent)
        #expect(draft.syncBlocker != nil)
        let link = Draft.new(layout: .linkPost, now: Self.now)
        #expect(link.text.hasPrefix("---\nlayout: link_post\n"))
    }

    @Test("An empty draft stays on the device")
    func emptyStaysLocal() async {
        let github = InMemoryGitHub()
        let result = await syncer(github).sync(Draft.new(layout: .post, now: Self.now))
        #expect(result.remote == nil)
        #expect(github.calls.isEmpty)
    }

    @Test("First sync: branch from main, one commit with the file, a draft PR with a semantic title")
    func firstSync() async throws {
        let github = InMemoryGitHub()
        let draft = draft(title: "Hello From Masthead")
        let synced = await syncer(github).sync(draft)

        let branch = "post/\(Self.today)-Hello-From-Masthead"
        let path = "_posts/\(Self.today)-Hello-From-Masthead.md"
        #expect(synced.syncError == nil)
        #expect(synced.remote?.branch == branch)
        #expect(synced.remote?.path == path)
        #expect(synced.remote?.headOid == github.head(branch))
        #expect(github.files(on: branch)[path] == draft.text)
        #expect(synced.remote?.pullRequest?.title == "feat: Hello From Masthead")
        #expect(github.pull(101)?.isDraft == true)
        #expect(!synced.isDirty)
        #expect(synced.syncedAt == Self.now)
        #expect(github.calls == [
            "branchHead main", "createBranch \(branch)",
            // Nothing on main has this file yet.
            "blob \(path)",
            "commit \(branch) Add \(Self.today)-Hello-From-Masthead.md",
            "openPullRequest feat: Hello From Masthead",
        ])
    }

    @Test("Syncing with nothing new makes no calls")
    func idle() async {
        let github = InMemoryGitHub()
        let synced = await syncer(github).sync(draft(title: "Hello"))
        let before = github.calls.count
        _ = await syncer(github).sync(synced)
        #expect(github.calls.count == before)
    }

    @Test("Later edits commit on top of the last head seen")
    func laterEdit() async throws {
        let github = InMemoryGitHub()
        var draft = await syncer(github).sync(draft(title: "Hello"))
        draft.text += "Second paragraph.\n"
        #expect(draft.isDirty)
        let synced = await syncer(github).sync(draft)
        #expect(github.calls.last == "commit post/\(Self.today)-Hello Update \(Self.today)-Hello.md")
        #expect(github.files(on: synced.remote!.branch)[synced.remote!.path!] == draft.text)
        #expect(!synced.isDirty)
    }

    @Test("A new title renames the file and the PR, but keeps the branch")
    func retitle() async throws {
        let github = InMemoryGitHub()
        var draft = await syncer(github).sync(draft(title: "Hello"))
        var post = try #require(draft.post)
        post.title = "Hello Again"
        draft.text = post.serialized()
        let synced = await syncer(github).sync(draft)

        let files = github.files(on: "post/\(Self.today)-Hello")
        #expect(files.keys.sorted() == ["_posts/\(Self.today)-Hello-Again.md"])
        #expect(synced.remote?.branch == "post/\(Self.today)-Hello")
        #expect(github.pull(101)?.title == "feat: Hello Again")
        #expect(github.calls.suffix(2) == [
            "commit post/\(Self.today)-Hello Rename to \(Self.today)-Hello-Again.md",
            "updatePullRequest 101 feat: Hello Again",
        ])
    }

    @Test("A custom slug wins over the title")
    func customSlug() async {
        let github = InMemoryGitHub()
        var draft = draft(title: "2026 Happy Valley 70.3 Race Recap")
        draft.customSlug = "2026-Happy-Valley-70.3"
        let synced = await syncer(github).sync(draft)
        #expect(synced.remote?.path == "_posts/\(Self.today)-2026-Happy-Valley-70.3.md")
    }

    @Test("An invalid slug blocks syncing")
    func invalidSlug() async {
        var draft = draft(title: "Hello")
        draft.customSlug = "no spaces/allowed"
        #expect(draft.syncBlocker != nil)
        let github = InMemoryGitHub()
        #expect(await syncer(github).sync(draft).remote == nil)
        #expect(github.calls.isEmpty)
    }

    @Test("A taken branch name gets a suffix")
    func branchTaken() async throws {
        let github = InMemoryGitHub()
        _ = try await github.createBranch("post/\(Self.today)-Hello", from: InMemoryGitHub.mainOid)
        let synced = await syncer(github).sync(draft(title: "Hello"))
        #expect(synced.remote?.branch == "post/\(Self.today)-Hello-2")
    }

    @Test("A failure keeps the steps that worked, and the next sync carries on")
    func partialFailure() async throws {
        let github = InMemoryGitHub()
        github.failures["openPullRequest"] = URLError(.notConnectedToInternet)
        let first = await syncer(github).sync(draft(title: "Hello"))
        #expect(first.syncError?.contains("Couldn't reach GitHub") == true)
        #expect(first.remote?.path != nil)
        #expect(first.remote?.pullRequest == nil)

        let second = await syncer(github).sync(first)
        #expect(second.syncError == nil)
        #expect(second.remote?.pullRequest?.number == 101)
        #expect(github.calls.filter { $0.hasPrefix("createBranch") || $0.hasPrefix("commit") }.count == 2)
    }

    @Test("A PR that already exists for the branch is picked up, not duplicated")
    func prAlreadyOpen() async throws {
        let github = InMemoryGitHub()
        github.failures["openPullRequest"] = URLError(.timedOut)
        let first = await syncer(github).sync(draft(title: "Hello"))
        // The request reached GitHub even though the response didn't come back.
        _ = github.openPR(title: "feat: Hello", head: first.remote!.branch)
        let second = await syncer(github).sync(first)
        #expect(second.remote?.pullRequest?.number == 101)
        #expect(second.syncError == nil)
    }

    // MARK: Conflicts

    @Test("Edits pushed elsewhere plus local edits: GitHub's version is kept for the compare view")
    func conflict() async throws {
        let github = InMemoryGitHub()
        var draft = await syncer(github).sync(draft(title: "Hello"))
        let path = draft.remote!.path!
        let theirs = draft.text + "From the iPad.\n"
        let theirHead = github.push(to: draft.remote!.branch, set: [path: theirs])

        draft.text += "From the Mac.\n"
        let result = await syncer(github).sync(draft)
        #expect(result.conflict == Draft.Conflict(text: theirs, headOid: theirHead, path: path, images: []))
        #expect(result.text == draft.text)
        #expect(github.files(on: draft.remote!.branch)[path] == theirs)

        // Nothing syncs until the conflict is resolved.
        let before = github.calls.count
        _ = await syncer(github).sync(result)
        #expect(github.calls.count == before)

        let mine = await syncer(github).sync(DraftSyncer.keepMine(result))
        #expect(mine.conflict == nil)
        #expect(github.files(on: draft.remote!.branch)[path] == draft.text)

        let taken = DraftSyncer.useTheirs(result, now: Self.now)
        #expect(taken.text == theirs)
        #expect(!taken.isDirty)
    }

    @Test("A stale head with identical text just catches up")
    func sameEditTwice() async throws {
        let github = InMemoryGitHub()
        var draft = await syncer(github).sync(draft(title: "Hello"))
        draft.text += "Same words.\n"
        github.push(to: draft.remote!.branch, set: [draft.remote!.path!: draft.text])
        let result = await syncer(github).sync(draft)
        #expect(result.conflict == nil)
        #expect(result.remote?.headOid == github.head(draft.remote!.branch))
        #expect(!result.isDirty)
    }

    @Test("An edit whose base read failed after branch creation still detects conflicts on retry")
    func editRetryChecksMainForConflict() async throws {
        let path = "_posts/2025-10-22-Race.md"
        let original = "---\nlayout: post\ntitle: Race\ndate: 2025-10-22\n---\n\nOriginal.\n"
        let github = InMemoryGitHub(main: [path: original])
        let newerOnMain = original.replacingOccurrences(of: "Original.", with: "Updated on web.")
        _ = github.push(to: "main", set: [path: newerOnMain])

        var edit = Draft.editing(path: path, text: original, now: Self.now)
        edit.text = original.replacingOccurrences(of: "Original.", with: "Local edit.")

        github.failures["blob \(path)"] = URLError(.timedOut)
        let first = await syncer(github).sync(edit)
        #expect(first.remote != nil)
        #expect(first.remote?.path == nil)
        #expect(first.syncError != nil)

        let second = await syncer(github).sync(first)
        #expect(second.conflict?.text == newerOnMain)
        #expect(github.files(on: try #require(second.remote?.branch))[path] == newerOnMain)
    }

    // MARK: Other devices

    @Test("A clean draft takes newer text from GitHub; one with edits is left for the conflict check")
    func pullNewer() async throws {
        let github = InMemoryGitHub()
        let clean = await syncer(github).sync(draft(title: "Clean"))
        var edited = await syncer(github).sync(draft(title: "Edited"))
        github.push(to: clean.remote!.branch, set: [clean.remote!.path!: clean.text + "More.\n"])
        github.push(to: edited.remote!.branch, set: [edited.remote!.path!: edited.text + "Theirs.\n"])
        edited.text += "Mine.\n"

        let result = try await syncer(github).reconcile([clean, edited])
        #expect(result.updated.map(\.id) == [clean.id])
        #expect(result.updated.first?.text == clean.text + "More.\n")
        #expect(result.updated.first?.isDirty == false)
        #expect(result.adopted.isEmpty)
        #expect(result.removed.isEmpty)
    }

    @Test("A draft PR opened on another device is adopted, renamed file and all")
    func adopt() async throws {
        let github = InMemoryGitHub(main: ["_posts/2011-06-22-Old.md": "---\nlayout: post\n---\n"])
        let other = await syncer(github).sync(draft(title: "From The iPad"))
        var renamed = try #require(other.post)
        renamed.title = "From The iPad"
        github.push(to: other.remote!.branch, set: ["_posts/2026-12-25-Christmas.md": renamed.serialized()],
                    delete: [other.remote!.path!])

        let result = try await syncer(github).reconcile([])
        let adopted = try #require(result.adopted.first)
        #expect(result.adopted.count == 1)
        #expect(adopted.remote?.branch == other.remote?.branch)
        #expect(adopted.remote?.path == "_posts/2026-12-25-Christmas.md")
        #expect(adopted.remote?.pullRequest?.number == 101)
        #expect(adopted.customSlug == "Christmas")
        #expect(adopted.title == "From The iPad")
        // The front matter still says today, so the next sync would rename it back to match.
        #expect(adopted.isDirty)
    }

    @Test("A PR that can't be read is skipped and reported; the others still come in")
    func unreadablePullRequestIsSkipped() async throws {
        let github = InMemoryGitHub()
        let first = await syncer(github).sync(draft(title: "First"))
        let second = await syncer(github).sync(draft(title: "Second"))
        github.failures["blob \(try #require(first.remote?.path))"] = GitHubError.graphQL(messages: ["Something went wrong"])

        let result = try await syncer(github).reconcile([])
        #expect(result.adopted.map(\.remote?.branch) == [second.remote?.branch])
        #expect(result.failures == ["#101: Something went wrong"])
    }

    @Test("Offline or rate limited ends the refresh rather than skipping every PR")
    func systemicFailureThrows() async throws {
        let github = InMemoryGitHub()
        let first = await syncer(github).sync(draft(title: "First"))
        github.failures["blob \(try #require(first.remote?.path))"] = URLError(.notConnectedToInternet)
        await #expect(throws: URLError.self) { _ = try await syncer(github).reconcile([]) }
    }

    @Test("Merged PRs remove their drafts; closed ones too, unless there are unsynced edits")
    func closedAndMerged() async throws {
        let github = InMemoryGitHub()
        let merged = await syncer(github).sync(draft(title: "Merged"))
        let closed = await syncer(github).sync(draft(title: "Closed"))
        var closedWithEdits = await syncer(github).sync(draft(title: "Kept"))
        closedWithEdits.text += "Unsynced.\n"
        github.setState(merged.remote!.pullRequest!.number, .merged)
        github.setState(closed.remote!.pullRequest!.number, .closed)
        github.setState(closedWithEdits.remote!.pullRequest!.number, .closed)

        let result = try await syncer(github).reconcile([merged, closed, closedWithEdits])
        #expect(result.removed == [merged.id: .merged, closed.id: .closed])
        let kept = try #require(result.updated.first)
        #expect(kept.id == closedWithEdits.id)
        #expect(kept.remote == nil)
        #expect(kept.text == closedWithEdits.text)
    }

    @Test("A PR merged elsewhere keeps unsynced edits as an edit of the published post")
    func mergedWithEdits() async throws {
        let github = InMemoryGitHub()
        var draft = await syncer(github).sync(draft(title: "Merged"))
        let syncedText = draft.text
        let path = try #require(draft.remote?.path)
        draft.text += "Typed offline.\n"
        github.setState(draft.remote!.pullRequest!.number, .merged)

        let result = try await syncer(github).reconcile([draft])
        #expect(result.removed.isEmpty)
        let edit = try #require(result.updated.first)
        #expect(edit.id == draft.id)
        #expect(edit.text == draft.text)
        #expect(edit.remote == nil && edit.publishing == nil)
        #expect(edit.editing == Draft.Origin(path: path, text: syncedText))
        #expect(edit.isDirty)
        #expect(edit.path.repoPath == path)

        // One published from here keeps its record; the app moves its edits out when it sees the merge.
        var published = draft
        published.publishing = Draft.Publishing(requestedAt: Self.now, mergeWhenGreen: true)
        #expect(try await syncer(github).reconcile([published]).removed == [published.id: .merged])
    }

    @Test("A new post never replaces a published post that has the same file")
    func publishedFileIsNotReplaced() async {
        let path = "_posts/\(Self.today)-Hello.md"
        let github = InMemoryGitHub(main: [path: "---\nlayout: post\ntitle: Hello\n---\n\nPublished.\n"])
        let failed = await syncer(github).sync(draft(title: "Hello"))
        #expect(failed.syncError == DraftSyncer.SyncError.postExistsOnSite(path).errorDescription)
        #expect(!github.calls.contains { $0.hasPrefix("commit") })
        #expect(failed.remote?.pullRequest == nil)

        // A new slug gets past it, on the branch the first try made.
        var renamed = failed
        renamed.customSlug = "Hello-Again"
        let synced = await syncer(github).sync(renamed)
        #expect(synced.syncError == nil)
        #expect(synced.remote?.path == "_posts/\(Self.today)-Hello-Again.md")
        #expect(github.files(on: "main")[path]?.contains("Published.") == true)
        #expect(github.files(on: synced.remote!.branch)[path]?.contains("Published.") == true)
    }

    @Test("Discarding closes the PR and deletes the branch")
    func discard() async throws {
        let github = InMemoryGitHub()
        let draft = await syncer(github).sync(draft(title: "Nope"))
        try await syncer(github).discard(draft)
        #expect(github.pull(101)?.state == .closed)
        #expect(github.head(draft.remote!.branch) == nil)
    }

    @Test("A sync's result keeps text typed while it ran")
    func mergeKeepsTyping() async {
        let github = InMemoryGitHub()
        let started = draft(title: "Hello")
        let synced = await syncer(github).sync(started)
        var current = started
        current.text += "Typed during sync.\n"
        let merged = current.merging(syncResult: synced)
        #expect(merged.text == current.text)
        #expect(merged.remote == synced.remote)
        #expect(merged.isDirty)
    }

    @Test("Drafts survive a relaunch")
    func store() throws {
        let store = DraftStore(directory: URL.temporaryDirectory.appending(path: "drafts-\(UUID().uuidString)"))
        var older = draft(title: "Older")
        older.updatedAt = Self.now
        var newer = draft(title: "Newer")
        newer.updatedAt = Self.now.addingTimeInterval(60)
        newer.remote = Draft.Remote(branch: "post/x", headOid: InMemoryGitHub.mainOid, path: "_posts/x.md")
        try store.save(older)
        try store.save(newer)
        #expect(store.loadAll() == [newer, older])
        try store.delete(older.id)
        try store.delete(older.id)
        #expect(store.loadAll() == [newer])
    }
}

@Suite("Notes")
struct NoteDraftTests {
    @Test("A note has no title: its slug, branch and PR title come from its first words")
    func note() async throws {
        var draft = Draft.new(layout: .micro, now: DraftSyncTests.now)
        #expect(draft.text == "---\nlayout: micro\ndate: \(DraftSyncTests.today)\n---\n\n")
        #expect(draft.syncBlocker == "Write the note to sync it.")
        draft.text += "Testing a short note from Masthead.\n"
        #expect(draft.displayTitle == "Testing a short note from Masthead.")
        #expect(draft.slug == "Testing-a-short-note-from")
        #expect(draft.pullRequestTitle == "feat: Note – Testing a short note from")

        let github = InMemoryGitHub()
        let synced = await DraftSyncer(remote: github, now: { DraftSyncTests.now }).sync(draft)
        #expect(synced.syncError == nil)
        #expect(synced.remote?.branch == "post/\(DraftSyncTests.today)-Testing-a-short-note-from")
        #expect(github.files(on: synced.remote!.branch)["_posts/\(DraftSyncTests.today)-Testing-a-short-note-from.md"] == draft.text)
    }

    @Test("A note that starts with an image is named for the time it was started")
    func imageNote() {
        var draft = Draft.new(layout: .micro, now: DraftSyncTests.now)
        draft.text += "![Shuttle](/images/posts/x.webp)\n"
        #expect(draft.slug.count == 4)
        #expect(draft.slug.allSatisfy { $0.isNumber })
        #expect(draft.syncBlocker == nil)
    }
}
