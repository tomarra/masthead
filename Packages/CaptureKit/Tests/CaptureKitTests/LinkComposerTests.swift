import Foundation
import Testing
@testable import CaptureKit

@Suite("Link composer")
struct LinkComposerTests {
    static let page = URL(string: "https://www.example.com/2026/12/a-page.html")!

    @Test("Safari's page title, URL and selection prefill a link post")
    func safari() {
        let composer = LinkComposer(SharedLinkInput(
            urls: [Self.page], titles: ["  A Page\nAbout Things ", "Other"], texts: ["Quoted line one.\nLine two."]
        ))
        #expect(composer.title == "A Page About Things")
        #expect(composer.linkURL == Self.page.absoluteString)
        #expect(composer.commentary == "> Quoted line one.\n> Line two.\n\n")
        #expect(composer.tags == "")
        #expect(composer.canSave)
    }

    @Test("With no title, the host stands in, without www")
    func hostFallback() {
        #expect(LinkComposer(SharedLinkInput(urls: [Self.page])).title == "example.com")
        #expect(LinkComposer(SharedLinkInput(urls: [Self.page], titles: ["", " \n"])).title == "example.com")
        // A "title" that is only the URL is no title.
        #expect(LinkComposer(SharedLinkInput(urls: [Self.page], titles: [Self.page.absoluteString])).title == "example.com")
        #expect(LinkComposer.title(from: [], url: URL(string: "https://daringfireball.net/x")) == "daringfireball.net")
        #expect(LinkComposer.title(from: [], url: nil) == "")
    }

    @Test("A URL found in shared text is the link, and the rest is quoted")
    func urlInText() {
        let composer = LinkComposer(SharedLinkInput(texts: ["Worth a read https://example.org/post"]))
        #expect(composer.linkURL == "https://example.org/post")
        #expect(composer.title == "example.org")
        #expect(composer.commentary == "> Worth a read\n\n")
    }

    @Test("Text that's only the URL or the title isn't quoted")
    func notSelections() {
        let composer = LinkComposer(SharedLinkInput(
            urls: [Self.page], titles: ["A Page"], texts: [Self.page.absoluteString, "A Page", "  ", "https://other.example/x"]
        ))
        #expect(composer.commentary == "")
    }

    @Test("Non-web URLs are ignored")
    func nonWeb() {
        let composer = LinkComposer(SharedLinkInput(urls: [URL(fileURLWithPath: "/tmp/x"), URL(string: "mailto:a@b.c")!]))
        #expect(composer.linkURL == "")
        #expect(!composer.canSave)
        #expect(LinkComposer(SharedLinkInput(urls: [URL(fileURLWithPath: "/tmp/x"), Self.page])).linkURL == Self.page.absoluteString)
    }

    @Test("Two selections become two quotes; duplicates once")
    func twoSelections() {
        let composer = LinkComposer(SharedLinkInput(urls: [Self.page], texts: ["One", "Two", "One"]))
        #expect(composer.commentary == "> One\n\n> Two\n\n")
    }

    @Test("Blockquote formatting", arguments: [
        ("One line", "> One line"),
        ("\n\nPadded  \n", "> Padded"),
        ("A\r\nB\rC", "> A\n> B\n> C"),
        ("Para one.\n\n\n\nPara two.\n\n", "> Para one.\n>\n> Para two."),
        ("Trailing   \nspaces\t", "> Trailing\n> spaces"),
        ("  indented code", ">   indented code"),
    ])
    func blockquote(input: String, expected: String) {
        #expect(LinkComposer.blockquote(input) == expected)
    }

    @Test("Tags split on spaces and commas, drop #, and de-duplicate")
    func tags() {
        let composer = LinkComposer(tags: "  apple #Swift, software\nswift  APPLE ##")
        #expect(composer.tagList == ["apple", "Swift", "software"])
    }

    @Test("The capture is a link post with the composer's fields")
    func capture() {
        let id = UUID()
        let date = Date(timeIntervalSince1970: 1_796_000_000)
        var composer = LinkComposer(SharedLinkInput(urls: [Self.page], titles: ["A Page"], texts: ["Quote"]))
        composer.commentary += "My take."
        composer.tags = "apple software"
        let capture = composer.capture(id: id, createdAt: date)
        #expect(capture == PendingCapture(
            id: id, kind: .linkPost, title: "A Page", linkURL: Self.page.absoluteString,
            body: "> Quote\n\nMy take.", tags: ["apple", "software"], createdAt: date
        ))
    }

    @Test("A cleared title falls back to the host; the link is trimmed")
    func captureFallbacks() {
        let composer = LinkComposer(title: "  ", linkURL: " https://example.com/a \n")
        #expect(composer.canSave)
        let capture = composer.capture()
        #expect(capture.title == "example.com")
        #expect(capture.linkURL == "https://example.com/a")
        #expect(LinkComposer(title: "x", linkURL: "example.com").canSave == false)
        #expect(LinkComposer(title: "x", linkURL: "https://").canSave == false)
    }

    @Test("A saved composer capture round-trips through the store")
    func savesThroughStore() throws {
        let store = tempStore()
        let capture = LinkComposer(SharedLinkInput(urls: [Self.page], titles: ["A Page"]))
            .capture(createdAt: Date(timeIntervalSince1970: 1_796_000_000))
        try store.save(capture, images: [:])
        #expect(store.pending() == [capture])
    }
}
