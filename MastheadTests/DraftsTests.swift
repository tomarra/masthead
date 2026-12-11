import CoreGraphics
import Foundation
import ImageIO
import GitHubKit
import SiteKit
import SyncEngine
import Testing
@testable import Masthead

@MainActor
@Suite("Drafts")
struct DraftsTests {
    static func drafts(_ github: InMemoryGitHub = InMemoryGitHub(), directory: URL? = nil,
                       idleDelay: Duration = .seconds(60)) -> (Drafts, InMemoryGitHub, DraftStore) {
        let store = DraftStore(directory: directory ?? URL.temporaryDirectory.appending(path: "drafts-tests-\(UUID().uuidString)"))
        return (Drafts(store: store, remote: github, idleDelay: idleDelay, saveDelay: .milliseconds(10),
                        live: StubLive(), build: nil), github, store)
    }

    static func titled(_ title: String, in drafts: Drafts, _ id: Draft.ID) {
        var post = try! Post(parsing: drafts.draft(id)!.text)
        post.title = title
        post.body = "\nFirst paragraph.\n"
        drafts.setText(post.serialized(), for: id)
    }

    @Test("Failed local saves retain pending edits for retry")
    func retryLocalSave() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("blocks directory creation".utf8).write(to: folder)
        let drafts = Drafts(store: DraftStore(directory: folder), remote: nil)
        let id = drafts.create(.post)
        drafts.setText("Unsaved writing", for: id)
        drafts.flushSaves()
        #expect(drafts.saveProblems[id] != nil)
        try FileManager.default.removeItem(at: folder)
        drafts.flushSaves()
        #expect(drafts.saveProblems[id] == nil)
        #expect(drafts.store.loadAll().first?.text == "Unsaved writing")
    }

    @Test("A new draft is selected and saved, but only syncs once it has content")
    func create() async throws {
        let (drafts, github, store) = Self.drafts()
        let id = drafts.create(.post)
        #expect(drafts.selection == id)
        #expect(store.loadAll().map(\.id) == [id])
        await drafts.sync(id)
        #expect(github.calls.isEmpty)

        Self.titled("Hello", in: drafts, id)
        await drafts.sync(id)
        let draft = try #require(drafts.draft(id))
        #expect(draft.remote?.pullRequest?.number == 101)
        #expect(!draft.isDirty)
        // What's on disk matches, so a relaunch keeps the PR link.
        #expect(store.loadAll().first?.remote == draft.remote)
    }

    @Test("Edits are written to disk shortly after typing")
    func autosave() async throws {
        let (drafts, _, store) = Self.drafts()
        let id = drafts.create(.post)
        drafts.setText("---\nlayout: post\n---\n\nHi\n", for: id)
        drafts.flushSaves()
        #expect(store.loadAll().first?.text == "---\nlayout: post\n---\n\nHi\n")
    }

    @Test("A pause in typing syncs on its own")
    func idleSync() async throws {
        let (drafts, github, _) = Self.drafts(idleDelay: .milliseconds(20))
        let id = drafts.create(.post)
        Self.titled("Idle", in: drafts, id)
        for _ in 0..<100 where drafts.draft(id)?.remote?.pullRequest == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(drafts.draft(id)?.remote?.pullRequest != nil)
        #expect(github.calls.contains { $0.hasPrefix("openPullRequest") })
    }

    @Test("Refresh adopts drafts from other devices and drops merged ones")
    func refresh() async throws {
        let github = InMemoryGitHub()
        let (other, _, _) = Self.drafts(github)
        let fromIPad = other.create(.post)
        Self.titled("From The iPad", in: other, fromIPad)
        await other.sync(fromIPad)

        let (mac, _, _) = Self.drafts(github)
        await mac.refresh()
        #expect(mac.drafts.map(\.title) == ["From The iPad"])

        github.setState(101, .merged)
        await mac.refresh()
        #expect(mac.drafts.isEmpty)
    }

    @Test("Deleting a synced draft closes its PR so it doesn't come back")
    func delete() async throws {
        let (drafts, github, store) = Self.drafts()
        let id = drafts.create(.post)
        Self.titled("Bye", in: drafts, id)
        await drafts.sync(id)
        await drafts.delete(id)
        #expect(drafts.drafts.isEmpty)
        #expect(drafts.selection == nil)
        #expect(store.loadAll().isEmpty)
        #expect(github.pull(101)?.state == .closed)
        await drafts.refresh()
        #expect(drafts.drafts.isEmpty)
    }

    @Test("Deleting a draft while its first sync runs closes the PR that sync opens")
    func deleteDuringFirstSync() async throws {
        let (drafts, github, _) = Self.drafts()
        let id = drafts.create(.post)
        Self.titled("Gone", in: drafts, id)
        async let syncing: () = drafts.sync(id)
        await Task.yield()
        await drafts.delete(id)
        await syncing
        #expect(drafts.drafts.isEmpty)
        #expect(github.pull(101).map { $0.state == .closed } ?? true)
        await drafts.refresh()
        #expect(drafts.drafts.isEmpty)
    }

    @Test("A PR merged elsewhere keeps this device's unsynced edits as an edit of the post")
    func mergedElsewhereKeepsEdits() async throws {
        let (drafts, github, _) = Self.drafts()
        let id = drafts.create(.post)
        Self.titled("Merged", in: drafts, id)
        await drafts.sync(id)
        let typed = try #require(drafts.draft(id)).text + "Typed offline.\n"
        drafts.setText(typed, for: id)
        github.setState(101, .merged)
        await drafts.refresh()
        let edit = try #require(drafts.draft(id))
        #expect(edit.text == typed)
        #expect(edit.isEdit)
        #expect(edit.remote == nil || edit.remote?.branch.hasPrefix("edit/") == true)
    }

    @Test("Without a remote, drafts stay local")
    func offline() async throws {
        let store = DraftStore(directory: URL.temporaryDirectory.appending(path: "drafts-tests-\(UUID().uuidString)"))
        let drafts = Drafts(store: store, remote: nil)
        let id = drafts.create(.linkPost)
        Self.titled("Local", in: drafts, id)
        await drafts.sync(id)
        #expect(!drafts.canSync)
        #expect(drafts.draft(id)?.remote == nil)
    }
}

@MainActor
@Suite("Draft images")
struct DraftImagesTests {
    /// A 3000×2000 PNG, so the pipeline has to downscale it.
    static func png() -> Data {
        let context = CGContext(data: nil, width: 3000, height: 2000, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 3000, height: 2000))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    @Test("An added image is WebP on disk, previews locally, and commits once the text uses it")
    func addAndSync() async throws {
        let (drafts, github, _) = DraftsTests.drafts()
        let id = drafts.create(.post)
        DraftsTests.titled("Race Day", in: drafts, id)

        let name = try await drafts.addImage(Self.png(), suggestedName: nil, to: id)
        #expect(name == "Race-Day.webp")
        let file = try #require(drafts.imageFiles(for: id)[name])
        let bytes = try Data(contentsOf: file)
        #expect(bytes.prefix(4) == Data("RIFF".utf8))

        // Not referenced yet: the sync leaves it on the device.
        await drafts.sync(id)
        let branch = try #require(drafts.draft(id)?.remote?.branch)
        #expect(github.files(on: branch)["images/posts/\(name)"] == nil)

        let text = drafts.draft(id)!.text + "\n" + PostImage.markdown(filename: name, alt: "Finish") + "\n"
        drafts.setText(text, for: id)
        await drafts.sync(id)
        #expect(github.files(on: branch)["images/posts/\(name)"] == String(decoding: bytes, as: UTF8.self))
        #expect(drafts.draft(id)?.isDirty == false)

        // A second image gets its own name.
        let second = try await drafts.addImage(Self.png(), suggestedName: "Finish Line", to: id)
        #expect(second == "Finish-Line.webp")
        let third = try await drafts.addImage(Self.png(), suggestedName: nil, to: id)
        #expect(third == "Race-Day-2.webp")
    }

    @Test("A cancelled image is forgotten; one the text uses is kept")
    func discard() async throws {
        let (drafts, _, _) = DraftsTests.drafts()
        let id = drafts.create(.post)
        DraftsTests.titled("Notes", in: drafts, id)
        let unused = try await drafts.addImage(Self.png(), suggestedName: "unused", to: id)
        drafts.discardImage(unused, from: id)
        #expect(drafts.draft(id)?.images == [])

        let used = try await drafts.addImage(Self.png(), suggestedName: "used", to: id)
        drafts.setText(drafts.draft(id)!.text + "![](/images/posts/\(used))\n", for: id)
        drafts.discardImage(used, from: id)
        #expect(drafts.draft(id)?.images == [used])
    }

    @Test("A new image takes the name typed in its sheet; one already in the text keeps its name")
    func renameBeforeInsert() async throws {
        let (drafts, _, _) = DraftsTests.drafts()
        let id = drafts.create(.post)
        DraftsTests.titled("Happy Valley", in: drafts, id)
        let year = drafts.draft(id)!.date.year
        let added = try await drafts.addImage(Self.png(), suggestedName: "IMG_1234", to: id)
        let stem = drafts.suggestedImageStem(for: id, alt: "The swim")
        #expect(stem == "\(year)_Happy_Valley_Swim")

        let renamed = try drafts.renameImage(added, toStem: stem, in: id)
        #expect(renamed == "\(stem).webp")
        #expect(drafts.draft(id)?.images == [renamed])
        #expect(drafts.imageFiles(for: id)[renamed] != nil)
        #expect(drafts.store.imageFileURL(added, for: id) == nil)

        // A second image asking for the same name gets the next free one.
        let second = try await drafts.addImage(Self.png(), suggestedName: "IMG_1235", to: id)
        #expect(try drafts.renameImage(second, toStem: stem, in: id) == "\(stem)-2.webp")

        // Once the text uses it, renaming would break the reference, so it's left alone.
        drafts.setText(drafts.draft(id)!.text + PostImage.markdown(filename: renamed, alt: "The swim") + "\n", for: id)
        #expect(try drafts.renameImage(renamed, toStem: "Other", in: id) == renamed)
    }

    @Test("Something that isn't an image is refused")
    func notAnImage() async {
        let (drafts, _, _) = DraftsTests.drafts()
        let id = drafts.create(.post)
        await #expect(throws: (any Error).self) { try await drafts.addImage(Data("nope".utf8), suggestedName: nil, to: id) }
        #expect(drafts.draft(id)?.images == [])
    }
}

/// Every page answers: no network in tests. Tests also pass `build: nil`, so deploys are judged
/// from workflow runs rather than the live site's `build.json`.
struct StubLive: LiveCheck {
    func isLive(_ url: URL) async -> Bool { true }
}

@MainActor
@Suite("Publishing from the app")
struct DraftPublishingTests {
    static func run(_ id: Int, _ name: String, _ outcome: RunOutcome) -> CheckRun {
        CheckRun(id: id, name: name, outcome: outcome)
    }

    @Test("Publish, auto-merge, deploy, live; the published draft stays until dismissed")
    func publishToLive() async throws {
        let (drafts, github, store) = DraftsTests.drafts()
        let id = drafts.create(.post)
        DraftsTests.titled("Race Day", in: drafts, id)
        await drafts.sync(id)
        await drafts.refreshStatus(id)
        #expect(drafts.statuses[id]?.stage == .drafting)

        await drafts.publish(id, keepDate: false, mergeWhenGreen: true)
        #expect(drafts.publishProblems[id] == nil)
        #expect(drafts.draft(id)?.publishing?.mergeWhenGreen == true)
        #expect(github.pull(101)?.autoMergeEnabled == true)

        let head = try #require(drafts.draft(id)?.remote?.headOid)
        github.setChecks(Publisher.requiredChecks.enumerated().map { Self.run($0.offset, $0.element, .success) }, on: head)
        let sha = try #require(github.fireAutoMerge(101))
        github.setDeploys([WorkflowRun(id: 9, headSHA: sha, outcome: .success, htmlURL: URL(string: "https://github.com/r/9")!)], for: sha)
        await drafts.refreshStatus(id)
        #expect(drafts.statuses[id]?.stage == .live)
        #expect(drafts.draft(id)?.isMerged == true)
        #expect(store.loadAll().first?.publishing?.mergeCommitSHA == sha)

        // Merged: typing and syncing do nothing, and a refresh keeps the draft for its Live screen.
        let calls = github.calls.count
        await drafts.sync(id)
        #expect(github.calls.count == calls)
        await drafts.refresh()
        #expect(drafts.draft(id) != nil)

        drafts.dismissPublished(id)
        #expect(drafts.draft(id) == nil)
        #expect(store.loadAll().isEmpty)
    }

    @Test("Publish tapped twice runs once: no conflict with itself")
    func publishTwice() async throws {
        let (drafts, github, _) = DraftsTests.drafts()
        let id = drafts.create(.post)
        DraftsTests.titled("Twice", in: drafts, id)
        await drafts.sync(id)
        async let first: () = drafts.publish(id, keepDate: false, mergeWhenGreen: true)
        async let second: () = drafts.publish(id, keepDate: false, mergeWhenGreen: true)
        _ = await (first, second)
        let draft = try #require(drafts.draft(id))
        #expect(draft.conflict == nil)
        #expect(drafts.publishProblems[id] == nil)
        #expect(draft.publishing?.mergeWhenGreen == true)
        #expect(github.calls.filter { $0.hasPrefix("markReady") || $0.hasPrefix("enableAutoMerge") }.count <= 2)
    }

    @Test("Edits typed after auto-merge fires become an edit of the published post")
    func editsAfterAutoMerge() async throws {
        let (drafts, github, _) = DraftsTests.drafts()
        let id = drafts.create(.post)
        DraftsTests.titled("Fast Merge", in: drafts, id)
        await drafts.sync(id)
        await drafts.publish(id, keepDate: false, mergeWhenGreen: true)
        let published = try #require(drafts.draft(id))
        _ = try #require(github.fireAutoMerge(101))
        let typed = published.text + "One more line.\n"
        drafts.setText(typed, for: id)

        // The sync sees the merge first, and moves the typing to an edit of the post instead of
        // committing it to the merged branch.
        await drafts.sync(id)
        let live = try #require(drafts.draft(id))
        #expect(live.isMerged)
        #expect(live.text == published.text)
        let edit = try #require(drafts.drafts.first { $0.id != id })
        #expect(edit.text == typed)
        #expect(edit.editing?.path == published.remote?.path)
    }

    @Test("Edits typed after a manual merge on GitHub with auto-merge off become an edit of the published post")
    func editsAfterManualMergeWithoutAutoMerge() async throws {
        let (drafts, github, _) = DraftsTests.drafts()
        let id = drafts.create(.post)
        DraftsTests.titled("Manual Merge", in: drafts, id)
        await drafts.sync(id)
        await drafts.publish(id, keepDate: false, mergeWhenGreen: false)
        let published = try #require(drafts.draft(id))
        let head = try #require(published.remote?.headOid)
        _ = try await github.mergePullRequest(number: 101, commitTitle: "feat: Manual Merge (#101)", sha: head)
        let typed = published.text + "Post-merge sentence.\n"
        drafts.setText(typed, for: id)

        await drafts.refresh()
        let live = try #require(drafts.draft(id))
        #expect(live.isMerged)
        #expect(live.text == published.text)
        let edit = try #require(drafts.drafts.first { $0.id != id })
        #expect(edit.text == typed)
        #expect(edit.editing?.path == published.remote?.path)
    }

    @Test("Publishing actions do not merge when pre-action sync detects a conflict")
    func mergeStopsWhenSyncFailsWithConflict() async throws {
        let (drafts, github, _) = DraftsTests.drafts()
        let id = drafts.create(.post)
        DraftsTests.titled("Conflict Merge", in: drafts, id)
        await drafts.sync(id)
        await drafts.publish(id, keepDate: false, mergeWhenGreen: false)
        let published = try #require(drafts.draft(id))
        let branch = try #require(published.remote?.branch)
        let path = try #require(published.remote?.path)
        let theirHead = github.push(to: branch, set: [path: published.text + "From iPad.\n"])
        github.setChecks(Publisher.requiredChecks.enumerated().map { Self.run($0.offset, $0.element, .success) }, on: theirHead)
        drafts.setText(published.text + "From Mac.\n", for: id)

        await drafts.merge(id)
        #expect(github.pull(101)?.state == .open)
        #expect(drafts.draft(id)?.conflict != nil)
        #expect(drafts.publishProblems[id] != nil)
    }

    @Test("A spelling failure lists the word, and Add to Dictionary commits it to the branch")
    func dictionary() async throws {
        let cspell = "{\n  \"words\": [\n    \"alpha\"\n  ]\n}\n"
        let (drafts, github, _) = DraftsTests.drafts(InMemoryGitHub(main: [CSpellDictionary.path: cspell]))
        let id = drafts.create(.post)
        DraftsTests.titled("Nittany", in: drafts, id)
        await drafts.sync(id)
        let draft = try #require(drafts.draft(id))
        github.setChecks([CheckRun(id: 5, name: "Validate Spelling", outcome: .failure, annotationCount: 1)], on: draft.remote!.headOid,
                         annotations: [5: [CheckAnnotation(path: draft.remote!.path!, line: 2, level: "warning", message: "Unknown word (Nittany)")]])
        await drafts.refreshStatus(id)
        #expect(drafts.statuses[id]?.spelling.map(\.issue.word) == ["Nittany"])

        await drafts.addToDictionary("Nittany", for: id)
        #expect(drafts.publishProblems[id] == nil)
        let branch = try #require(drafts.draft(id)?.remote?.branch)
        #expect(github.files(on: branch)[CSpellDictionary.path]?.contains("\"nittany\"") == true)
        #expect(drafts.draft(id)?.remote?.headOid == github.head(branch))
    }

    @Test("Edit opens a published post as a draft once, and reopens it after")
    func editPublished() async throws {
        let path = "_posts/2025-10-22-Chicago-Marathon-Race-Report.md"
        let text = "---\nlayout: post\ntitle: Chicago\ndate: 2025-10-22\n---\n\nText.\n"
        let (drafts, github, _) = DraftsTests.drafts(InMemoryGitHub(main: [path: text]))
        let id = drafts.edit(path: path, text: text)
        #expect(drafts.selection == id)
        #expect(drafts.edit(path: path, text: text) == id)
        #expect(drafts.drafts.count == 1)
        await drafts.sync(id)
        #expect(github.calls.isEmpty)

        drafts.setText(text.replacingOccurrences(of: "Text.", with: "Fixed text."), for: id)
        await drafts.sync(id)
        #expect(drafts.draft(id)?.remote?.branch == "edit/Chicago-Marathon-Race-Report")
        #expect(drafts.draft(id)?.remote?.pullRequest?.title == "fix: update Chicago")
    }
}

@MainActor
@Suite("Notes in the app")
struct NoteDraftsTests {
    @Test("New Note makes a micro draft that syncs once it has words")
    func newNote() async throws {
        let (drafts, github, _) = DraftsTests.drafts()
        let id = drafts.create(.micro)
        #expect(drafts.draft(id)?.layout == .micro)
        await drafts.sync(id)
        #expect(github.calls.isEmpty)
        drafts.setText(drafts.draft(id)!.text + "Out for a run before the snow.\n", for: id)
        await drafts.sync(id)
        #expect(drafts.draft(id)?.remote?.pullRequest?.title == "feat: Note – Out for a run before")
    }

    @Test("Several selected drafts open none in the editor, and a deleted one leaves the selection")
    func multipleSelection() async throws {
        let (drafts, _, _) = DraftsTests.drafts()
        let a = drafts.create(.post), b = drafts.create(.micro)
        drafts.selectedIDs = [a, b]
        #expect(drafts.selection == nil, "the editor shows the several-selected view instead")
        await drafts.delete(b)
        #expect(drafts.selectedIDs == [a])
        #expect(drafts.selection == a)
        drafts.selection = nil
        #expect(drafts.selectedIDs.isEmpty)
    }

    @Test("A conflict or failed sync counts toward the Dock badge")
    func attention() async throws {
        let (drafts, github, _) = DraftsTests.drafts()
        let id = drafts.create(.post)
        DraftsTests.titled("Race", in: drafts, id)
        #expect(drafts.attentionCount == 0)
        github.failures["createBranch"] = GitHubError.forbidden(message: "Nope")
        await drafts.sync(id)
        #expect(drafts.draft(id)?.syncError != nil)
        #expect(drafts.attentionCount == 1)
    }
}
