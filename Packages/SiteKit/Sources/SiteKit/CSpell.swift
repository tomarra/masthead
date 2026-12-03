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

    /// The file with `word` added in lowercase, in alphabetical position. Nil when it's already there
    /// (in any case) or the `words` array can't be found.
    public func adding(_ word: String) -> String? {
        let word = word.lowercased()
        guard !word.isEmpty, !contains(word) else { return nil }
        var lines = text.components(separatedBy: "\n")
        guard let open = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("\"words\"") }),
              lines[open].hasSuffix("[") else { return nil }
        // Entry lines run from just after `"words": [` to the line holding `]`.
        guard let close = lines[(open + 1)...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("]") }) else { return nil }
        let entries = Array((open + 1)..<close)
        let indent = entries.first.map { String(lines[$0].prefix { $0 == " " || $0 == "\t" }) } ?? "    "
        let quoted = (try? String(decoding: JSONEncoder().encode(word), as: UTF8.self)) ?? "\"\(word)\""

        func value(_ index: Int) -> String {
            lines[index].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: ",\""))
        }
        // Insert before the first entry that sorts after the word, ignoring case like the file does.
        if let before = entries.first(where: { value($0).lowercased() > word }) {
            lines.insert("\(indent)\(quoted),", at: before)
        } else if let last = entries.last {
            if !lines[last].hasSuffix(",") { lines[last] += "," }
            lines.insert("\(indent)\(quoted)", at: last + 1)
        } else {
            lines.insert("\(indent)\(quoted)", at: close)
        }
        return lines.joined(separator: "\n")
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
