import Foundation
import Testing
@testable import EditorKit

@Suite("Markdown highlighting")
struct MarkdownHighlighterTests {
    static let post = """
    ---
    layout: post
    title: Café “Recap” 🏊
    tags: triathlon
    ---

    ## Race Morning 🌅

    My **stomach** was _doing_ more [talking](https://example.com/x) than `usual`.

    ![Pre-race]({{site.baseurl}}/images/posts/x.webp)
    _Setting up T1_

    - one
    - two

    > quoted

    <div class="image-pair">
    </div>
    """

    /// The text a token covers.
    static func covered(_ kind: MarkdownHighlighter.Kind, in text: String = post) -> [String] {
        let ns = text as NSString
        return MarkdownHighlighter.tokens(in: text).filter { $0.kind == kind }.map { ns.substring(with: $0.range) }
    }

    @Test("Front matter is one block, and its keys are marked")
    func frontMatter() {
        #expect(Self.covered(.frontMatter) == ["---\nlayout: post\ntitle: Café “Recap” 🏊\ntags: triathlon\n---"])
        #expect(Self.covered(.frontMatterKey) == ["layout", "title", "tags"])
    }

    @Test("Body ranges land on the right characters after emoji and accents")
    func bodyRanges() {
        #expect(Self.covered(.heading) == ["## Race Morning 🌅"])
        #expect(Self.covered(.strong) == ["**stomach**"])
        #expect(Self.covered(.emphasis) == ["_doing_", "_Setting up T1_"])
        #expect(Self.covered(.link) == ["[talking](https://example.com/x)"])
        #expect(Self.covered(.linkDestination).contains("(https://example.com/x)"))
        #expect(Self.covered(.code) == ["`usual`"])
        #expect(Self.covered(.image) == ["![Pre-race]({{site.baseurl}}/images/posts/x.webp)"])
        #expect(Self.covered(.liquid) == ["{{site.baseurl}}"])
        #expect(Self.covered(.listMarker) == ["-", "-"])
        #expect(Self.covered(.quote) == ["> quoted"])
        #expect(Self.covered(.html).first?.hasPrefix("<div class=\"image-pair\">") == true)
    }

    @Test("Delimiters are marked as syntax")
    func syntax() {
        let syntax = Self.covered(.syntax)
        #expect(syntax.contains("## "))
        #expect(syntax.filter { $0 == "**" }.count == 2)
        #expect(syntax.filter { $0 == "_" }.count == 4)
    }

    @Test("Text without front matter starts at line one")
    func noFrontMatter() {
        #expect(Self.covered(.heading, in: "# Hi\n\ntext") == ["# Hi"])
        #expect(Self.covered(.frontMatter, in: "# Hi\n---\n") == [])
    }

    @Test("Styling never changes the text")
    func styling() {
        let styled = MarkdownStyler.style(Self.post)
        #expect(styled.string == Self.post)
    }

    @Test("Restyling in place after an edit matches styling from scratch")
    func restyleInPlace() {
        let text = NSMutableAttributedString(attributedString: MarkdownStyler.style("Plain words"))
        text.replaceCharacters(in: NSRange(location: 0, length: 0), with: "## ")
        MarkdownStyler.apply(to: text)
        #expect(text.string == "## Plain words")
        #expect(text.isEqual(to: MarkdownStyler.style("## Plain words")))
    }

    @Test("Every token stays inside the text", arguments: [
        "", "---\n", "---\n---\n", "**", "[a](", "```\nunterminated", "\r\n# CRLF\r\n", "🏊‍♂️ **x**",
    ])
    func bounds(_ text: String) {
        let length = (text as NSString).length
        for token in MarkdownHighlighter.tokens(in: text) {
            #expect(token.range.location >= 0 && NSMaxRange(token.range) <= length, "\(token)")
        }
    }
}

@Suite("Inserting a block at the cursor")
struct InsertBlockTests {
    @Test("A block gets just the blank lines it needs to be its own paragraph")
    @MainActor
    func padding() {
        let block = "![a](/images/posts/a.webp)"
        #expect(MarkdownEditorProxy.padded(block, before: "", after: "") == block + "\n")
        #expect(MarkdownEditorProxy.padded(block, before: "Text.", after: "") == "\n\n" + block + "\n")
        #expect(MarkdownEditorProxy.padded(block, before: "Text.\n", after: "\nMore.") == "\n" + block + "\n")
        #expect(MarkdownEditorProxy.padded(block, before: "Text.\n\n", after: "\n\nMore.") == block)
        #expect(MarkdownEditorProxy.padded(block, before: "Mid", after: "dle") == "\n\n" + block + "\n\n")
    }
}

extension InsertBlockTests {
    @Test("A cursor in the front matter, or never placed, inserts at the end")
    @MainActor
    func range() {
        let text = "---\nlayout: post\n---\n\nBody.\n" as NSString
        #expect(MarkdownEditorProxy.insertionRange(NSRange(location: 0, length: 0), in: text) == NSRange(location: text.length, length: 0))
        #expect(MarkdownEditorProxy.insertionRange(NSRange(location: 22, length: 0), in: text) == NSRange(location: 22, length: 0))
        #expect(MarkdownEditorProxy.insertionRange(NSRange(location: 3, length: 0), in: "No front matter") == NSRange(location: 3, length: 0))
        #expect(MarkdownEditorProxy.insertionRange(NSRange(location: 99, length: 0), in: text) == NSRange(location: text.length, length: 0))
    }
}

@Suite("cspell's words in the editor")
struct FlaggedWordTests {
    @Test("Only whole words are flagged, every occurrence")
    func wholeWords() {
        let text = "Nittany Lion, past Nittany's shrine; not UnNittany or Nittanyville." as NSString
        let ranges = MarkdownStyler.wordRanges(of: "Nittany", in: text)
        #expect(ranges.map(\.location) == [0, 19])
    }

    @Test("Flagged words get an underline; others don't")
    func underline() {
        let styled = MarkdownStyler.style("Hello Nittany world", fontSize: 14)
        #expect(styled.attribute(.underlineStyle, at: 6, effectiveRange: nil) == nil)
        let flagged = NSMutableAttributedString(string: "Hello Nittany world")
        MarkdownStyler.apply(to: flagged, fontSize: 14, flagged: ["Nittany"])
        #expect(flagged.attribute(.underlineStyle, at: 6, effectiveRange: nil) != nil)
        #expect(flagged.attribute(.underlineStyle, at: 0, effectiveRange: nil) == nil)
    }
}
