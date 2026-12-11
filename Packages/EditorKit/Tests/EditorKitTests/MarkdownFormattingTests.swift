import Foundation
import Testing
@testable import EditorKit

@Suite("Formatting")
struct MarkdownFormattingTests {
    /// The text after the edit, with the selection marked as `[` … `]` (or `|` for a cursor).
    func run(_ text: String, _ selection: NSRange, _ edit: (NSString, NSRange) -> TextEdit) -> String {
        let change = edit(text as NSString, selection)
        let result = change.applied(to: text) as NSString
        let s = change.selection
        if s.length == 0 { return result.replacingCharacters(in: NSRange(location: s.location, length: 0), with: "|") }
        let marked = result.replacingCharacters(in: NSRange(location: NSMaxRange(s), length: 0), with: "]") as NSString
        return marked.replacingCharacters(in: NSRange(location: s.location, length: 0), with: "[")
    }

    func range(of part: String, in text: String) -> NSRange { (text as NSString).range(of: part) }

    @Test func boldWrapsAndUnwraps() {
        let text = "A great swim today."
        #expect(run(text, range(of: "great", in: text)) { MarkdownFormatting.toggle(.bold, in: $0, selection: $1) }
            == "A **[great]** swim today.")
        let bold = "A **great** swim today."
        // Selected inside the markers, or with them.
        #expect(run(bold, range(of: "great", in: bold)) { MarkdownFormatting.toggle(.bold, in: $0, selection: $1) }
            == "A [great] swim today.")
        #expect(run(bold, range(of: "**great**", in: bold)) { MarkdownFormatting.toggle(.bold, in: $0, selection: $1) }
            == "A [great] swim today.")
    }

    @Test func italicUsesUnderscoresLikeTheSite() {
        let text = "Ninja edit"
        #expect(run(text, NSRange(location: 0, length: 10)) { MarkdownFormatting.toggle(.italic, in: $0, selection: $1) }
            == "_[Ninja edit]_")
    }

    @Test func cursorInsideAWordWrapsTheWord() {
        let text = "A great swim."
        #expect(run(text, NSRange(location: 4, length: 0)) { MarkdownFormatting.toggle(.bold, in: $0, selection: $1) }
            == "A **[great]** swim.")
        // At the end of a word: an empty pair to type into.
        #expect(run(text, NSRange(location: 7, length: 0)) { MarkdownFormatting.toggle(.bold, in: $0, selection: $1) }
            == "A great**|** swim.")
    }

    @Test func links() {
        let text = "Read the recap."
        let recap = range(of: "recap", in: text)
        #expect(run(text, recap) { MarkdownFormatting.link(in: $0, selection: $1, url: "https://tomarra.com") }
            == "Read the [recap](https://tomarra.com)|.")
        #expect(run(text, recap) { MarkdownFormatting.link(in: $0, selection: $1, url: nil) } == "Read the [recap](|).")
        #expect(run(text, NSRange(location: 9, length: 0)) { MarkdownFormatting.link(in: $0, selection: $1, url: "https://a.com") }
            == "Read the [|](https://a.com)recap.")
        let linked = "Read the [recap](https://a.com)."
        #expect(run(linked, range(of: "[recap](https://a.com)", in: linked)) { MarkdownFormatting.link(in: $0, selection: $1, url: nil) }
            == "Read the [recap].")
    }

    @Test func headingsToggleAndChangeLevel() {
        let text = "Intro\nRace Day\nEnd"
        let cursor = NSRange(location: 8, length: 0)
        #expect(run(text, cursor) { MarkdownFormatting.heading(2, in: $0, selection: $1) } == "Intro\n## Ra|ce Day\nEnd")
        let h2 = "Intro\n## Race Day\nEnd"
        #expect(run(h2, NSRange(location: 11, length: 0)) { MarkdownFormatting.heading(2, in: $0, selection: $1) } == "Intro\nRa|ce Day\nEnd")
        #expect(run(h2, NSRange(location: 11, length: 0)) { MarkdownFormatting.heading(1, in: $0, selection: $1) } == "Intro\n# Ra|ce Day\nEnd")
        #expect(run(h2, NSRange(location: 11, length: 0)) { MarkdownFormatting.heading(0, in: $0, selection: $1) } == "Intro\nRa|ce Day\nEnd")
    }

    @Test func listsAndQuotesToggleOverLines() {
        let text = "Swim\nBike\nRun"
        let all = NSRange(location: 0, length: (text as NSString).length)
        #expect(run(text, all) { MarkdownFormatting.toggle(.bullet, in: $0, selection: $1) } == "[- Swim\n- Bike\n- Run]")
        #expect(run(text, all) { MarkdownFormatting.toggle(.numbered, in: $0, selection: $1) } == "[1. Swim\n2. Bike\n3. Run]")
        let listed = "- Swim\n- Bike\n- Run"
        #expect(run(listed, NSRange(location: 0, length: (listed as NSString).length)) {
            MarkdownFormatting.toggle(.bullet, in: $0, selection: $1)
        } == "[Swim\nBike\nRun]")
        // Bullets to numbers in one step.
        #expect(run(listed, NSRange(location: 0, length: (listed as NSString).length)) {
            MarkdownFormatting.toggle(.numbered, in: $0, selection: $1)
        } == "[1. Swim\n2. Bike\n3. Run]")
        #expect(run("One line", NSRange(location: 3, length: 0)) { MarkdownFormatting.toggle(.quote, in: $0, selection: $1) }
            == "> One| line")
    }

    @Test func lineEditsNeverJoinLines() {
        let text = "Swim\nBike\n"
        // Selecting a whole line with its newline keeps the newline.
        #expect(run(text, NSRange(location: 0, length: 5)) { MarkdownFormatting.toggle(.bullet, in: $0, selection: $1) } == "[- Swim]\nBike\n")
    }

    @Test func blocksGetTheirOwnParagraph() {
        let text = "First.\nSecond."
        #expect(run(text, NSRange(location: 6, length: 0)) { MarkdownFormatting.insertBlock(MarkdownFormatting.divider, in: $0, selection: $1) }
            == "First.\n\n---|\n\nSecond.")
        #expect(run("Text.", NSRange(location: 5, length: 0)) { MarkdownFormatting.pullQuote(in: $0, selection: $1) }
            == "Text.\n\n> [Pull quote]\n")
    }

    @Test func webAddresses() {
        #expect(MarkdownFormatting.webURL(in: " https://tomarra.com/2026/a.html\n") != nil)
        #expect(MarkdownFormatting.webURL(in: "http://a.com") != nil)
        #expect(MarkdownFormatting.webURL(in: "see https://a.com") == nil)
        #expect(MarkdownFormatting.webURL(in: "mailto:me@a.com") == nil)
        #expect(MarkdownFormatting.webURL(in: "tomarra.com") == nil)
    }

    @Test func pastingAnAddressOverTextMakesALink() {
        let text = "---\ntitle: A\n---\n\nRead the recap."
        let recap = range(of: "recap", in: text)
        let edit = TextEditing.linkEdit(pasting: "https://a.com", over: recap, in: text as NSString)
        #expect(edit?.applied(to: text).hasSuffix("Read the [recap](https://a.com).") == true)
        // Not with nothing selected, not in the front matter, not for plain text.
        #expect(TextEditing.linkEdit(pasting: "https://a.com", over: NSRange(location: 20, length: 0), in: text as NSString) == nil)
        #expect(TextEditing.linkEdit(pasting: "https://a.com", over: range(of: "A", in: text), in: text as NSString) == nil)
        #expect(TextEditing.linkEdit(pasting: "hello", over: recap, in: text as NSString) == nil)
    }
}

@Suite("Write mode")
struct WriteModeTests {
    static let post = "---\nlayout: post\ntitle: A\n---\n\nFirst paragraph\nstill first.\n\n## Heading\n\n![Kim]({{site.baseurl}}/images/posts/2025_Kim.webp)\n_Kim at the start_\n"

    @Test func activeBlockIsTheParagraphAroundTheCursor() {
        let text = Self.post as NSString
        let inFirst = text.range(of: "still")
        let block = WriteStyler.activeBlock(for: NSRange(location: inFirst.location, length: 0), in: text)
        #expect(block.map { text.substring(with: $0) } == "First paragraph\nstill first.\n")
        // The image and its caption are one block.
        let image = text.range(of: "![Kim]")
        let imageBlock = WriteStyler.activeBlock(for: NSRange(location: image.location + 3, length: 0), in: text)
        #expect(imageBlock.map { text.substring(with: $0) }?.hasSuffix("_Kim at the start_\n") == true)
        // Never the front matter.
        #expect(WriteStyler.activeBlock(for: NSRange(location: 5, length: 0), in: text) == nil)
    }

    @Test func cardsForImagesAndPairs() {
        let card = WriteStyler.card(forImage: "![Kim before the race]({{site.baseurl}}/images/posts/2025_Kim.webp)")
        #expect(card?.filenames == ["2025_Kim.webp"])
        #expect(card?.alts == ["Kim before the race"])
        let pair = """
        <div class="image-pair">
          <figure>
            <img class="image-pair-img" src="{{site.baseurl}}/images/posts/a.webp" alt="A">
            <em>Caption A</em>
          </figure>
          <figure>
            <img class="image-pair-img" src="{{site.baseurl}}/images/posts/b.webp" alt="B">
          </figure>
        </div>
        """
        let pairCard = WriteStyler.card(forPair: pair)
        #expect(pairCard?.filenames == ["a.webp", "b.webp"])
        #expect(pairCard?.alts == ["A", "B"])
        #expect(WriteStyler.card(forPair: "<div>other</div>") == nil)
    }

    @Test func stylingNeverChangesTheCharacters() {
        let storage = NSMutableAttributedString(string: Self.post)
        WriteStyler.apply(to: storage, tokens: MarkdownHighlighter.tokens(in: Self.post), fontSize: 14, flagged: [], active: nil)
        #expect(storage.string == Self.post)
        // The front matter and the image line are hidden; the heading text isn't.
        let text = Self.post as NSString
        let hiddenFontSize = { (location: Int) in
            (storage.attribute(.font, at: location, effectiveRange: nil) as? PlatformFont)?.pointSize ?? 0
        }
        #expect(hiddenFontSize(text.range(of: "layout").location) < 1)
        #expect(hiddenFontSize(text.range(of: "{{site").location) < 1)
        #expect(hiddenFontSize(text.range(of: "Heading").location) > 14)
        #expect(storage.attribute(.imageCard, at: text.range(of: "![Kim]").location, effectiveRange: nil) is ImageCard)
    }

    @Test func markersShowOnlyInTheActiveBlock() {
        let text = "Some **bold** words.\n\nOther."
        let ns = text as NSString
        let storage = NSMutableAttributedString(string: text)
        let tokens = MarkdownHighlighter.tokens(in: text)
        let size = { (location: Int) in (storage.attribute(.font, at: location, effectiveRange: nil) as? PlatformFont)?.pointSize ?? 0 }
        WriteStyler.apply(to: storage, tokens: tokens, fontSize: 14, flagged: [], active: WriteStyler.activeBlock(for: ns.range(of: "Other"), in: ns))
        #expect(size(ns.range(of: "**").location) < 1)
        WriteStyler.apply(to: storage, tokens: tokens, fontSize: 14, flagged: [], active: WriteStyler.activeBlock(for: ns.range(of: "bold"), in: ns))
        #expect(size(ns.range(of: "**").location) > 1)
    }

    @Test func crlfFrontMatterKeepsBodyStartAndBlocksTypingInFrontMatter() {
        let crlf = "---\r\nlayout: post\r\n---\r\n\r\nBody.\r\n" as NSString
        let bodyStart = MarkdownEditorProxy.bodyStart(in: crlf)
        #expect(bodyStart == ("---\r\nlayout: post\r\n---\r\n" as NSString).length)
        #expect(!MarkdownEditorProxy.isTypingAllowed(in: NSRange(location: 5, length: 0), of: crlf))
        #expect(MarkdownEditorProxy.isTypingAllowed(in: NSRange(location: bodyStart, length: 0), of: crlf))
    }

    @Test func activeImageLineKeepsAltTextUndimmed() {
        let text = "![Kim]({{site.baseurl}}/images/posts/2025_Kim.webp)\n"
        let ns = text as NSString
        let storage = NSMutableAttributedString(string: text)
        let tokens = MarkdownHighlighter.tokens(in: text)
        let active = WriteStyler.activeBlock(for: ns.range(of: "Kim"), in: ns)
        WriteStyler.apply(to: storage, tokens: tokens, fontSize: 14, flagged: [], active: active)
        let altColor = storage.attribute(.foregroundColor, at: ns.range(of: "Kim").location, effectiveRange: nil) as? PlatformColor
        let markerColor = storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? PlatformColor
        #expect(altColor == PlatformColor.labelColorCompat)
        #expect(markerColor == PlatformColor.tertiaryLabelColorCompat)
    }
}
