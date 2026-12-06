import CaptureKit
import EditorKit
import Foundation
import SiteKit
import SyncEngine

extension Drafts {
    /// Turns every pending capture from the extensions into a local draft with the capture's id.
    /// A capture is removed only once its draft and images are saved, so one that fails stays for
    /// the next try. Returns the new drafts' ids. They sync the usual way: the caller's next
    /// `refresh()` or `syncAllDirty()` makes each one's branch and draft PR.
    @discardableResult
    func importCaptures() -> [Draft.ID] {
        guard let captures else { return [] }
        var imported: [Draft.ID] = []
        var failed = 0
        for capture in captures.pending() {
            // Saved last time, but the capture outlived it (the app quit before removing it).
            if draft(capture.id) != nil {
                try? captures.remove(capture.id)
                continue
            }
            // Appended last time, but the capture outlived it the same way.
            if let target = capture.appendTo, draft(target)?.appendedCaptures.contains(capture.id) == true {
                try? captures.remove(capture.id)
                continue
            }
            do {
                if let target = capture.appendTo, let draft = draft(target), !draft.isMerged {
                    try append(capture, to: draft, from: captures)
                    imported.append(target)
                } else {
                    // "Add to draft …" whose draft is gone (deleted, published) becomes a new post.
                    var capture = capture
                    if capture.appendTo != nil { capture.kind = .post }
                    adoptImported(try saveDraft(from: capture, in: captures))
                    imported.append(capture.id)
                }
            } catch {
                failed += 1
                continue
            }
            try? captures.remove(capture.id)
        }
        captureProblem = failed == 0 ? nil
            : "Couldn't add \(failed == 1 ? "a shared item" : "\(failed) shared items") to Drafts. Masthead will try again."
        return imported
    }

    private func saveDraft(from capture: PendingCapture, in captures: CaptureStore) throws -> Draft {
        var (draft, filenames) = Draft.captured(capture)
        draft.updatedAt = now()
        do {
            for image in capture.images {
                let data = try captures.imageData(image.filename, for: capture.id)
                try store.saveImage(data, filename: filenames[image.filename]!, for: draft.id)
            }
            try store.save(draft)
        } catch {
            try? store.delete(draft.id)
            throw error
        }
        return draft
    }

    /// "Add to draft …": the capture's text and then its images go at the end of the draft's body,
    /// each image in the site's form (`![alt](…)` with an optional `_caption_` line). Images get
    /// names free in that draft. The draft is saved before this returns, then syncs as usual.
    private func append(_ capture: PendingCapture, to target: Draft, from captures: CaptureStore) throws {
        var draft = target
        var blocks: [String] = []
        let text = capture.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { blocks.append(text) }
        for image in capture.images {
            let data = try captures.imageData(image.filename, for: capture.id)
            let name = draft.newImageFilename(stem: (image.filename as NSString).deletingPathExtension)
            // Not yet in the saved draft: a failure below leaves only an unlisted file, which a
            // retry overwrites.
            try store.saveImage(data, filename: name, for: draft.id)
            draft.images.append(name)
            blocks.append(PostImage.markdown(filename: name, alt: image.alt, caption: image.caption))
        }
        for block in blocks { draft.text = MarkdownEditorProxy.appendingBlock(block, to: draft.text) }
        draft.appendedCaptures.append(capture.id)
        draft.updatedAt = now()
        // Text from outside the editor: keep what it replaces in History, as other outside edits do.
        try store.save(draft, keepingRevision: true)
        adoptAppended(draft)
    }

    /// A text-only capture made inside the app (the Mac's Services menu) becomes a draft right
    /// away and is selected; nothing goes through the App Group.
    @discardableResult
    func adoptText(_ capture: PendingCapture) throws -> Draft.ID {
        precondition(capture.images.isEmpty, "images come through CaptureStore")
        var (draft, _) = Draft.captured(capture)
        draft.updatedAt = now()
        try store.save(draft)
        adoptImported(draft)
        selection = draft.id
        return draft.id
    }

    /// Handles a `masthead://` link: opens a draft, importing captures first so a just-saved
    /// capture's id works, or starts a blank one.
    func open(_ link: MastheadLink) {
        switch link {
        case .draft(let id):
            importCaptures()
            if draft(id) != nil { selection = id }
        case .new(let kind):
            create(kind.layout)
        }
    }
}

extension PendingCapture.Kind {
    var layout: PostLayout {
        switch self {
        case .post: .post
        case .linkPost: .linkPost
        case .note: .micro
        }
    }
}

extension Draft {
    /// The draft a capture becomes, in the same house style as `Draft.new`: front matter in the
    /// order `layout`, `title`, `link_url`, `date`, `tags`, a blank line, then the body. Images the
    /// body doesn't reference are added after it. Also returns each capture image's filename in the
    /// draft, which differs only when the capture's name isn't a clean site filename.
    static func captured(_ capture: PendingCapture) -> (draft: Draft, filenames: [String: String]) {
        let layout = capture.kind.layout
        var post = Post(layout: layout)
        if layout != .micro, let title = capture.title.flatMap(Self.nonEmpty) { post.title = title }
        if layout == .linkPost, let link = capture.linkURL.flatMap(Self.nonEmpty) { post.linkURL = link }
        post.date = PostDate.today(now: capture.createdAt)
        var seen = Set<String>()
        let tags = capture.tags.map(Tags.normalize).filter { !$0.isEmpty && seen.insert($0).inserted }
        if !tags.isEmpty { post.tags = tags }

        var body = String(capture.body.drop { $0.isNewline })
        while let last = body.last, last.isWhitespace { body.removeLast() }

        var filenames: [String: String] = [:]
        var taken = Set<String>()
        for image in capture.images {
            let stem = (image.filename as NSString).deletingPathExtension
            let name = PostImage.filename(stem: stem, taken: taken)
            taken.insert(name)
            filenames[image.filename] = name
            if name != image.filename {
                body = body.replacingOccurrences(of: PostImage.repoPath(image.filename), with: PostImage.repoPath(name))
            }
        }
        post.body = body
        let referenced = Set(PostImage.referencedFilenames(in: post))
        let blocks = capture.images.compactMap { image -> String? in
            let name = filenames[image.filename]!
            return referenced.contains(name) ? nil : PostImage.markdown(filename: name, alt: image.alt, caption: image.caption)
        }
        body = ([body] + blocks).filter { !$0.isEmpty }.joined(separator: "\n\n")
        post.body = "\n" + body + (body.isEmpty ? "" : "\n")

        var draft = Draft(id: capture.id, text: post.serialized(), createdAt: capture.createdAt)
        draft.images = capture.images.map { filenames[$0.filename]! }
        return (draft, filenames)
    }

    private static func nonEmpty(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
