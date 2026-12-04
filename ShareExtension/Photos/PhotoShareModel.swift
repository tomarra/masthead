import CaptureKit
import CoreGraphics
import Foundation
import MediaKit
import Observation

/// The Photos share sheet: converts the shared photos one at a time, then saves a capture for the app.
@MainActor
@Observable
final class PhotoShareModel {
    var photos: [SharedPhoto] = []
    private(set) var thumbnails: [SharedPhoto.ID: CGImage] = [:]
    /// Photos still waiting to convert.
    private(set) var remaining = 0
    private(set) var failed = 0
    var destination: PhotoDestination = .newPost
    var title = ""
    var text = ""
    /// The app's local drafts, newest first, for "Add to draft …".
    let drafts: [DraftSummary]
    var problem: String?

    /// Ends the extension; true when a capture was saved.
    var finish: (Bool) -> Void = { _ in }

    private let store: CaptureStore?
    /// Settings › Images › Maximum size, as the app last shared it.
    let maxLongEdge: Int

    init(store: CaptureStore? = .shared(), draftList: DraftList? = .shared(),
         settings: CaptureSettings = .read(from: CaptureSettings.sharedURL())) {
        self.store = store
        drafts = draftList?.read() ?? []
        maxLongEdge = settings.imageMaxLongEdge.flatMap { $0 > 0 ? $0 : nil } ?? ImagePipeline.defaultMaxLongEdge
    }

    var isConverting: Bool { remaining > 0 }
    var canSave: Bool { !isConverting && !photos.isEmpty && store != nil }

    func targetTitle(_ draft: DraftSummary) -> String {
        if let title = draft.title, !title.isEmpty { return title }
        return draft.kind == .note ? "Untitled note" : "Untitled draft"
    }

    /// Converts each shared item in turn. Only one photo is ever being decoded, and only its WebP
    /// and a small thumbnail are kept.
    func load(_ providers: [NSItemProvider]) async {
        if store == nil {
            problem = "Open Masthead once, then share again."
        }
        remaining = providers.count
        for provider in providers {
            do {
                let processed = try await SharedPhotos.load(provider, maxLongEdge: maxLongEdge)
                let filename = SharedPhotos.filename(suggested: provider.suggestedName, taken: Set(photos.map(\.filename)))
                let photo = SharedPhoto(filename: filename, processed: processed)
                thumbnails[photo.id] = SharedPhotos.thumbnail(of: photo.webP)
                photos.append(photo)
            } catch {
                failed += 1
            }
            remaining -= 1
        }
        if photos.isEmpty, problem == nil {
            problem = "Masthead couldn't read \(failed == 1 ? "this image" : "these images")."
        }
    }

    func save() {
        guard let store, canSave else { return }
        let (capture, images) = SharedPhotos.capture(for: destination, title: title, text: text, photos: photos)
        do {
            try store.save(capture, images: images)
            finish(true)
        } catch {
            problem = "Couldn't save for Masthead: \(error.localizedDescription)"
        }
    }

    func cancel() {
        finish(false)
    }
}
