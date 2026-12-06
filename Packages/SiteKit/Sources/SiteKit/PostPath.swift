import Foundation

/// Where a post lives in the repo and on the site.
///
/// Files are `_posts/YYYY-MM-DD-Slug.md`; the site's permalink is `/:year/:month/:day/:title:output_ext`,
/// so the slug is part of the URL and must not change once a post is live.
public struct PostPath: Hashable, Sendable {
    public static let directory = "_posts"

    public var date: PostDate
    public var slug: String

    public init(date: PostDate, slug: String) {
        self.date = date
        self.slug = slug
    }

    /// Parses a filename or repo path such as `_posts/2026-06-22-2026-Happy-Valley-70.3.md`.
    public init?(path: String) {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        guard name.hasSuffix(".md") else { return nil }
        let stem = name.dropLast(3)
        let parts = stem.split(separator: "-", maxSplits: 3, omittingEmptySubsequences: false)
        guard parts.count == 4, !parts[3].isEmpty,
              let date = PostDate(parsing: parts[0...2].joined(separator: "-"))
        else { return nil }
        self.init(date: date, slug: String(parts[3]))
    }

    /// `2026-06-22-2026-Happy-Valley-70.3.md`
    public var filename: String { "\(date)-\(slug).md" }

    /// `_posts/2026-06-22-2026-Happy-Valley-70.3.md`
    public var repoPath: String { "\(Self.directory)/\(filename)" }

    /// `/2026/06/22/2026-Happy-Valley-70.3.html`
    public var permalink: String {
        String(format: "/%04d/%02d/%02d/", date.year, date.month, date.day) + slug + ".html"
    }

    public func url(siteURL: URL = Site.url) -> URL {
        siteURL.appending(path: String(permalink.dropFirst()))
    }

    /// Working branch for a new post: `post/2026-06-22-2026-Happy-Valley-70.3`.
    public var newPostBranch: String { "post/\(date)-\(slug)" }
}

public extension Post {
    /// The permalink Jekyll builds: the front-matter date wins over the filename's date, moved into
    /// the build timezone when its time carries an offset.
    func permalink(filename: String, buildTimeZone: TimeZone = PostDate.buildTimeZone) -> String? {
        guard var path = PostPath(path: filename) else { return nil }
        if let date { path.date = date.builtDay(time: time, in: buildTimeZone) }
        return path.permalink
    }
}

public enum Site {
    public static let url = URL(string: "https://tomarra.com")!
    public static let owner = "tomarra"
    public static let repo = "tomarra.github.io"
    public static let defaultBranch = "main"
}
