import Foundation

/// URL slugs in the site's style: the title's words, as typed, joined with hyphens.
///
/// `2026 Happy Valley 70.3 Race Recap` → `2026-Happy-Valley-70.3-Race-Recap`,
/// `Let's Try This Again` → `Lets-Try-This-Again`.
public enum Slug {
    public static func make(from title: String) -> String {
        words(in: title).joined(separator: "-")
    }

    /// Notes have no title, so their slug is the first five words of the text.
    public static func make(fromNoteText text: String, wordLimit: Int = 5) -> String {
        words(in: text).prefix(wordLimit).joined(separator: "-")
    }

    /// A note's slug: its first five words, or the time (`1432`) when it starts with an image or HTML
    /// (an image pair) or has no words yet.
    public static func make(forNote body: String, createdAt: Date, in timeZone: TimeZone = PostDate.siteTimeZone) -> String {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("![") || trimmed.hasPrefix("<") { return make(fromTime: createdAt, in: timeZone) }
        let words = make(fromNoteText: trimmed)
        return words.isEmpty ? make(fromTime: createdAt, in: timeZone) : words
    }

    /// Fallback note slug when a note starts with an image: the time, such as `1432`.
    public static func make(fromTime date: Date, in timeZone: TimeZone = PostDate.siteTimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d%02d", c.hour!, c.minute!)
    }

    /// True when a slug is safe in a filename and URL. Underscores are allowed because older posts use them.
    public static func isValid(_ slug: String) -> Bool {
        !slug.isEmpty && !slug.hasPrefix("-") && !slug.hasSuffix("-") && !slug.contains("--")
            && slug.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._")

    static func words(in text: String) -> [String] {
        // Fold to ASCII (é → e, ß → ss, Æ → AE, Ø → O, Ł → L) so the slug keeps every letter it can.
        let folded = text.applyingTransform(StringTransform("Any-Latin; Latin-ASCII"), reverse: false) ?? text
        let chars = Array(folded)
        var words: [String] = []
        var word = ""
        for (i, ch) in chars.enumerated() {
            if ch.isASCII && (ch.isLetter || ch.isNumber) {
                word.append(ch)
            } else if ch == ".", let prev = word.last, prev.isNumber,
                      i + 1 < chars.count, chars[i + 1].isASCII, chars[i + 1].isNumber {
                word.append(ch)  // keep decimals: 70.3
            } else if ch.isWhitespace || ch == "-" || ch == "–" || ch == "—" || ch == "/" || ch == "_" {
                if !word.isEmpty { words.append(word) }
                word = ""
            }
            // Anything else (apostrophes, punctuation) is dropped without splitting the word.
        }
        if !word.isEmpty { words.append(word) }
        return words
    }
}
