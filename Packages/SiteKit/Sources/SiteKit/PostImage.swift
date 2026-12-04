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

    /// One image in a pair: its file, alt text and optional caption.
    public struct PairItem: Sendable, Equatable {
        public var filename: String
        public var alt: String
        public var caption: String?

        public init(filename: String, alt: String, caption: String? = nil) {
            self.filename = filename
            self.alt = alt
            self.caption = caption
        }
    }

    /// Two images side by side, in the markup the site's posts already use (and its CSS styles):
    /// a `<div class="image-pair">` holding a `<figure>` per image, the caption in `<em>`. Ends without
    /// a newline.
    public static func pairMarkdown(_ items: [PairItem]) -> String {
        var lines = ["<div class=\"image-pair\">"]
        for item in items {
            lines.append("  <figure>")
            lines.append("    <img class=\"image-pair-img\" src=\"{{site.baseurl}}/\(repoPath(item.filename))\" alt=\"\(attribute(item.alt))\">")
            if let caption = item.caption?.trimmingCharacters(in: .whitespacesAndNewlines), !caption.isEmpty {
                lines.append("    <em>\(html(caption))</em>")
            }
            lines.append("  </figure>")
        }
        lines.append("</div>")
        return lines.joined(separator: "\n")
    }

    private static func html(_ text: String) -> String {
        text.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func attribute(_ text: String) -> String {
        html(text).replacingOccurrences(of: "\"", with: "&quot;")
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
