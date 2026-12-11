import Foundation
import GitHubKit
import MediaKit
import CaptureKit
import Observation
import SiteKit
import SyncEngine
#if os(iOS)
import UIKit
#endif

/// The drafts on this device and their sync with GitHub.
///
/// Every edit is saved locally right away (after a short debounce). A sync, which commits to the
/// draft's branch, runs after a minute without typing, when the editor closes, when the app goes to
/// the background, or on ⌘S.
@MainActor
@Observable
final class Drafts {
    private(set) var drafts: [Draft] {
        didSet { scheduleDraftListWrite() }
    }
    /// The drafts selected in the list: several on the Mac, for batch sync and delete.
    var selectedIDs: Set<Draft.ID> = []
    /// The one draft open in the editor, or nil when none or several are selected.
    var selection: Draft.ID? {
        get { selectedIDs.count == 1 ? selectedIDs.first : nil }
        set { selectedIDs = newValue.map { [$0] } ?? [] }
    }
    private(set) var syncing: Set<Draft.ID> = []
    private(set) var isRefreshing = false
    /// A refresh that failed, for the list's banner.
    private(set) var problem: String?
    /// Why a delete failed, for an alert.
    var deleteProblem: String?
    private(set) var saveProblems: [Draft.ID: String] = [:]
    let unreadableFiles: [String]
    /// The last checks, merge and deploy state read for each draft with a PR.
    private(set) var statuses: [Draft.ID: PublishStatus] = [:]
    /// Why the last status read or publishing action failed, for the Publish screen.
    private(set) var publishProblems: [Draft.ID: String] = [:]
    private(set) var publishing: Set<Draft.ID> = []
    /// Sees every status read, for the "Checks passed" and "Live on tomarra.com" notifications.
    var onStatus: ((Draft, PublishStatus) -> Void)?
    /// Shared items that couldn't become drafts yet, for the list's banner.
    var captureProblem: String?

    /// False in demo mode: drafts stay on the device.
    var canSync: Bool { syncer != nil }

    let store: DraftStore
    /// Where the extensions leave captures (see CaptureImport.swift). Nil: nothing to import.
    let captures: CaptureStore?
    /// Where the extensions read the drafts, for "Add to draft …". Nil: not shared.
    let draftList: DraftList?
    /// What `draftList` last got, so unchanged lists aren't rewritten.
    private var listedDrafts: [DraftSummary]?
    private var draftListTask: Task<Void, Never>?
    private let syncer: DraftSyncer?
    private let publisher: Publisher?
    private let idleDelay: Duration
    private let saveDelay: Duration
    let now: @Sendable () -> Date
    private var idleTasks: [Draft.ID: Task<Void, Never>] = [:]
    private var unsaved: Set<Draft.ID> = []
    private var saveTask: Task<Void, Never>?
    /// Edits that arrived while that draft was syncing, so it syncs again when done.
    private var resyncWanted: Set<Draft.ID> = []
    /// The sync running for each draft, so a publishing step or a delete can wait for it.
    private var syncTasks: [Draft.ID: Task<Void, Never>] = [:]

    init(
        store: DraftStore = .standard(),
        remote: (any DraftRemote)?,
        captures: CaptureStore? = nil,
        draftList: DraftList? = nil,
        idleDelay: Duration = .seconds(60),
        saveDelay: Duration = .milliseconds(500),
        live: (any LiveCheck)? = URLSessionLiveCheck(),
        build: (any SiteBuildSource)? = URLSessionSiteBuild(),
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.store = store
        self.captures = captures
        self.draftList = draftList
        syncer = remote.map { DraftSyncer(remote: $0, images: store, now: now) }
        publisher = remote.map { Publisher(remote: $0, images: store, live: live, build: build, now: now) }
        self.idleDelay = idleDelay
        self.saveDelay = saveDelay
        self.now = now
        let report = store.loadReport()
        drafts = report.drafts
        unreadableFiles = report.unreadableFiles
        writeDraftList()
    }

    func draft(_ id: Draft.ID) -> Draft? {
        drafts.first { $0.id == id }
    }

    var selectedDraft: Draft? { selection.flatMap(draft) }

    /// Drafts that need a look: failing checks, a conflict with another device, or a failed sync.
    /// The Mac shows it on the Dock icon.
    var attentionCount: Int {
        drafts.filter { draft in
            draft.conflict != nil || draft.syncError != nil
                || (!draft.isMerged && statuses[draft.id].map { !$0.failingChecks.isEmpty || $0.stage == .deployFailed } == true)
        }.count
    }

    // MARK: Editing

    @discardableResult
    func create(_ layout: PostLayout) -> Draft.ID {
        let draft = Draft.new(layout: layout, now: now())
        drafts.insert(draft, at: 0)
        persist(draft)
        selection = draft.id
        return draft.id
    }

    func setText(_ text: String, for id: Draft.ID) {
        edit(id) { $0.text = text }
    }

    /// A link post's title from its page's metadata, when it has none yet. Waits for the link to stop
    /// changing (it's typed a character at a time); typing a title meanwhile wins.
    func suggestTitle(for url: URL, in id: Draft.ID) {
        guard let draft = draft(id), draft.layout == .linkPost, (draft.title ?? "").isEmpty else { return }
        titleTasks[id]?.cancel()
        titleTasks[id] = Task {
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled, self.draft(id)?.post?.linkURL == url.absoluteString else { return }
            guard let title = await LinkTitle.fetch(url), !Task.isCancelled, let current = self.draft(id),
                  (current.title ?? "").isEmpty, var post = current.post else { return }
            post.title = title
            setText(post.serialized(), for: id)
        }
    }
    private var titleTasks: [Draft.ID: Task<Void, Never>] = [:]

    /// A slug typed by hand; empty goes back to following the title.
    func setSlug(_ slug: String, for id: Draft.ID) {
        edit(id) { $0.customSlug = slug.isEmpty ? nil : slug }
    }

    // MARK: Images

    /// Converts a picked image to a site-ready WebP (downscaled, metadata stripped) off the main
    /// thread, saves it with the draft, and returns its filename for the markdown. It isn't committed
    /// until the text references it.
    func addImage(_ data: Data, suggestedName: String?, to id: Draft.ID) async throws -> String {
        guard let draft = draft(id) else { throw CocoaError(.fileNoSuchFile) }
        let maxLongEdge = Preferences.imageMaxLongEdge
        let processed = try await Task.detached(priority: .userInitiated) {
            try ImagePipeline.process(data, maxLongEdge: maxLongEdge)
        }.value
        let stem = suggestedName.flatMap { $0.isEmpty ? nil : $0 } ?? (draft.slug.isEmpty ? "image" : draft.slug)
        // Read the draft again: another image may have been added while this one encoded.
        let filename = (self.draft(id) ?? draft).newImageFilename(stem: stem)
        try store.saveImage(processed.webPData, filename: filename, for: id)
        edit(id) { $0.images.append(filename) }
        return filename
    }

    /// The site-style name stem for a new image in this draft, from its year, slug and the alt text.
    func suggestedImageStem(for id: Draft.ID, alt: String) -> String {
        guard let draft = draft(id) else { return "image" }
        return PostImage.suggestedStem(year: draft.date.year, slug: draft.slug, alt: alt)
    }

    /// Gives an image that isn't in the text or on GitHub yet (one whose details sheet is open) a new
    /// name from `stem`, kept free of the draft's other images. Returns the name it has now.
    func renameImage(_ filename: String, toStem stem: String, in id: Draft.ID) throws -> String {
        guard let draft = draft(id), draft.images.contains(filename), !draft.syncedImages.contains(filename),
              !draft.referencedImages.contains(filename) else { return filename }
        var others = draft
        others.images.removeAll { $0 == filename }
        let newName = others.newImageFilename(stem: stem)
        guard newName != filename else { return filename }
        try store.renameImage(filename, to: newName, for: id)
        edit(id) { draft in
            if let index = draft.images.firstIndex(of: filename) { draft.images[index] = newName }
        }
        return newName
    }

    /// Forgets an image that was added but never used, such as when its details sheet is cancelled.
    func discardImage(_ filename: String, from id: Draft.ID) {
        guard let draft = draft(id), !draft.syncedImages.contains(filename),
              draft.post != nil, !draft.referencedImages.contains(filename) else { return }
        edit(id) { $0.images.removeAll { $0 == filename } }
    }

    /// The draft's images on disk, keyed by filename, for the preview.
    func imageFiles(for id: Draft.ID) -> [String: URL] {
        guard let draft = draft(id) else { return [:] }
        var files: [String: URL] = [:]
        for name in draft.images {
            files[name] = store.imageFileURL(name, for: id)
        }
        return files
    }

    private func edit(_ id: Draft.ID, _ change: (inout Draft) -> Void) {
        guard let index = drafts.firstIndex(where: { $0.id == id }) else { return }
        var draft = drafts[index]
        change(&draft)
        guard draft != drafts[index] else { return }
        draft.updatedAt = now()
        drafts[index] = draft
        scheduleSave(id)
        scheduleIdleSync(id)
    }

    /// `keepingRevision`: the text came from outside the editor, so keep what it replaces in history.
    private func replace(_ draft: Draft, keepingRevision: Bool = false) {
        guard let index = drafts.firstIndex(where: { $0.id == draft.id }) else { return }
        drafts[index] = draft
        persist(draft, keepingRevision: keepingRevision)
    }

    // MARK: Saving

    private func scheduleSave(_ id: Draft.ID) {
        unsaved.insert(id)
        guard saveTask == nil else { return }
        saveTask = Task { [weak self, saveDelay] in
            try? await Task.sleep(for: saveDelay)
            self?.saveTask = nil
            self?.flushSaves()
        }
    }

    /// Writes any pending edits to disk now.
    @discardableResult
    private func persist(_ draft: Draft, keepingRevision: Bool = false) -> Bool {
        do {
            try store.save(draft, keepingRevision: keepingRevision)
            unsaved.remove(draft.id)
            saveProblems[draft.id] = nil
            return true
        } catch {
            unsaved.insert(draft.id)
            saveProblems[draft.id] = error.localizedDescription
            return false
        }
    }

    func flushSaves() {
        for id in Array(unsaved) {
            if let draft = draft(id) { persist(draft) }
        }
        writeDraftList()
    }

    func recoverCopy(_ revision: Draft) throws {
        var copy = Draft.new(layout: revision.layout, now: now())
        copy.text = revision.text
        for name in revision.images {
            if let file = store.imageFileURL(name, for: revision.id) {
                try store.saveImage(Data(contentsOf: file), filename: name, for: copy.id)
                copy.images.append(name)
            }
        }
        try store.save(copy)
        drafts.insert(copy, at: 0)
        selection = copy.id
    }

    func restoreText(_ text: String, for id: Draft.ID) {
        setText(text, for: id)
        if let draft = draft(id) { persist(draft, keepingRevision: true) }
        flushSaves()
    }

    // MARK: Sharing the list with the extensions

    private func scheduleDraftListWrite() {
        guard draftList != nil, draftListTask == nil else { return }
        draftListTask = Task { [weak self, saveDelay] in
            try? await Task.sleep(for: saveDelay)
            self?.draftListTask = nil
            self?.writeDraftList()
        }
    }

    /// Writes the drafts the extensions can add to (all but published ones), newest first.
    func writeDraftList() {
        guard let draftList else { return }
        let summaries = drafts.filter { !$0.isMerged }
            .sorted { $0.updatedAt > $1.updatedAt }
            .map { DraftSummary(id: $0.id, title: $0.displayTitle, kind: $0.layout.captureKind, updatedAt: $0.updatedAt) }
        guard summaries != listedDrafts else { return }
        do {
            try draftList.write(summaries)
            listedDrafts = summaries
        } catch {
            // The next change tries again.
        }
    }

    // MARK: Syncing

    private func scheduleIdleSync(_ id: Draft.ID) {
        guard canSync else { return }
        idleTasks[id]?.cancel()
        idleTasks[id] = Task { [weak self, idleDelay] in
            try? await Task.sleep(for: idleDelay)
            guard !Task.isCancelled else { return }
            await self?.sync(id)
        }
    }

    /// Commits the draft if it has anything new, and makes sure its draft PR exists.
    func sync(_ id: Draft.ID) async {
        guard canSync, let snapshot = draft(id), !snapshot.isMerged else { return }
        idleTasks[id]?.cancel()
        idleTasks[id] = nil
        // A publishing step syncs the draft itself: two syncs at once would both commit on the same head.
        guard syncTasks[id] == nil, !publishing.contains(id) else {
            resyncWanted.insert(id)
            return
        }
        await runSync(id)
        if resyncWanted.remove(id) != nil, draft(id)?.isDirty == true {
            await sync(id)
        }
    }

    /// One sync of the draft as it is now, recorded in `syncTasks` while it runs.
    private func runSync(_ id: Draft.ID) async {
        guard let syncer, var snapshot = draft(id), !snapshot.isMerged else { return }
        idleTasks[id]?.cancel()
        idleTasks[id] = nil
        // A PR published from here may have merged since the last status read (auto-merge, or on
        // the web): committing now would land on a merged branch and never reach the site.
        if snapshot.publishing != nil {
            await refreshStatus(id)
            guard let current = draft(id), !current.isMerged else { return }
            snapshot = current
        }
        guard persist(snapshot) else { return }
        let task = Task { [weak self] in
            let result = await syncer.sync(snapshot)
            guard let self else { return }
            if let current = draft(id) {
                // Keep whatever was typed while the sync ran.
                replace(current.merging(syncResult: result))
            } else if result.remote != nil, snapshot.remote == nil {
                // Deleted while its first sync made the branch and PR: close them too.
                try? await syncer.discard(result)
            }
        }
        syncTasks[id] = task
        syncing.insert(id)
        await task.value
        syncTasks[id] = nil
        syncing.remove(id)
    }

    /// Syncs every draft with unsynced edits, such as when the app goes to the background.
    func syncAllDirty() async {
        flushSaves()
        guard canSync else { return }
        #if os(iOS)
        // Ask for time to finish the commits after the app leaves the screen.
        // iOS ends the app if its time runs out with the task still open, so end it then too. The
        // commits already started finish or fail on their own; the rest sync on the next launch.
        let task = BackgroundTask()
        task.id = UIApplication.shared.beginBackgroundTask(withName: "Sync drafts") { task.end() }
        defer { task.end() }
        #endif
        for draft in drafts where needsSync(draft) {
            await sync(draft.id)
        }
    }

    /// Edits not yet committed to GitHub, such as when the Mac app quits.
    var hasUnsyncedEdits: Bool {
        canSync && drafts.contains { needsSync($0) && $0.isDirty }
    }

    private func needsSync(_ draft: Draft) -> Bool {
        !draft.isMerged && draft.conflict == nil && draft.syncBlocker == nil
            && (draft.isDirty || draft.remote?.pullRequest == nil || draft.syncError != nil)
    }

    /// Picks up drafts started, changed, merged or closed elsewhere, then syncs local edits.
    func refresh() async {
        guard let syncer, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        flushSaves()
        let before = drafts
        do {
            let result = try await syncer.reconcile(before)
            // Only drafts nothing touched while the refresh ran: typing, a sync landing or an image
            // added would otherwise be rolled back to the snapshot. The next refresh tries them again.
            func untouched(_ id: Draft.ID) -> Draft? {
                guard let current = draft(id), current == before.first(where: { $0.id == id }) else { return nil }
                return current
            }
            var mergedHere: [Draft.ID] = []
            for (id, removal) in result.removed {
                guard let current = untouched(id) else { continue }
                // A post published from here stays until its deploy is seen and it's dismissed.
                if removal == .merged, current.publishing != nil {
                    if !current.isMerged { mergedHere.append(id) }
                    continue
                }
                remove(id)
            }
            for updated in result.updated {
                guard let current = untouched(updated.id) else { continue }
                replace(updated, keepingRevision: updated.text != current.text)
            }
            for adopted in result.adopted where !drafts.contains(where: { $0.remote?.branch == adopted.remote?.branch }) {
                drafts.append(adopted)
                persist(adopted)
            }
            drafts.sort { $0.updatedAt > $1.updatedAt }
            // The rest came in; say which PRs couldn't be read, and try them again next refresh.
            problem = result.failures.isEmpty ? nil
                : "Couldn't read \(result.failures.count == 1 ? "a draft PR" : "\(result.failures.count) draft PRs") from GitHub: "
                    + result.failures.joined(separator: "; ")
            // Note any merges that happened elsewhere after Publish, splitting post-merge edits out
            // before syncAllDirty() could commit to their merged branches.
            for id in mergedHere { await refreshStatus(id) }
        } catch {
            problem = Session.describe(error)
            return
        }
        await syncAllDirty()
    }

    // MARK: Conflicts

    func keepMine(_ id: Draft.ID) async {
        guard let draft = draft(id) else { return }
        guard persist(draft) else { return }
        replace(DraftSyncer.keepMine(draft))
        await sync(id)
    }

    func useTheirs(_ id: Draft.ID) {
        guard let draft = draft(id) else { return }
        guard persist(draft) else { return }
        replace(DraftSyncer.useTheirs(draft, now: now()), keepingRevision: true)
    }

    /// Adds a draft made elsewhere (an imported capture) at the top of the list. It's already saved.
    func adoptImported(_ draft: Draft) {
        guard self.draft(draft.id) == nil else { return }
        drafts.insert(draft, at: 0)
    }

    /// Takes a draft a capture was appended to ("Add to draft …"). It's already saved; it syncs
    /// after the usual idle delay, or with the caller's next `syncAllDirty()`.
    func adoptAppended(_ draft: Draft) {
        guard let index = drafts.firstIndex(where: { $0.id == draft.id }) else { return }
        drafts[index] = draft
        unsaved.remove(draft.id)
        saveProblems[draft.id] = nil
        scheduleIdleSync(draft.id)
    }

    // MARK: Editing published posts

    /// Starts (or reopens) a draft that edits a published post, and selects it.
    @discardableResult
    func edit(path: String, text: String) -> Draft.ID {
        if let existing = drafts.first(where: { $0.editing?.path == path && !$0.isMerged }) {
            selection = existing.id
            return existing.id
        }
        let draft = Draft.editing(path: path, text: text, now: now())
        drafts.insert(draft, at: 0)
        persist(draft)
        selection = draft.id
        return draft.id
    }

    // MARK: Publishing

    /// Reads checks, merge and deploy state. A merge seen here (auto-merge, the web) is recorded.
    func refreshStatus(_ id: Draft.ID) async {
        guard let publisher, let draft = draft(id), draft.remote?.pullRequest != nil else { return }
        statusReadAt[id] = now()
        do {
            guard let status = try await publisher.status(of: draft) else { return }
            statuses[id] = status
            publishProblems[id] = nil
            if let current = self.draft(id) {
                var noted = Publisher.noteMerge(status, on: current)
                if noted.isMerged, !current.isMerged, let edit = current.editAfterMerge(now: now()) {
                    // Typed after the last sync, which the merge didn't take: keep it as an edit of
                    // the published post, and leave this draft as what went live.
                    moveToNewDraft(edit)
                    noted.text = noted.syncedText ?? noted.text
                    noted.images.removeAll { !noted.syncedImages.contains($0) }
                    replace(noted, keepingRevision: true)
                } else if noted != current {
                    replace(noted)
                }
                onStatus?(noted, status)
            }
        } catch {
            publishProblems[id] = Session.describe(error)
        }
    }

    /// Saves `edit` (a draft's edits after its merge) as a new draft with its own images.
    private func moveToNewDraft(_ edit: Draft) {
        guard let origin = edit.editing else { return }
        var copy = Draft.editing(path: origin.path, text: origin.text, now: now())
        copy.text = edit.text
        for name in edit.images {
            guard let file = store.imageFileURL(name, for: edit.id), let data = try? Data(contentsOf: file),
                  (try? store.saveImage(data, filename: name, for: copy.id)) != nil else { continue }
            copy.images.append(name)
        }
        drafts.insert(copy, at: 0)
        persist(copy)
        scheduleIdleSync(copy.id)
    }

    /// When each draft's status was last read, so two screens polling the same draft (the editor and
    /// the Mac's Publish window) don't both hit GitHub.
    private var statusReadAt: [Draft.ID: Date] = [:]

    /// `refreshStatus`, unless another screen read it within `interval`.
    func refreshStatusIfStale(_ id: Draft.ID, interval: TimeInterval = 10) async {
        if let last = statusReadAt[id], now().timeIntervalSince(last) < interval { return }
        await refreshStatus(id)
    }

    /// Drafts published from here that haven't gone live (or been closed) yet.
    var inFlight: [Draft] {
        drafts.filter { $0.publishing != nil && $0.remote?.pullRequest != nil && PublishNotice.isInFlight(statuses[$0.id], now: now()) }
    }

    /// Rereads every in-flight draft's checks, merge and deploy: the app's own polling, and iOS's
    /// background refresh.
    func refreshPublishing() async {
        for draft in inFlight { await refreshStatus(draft.id) }
    }

    /// Publish: today's date unless kept, ready for review, and auto-merge when asked.
    func publish(_ id: Draft.ID, keepDate: Bool, mergeWhenGreen: Bool) async {
        await act(id) { publisher, draft in
            await publisher.publish(draft, keepDate: keepDate, mergeWhenGreen: mergeWhenGreen)
        }
    }

    func setMergeWhenGreen(_ on: Bool, for id: Draft.ID) async {
        await act(id) { publisher, draft in await publisher.setMergeWhenGreen(on, for: draft) }
    }

    /// Squash-merges now, for when merge when green is off.
    func merge(_ id: Draft.ID) async {
        await act(id) { publisher, draft in
            do {
                return try await publisher.merge(draft)
            } catch {
                var failed = draft
                failed.syncError = Session.describe(error)
                return failed
            }
        }
    }

    /// Adds a word cspell flagged to the dictionary, on the draft's branch.
    func addToDictionary(_ word: String, for id: Draft.ID) async {
        await act(id) { publisher, draft in
            do {
                return try await publisher.addToDictionary(word, draft: draft)
            } catch {
                var failed = draft
                failed.syncError = Session.describe(error)
                return failed
            }
        }
    }

    /// Runs one publishing step on the latest copy of the draft, keeping text typed meanwhile, then rereads the status.
    private func act(_ id: Draft.ID, _ step: (Publisher, Draft) async -> Draft) async {
        // Claimed before the first await, so a second tap (or another step) can't start alongside.
        guard let publisher, !publishing.contains(id) else { return }
        publishing.insert(id)
        flushSaves()
        // Commit pending typing first so the step works on what's on screen: wait for a sync already
        // running, then sync what's left.
        await syncTasks[id]?.value
        await runSync(id)
        guard let snapshot = draft(id), !snapshot.isMerged, snapshot.syncError == nil, snapshot.conflict == nil else {
            if let snapshot = draft(id), !snapshot.isMerged {
                publishProblems[id] = snapshot.syncError ?? (snapshot.conflict != nil ? "Resolve the conflict before continuing." : nil)
            }
            publishing.remove(id)
            return
        }
        let result = await step(publisher, snapshot)
        publishing.remove(id)
        if let current = draft(id) {
            var merged = current.merging(syncResult: result)
            if current.text == snapshot.text {
                // Publish may stamp the date: take its text when nothing was typed meanwhile.
                merged.text = result.text
            } else if let stamped = result.post, stamped.date != snapshot.post?.date || stamped.time != snapshot.post?.time,
                      var post = current.post {
                // Typed meanwhile: keep that, with the date Publish stamped, or the next sync would undo it.
                post.date = stamped.date
                post.time = stamped.time
                merged.text = post.serialized()
            }
            replace(merged, keepingRevision: merged.text != current.text)
        }
        publishProblems[id] = result.syncError
        if resyncWanted.remove(id) != nil, draft(id)?.isDirty == true {
            await sync(id)
        }
        await refreshStatus(id)
    }

    /// Removes a published draft once you're done with it.
    func dismissPublished(_ id: Draft.ID) {
        guard draft(id)?.isMerged == true else { return }
        remove(id)
    }

    // MARK: Deleting

    /// Deletes the draft, closing its PR and deleting its branch first so it doesn't come back.
    func delete(_ id: Draft.ID) async {
        idleTasks[id]?.cancel()
        // A first sync still running would make the branch and PR after the delete: wait for it, so
        // they're closed with the rest.
        await syncTasks[id]?.value
        guard let draft = draft(id) else { return }
        if draft.remote != nil, !draft.isMerged {
            guard let syncer else {
                deleteProblem = "Sign in to GitHub to close this draft's pull request, then delete it again."
                return
            }
            do {
                try await syncer.discard(draft)
            } catch {
                deleteProblem = Session.describe(error)
                return
            }
        }
        remove(id)
    }

    private func remove(_ id: Draft.ID) {
        statuses[id] = nil
        publishProblems[id] = nil
        idleTasks[id]?.cancel()
        idleTasks[id] = nil
        titleTasks[id]?.cancel()
        titleTasks[id] = nil
        resyncWanted.remove(id)
        unsaved.remove(id)
        drafts.removeAll { $0.id == id }
        try? store.delete(id)
        selectedIDs.remove(id)
    }
}

extension PostLayout {
    /// How the extensions name it.
    var captureKind: PendingCapture.Kind {
        switch self {
        case .linkPost: .linkPost
        case .micro: .note
        case .post, .other: .post
        }
    }
}

extension Draft {
    /// Its PR merged: nothing more to sync.
    var isMerged: Bool { publishing?.mergeCommitSHA != nil }
}

#if os(iOS)
/// A background task's id, ended once: by its expiration handler or when the work is done.
@MainActor
private final class BackgroundTask {
    var id = UIBackgroundTaskIdentifier.invalid

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
#endif

/// The live site's `build.json`, fetched past the Pages CDN's cache with a throwaway query string.
struct URLSessionSiteBuild: SiteBuildSource {
    func currentBuild() async -> SiteBuild? {
        var components = URLComponents(url: Site.url.appending(path: SiteBuild.path), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "t", value: String(Int(Date.now.timeIntervalSince1970)))]
        let request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return SiteBuild.parse(data)
    }
}

/// The post-deploy check: the permalink answers 200. GitHub Pages can lag the deploy by a few seconds.
struct URLSessionLiveCheck: LiveCheck {
    func isLive(_ url: URL) async -> Bool {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }
}
