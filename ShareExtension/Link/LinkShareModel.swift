import CaptureKit
import Foundation
import Observation

/// The composer's state and its two actions. Saving goes only to the App Group container
/// (`CaptureStore`); the app makes the draft, branch and PR.
@MainActor
@Observable
final class LinkShareModel {
    var composer = LinkComposer()
    var isLoading = true
    var isSaving = false
    var problem: String?

    @ObservationIgnored private let store: CaptureStore?
    /// Closes the extension. `cancelled` is true for Cancel.
    @ObservationIgnored private let close: @MainActor (_ cancelled: Bool) -> Void
    /// Opens a `masthead://` URL in the app.
    @ObservationIgnored private let open: @MainActor (URL) async -> Void

    init(store: CaptureStore?, close: @escaping @MainActor (Bool) -> Void, open: @escaping @MainActor (URL) async -> Void) {
        self.store = store
        self.close = close
        self.open = open
    }

    func load(_ items: [NSExtensionItem]) async {
        composer = LinkComposer(await ShareInput.read(items))
        isLoading = false
    }

    var canSave: Bool { !isLoading && !isSaving && composer.canSave }

    /// Saves the capture and closes; with `openApp`, opens its draft in Masthead first.
    func save(openApp: Bool) async {
        guard canSave else { return }
        guard let store else {
            problem = "Masthead's shared folder isn't available. Open Masthead once, then share again."
            return
        }
        isSaving = true
        defer { isSaving = false }
        let capture = composer.capture()
        do {
            try store.save(capture, images: [:])
        } catch {
            problem = "Couldn't save the draft. \(error.localizedDescription)"
            return
        }
        if openApp { await open(MastheadLink.draft(capture.id).url) }
        close(false)
    }

    func cancel() { close(true) }
}
