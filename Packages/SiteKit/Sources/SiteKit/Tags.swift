import Foundation

public enum Tags {
    /// Splits the site's space-separated `tags:` string.
    public static func split(_ value: String) -> [String] {
        value.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// What the app stores for a typed tag: lowercase, no spaces. Keeps cspell and the tags page tidy.
    public static func normalize(_ input: String) -> String {
        input.lowercased().filter { !$0.isWhitespace }
    }

    /// Tag usage across posts, most used first, then alphabetical.
    public static func counts(in posts: some Sequence<Post>) -> [(tag: String, count: Int)] {
        var counts: [String: Int] = [:]
        for post in posts {
            for tag in Set(post.tags) { counts[tag, default: 0] += 1 }
        }
        return counts.map { ($0.key, $0.value) }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.tag < $1.tag }
    }
}
