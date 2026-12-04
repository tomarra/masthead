import Foundation

/// One change to the text: replace `range` with `replacement`, then select `selection` (in the new text).
public struct TextEdit: Equatable, Sendable {
    public let range: NSRange
    public let replacement: String
    public let selection: NSRange

    public init(range: NSRange, replacement: String, selection: NSRange) {
        self.range = range
        self.replacement = replacement
        self.selection = selection
    }

    /// The text after the edit, for tests and for callers with no text view.
    public func applied(to text: String) -> String {
        (text as NSString).replacingCharacters(in: range, with: replacement)
    }
}

/// The editor's formatting commands as plain text edits, in the site's house style: `**bold**`,
/// `_italic_`, `[text](url)`, `## Heading`, `- item`, `1. item` and `> quote` (the site styles a
/// blockquote as a pull quote). Each one toggles: applied twice, the text is back as it was.
public enum MarkdownFormatting {
    public enum Inline: Sendable {
        case bold, italic, strikethrough, code

        public var marker: String {
            switch self {
            case .bold: "**"
            case .italic: "_"
            case .strikethrough: "~~"
            case .code: "`"
            }
        }
    }

    public enum LinePrefix: Sendable, Equatable {
        case bullet, numbered, quote
    }

    // MARK: Inline

    /// Wraps the selection in the marker, or unwraps it when the marker is already around it
    /// (inside or just outside the selection). An empty selection inside a word wraps the word;
    /// elsewhere it inserts an empty pair with the cursor between.
    public static func toggle(_ style: Inline, in text: NSString, selection: NSRange) -> TextEdit {
        let marker = style.marker
        let m = (marker as NSString).length
        var selection = selection
        if selection.length == 0, let word = wordRange(at: selection.location, in: text) { selection = word }
        let selected = text.substring(with: selection)

        // `**word**` selected: unwrap inside.
        if selected.count >= 2 * m, selected.hasPrefix(marker), selected.hasSuffix(marker), !isLonger(marker, at: selection, in: text) {
            let inner = (selected as NSString).substring(with: NSRange(location: m, length: (selected as NSString).length - 2 * m))
            return TextEdit(range: selection, replacement: inner,
                            selection: NSRange(location: selection.location, length: (inner as NSString).length))
        }
        // `word` selected inside `**…**`: unwrap outside.
        if selection.location >= m, NSMaxRange(selection) + m <= text.length,
           text.substring(with: NSRange(location: selection.location - m, length: m)) == marker,
           text.substring(with: NSRange(location: NSMaxRange(selection), length: m)) == marker,
           !(style == .italic && isBoldItalicAmbiguous(text, selection: selection)) {
            let outer = NSRange(location: selection.location - m, length: selection.length + 2 * m)
            return TextEdit(range: outer, replacement: selected,
                            selection: NSRange(location: outer.location, length: selection.length))
        }
        let wrapped = marker + selected + marker
        return TextEdit(range: selection, replacement: wrapped,
                        selection: NSRange(location: selection.location + m, length: selection.length))
    }

    /// `[selection](url)`. With no URL the cursor goes between the parentheses; with no selected
    /// text, between the brackets. A selection that's already a link is left as its text.
    public static func link(in text: NSString, selection: NSRange, url: String?) -> TextEdit {
        let selected = text.substring(with: selection)
        if let match = selected.wholeMatch(of: /\[(.*)\]\((.*)\)/) {
            let label = String(match.output.1)
            return TextEdit(range: selection, replacement: label,
                            selection: NSRange(location: selection.location, length: (label as NSString).length))
        }
        let url = url ?? ""
        let replacement = "[\(selected)](\(url))"
        let cursor: NSRange
        if selected.isEmpty {
            cursor = NSRange(location: selection.location + 1, length: 0)
        } else if url.isEmpty {
            cursor = NSRange(location: selection.location + (selected as NSString).length + 3, length: 0)
        } else {
            cursor = NSRange(location: selection.location + (replacement as NSString).length, length: 0)
        }
        return TextEdit(range: selection, replacement: replacement, selection: cursor)
    }

    // MARK: Lines

    /// Makes the selected lines a heading of `level` (1–6), or plain paragraphs when they already
    /// are one at that level, or when `level` is 0.
    public static func heading(_ level: Int, in text: NSString, selection: NSRange) -> TextEdit {
        let lines = lineRange(for: selection, in: text)
        let original = text.substring(with: lines)
        let rows = original.components(separatedBy: "\n")
        let allAtLevel = level > 0 && rows.filter { !$0.isEmpty }.allSatisfy { headingLevel(of: $0) == level }
        let changed = rows.map { row -> String in
            guard !row.isEmpty else { return row }
            let stripped = stripHeading(row)
            return allAtLevel || level == 0 ? stripped : String(repeating: "#", count: min(level, 6)) + " " + stripped
        }
        return lineEdit(lines, original: original, rows: rows, changed: changed, selection: selection)
    }

    /// Toggles a list or quote marker at the start of each selected line. Numbered lines count up from 1.
    public static func toggle(_ prefix: LinePrefix, in text: NSString, selection: NSRange) -> TextEdit {
        let lines = lineRange(for: selection, in: text)
        let original = text.substring(with: lines)
        let rows = original.components(separatedBy: "\n")
        let content = rows.filter { !$0.isEmpty }
        let allHave = !content.isEmpty && content.allSatisfy { existingPrefix(of: $0) == prefix }
        var number = 0
        let changed = rows.map { row -> String in
            if row.isEmpty { return row }
            let bare = stripListOrQuote(row)
            if allHave { return bare }
            number += 1
            switch prefix {
            case .bullet: return "- " + bare
            case .numbered: return "\(number). " + bare
            case .quote: return "> " + bare
            }
        }
        return lineEdit(lines, original: original, rows: rows, changed: changed, selection: selection)
    }

    // MARK: Blocks

    /// A block on a paragraph of its own at the selection (replacing it), with the blank lines it
    /// needs, and the cursor after it. `select` picks a part of the block to select instead, such as
    /// a placeholder to type over.
    public static func insertBlock(_ block: String, in text: NSString, selection: NSRange, select: String? = nil) -> TextEdit {
        let before = text.substring(to: selection.location)
        let after = text.substring(from: NSMaxRange(selection))
        let padded = MarkdownEditorProxy.padded(block, before: before, after: after)
        let blockStart = selection.location + (padded as NSString).range(of: block).location
        var cursor = NSRange(location: blockStart + (block as NSString).length, length: 0)
        if let select, let found = Optional((block as NSString).range(of: select)), found.location != NSNotFound {
            cursor = NSRange(location: blockStart + found.location, length: found.length)
        }
        return TextEdit(range: selection, replacement: padded, selection: cursor)
    }

    /// The divider: the site draws `---` as ". . .".
    public static let divider = "---"

    /// A pull quote around the selected text, or a placeholder to type over.
    public static func pullQuote(in text: NSString, selection: NSRange) -> TextEdit {
        if selection.length > 0 { return toggle(.quote, in: text, selection: selection) }
        return insertBlock("> Pull quote", in: text, selection: selection, select: "Pull quote")
    }

    // MARK: Pasting links

    /// A pasted string that's one web address and nothing else, such as `https://example.com/a`.
    public static func webURL(in pasted: String) -> URL? {
        let trimmed = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace),
              let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host() != nil else { return nil }
        return url
    }

    // MARK: Helpers

    /// The whole lines the selection touches, without the last line's newline, so an edit never joins lines.
    static func lineRange(for selection: NSRange, in text: NSString) -> NSRange {
        var range = text.lineRange(for: selection)
        if range.length > 0, text.character(at: NSMaxRange(range) - 1) == 0x0A { range.length -= 1 }
        return range
    }

    private static func lineEdit(_ lines: NSRange, original: String, rows: [String], changed: [String], selection: NSRange) -> TextEdit {
        let replacement = changed.joined(separator: "\n")
        let newLength = (replacement as NSString).length
        // One line: keep the cursor on the same text. More: select the lines.
        if rows.count == 1, selection.length == 0 {
            let delta = newLength - (original as NSString).length
            let location = max(lines.location, min(selection.location + delta, lines.location + newLength))
            return TextEdit(range: lines, replacement: replacement, selection: NSRange(location: location, length: 0))
        }
        return TextEdit(range: lines, replacement: replacement, selection: NSRange(location: lines.location, length: newLength))
    }

    static func headingLevel(of line: String) -> Int {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return 0 }
        return hashes
    }

    private static func stripHeading(_ line: String) -> String {
        let level = headingLevel(of: line)
        return level == 0 ? line : String(line.dropFirst(level + 1))
    }

    private static func existingPrefix(of line: String) -> LinePrefix? {
        if line.hasPrefix("- ") || line.hasPrefix("* ") { return .bullet }
        if line.hasPrefix("> ") || line == ">" { return .quote }
        if line.firstMatch(of: #/^\d+\. /#) != nil { return .numbered }
        return nil
    }

    private static func stripListOrQuote(_ line: String) -> String {
        if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("> ") { return String(line.dropFirst(2)) }
        if line == ">" { return "" }
        if let match = line.firstMatch(of: #/^\d+\. /#) { return String(line[match.range.upperBound...]) }
        return line
    }

    private static func wordRange(at location: Int, in text: NSString) -> NSRange? {
        func isWordChar(_ i: Int) -> Bool {
            guard i >= 0, i < text.length, let scalar = UnicodeScalar(text.character(at: i)) else { return false }
            return CharacterSet.alphanumerics.contains(scalar) || scalar == "'"
        }
        // Only strictly inside a word: at its end, ⌘B starts a new bold run instead.
        guard isWordChar(location - 1), isWordChar(location) else { return nil }
        var start = location, end = location
        while isWordChar(start - 1) { start -= 1 }
        while isWordChar(end) { end += 1 }
        return NSRange(location: start, length: end - start)
    }

    /// `*` inside `**`: a selection inside `**word**` isn't wrapped in `_`, so nothing to check.
    /// For `_`, a selection inside `__word__` would read as italic inside bold-underscore; leave it.
    private static func isBoldItalicAmbiguous(_ text: NSString, selection: NSRange) -> Bool {
        guard selection.location >= 2, NSMaxRange(selection) + 2 <= text.length else { return false }
        return text.substring(with: NSRange(location: selection.location - 2, length: 2)) == "__"
            && text.substring(with: NSRange(location: NSMaxRange(selection), length: 2)) == "__"
    }

    /// True when the selection's own markers are part of a longer run, such as `***` for `**`.
    private static func isLonger(_ marker: String, at selection: NSRange, in text: NSString) -> Bool {
        let first = (marker as NSString).character(at: 0)
        let before = selection.location > 0 ? text.character(at: selection.location - 1) : nil
        let after = NSMaxRange(selection) < text.length ? text.character(at: NSMaxRange(selection)) : nil
        return before == first || after == first
    }
}
