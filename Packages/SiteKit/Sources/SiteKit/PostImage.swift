import Foundation

/// Post images: files in `images/posts/`, referenced from markdown as
/// `![alt](/images/posts/x.webp)` with an optional `_caption_` on the next line. Posts from before
/// tomarra.github.io#114 wrote `{{site.baseurl}}/images/posts/x.webp`; both are read.
public enum PostImage {
    public static let directory = "images/posts"

    public static func repoPath(_ filename: String) -> String {
        "\(directory)/\(filename)"
    }

    /// The image markdown in the site's house style. Ends without a newline.
    public static func markdown(filename: String, alt: String, caption: String? = nil) -> String {
        var alt = alt.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
        // A trailing backslash would escape the closing `]`.
        while alt.hasSuffix("\\") { alt.removeLast() }
        var block = "![\(alt)](/\(repoPath(filename)))"
        if let caption = caption?.trimmingCharacters(in: .whitespacesAndNewlines), !caption.isEmpty {
            // An underscore inside would end the `_…_` emphasis early.
            let escaped = caption.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "_", with: "\\_")
            block += "\n_\(escaped)_"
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
            lines.append("    <img class=\"image-pair-img\" src=\"/\(repoPath(item.filename))\" alt=\"\(attribute(item.alt))\">")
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

    /// The images in a body that have no alt text, by their `src` (a bare filename for the site's own
    /// images), in order: markdown `![](…)` with a blank alt, and `<img>` tags (image pairs) with a
    /// missing or blank `alt`. Code spans and fenced code are not looked at.
    public static func missingAlt(in body: String) -> [String] {
        var missing: [String] = []
        for line in withoutCode(body) {
            for match in line.matches(of: /!\[([^\]]*)\]\(\s*<?([^\s)>]+)/) where match.output.1.trimmingCharacters(in: .whitespaces).isEmpty {
                missing.append(displayName(String(match.output.2)))
            }
            for match in line.matches(of: /<img\b[^>]*>/.ignoresCase()) {
                let tag = String(match.output)
                let alt = tag.firstMatch(of: /\balt\s*=\s*"([^"]*)"/.ignoresCase())?.output.1
                    ?? tag.firstMatch(of: /\balt\s*=\s*'([^']*)'/.ignoresCase())?.output.1
                guard (alt ?? "").trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                let src = tag.firstMatch(of: /\bsrc\s*=\s*["']([^"']*)["']/.ignoresCase()).map { String($0.output.1) } ?? "image"
                missing.append(displayName(src))
            }
        }
        return missing
    }

    /// `images/posts/x.webp` (with or without `{{site.baseurl}}/`) as `x.webp`; anything else as written.
    private static func displayName(_ src: String) -> String {
        src.firstMatch(of: /images\/posts\/([^\s)"'?#<>]+)/).map { String($0.output.1) } ?? src
    }

    /// The body's lines outside fenced code, with inline code spans blanked.
    private static func withoutCode(_ body: String) -> [String] {
        var lines: [String] = []
        var fenced = false
        for line in body.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") || line.trimmingCharacters(in: .whitespaces).hasPrefix("~~~") {
                fenced.toggle()
                continue
            }
            if !fenced { lines.append(String(line).replacing(/`[^`]*`/, with: "")) }
        }
        return lines
    }

    /// A file name stem in the site's style, `<year>_<Topic>_<Words>` (such as `2026_Happy_Valley_Swim`):
    /// the post's year, two words of its slug (a leading year left out) and the first two words of the
    /// alt text that say something.
    public static func suggestedStem(year: Int, slug: String, alt: String) -> String {
        let topic = Slug.words(in: slug).drop { $0 == String(year) }.prefix(2)
        let words = Slug.words(in: alt).filter { !stopWords.contains($0.lowercased()) }.prefix(2)
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
        return ([String(year)] + topic + words).joined(separator: "_")
    }

    private static let stopWords: Set<String> = [
        "a", "an", "the", "of", "in", "on", "at", "to", "for", "and", "or", "with", "before", "after", "from",
        "by", "my", "our", "me", "i", "is", "was", "are", "it", "its", "this", "that", "his", "her", "their",
    ]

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
