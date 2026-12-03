import Foundation

/// The site's spelling dictionary, `.vscode/cspell.json`. Words are lowercase and kept in order.
///
/// Edits are textual: adding a word inserts one line and leaves every other byte alone, so the
/// commit's diff is one line, like an edit by hand.
public struct CSpellDictionary: Sendable, Equatable {
    public static let path = ".vscode/cspell.json"

    public let text: String
    public let words: [String]

    public init(text: String) throws {
        struct File: Decodable { let words: [String]? }
        self.text = text
        words = try JSONDecoder().decode(File.self, from: Data(text.utf8)).words ?? []
    }

    public func contains(_ word: String) -> Bool {
        let lowered = word.lowercased()
        return words.contains { $0.lowercased() == lowered }
    }

    // MARK: Rules

    /// Why a word can't go in the dictionary.
    public enum Problem: Error, Equatable, Sendable, LocalizedError {
        case empty
        /// Spaces: cspell matches single words.
        case severalWords
        /// Something other than letters, digits, an apostrophe or a hyphen.
        case invalidCharacters(String)
        /// Already in the list, in any case.
        case alreadyThere(String)
        /// Not in the list, for a removal.
        case notThere(String)
        /// The `words` array isn't one entry per line, so a textual edit isn't safe.
        case unsupportedLayout

        public var errorDescription: String? {
            switch self {
            case .empty: "Type a word."
            case .severalWords: "Add one word at a time."
            case .invalidCharacters(let characters): "Words can't contain \(characters)."
            case .alreadyThere(let word): "“\(word)” is already in the dictionary."
            case .notThere(let word): "“\(word)” isn't in the dictionary."
            case .unsupportedLayout: "\(CSpellDictionary.path) doesn't list one word per line, so Masthead won't edit it."
            }
        }
    }

    /// A typed word as it would be stored: trimmed and lowercase. Throws when it isn't a single word
    /// of letters, digits, apostrophes and hyphens. Doesn't check whether it's already there.
    public static func normalized(_ input: String) throws(Problem) -> String {
        let word = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !word.isEmpty else { throw .empty }
        guard !word.contains(where: \.isWhitespace) else { throw .severalWords }
        let invalid = word.filter { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "-") }
        guard invalid.isEmpty else { throw .invalidCharacters(String(Array(Set(invalid)).sorted())) }
        return word
    }

    /// Words that break the lowercase rule (a few predate it).
    public var notLowercase: [String] { words.filter { $0 != $0.lowercased() } }

    // MARK: Edits

    /// The file with `word` added in lowercase, in alphabetical position. Nil when it's already there
    /// (in any case), isn't a valid word, or the `words` array can't be found.
    public func adding(_ word: String) -> String? {
        try? add(word)
    }

    /// The file with `word` added, lowercase, before the first entry that sorts after it (ignoring case,
    /// as the file does). Every other line is left byte for byte, so the diff is one line; adding after the
    /// last entry also gives that entry its comma.
    public func add(_ input: String) throws(Problem) -> String {
        let word = try Self.normalized(input)
        guard !contains(word) else { throw .alreadyThere(word) }
        var layout = try layout()
        let line = "\(layout.indent)\(Self.quoted(word))"
        if let before = layout.entries.first(where: { layout.value($0).lowercased() > word }) {
            layout.lines.insert(line + ",", at: before)
        } else if let last = layout.entries.last {
            if !layout.lines[last].hasSuffix(",") { layout.lines[last] += "," }
            layout.lines.insert(line, at: last + 1)
        } else {
            layout.lines.insert(line, at: layout.close)
        }
        return layout.text
    }

    /// The file without `word` (matched ignoring case). Removing the last entry also drops the comma
    /// from the one before it, so the JSON stays valid.
    public func remove(_ input: String) throws(Problem) -> String {
        let word = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !word.isEmpty else { throw .empty }
        var layout = try layout()
        guard let index = layout.entries.first(where: { layout.value($0).lowercased() == word }) else { throw .notThere(word) }
        let wasLast = index == layout.entries.last
        layout.lines.remove(at: index)
        if wasLast, let previous = layout.entries.last(where: { $0 < index }), layout.lines[previous].hasSuffix(",") {
            layout.lines[previous].removeLast()
        }
        return layout.text
    }

    /// The file with `word`'s entry rewritten in lowercase, in place: a one-line diff, since the list
    /// sorts ignoring case.
    public func lowercasing(_ input: String) throws(Problem) -> String {
        let word = input.lowercased()
        var layout = try layout()
        guard let index = layout.entries.first(where: { layout.value($0).lowercased() == word }) else { throw .notThere(word) }
        let current = layout.value(index)
        guard current != word else { return text }
        let line = layout.lines[index]
        guard let range = line.range(of: Self.quoted(current)) else { throw .unsupportedLayout }
        layout.lines[index] = line.replacingCharacters(in: range, with: Self.quoted(word))
        return layout.text
    }

    // MARK: Layout

    /// The file as lines, with the `words` entries located: one quoted word per line between
    /// `"words": [` and the line starting with `]`.
    private struct Layout {
        var lines: [String]
        let close: Int
        let entries: [Int]
        let indent: String

        func value(_ index: Int) -> String {
            lines[index].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: ",\""))
        }

        var text: String { lines.joined(separator: "\n") }
    }

    private func layout() throws(Problem) -> Layout {
        let lines = text.components(separatedBy: "\n")
        guard let open = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("\"words\"") }),
              lines[open].hasSuffix("["),
              let close = lines[(open + 1)...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("]") })
        else { throw .unsupportedLayout }
        let entries = Array((open + 1)..<close)
        // Exactly one quoted string per entry line; anything else (two per line, comments) isn't ours to edit.
        guard entries.count == words.count,
              entries.allSatisfy({ lines[$0].trimmingCharacters(in: .whitespaces).firstMatch(of: /^"[^"\\]*",?$/) != nil })
        else { throw .unsupportedLayout }
        let indent = entries.first.map { String(lines[$0].prefix { $0 == " " || $0 == "\t" }) } ?? "    "
        return Layout(lines: lines, close: close, entries: entries, indent: indent)
    }

    private static func quoted(_ word: String) -> String {
        (try? String(decoding: JSONEncoder().encode(word), as: UTF8.self)) ?? "\"\(word)\""
    }
}

/// One word cspell flagged, parsed from a check annotation such as `Unknown word (Runna)` or
/// `Misspelled word (certianly) Suggestions: (certainly*)`.
public struct SpellingIssue: Hashable, Sendable {
    public let word: String
    public let suggestions: [String]

    public init(word: String, suggestions: [String] = []) {
        self.word = word
        self.suggestions = suggestions
    }

    public init?(annotation message: String) {
        guard let match = message.firstMatch(of: /^(?:Unknown|Misspelled|Forbidden) word \(([^)]+)\)(?:\s*Suggestions:\s*\((.*)\))?/) else {
            return nil
        }
        word = String(match.output.1)
        suggestions = match.output.2.map {
            $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "*")) }
                .filter { !$0.isEmpty }
        } ?? []
    }
}
