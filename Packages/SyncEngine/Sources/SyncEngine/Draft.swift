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
    public var text: String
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

        public init(text: String, headOid: String, path: String) {
            self.text = text
            self.headOid = headOid
            self.path = path
        }
    }

    public init(id: UUID = UUID(), text: String, customSlug: String? = nil, createdAt: Date = .now, remote: Remote? = nil) {
        self.id = id
        self.text = text
        self.customSlug = customSlug
        self.createdAt = createdAt
        updatedAt = createdAt
        self.remote = remote
    }

    /// A blank post or link post in the site's house style, dated today.
    public static func new(layout: PostLayout, now: Date = .now) -> Draft {
        var post = Post(layout: layout)
        post.body = "\n"  // a blank line after the front matter, where typing starts
        post.date = PostDate.today(now: now)
        return Draft(text: post.serialized(), createdAt: now)
    }

    // MARK: Derived

    public var post: Post? { try? Post(parsing: text) }

    public var title: String? {
        post?.title.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
    }

    public var layout: PostLayout { post?.layout ?? .post }

    /// The body's text with markdown kept, or "" when the file has no front matter.
    public var body: String { post?.body ?? text }

    public var hasContent: Bool {
        title != nil || !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The slug the file will use: typed by hand, or from the title, or from the first words.
    public var slug: String {
        if let customSlug, !customSlug.isEmpty { return customSlug }
        if let title { return Slug.make(from: title) }
        return Slug.make(fromNoteText: body)
    }

    public var date: PostDate { post?.date ?? PostDate.today(now: createdAt) }

    public var path: PostPath { PostPath(date: date, slug: slug) }

    /// What the next sync needs before it can commit. Nil means it's ready.
    public var syncBlocker: String? {
        if !hasContent { return "Add a title or a first paragraph to sync." }
        if post == nil { return "The front matter needs its opening and closing --- lines." }
        if !Slug.isValid(slug) { return "The URL slug can only use letters, numbers, dots, dashes and underscores." }
        return nil
    }

    /// Typed since the last sync, or renamed.
    public var isDirty: Bool {
        guard let remote, let path = remote.path else { return true }
        return text != syncedText || path != self.path.repoPath
    }

    /// The PR title the site's semantic check accepts.
    public var pullRequestTitle: String {
        ChangeKind.newPost(path, title: title ?? slug.replacingOccurrences(of: "-", with: " ")).pullRequestTitle
    }

    /// Takes a sync's bookkeeping without its copy of the text, so edits made while it ran survive.
    public func merging(syncResult result: Draft) -> Draft {
        var merged = self
        merged.remote = result.remote
        merged.syncedText = result.syncedText
        merged.syncedAt = result.syncedAt
        merged.conflict = result.conflict
        merged.syncError = result.syncError
        return merged
    }
}
