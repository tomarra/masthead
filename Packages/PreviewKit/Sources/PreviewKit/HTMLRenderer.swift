import Foundation
import Markdown

/// Markdown to HTML close to what kramdown gives the live site: escaped text, raw HTML passed through,
/// images with alt text, tight lists without `<p>`, and kramdown's smart quotes and dashes.
public enum HTMLRenderer {
    public static func render(markdown: String) -> String {
        var walker = Walker()
        walker.visit(Document(parsing: markdown, options: [.disableSmartOpts]))
        return walker.result
    }
}

private struct Walker: MarkupWalker {
    var result = ""
    /// Set while inside a tight list, where paragraphs render without `<p>`.
    var tightList = false
    /// The last character of text written in the current block, for smart quotes that follow markup.
    var lastCharacter: Character?

    // MARK: Blocks

    mutating func visitBlockQuote(_ node: BlockQuote) {
        result += "<blockquote>\n"
        descendInto(node)
        result += "</blockquote>\n"
    }

    mutating func visitCodeBlock(_ node: CodeBlock) {
        let language = node.language.map { " class=\"language-\(escapeAttribute($0))\"" } ?? ""
        result += "<pre><code\(language)>\(escape(node.code))</code></pre>\n"
    }

    mutating func visitHeading(_ node: Heading) {
        lastCharacter = nil
        result += "<h\(node.level)>"
        descendInto(node)
        result += "</h\(node.level)>\n"
    }

    mutating func visitThematicBreak(_ node: ThematicBreak) {
        result += "<hr />\n"
    }

    mutating func visitHTMLBlock(_ node: HTMLBlock) {
        result += node.rawHTML
    }

    mutating func visitParagraph(_ node: Paragraph) {
        lastCharacter = nil
        if tightList && node.parent is ListItem {
            descendInto(node)
            result += "\n"
            return
        }
        result += "<p>"
        descendInto(node)
        result += "</p>\n"
    }

    mutating func visitUnorderedList(_ node: UnorderedList) {
        renderList(node, open: "<ul>\n", close: "</ul>\n")
    }

    mutating func visitOrderedList(_ node: OrderedList) {
        let start = node.startIndex == 1 ? "" : " start=\"\(node.startIndex)\""
        renderList(node, open: "<ol\(start)>\n", close: "</ol>\n")
    }

    private mutating func renderList(_ node: some ListItemContainer, open: String, close: String) {
        let outer = tightList
        tightList = Self.isTight(node)
        result += open
        descendInto(node)
        result += close
        tightList = outer
    }

    mutating func visitListItem(_ node: ListItem) {
        result += "<li>"
        descendInto(node)
        result += "</li>\n"
    }

    /// CommonMark's rule: a list is loose if a blank line separates any of its items, or any two
    /// blocks inside an item.
    static func isTight(_ list: some ListItemContainer) -> Bool {
        func gap(_ a: (any Markup)?, _ b: (any Markup)?) -> Bool {
            guard let end = a?.range?.upperBound.line, let start = b?.range?.lowerBound.line else { return false }
            return start - end > 1
        }
        let items = Array(list.listItems)
        for (a, b) in zip(items, items.dropFirst()) where gap(a.lastBlock, b) { return false }
        for item in items {
            let children = Array(item.children)
            for (a, b) in zip(children, children.dropFirst()) where gap(a, b) { return false }
        }
        return true
    }

    mutating func visitTable(_ node: Table) {
        result += "<table>\n<thead>\n<tr>\n"
        for cell in node.head.cells {
            result += "<th>"
            lastCharacter = nil
            descendInto(cell)
            result += "</th>\n"
        }
        result += "</tr>\n</thead>\n<tbody>\n"
        for row in node.body.rows {
            result += "<tr>\n"
            for cell in row.cells {
                result += "<td>"
                lastCharacter = nil
                descendInto(cell)
                result += "</td>\n"
            }
            result += "</tr>\n"
        }
        result += "</tbody>\n</table>\n"
    }

    // MARK: Inlines

    mutating func visitText(_ node: Text) {
        let text = Typography.smarten(node.string, after: lastCharacter)
        if let last = text.last { lastCharacter = last }
        result += escape(text)
    }

    mutating func visitEmphasis(_ node: Emphasis) {
        result += "<em>"
        descendInto(node)
        result += "</em>"
    }

    mutating func visitStrong(_ node: Strong) {
        result += "<strong>"
        descendInto(node)
        result += "</strong>"
    }

    mutating func visitStrikethrough(_ node: Strikethrough) {
        result += "<del>"
        descendInto(node)
        result += "</del>"
    }

    mutating func visitInlineCode(_ node: InlineCode) {
        result += "<code>\(escape(node.code))</code>"
        if let last = node.code.last { lastCharacter = last }
    }

    mutating func visitLink(_ node: Link) {
        result += "<a href=\"\(escapeAttribute(node.destination ?? ""))\""
        if let title = node.title, !title.isEmpty { result += " title=\"\(escapeAttribute(title))\"" }
        result += ">"
        descendInto(node)
        result += "</a>"
    }

    mutating func visitImage(_ node: Image) {
        result += "<img src=\"\(escapeAttribute(node.source ?? ""))\" alt=\"\(escapeAttribute(node.plainText))\""
        if let title = node.title, !title.isEmpty { result += " title=\"\(escapeAttribute(title))\"" }
        result += " />"
    }

    mutating func visitInlineHTML(_ node: InlineHTML) {
        result += node.rawHTML
    }

    mutating func visitSoftBreak(_ node: SoftBreak) {
        lastCharacter = " "
        result += "\n"
    }

    mutating func visitLineBreak(_ node: LineBreak) {
        lastCharacter = " "
        result += "<br />\n"
    }

    mutating func visitSymbolLink(_ node: SymbolLink) {
        result += "<code>\(escape(node.destination ?? ""))</code>"
    }
}

private extension ListItem {
    var lastBlock: (any Markup)? { children.reversed().first { _ in true } }
}

func escape(_ text: String) -> String {
    var out = ""
    out.reserveCapacity(text.utf8.count)
    for ch in text {
        switch ch {
        case "&": out += "&amp;"
        case "<": out += "&lt;"
        case ">": out += "&gt;"
        default: out.append(ch)
        }
    }
    return out
}

func escapeAttribute(_ text: String) -> String {
    escape(text).replacingOccurrences(of: "\"", with: "&quot;")
}
