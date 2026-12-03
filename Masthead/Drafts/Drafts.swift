import Foundation
import GitHubKit
import MediaKit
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
    private(set) var drafts: [Draft]
    var selection: Draft.ID?
    private(set) var syncing: Set<Draft.ID> = []
    private(set) var isRefreshing = false
    /// A refresh that failed, for the list's banner.
    private(set) var problem: String?
    /// Why a delete failed, for an alert.
    var deleteProblem: String?

    /// False in demo mode: drafts stay on the device.
    var canSync: Bool { syncer != nil }

    private let store: DraftStore
    private let syncer: DraftSyncer?
    private let idleDelay: Duration
    private let saveDelay: Duration
    private let now: @Sendable () -> Date
    private var idleTasks: [Draft.ID: Task<Void, Never>] = [:]
    private var unsaved: Set<Draft.ID> = []
    private var saveTask: Task<Void, Never>?
    /// Edits that arrived while that draft was syncing, so it syncs again when done.
    private var resyncWanted: Set<Draft.ID> = []

    init(
        store: DraftStore = .standard(),
        remote: (any DraftRemote)?,
        idleDelay: Duration = .seconds(60),
        saveDelay: Duration = .milliseconds(500),
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.store = store
        syncer = remote.map { DraftSyncer(remote: $0, images: store, now: now) }
        self.idleDelay = idleDelay
        self.saveDelay = saveDelay
        self.now = now
        drafts = store.loadAll()
    }

    func draft(_ id: Draft.ID) -> Draft? {
        drafts.first { $0.id == id }
    }

    var selectedDraft: Draft? { selection.flatMap(draft) }

    // MARK: Editing

    @discardableResult
    func create(_ layout: PostLayout) -> Draft.ID {
        let draft = Draft.new(layout: layout, now: now())
        drafts.insert(draft, at: 0)
        try? store.save(draft)
        selection = draft.id
        return draft.id
    }

    func setText(_ text: String, for id: Draft.ID) {
        edit(id) { $0.text = text }
    }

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
        let processed = try await Task.detached(priority: .userInitiated) { try ImagePipeline.process(data) }.value
        let stem = suggestedName.flatMap { $0.isEmpty ? nil : $0 } ?? (draft.slug.isEmpty ? "image" : draft.slug)
        // Read the draft again: another image may have been added while this one encoded.
        let filename = (self.draft(id) ?? draft).newImageFilename(stem: stem)
        try store.saveImage(processed.webPData, filename: filename, for: id)
        edit(id) { $0.images.append(filename) }
        return filename
    }

    /// Forgets an image that was added but never used, such as when its details sheet is cancelled.
    func discardImage(_ filename: String, from id: Draft.ID) {
        guard let draft = draft(id), !draft.syncedImages.contains(filename),
              let post = draft.post, !PostImage.referencedFilenames(in: post).contains(filename) else { return }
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

    private func replace(_ draft: Draft) {
        guard let index = drafts.firstIndex(where: { $0.id == draft.id }) else { return }
        drafts[index] = draft
        try? store.save(draft)
        unsaved.remove(draft.id)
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
    func flushSaves() {
        for id in unsaved {
            if let draft = draft(id) { try? store.save(draft) }
        }
        unsaved.removeAll()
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
        guard let syncer, let snapshot = draft(id) else { return }
        idleTasks[id]?.cancel()
        idleTasks[id] = nil
        guard !syncing.contains(id) else {
            resyncWanted.insert(id)
            return
        }
        syncing.insert(id)
        let result = await syncer.sync(snapshot)
        syncing.remove(id)
        // Keep whatever was typed while the sync ran.
        if let current = draft(id) { replace(current.merging(syncResult: result)) }
        if resyncWanted.remove(id) != nil, draft(id)?.isDirty == true {
            await sync(id)
        }
    }

    /// Syncs every draft with unsynced edits, such as when the app goes to the background.
    func syncAllDirty() async {
        flushSaves()
        guard canSync else { return }
        #if os(iOS)
        // Ask for time to finish the commits after the app leaves the screen.
        let task = UIApplication.shared.beginBackgroundTask(withName: "Sync drafts")
        defer { if task != .invalid { UIApplication.shared.endBackgroundTask(task) } }
        #endif
        for draft in drafts where needsSync(draft) {
            await sync(draft.id)
        }
    }

    private func needsSync(_ draft: Draft) -> Bool {
        draft.conflict == nil && draft.syncBlocker == nil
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
            for (id, _) in result.removed {
                // Only if nothing was typed since the refresh started.
                guard let current = draft(id), current.text == before.first(where: { $0.id == id })?.text else { continue }
                remove(id)
            }
            for updated in result.updated {
                guard let current = draft(updated.id), current.text == before.first(where: { $0.id == updated.id })?.text else { continue }
                replace(updated)
            }
            for adopted in result.adopted where !drafts.contains(where: { $0.remote?.branch == adopted.remote?.branch }) {
                drafts.append(adopted)
                try? store.save(adopted)
            }
            drafts.sort { $0.updatedAt > $1.updatedAt }
            problem = nil
        } catch {
            problem = Session.describe(error)
            return
        }
        await syncAllDirty()
    }

    // MARK: Conflicts

    func keepMine(_ id: Draft.ID) async {
        guard let draft = draft(id) else { return }
        replace(DraftSyncer.keepMine(draft))
        await sync(id)
    }

    func useTheirs(_ id: Draft.ID) {
        guard let draft = draft(id) else { return }
        replace(DraftSyncer.useTheirs(draft, now: now()))
    }

    // MARK: Deleting

    /// Deletes the draft, closing its PR and deleting its branch first so it doesn't come back.
    func delete(_ id: Draft.ID) async {
        guard let draft = draft(id) else { return }
        idleTasks[id]?.cancel()
        if draft.remote != nil {
            guard let syncer else { return }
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
        idleTasks[id]?.cancel()
        idleTasks[id] = nil
        unsaved.remove(id)
        drafts.removeAll { $0.id == id }
        try? store.delete(id)
        if selection == id { selection = nil }
    }
}
