import Foundation
import GitHubKit
import SiteKit

/// A post being written: the whole file's text, plus where it lives on GitHub once it has synced.
///
/// The branch and its draft PR are the source of truth; a `Draft` is the device's copy of them,
/// with whatever was typed since the last sync.
public struct Draft: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    /// The complete file, front matter included, exactly as it will be committed.
    public var text: String {
        didSet { parsed = Parsed(text) }
    }
    /// `text` parsed once per change, since views read `post`, `layout`, `path` and the rest many times a keystroke.
    private var parsed: Parsed
    /// A slug typed by hand. Nil means "follow the title".
    public var customSlug: String?
    public var createdAt: Date
    public var updatedAt: Date

    /// Nil until the first sync creates the branch.
    public var remote: Remote?
    /// The text at `remote.headOid`, to tell whether there's anything new to commit.
    public var syncedText: String?
    public var syncedAt: Date?
    /// Set when GitHub has a newer version than the one this device last saw and there are local edits too.
    public var conflict: Conflict?
    /// Why the last sync failed, for the editor's status line. Cleared by the next good sync.
    public var syncError: String?
    /// Filenames of images added on this device, already WebP; `DraftStore` keeps their bytes.
    /// Only the ones the text references are committed.
    public var images: [String]
    /// The `images/posts/` filenames on the branch at `remote.headOid`.
    public var syncedImages: [String]
    /// Set for an edit to a published post: its file and text on `main` when editing began.
    public var editing: Origin?
    /// Set once Publish was tapped.
    public var publishing: Publishing?
    /// Ids of "Add to draft …" captures already appended, so one the app quit before removing
    /// isn't appended a second time.
    public var appendedCaptures: [UUID] = []

    /// A published post being edited. Its path, and so its permalink, never changes.
    public struct Origin: Codable, Hashable, Sendable {
        public var path: String
        public var text: String

        public init(path: String, text: String) {
            self.path = path
            self.text = text
        }
    }

    public struct Publishing: Codable, Hashable, Sendable {
        public var requestedAt: Date
        /// GitHub auto-merge squash-merges once the required checks pass.
        public var mergeWhenGreen: Bool
        /// Set once the PR merged.
        public var mergeCommitSHA: String?

        public init(requestedAt: Date, mergeWhenGreen: Bool, mergeCommitSHA: String? = nil) {
            self.requestedAt = requestedAt
            self.mergeWhenGreen = mergeWhenGreen
            self.mergeCommitSHA = mergeCommitSHA
        }
    }

    public struct Remote: Codable, Hashable, Sendable {
        public var branch: String
        /// The branch head this device last saw; every commit sends it as `expectedHeadOid`.
        public var headOid: String
        /// The post's repo path at `headOid`. Nil before the first commit lands.
        public var path: String?
        public var pullRequest: PullRequestRef?

        public init(branch: String, headOid: String, path: String? = nil, pullRequest: PullRequestRef? = nil) {
            self.branch = branch
            self.headOid = headOid
            self.path = path
            self.pullRequest = pullRequest
        }
    }

    public struct PullRequestRef: Codable, Hashable, Sendable {
        public var number: Int
        public var url: URL
        public var nodeID: String
        public var title: String

        public init(number: Int, url: URL, nodeID: String, title: String) {
            self.number = number
            self.url = url
            self.nodeID = nodeID
            self.title = title
        }

        public init(_ pr: PullRequest) {
            self.init(number: pr.number, url: pr.htmlURL, nodeID: pr.nodeID, title: pr.title)
        }
    }

    /// GitHub's version, kept until the user picks which one wins.
    public struct Conflict: Codable, Hashable, Sendable {
        public var text: String
        public var headOid: String
        public var path: String
        /// The branch's `images/posts/` files, when GitHub said (nil: unknown).
        public var images: [String]?

        public init(text: String, headOid: String, path: String, images: [String]? = nil) {
            self.text = text
            self.headOid = headOid
            self.path = path
            self.images = images
        }
    }

    public init(id: UUID = UUID(), text: String, customSlug: String? = nil, createdAt: Date = .now, remote: Remote? = nil) {
        self.id = id
        self.text = text
        parsed = Parsed(text)
        self.customSlug = customSlug
        self.createdAt = createdAt
        updatedAt = createdAt
        self.remote = remote
        images = []
        syncedImages = []
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, customSlug, createdAt, updatedAt, remote, syncedText, syncedAt, conflict, syncError, images, syncedImages
        case editing, publishing, appendedCaptures
    }

    /// Drafts saved before images existed have no image keys.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        parsed = Parsed(text)
        customSlug = try c.decodeIfPresent(String.self, forKey: .customSlug)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        remote = try c.decodeIfPresent(Remote.self, forKey: .remote)
        syncedText = try c.decodeIfPresent(String.self, forKey: .syncedText)
        syncedAt = try c.decodeIfPresent(Date.self, forKey: .syncedAt)
        conflict = try c.decodeIfPresent(Conflict.self, forKey: .conflict)
        syncError = try c.decodeIfPresent(String.self, forKey: .syncError)
        images = try c.decodeIfPresent([String].self, forKey: .images) ?? []
        syncedImages = try c.decodeIfPresent([String].self, forKey: .syncedImages) ?? []
        editing = try c.decodeIfPresent(Origin.self, forKey: .editing)
        publishing = try c.decodeIfPresent(Publishing.self, forKey: .publishing)
        appendedCaptures = try c.decodeIfPresent([UUID].self, forKey: .appendedCaptures) ?? []
    }

    /// A draft that edits a published post, starting from its text on `main`.
    public static func editing(path: String, text: String, now: Date = .now) -> Draft {
        var draft = Draft(text: text, createdAt: now)
        draft.editing = Origin(path: path, text: text)
        return draft
    }

    public var isEdit: Bool { editing != nil }

    /// A blank post or link post in the site's house style, dated today.
    public static func new(layout: PostLayout, now: Date = .now) -> Draft {
        var post = Post(layout: layout)
        post.body = "\n"  // a blank line after the front matter, where typing starts
        post.date = PostDate.today(now: now)
        return Draft(text: post.serialized(), createdAt: now)
    }

    // MARK: Derived

    public var post: Post? { parsed.post }

    /// The `images/posts/` filenames the text uses, the cover image first.
    public var referencedImages: [String] { parsed.images }

    public var title: String? {
        post?.title.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
    }

    public var layout: PostLayout { post?.layout ?? .post }

    /// The body's text with markdown kept, or "" when the file has no front matter.
    public var body: String { post?.body ?? text }

    public var hasContent: Bool {
        (layout != .micro && title != nil) || !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// What lists show for it: the title, or a note's first words.
    public var displayTitle: String? {
        if layout == .micro {
            let line = body.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
            return line.map { $0.count > 80 ? String($0.prefix(80)) + "…" : $0 }
        }
        return title
    }

    /// The slug the file will use: the published one for an edit, else typed by hand, or from the
    /// title, or from the first words.
    public var slug: String {
        if let editing, let path = PostPath(path: editing.path) { return path.slug }
        if let customSlug, !customSlug.isEmpty { return customSlug }
        if layout == .micro { return Slug.make(forNote: body, createdAt: createdAt) }
        if let title { return Slug.make(from: title) }
        return Slug.make(fromNoteText: body)
    }

    public var date: PostDate { post?.date ?? PostDate.today(now: createdAt) }

    /// Where the file goes. An edit keeps the published file's date and slug, so its URL holds.
    public var path: PostPath {
        if let editing, let path = PostPath(path: editing.path) { return path }
        return PostPath(date: date, slug: slug)
    }

    /// The branch a first sync creates: `post/<date>-<slug>`, or `edit/<slug>` for an edit.
    public var branchName: String {
        changeKind.branchName
    }

    var changeKind: ChangeKind {
        let words = slug.replacingOccurrences(of: "-", with: " ")
        let title = layout == .micro ? "Note – \(words)" : title ?? words
        return isEdit ? .editPost(slug: slug, title: title) : .newPost(path, title: title)
    }

    /// What the next sync needs before it can commit. Nil means it's ready.
    public var syncBlocker: String? {
        if !hasContent { return layout == .micro ? "Write the note to sync it." : "Add a title or a first paragraph to sync." }
        if post == nil { return "The front matter needs its opening and closing --- lines." }
        if !Slug.isValid(slug) { return "The URL slug can only use letters, numbers, dots, dashes and underscores." }
        return nil
    }

    /// Images in the body with no alt text, which Publish asks for first.
    public var imagesMissingAlt: [String] { PostImage.missingAlt(in: body) }

    /// Images this device holds that the text uses: what the branch should have.
    public var imagesToCommit: [String] {
        let local = Set(images)
        return referencedImages.filter(local.contains)
    }

    /// Images on the branch, put there by this draft, that the text no longer uses.
    public var imagesToRemove: [String] {
        let wanted = Set(imagesToCommit)
        // Only images added on this device: the rest of the branch's images aren't this draft's to delete.
        return syncedImages.filter { images.contains($0) && !wanted.contains($0) }
    }

    /// Typed since the last sync, renamed, or an image added or removed. An edit with no branch yet
    /// is dirty only once it differs from the published text.
    public var isDirty: Bool {
        if remote == nil, let editing { return text != editing.text || !imagesToCommit.isEmpty }
        guard let remote, let path = remote.path else { return true }
        let synced = Set(syncedImages)
        return text != syncedText || path != self.path.repoPath
            || imagesToCommit.contains { !synced.contains($0) } || !imagesToRemove.isEmpty
    }

    /// A free filename for a new image, from `stem` (a picked file's name, or the post's slug).
    public func newImageFilename(stem: String) -> String {
        PostImage.filename(stem: stem, taken: Set(images + syncedImages))
    }

    /// The PR title the site's semantic check accepts.
    public var pullRequestTitle: String {
        changeKind.pullRequestTitle
    }

    /// The draft as an edit of the post its merged PR published, keeping what was typed since the
    /// last sync, or nil when nothing was. Its PR is gone, so those edits need a new branch: without
    /// this they'd be deleted with the merged draft, or committed to a branch that's already merged.
    /// Only images added since the last sync come along; the synced ones are on `main` now.
    public func editAfterMerge(now: Date) -> Draft? {
        guard isDirty, let path = remote?.path, let syncedText else { return nil }
        var draft = self
        draft.editing = Origin(path: path, text: syncedText)
        draft.customSlug = nil
        draft.remote = nil
        draft.syncedText = nil
        draft.syncedAt = nil
        draft.conflict = nil
        draft.syncError = nil
        draft.publishing = nil
        draft.images = images.filter { !syncedImages.contains($0) }
        draft.syncedImages = []
        draft.updatedAt = now
        return draft
    }

    /// Takes a sync's bookkeeping without its copy of the text, so edits made while it ran survive.
    public func merging(syncResult result: Draft) -> Draft {
        var merged = self
        merged.remote = result.remote
        merged.syncedText = result.syncedText
        merged.syncedAt = result.syncedAt
        merged.conflict = result.conflict
        merged.syncError = result.syncError
        merged.syncedImages = result.syncedImages
        merged.publishing = result.publishing
        // A first sync of an edit moves its base to main's current text.
        merged.editing = result.editing
        // An image added while the sync ran is in `self.images`, so keep this side's list.
        return merged
    }
}

/// What `Draft` derives from its text. It follows `text`, which equality already compares, so it
/// counts as equal and hashes to nothing.
private struct Parsed: Hashable, Sendable {
    let post: Post?
    let images: [String]

    init(_ text: String) {
        post = try? Post(parsing: text)
        images = post.map(PostImage.referencedFilenames(in:)) ?? []
    }

    static func == (_: Parsed, _: Parsed) -> Bool { true }
    func hash(into _: inout Hasher) {}
}
