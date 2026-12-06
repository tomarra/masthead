import Foundation

/// kramdown's typographic conversions, so the preview's quotes and dashes match the live site.
enum Typography {
    /// `after`: the last character of text before this run in the same block, if any, so a quote
    /// right after `*emphasis*` or a link closes as kramdown's does instead of opening.
    static func smarten(_ text: String, after previous: Character? = nil) -> String {
        var out = text
            .replacingOccurrences(of: "---", with: "—")
            .replacingOccurrences(of: "--", with: "–")
            .replacingOccurrences(of: "...", with: "…")
            .replacingOccurrences(of: "<<", with: "«")
            .replacingOccurrences(of: ">>", with: "»")
        out = quotes(out, after: previous)
        return out
    }

    /// Straight quotes to curly: opening after whitespace, an opening bracket or the start;
    /// closing (and apostrophes) everywhere else.
    private static func quotes(_ text: String, after start: Character?) -> String {
        guard text.contains("'") || text.contains("\"") else { return text }
        var out = ""
        var previous = start
        for ch in text {
            let opens = previous == nil || previous!.isWhitespace || "([{–—".contains(previous!)
            switch ch {
            case "'": out.append(opens ? "‘" : "’")
            case "\"": out.append(opens ? "“" : "”")
            default: out.append(ch)
            }
            previous = ch
        }
        return out
    }
}
