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
