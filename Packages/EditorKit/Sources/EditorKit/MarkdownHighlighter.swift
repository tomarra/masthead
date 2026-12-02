import Foundation
import Markdown

/// Finds what to color in a post's markdown, as UTF-16 ranges ready for `NSAttributedString`.
/// The text itself is never changed: this only describes it.
public enum MarkdownHighlighter {
    public enum Kind: String, Hashable, Sendable, CaseIterable {
        case frontMatter, frontMatterKey
        case heading, strong, emphasis, strikethrough
        case link, linkDestination, image
        case code, codeBlock, quote, listMarker, thematicBreak
        case html, liquid
        /// Markdown punctuation inside a styled span, such as `**` or `[`.
        case syntax
    }

    public struct Token: Hashable, Sendable {
        public let kind: Kind
        public let range: NSRange
    }

    public static func tokens(in text: String) -> [Token] {
        let lines = LineTable(text)
        var tokens: [Token] = []

        // Front matter: the `---` fenced block at the very top, which swift-markdown doesn't know.
        let bodyStartLine = frontMatterEnd(in: text)
        if let end = bodyStartLine {
            tokens.append(Token(kind: .frontMatter, range: lines.range(fromLine: 1, toEndOfLine: end)))
            for line in 2..<end {
                let lineText = lines.text(ofLine: line, in: text)
                if let colon = lineText.firstIndex(of: ":"), lineText.first?.isLetter == true {
                    let keyLength = lineText[..<colon].utf16.count
                    tokens.append(Token(kind: .frontMatterKey, range: NSRange(location: lines.utf16Start(ofLine: line), length: keyLength)))
                }
            }
        }

        let bodyLine = (bodyStartLine ?? 0) + 1
        let body = lines.text(fromLine: bodyLine, in: text)
        var walker = Walker(text: text as NSString, lines: lines, lineOffset: bodyLine - 1)
        walker.visit(Document(parsing: body, options: [.disableSmartOpts]))
        tokens += walker.tokens

        // Liquid anywhere in the body.
        let bodyStart = lines.utf16Start(ofLine: bodyLine)
        for match in text.matches(of: /\{\{.*?\}\}|\{%.*?%\}/) {
            let range = NSRange(match.range, in: text)
            if range.location >= bodyStart { tokens.append(Token(kind: .liquid, range: range)) }
        }
        return tokens
    }

    /// The 1-based line holding the closing `---`, if the text starts with front matter.
    static func frontMatterEnd(in text: String) -> Int? {
        var lineNumber = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            lineNumber += 1
            let trimmed = line.hasSuffix("\r") ? line.dropLast() : line
            if lineNumber == 1 {
                guard trimmed == "---" else { return nil }
            } else if trimmed == "---" {
                return lineNumber
            }
        }
        return nil
    }
}

/// Maps swift-markdown's (line, UTF-8 column) locations to UTF-16 offsets in the whole text.
struct LineTable {
    /// UTF-8 and UTF-16 offsets of each line's start; index 0 is line 1.
    private var utf8Starts: [Int] = [0]
    private var utf16Starts: [Int] = [0]
    private let utf8: [UInt8]
    private let total16: Int

    init(_ text: String) {
        utf8 = Array(text.utf8)
        var u16 = 0
        var u8 = 0
        for scalar in text.unicodeScalars {
            u8 += scalar.utf8.count
            u16 += scalar.utf16.count
            if scalar == "\n" {
                utf8Starts.append(u8)
                utf16Starts.append(u16)
            }
        }
        total16 = u16
    }

    var lineCount: Int { utf8Starts.count }

    func utf16Start(ofLine line: Int) -> Int {
        line - 1 < utf16Starts.count ? utf16Starts[line - 1] : total16
    }

    /// UTF-16 offset of a 1-based line and 1-based UTF-8 column.
    func utf16Offset(line: Int, column: Int) -> Int {
        guard line - 1 < utf8Starts.count else { return total16 }
        let start8 = utf8Starts[line - 1]
        let end8 = min(utf8.count, start8 + max(0, column - 1))
        let prefix = String(decoding: utf8[start8..<end8], as: UTF8.self)
        return utf16Starts[line - 1] + prefix.utf16.count
    }

    func range(fromLine first: Int, toEndOfLine last: Int) -> NSRange {
        let start = utf16Start(ofLine: first)
        let end = last < lineCount ? utf16Start(ofLine: last + 1) - 1 : total16
        return NSRange(location: start, length: max(0, end - start))
    }

    func text(ofLine line: Int, in text: String) -> String {
        let ns = text as NSString
        let r = range(fromLine: line, toEndOfLine: line)
        return ns.substring(with: r)
    }

    func text(fromLine line: Int, in text: String) -> String {
        let start = utf16Start(ofLine: line)
        return (text as NSString).substring(from: min(start, total16))
    }
}

private struct Walker: MarkupWalker {
    let text: NSString
    let lines: LineTable
    let lineOffset: Int
    var tokens: [MarkdownHighlighter.Token] = []

    init(text: NSString, lines: LineTable, lineOffset: Int) {
        self.text = text
        self.lines = lines
        self.lineOffset = lineOffset
    }

    func nsRange(_ markup: any Markup) -> NSRange? {
        guard let r = markup.range else { return nil }
        let start = lines.utf16Offset(line: r.lowerBound.line + lineOffset, column: r.lowerBound.column)
        let end = lines.utf16Offset(line: r.upperBound.line + lineOffset, column: r.upperBound.column)
        return end > start ? NSRange(location: start, length: end - start) : nil
    }

    mutating func add(_ kind: MarkdownHighlighter.Kind, _ markup: any Markup, delimiter: Int = 0) {
        guard let range = nsRange(markup) else { return }
        tokens.append(.init(kind: kind, range: range))
        if delimiter > 0, range.length > 2 * delimiter {
            tokens.append(.init(kind: .syntax, range: NSRange(location: range.location, length: delimiter)))
            tokens.append(.init(kind: .syntax, range: NSRange(location: NSMaxRange(range) - delimiter, length: delimiter)))
        }
    }

    mutating func visitHeading(_ node: Heading) {
        add(.heading, node)
        if let range = nsRange(node) {
            tokens.append(.init(kind: .syntax, range: NSRange(location: range.location, length: min(range.length, node.level + 1))))
        }
        descendInto(node)
    }

    mutating func visitStrong(_ node: Strong) { add(.strong, node, delimiter: 2); descendInto(node) }
    mutating func visitEmphasis(_ node: Emphasis) { add(.emphasis, node, delimiter: 1); descendInto(node) }
    mutating func visitStrikethrough(_ node: Strikethrough) { add(.strikethrough, node, delimiter: 2); descendInto(node) }
    mutating func visitInlineCode(_ node: InlineCode) { add(.code, node) }
    mutating func visitCodeBlock(_ node: CodeBlock) { add(.codeBlock, node) }
    mutating func visitHTMLBlock(_ node: HTMLBlock) { add(.html, node) }
    mutating func visitInlineHTML(_ node: InlineHTML) { add(.html, node) }
    mutating func visitThematicBreak(_ node: ThematicBreak) { add(.thematicBreak, node) }

    mutating func visitBlockQuote(_ node: BlockQuote) {
        add(.quote, node)
        descendInto(node)
    }

    mutating func visitLink(_ node: Link) {
        add(.link, node)
        markDestination(of: node, text: node.plainText)
        descendInto(node)
    }

    mutating func visitImage(_ node: Image) {
        add(.image, node)
        markDestination(of: node, text: node.plainText)
    }

    /// The `(…)` part after `[text]`, dimmed as a destination.
    mutating func markDestination(of node: any Markup, text: String) {
        guard let range = nsRange(node), let source = sourceText(node),
              let split = source.range(of: "](", options: .backwards)
        else { return }
        let offset = source[..<split.upperBound].utf16.count - 1
        let length = range.length - offset
        if length > 0 { tokens.append(.init(kind: .linkDestination, range: NSRange(location: range.location + offset, length: length))) }
    }

    mutating func visitListItem(_ node: ListItem) {
        if let range = nsRange(node), let source = sourceText(node) {
            let marker = source.prefix { !$0.isWhitespace }
            tokens.append(.init(kind: .listMarker, range: NSRange(location: range.location, length: marker.utf16.count)))
        }
        descendInto(node)
    }

    /// The node's own characters, exactly as written.
    func sourceText(_ node: any Markup) -> String? {
        nsRange(node).map { text.substring(with: $0) }
    }
}
