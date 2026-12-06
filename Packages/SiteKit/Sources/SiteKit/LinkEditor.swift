import Foundation

/// Finds a URL in a post's markdown and changes it with the smallest text edit: Replace swaps the URL,
/// Unlink drops the link and keeps its words. Every other byte of the file stays as it was, so the
/// diff looks like a fix by hand.
public enum LinkEditor {
    /// How a URL is written where it was found.
    public enum Kind: Hashable, Sendable {
        /// `[text](url)` or `[text](<url> "title")`; also `[![alt](img)](url)`, an image that links.
        case inline
        /// `![alt](url)`: the image itself.
        case image
        /// `[label]: url`, used as `[text][label]`, `[label][]` or `[label]`.
        case reference(label: String)
        /// `<url>`
        case autolink
        /// `<a href="url">text</a>`
        case htmlAnchor
        /// Any other HTML attribute, such as `<img src="url">`.
        case htmlAttribute
        /// A front-matter value, such as `link_url: url`.
        case frontMatter(key: String)
        /// A URL in running text.
        case bare
    }

    public struct Occurrence: Hashable, Sendable {
        public let kind: Kind
        /// The URL itself.
        public let urlRange: Range<String.Index>
        /// The whole construct Unlink replaces: `[text](url)`, the definition line, `<url>`.
        public let span: Range<String.Index>
        /// The link's words, for kinds that have them.
        public let text: String?
        /// 1-based line of the URL.
        public let line: Int
        /// Whether the URL is wrapped in `<…>` inside an inline link.
        let isBracketed: Bool
    }

    public enum EditError: Error, Equatable, LocalizedError {
        /// The URL isn't in the file, perhaps because it was fixed already.
        case notFound
        /// Unlink can't apply: the URL is a front-matter value, or an image's `src`.
        case cannotUnlink(Kind)

        public var errorDescription: String? {
            switch self {
            case .notFound: "The link isn't in this file any more."
            case .cannotUnlink(.frontMatter(let key)): "The post's \(key) can be replaced or ignored, not unlinked."
            case .cannotUnlink: "This link can be replaced or ignored, not unlinked."
            }
        }
    }

    // MARK: Finding

    /// Every place `url` appears as a whole URL, in file order. lychee reports some URLs percent-encoded
    /// (`{{%20site.url%20}}`) or with a slash added to a bare host, so those spellings are tried next.
    public static func occurrences(of url: String, in text: String) -> [Occurrence] {
        for spelling in spellings(of: url) {
            let found = text.ranges(of: spelling).filter { isWholeURL($0, in: text) }
            if !found.isEmpty { return found.map { classify($0, in: text) } }
        }
        return []
    }

    static func spellings(of url: String) -> [String] {
        var result = [url]
        if let decoded = url.removingPercentEncoding, decoded != url { result.append(decoded) }
        if url.hasSuffix("/"), url.filter({ $0 == "/" }).count == 3 { result.append(String(url.dropLast())) }
        return result
    }

    /// Characters that can't sit right before a URL without being part of a longer one.
    /// `*` and `_` aren't among them: they're emphasis around a bare URL, as in `**https://…**`.
    private static let urlBody = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-.~:/?#@!$&+,;=%"))

    private static func isURLCharacter(_ c: Character) -> Bool {
        c.unicodeScalars.allSatisfy { urlBody.contains($0) }
    }

    static func isWholeURL(_ range: Range<String.Index>, in text: String) -> Bool {
        if range.lowerBound > text.startIndex {
            let before = text[text.index(before: range.lowerBound)]
            if isURLCharacter(before) { return false }
        }
        guard range.upperBound < text.endIndex else { return true }
        let after = text[range.upperBound]
        if !isURLCharacter(after) && after != "(" && after != "[" { return true }
        // Sentence punctuation right after a bare URL isn't part of it.
        if ".,;:!?".contains(after) {
            let next = text.index(after: range.upperBound)
            return next == text.endIndex || text[next].isWhitespace
        }
        return false
    }

    private static func classify(_ url: Range<String.Index>, in text: String) -> Occurrence {
        let lineStart = text[..<url.lowerBound].lastIndex(where: \.isNewline).map { text.index(after: $0) } ?? text.startIndex
        let lineEnd = text[url.upperBound...].firstIndex(where: \.isNewline) ?? text.endIndex
        // `\r\n` is one Character, so count it as well as `\n`.
        let lineNumber = text[..<url.lowerBound].reduce(1) { $1 == "\n" || $1 == "\r\n" ? $0 + 1 : $0 }
        let before = text[lineStart..<url.lowerBound]
        func make(_ kind: Kind, _ span: Range<String.Index>, text words: String? = nil, bracketed: Bool = false) -> Occurrence {
            Occurrence(kind: kind, urlRange: url, span: span, text: words, line: lineNumber, isBracketed: bracketed)
        }

        // Front matter: between the opening `---` and the closing one.
        if let close = frontMatterEnd(in: text), url.lowerBound < close {
            let key = before.firstMatch(of: /^\s*([A-Za-z_][\w-]*)\s*:/).map { String($0.output.1) } ?? ""
            return make(.frontMatter(key: key), url)
        }

        // `[text](url …)` and `![alt](url …)`
        let bracketed = before.hasSuffix("](<")
        if before.hasSuffix("](") || bracketed {
            let close = text.index(url.lowerBound, offsetBy: bracketed ? -3 : -2)
            if let open = openingBracket(before: close, in: text),
               let end = inlineEnd(after: url.upperBound, bracketed: bracketed, in: text) {
                let isImage = open > text.startIndex && text[text.index(before: open)] == "!"
                let start = isImage ? text.index(before: open) : open
                let words = String(text[text.index(after: open)..<close])
                return make(isImage ? .image : .inline, start..<end, text: words, bracketed: bracketed)
            }
        }

        // `[label]: url` on a line of its own
        if let match = before.wholeMatch(of: /^ {0,3}\[([^\]]+)\]:[ \t]*<?/) {
            let after = text[url.upperBound..<lineEnd]
            if after.allSatisfy({ $0 != "[" }) {
                let end = lineEnd < text.endIndex ? text.index(after: lineEnd) : lineEnd
                return make(.reference(label: String(match.output.1)), lineStart..<end)
            }
        }

        // `<url>`
        if before.hasSuffix("<"), url.upperBound < text.endIndex, text[url.upperBound] == ">" {
            return make(.autolink, text.index(before: url.lowerBound)..<text.index(after: url.upperBound))
        }

        // HTML attributes
        if before.firstMatch(of: /(?i)\b([a-z-]+)\s*=\s*["']?$/) != nil {
            if before.firstMatch(of: /(?i)<a\s[^>]*\bhref\s*=\s*["']?$/) != nil,
               let open = text[..<url.lowerBound].range(of: "<a", options: [.backwards, .caseInsensitive]),
               let tagEnd = text[url.upperBound...].firstIndex(of: ">"),
               let close = text[tagEnd...].range(of: "</a>", options: .caseInsensitive) {
                let words = String(text[text.index(after: tagEnd)..<close.lowerBound])
                return make(.htmlAnchor, open.lowerBound..<close.upperBound, text: words)
            }
            return make(.htmlAttribute, url)
        }

        return make(.bare, url)
    }

    /// The end of the closing `---` line, when the file starts with front matter.
    static func frontMatterEnd(in text: String) -> String.Index? {
        guard text.hasPrefix("---") else { return nil }
        var index = text.startIndex
        var first = true
        while index < text.endIndex {
            let end = text[index...].firstIndex(of: "\n") ?? text.endIndex
            let line = text[index..<end].trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            if !first, line == "---" { return end }
            first = false
            index = end < text.endIndex ? text.index(after: end) : end
        }
        return nil
    }

    /// The `[` that opens the link text ending at `close` (a `]`), allowing nested brackets.
    private static func openingBracket(before close: String.Index, in text: String) -> String.Index? {
        var depth = 0
        var index = close
        while index > text.startIndex {
            index = text.index(before: index)
            let c = text[index]
            if c.isNewline, index > text.startIndex, text[text.index(before: index)].isNewline { return nil }  // paragraph break
            if c == "]" { depth += 1 }
            if c == "[" {
                if depth == 0 { return index }
                depth -= 1
            }
        }
        return nil
    }

    /// Just past the `)` that ends an inline link whose URL ends at `start`: `<…>`, then an optional title.
    private static func inlineEnd(after start: String.Index, bracketed: Bool, in text: String) -> String.Index? {
        var index = start
        if bracketed {
            guard index < text.endIndex, text[index] == ">" else { return nil }
            index = text.index(after: index)
        }
        while index < text.endIndex, text[index] == " " || text[index] == "\t" { index = text.index(after: index) }
        guard index < text.endIndex else { return nil }
        if let closer: Character = ["\"": "\"", "'": "'", "(": ")"][text[index]] {
            guard let end = text[text.index(after: index)...].firstIndex(of: closer) else { return nil }
            index = text.index(after: end)
            while index < text.endIndex, text[index] == " " || text[index] == "\t" { index = text.index(after: index) }
        }
        guard index < text.endIndex, text[index] == ")" else { return nil }
        return text.index(after: index)
    }

    // MARK: Editing

    /// The text with every occurrence of `url` changed to `newURL`. Inside `(…)`, a URL with spaces or
    /// parentheses is wrapped in `<…>` so the link still parses.
    public static func replacing(_ url: String, with newURL: String, in text: String) throws(EditError) -> String {
        let found = occurrences(of: url, in: text)
        guard !found.isEmpty else { throw .notFound }
        var result = text
        for occurrence in found.reversed() {
            var replacement = newURL
            if occurrence.kind == .inline || occurrence.kind == .image {
                if !occurrence.isBracketed, newURL.contains(where: { $0.isWhitespace || $0 == "(" || $0 == ")" }) {
                    replacement = "<\(newURL)>"
                }
            } else {
                // Elsewhere a space ends the URL (a bare link, an autolink, a front-matter value) and a
                // quote ends an HTML attribute, so encode them.
                replacement = Self.encodedForContext(newURL)
            }
            result.replaceSubrange(occurrence.urlRange, with: replacement)
        }
        return result
    }

    /// Spaces, quotes and angle brackets percent-encoded, so the URL can't end early or break out of
    /// an attribute or `<…>`.
    static func encodedForContext(_ url: String) -> String {
        var result = ""
        for ch in url {
            switch ch {
            case " ": result += "%20"
            case "\"": result += "%22"
            case "<": result += "%3C"
            case ">": result += "%3E"
            default:
                if ch.isWhitespace { result += ch.unicodeScalars.map { String(format: "%%%02X", $0.value) }.joined() }
                else { result.append(ch) }
            }
        }
        return result
    }

    /// Whether Unlink can apply to every place `url` appears.
    public static func canUnlink(_ url: String, in text: String) -> Bool {
        let found = occurrences(of: url, in: text)
        return !found.isEmpty && found.allSatisfy { unlinkable($0.kind) }
    }

    static func unlinkable(_ kind: Kind) -> Bool {
        switch kind {
        case .frontMatter, .htmlAttribute: false
        default: true
        }
    }

    /// The text with the link removed and its words kept: `[text](url)` becomes `text`, an image its alt
    /// text, `<a href>` its contents. A reference definition goes, and its uses become their words.
    /// A bare URL or `<url>` becomes inline code, which lychee doesn't check.
    public static func unlinking(_ url: String, in text: String) throws(EditError) -> String {
        let found = occurrences(of: url, in: text)
        guard !found.isEmpty else { throw .notFound }
        if let blocked = found.first(where: { !unlinkable($0.kind) }) { throw .cannotUnlink(blocked.kind) }
        var result = text
        var labels: [String] = []
        for occurrence in found.reversed() {
            switch occurrence.kind {
            case .inline, .image, .htmlAnchor:
                result.replaceSubrange(occurrence.span, with: occurrence.text ?? "")
            case .reference(let label):
                result.removeSubrange(occurrence.span)
                labels.append(label)
            case .autolink, .bare:
                result.replaceSubrange(occurrence.span, with: "`\(text[occurrence.urlRange])`")
            case .frontMatter, .htmlAttribute:
                break
            }
        }
        for label in labels {
            result = removingReferences(to: label, in: result)
        }
        return result
    }

    /// `[text][label]` → `text`, `[label][]` and `[label]` → `label`. Labels match without regard to case.
    static func removingReferences(to label: String, in text: String) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: label)
        var result = text
        // Full and collapsed references.
        if let full = try? NSRegularExpression(pattern: "\\[([^\\]\\n]*)\\]\\[(?:\(escaped))?\\]", options: [.caseInsensitive]) {
            let matches = full.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed()
            for match in matches {
                guard let whole = Range(match.range, in: result), let words = Range(match.range(at: 1), in: result) else { continue }
                // `[x][]` refers to the label `x`; `[x][other]` belongs to another definition.
                let target = result[whole].hasSuffix("[]") ? String(result[words]) : label
                guard target.lowercased() == label.lowercased() else { continue }
                result.replaceSubrange(whole, with: String(result[words]))
            }
        }
        // Shortcut references: `[label]` not followed by `(`, `[` or `:`, and not preceded by `]` or `!`.
        if let shortcut = try? NSRegularExpression(pattern: "(?<![\\]!\\\\])\\[(\(escaped))\\](?![\\[(:])", options: [.caseInsensitive]) {
            let matches = shortcut.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed()
            for match in matches {
                guard let whole = Range(match.range, in: result), let words = Range(match.range(at: 1), in: result) else { continue }
                result.replaceSubrange(whole, with: String(result[words]))
            }
        }
        return result
    }
}

/// `.lycheeignore`: one regular expression per line; lines starting with `#` are comments.
public enum LycheeIgnore {
    /// The pattern that ignores exactly `url`.
    public static func pattern(for url: String) -> String {
        // lychee reads these as Rust regexes; escape only what's special there, as the file does by hand.
        var escaped = ""
        for c in url {
            if "\\.^$*+?()[]{}|".contains(c) { escaped.append("\\") }
            escaped.append(c)
        }
        return "^" + escaped + "$"
    }

    /// The file with `url`'s pattern added as a last line. Nothing else changes: no reordering, and a
    /// missing final newline is added only before the new line. Nil when the pattern is already there.
    public static func adding(_ url: String, to text: String) -> String? {
        let pattern = pattern(for: url)
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        if lines.contains(where: { $0.trimmingCharacters(in: .whitespaces) == pattern }) { return nil }
        var result = text
        if !result.isEmpty, !result.hasSuffix("\n") { result += "\n" }
        return result + pattern + "\n"
    }

    /// Whether `url` is matched by one of the file's patterns.
    public static func ignores(_ url: String, in text: String) -> Bool {
        for line in text.split(whereSeparator: \.isNewline) {
            let pattern = line.trimmingCharacters(in: .whitespaces)
            guard !pattern.isEmpty, !pattern.hasPrefix("#"),
                  let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            if regex.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil { return true }
        }
        return false
    }
}
