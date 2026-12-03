import Foundation

/// Post images: files in `images/posts/`, referenced from markdown as
/// `![alt]({{site.baseurl}}/images/posts/x.webp)` with an optional `_caption_` on the next line.
public enum PostImage {
    public static let directory = "images/posts"

    public static func repoPath(_ filename: String) -> String {
        "\(directory)/\(filename)"
    }

    /// The image markdown in the site's house style. Ends without a newline.
    public static func markdown(filename: String, alt: String, caption: String? = nil) -> String {
        let alt = alt.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
        var block = "![\(alt)]({{site.baseurl}}/\(repoPath(filename)))"
        if let caption = caption?.trimmingCharacters(in: .whitespacesAndNewlines), !caption.isEmpty {
            block += "\n_\(caption.replacingOccurrences(of: "\n", with: " "))_"
        }
        return block
    }

    /// Bare filenames of the `images/posts/` files the post uses: its hero `image` and every reference in
    /// the body, markdown or HTML (`<img src>` in image pairs). Order of first use, no duplicates.
    public static func referencedFilenames(in post: Post) -> [String] {
        var names: [String] = []
        if let hero = post.image?.trimmingCharacters(in: .whitespaces), !hero.isEmpty { names.append(hero) }
        // `images/posts/<name>` up to the closing `)`, a quote, whitespace or `?`/`#`.
        for match in post.body.matches(of: /images\/posts\/([^\s)"'?#<>]+)/) {
            names.append(String(match.output.1))
        }
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }

    /// A filename for a new image: `<stem>.webp`, or `<stem>-2.webp` and so on when `taken` has it.
    /// The stem keeps letters, digits, dots, dashes and underscores; anything else becomes a dash.
    public static func filename(stem: String, taken: Set<String>) -> String {
        let cleaned = stem.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        var base = String(cleaned).split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
        base = base.trimmingCharacters(in: CharacterSet(charactersIn: ".-_"))
        if base.isEmpty { base = "image" }
        let lowered = Set(taken.map { $0.lowercased() })
        var candidate = "\(base).webp"
        var n = 2
        while lowered.contains(candidate.lowercased()) {
            candidate = "\(base)-\(n).webp"
            n += 1
        }
        return candidate
    }

    private static let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._")
}
