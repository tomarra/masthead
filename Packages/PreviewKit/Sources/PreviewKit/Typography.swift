import Foundation

/// kramdown's typographic conversions, so the preview's quotes and dashes match the live site.
enum Typography {
    static func smarten(_ text: String) -> String {
        var out = text
            .replacingOccurrences(of: "---", with: "—")
            .replacingOccurrences(of: "--", with: "–")
            .replacingOccurrences(of: "...", with: "…")
            .replacingOccurrences(of: "<<", with: "«")
            .replacingOccurrences(of: ">>", with: "»")
        out = quotes(out)
        return out
    }

    /// Straight quotes to curly: opening after whitespace, an opening bracket or the start;
    /// closing (and apostrophes) everywhere else.
    private static func quotes(_ text: String) -> String {
        guard text.contains("'") || text.contains("\"") else { return text }
        var out = ""
        var previous: Character?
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
