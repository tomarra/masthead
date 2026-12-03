import Foundation
import SiteKit

/// What the app knows about one post on `main`, for lists, search and filters.
/// The full text lives in the `BlobCache`, keyed by `blobOid`.
public struct IndexedPost: Codable, Hashable, Sendable, Identifiable {
    /// Repo path, such as `_posts/2026-06-22-2026-Happy-Valley-70.3.md`.
    public let path: String
    public let blobOid: String
    /// `post`, `link_post`, `micro` or whatever the file says.
    public let layout: String
    public let title: String?
    public let description: String?
    public let linkURL: String?
    public let image: String?
    public let date: PostDate
    /// The time after the front-matter date, when the post has one.
    public let time: PostTime?
    public let tags: [String]
    public let slug: String
    public let permalink: String
    public let wordCount: Int
    /// The description, or the opening of the body as plain text.
    public let summary: String

    public var id: String { path }
    public var postLayout: PostLayout { PostLayout(rawValue: layout) }
    public var filename: String { String(path.split(separator: "/").last ?? "") }
    public var readMinutes: Int { ReadingStats(words: wordCount).minutes }

    /// Nil when the file isn't a post the app understands (no front matter, bad filename).
    public init?(path: String, blobOid: String, text: String) {
        guard let file = PostPath(path: path), let post = try? Post(parsing: text) else { return nil }
        self.path = path
        self.blobOid = blobOid
        layout = post.layout?.rawValue ?? "post"
        title = post.title
        description = post.description
        linkURL = post.linkURL
        image = post.image
        date = post.date ?? file.date
        time = post.date == nil ? nil : post.time
        tags = post.tags
        slug = file.slug
        permalink = post.permalink(filename: path) ?? file.permalink
        wordCount = ReadingStats(markdown: post.body).words
        summary = post.description ?? Self.summary(ofBody: post.body)
    }

    /// The first paragraph as plain text: markdown links keep their text, images and HTML drop out.
    static func summary(ofBody body: String, limit: Int = 200) -> String {
        let paragraph = body
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { p in
                !p.isEmpty && !p.hasPrefix("!") && !p.hasPrefix("<") && !p.hasPrefix("#") && !p.hasPrefix("{")
            } ?? ""
        var text = paragraph
            .replacing(/!\[[^\]]*\]\([^)]*\)/, with: "")
            .replacing(/\[([^\]]*)\]\([^)]*\)/) { String($0.output.1) }
            .replacing(/<[^>]+>/, with: "")
            .replacing(/[*_`>]/, with: "")
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard text.count > limit else { return text }
        let cut = text.prefix(limit)
        return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
    }
}

/// Every post on `main` at one tree.
public struct PostIndex: Codable, Hashable, Sendable {
    /// The `_posts` tree oid this index was built from; unchanged oid means nothing to do.
    public let treeOid: String
    public let posts: [IndexedPost]
    public let updatedAt: Date

    public init(treeOid: String, posts: [IndexedPost], updatedAt: Date) {
        self.treeOid = treeOid
        // Newest first, as the site lists them: by date, then time (none sorts as midnight), then filename.
        self.posts = posts.sorted { a, b in
            let ta = a.time ?? PostTime(hour: 0, minute: 0), tb = b.time ?? PostTime(hour: 0, minute: 0)
            return a.date != b.date ? a.date > b.date : (ta < tb || tb < ta) ? tb < ta : a.path > b.path
        }
        self.updatedAt = updatedAt
    }

    public static let empty = PostIndex(treeOid: "", posts: [], updatedAt: .distantPast)

    /// Tags with how many posts use each, most used first.
    public var tagCounts: [(tag: String, count: Int)] {
        var counts: [String: Int] = [:]
        for post in posts { for tag in Set(post.tags) { counts[tag, default: 0] += 1 } }
        return counts.map { ($0.key, $0.value) }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.tag < $1.tag }
    }

    public var years: [Int] {
        Array(Set(posts.map(\.date.year))).sorted(by: >)
    }
}
