import CaptureKit
import Foundation
import Testing
@testable import Masthead

@MainActor
@Suite("Shortcuts and Siri captures")
struct IntentCaptureTests {
    /// 2026-12-03 14:32 in Chicago, the site's timezone.
    static let now = Date(timeIntervalSince1970: 1_796_329_920)

    @Test("Create Note makes a note capture with the text as typed and cleaned-up tags")
    func note() throws {
        let capture = try IntentCapture.note(text: "First snow.\n\nIt's early.", tags: ["Weather, Chicago", " ", "Snow Day"], now: Self.now)
        #expect(capture.kind == .note)
        #expect(capture.title == nil)
        #expect(capture.linkURL == nil)
        #expect(capture.body == "First snow.\n\nIt's early.")
        #expect(capture.tags == ["Weather", "Chicago", "Snow Day"])
        #expect(capture.createdAt == Self.now)
        #expect(capture.images.isEmpty)
    }

    @Test("An empty or whitespace-only note is refused", arguments: ["", "   ", "\n\t\n"])
    func emptyNote(text: String) {
        #expect(throws: IntentCapture.Problem.emptyNote) { try IntentCapture.note(text: text) }
    }

    @Test("Create Link Post makes a link post capture; a blank title is dropped")
    func linkPost() throws {
        let url = try #require(URL(string: "https://example.com/a/read?x=1"))
        let capture = try IntentCapture.linkPost(url: url, title: "  ", commentary: "> Quote\n\nMy take.", tags: nil, now: Self.now)
        #expect(capture.kind == .linkPost)
        #expect(capture.title == nil)
        #expect(capture.linkURL == "https://example.com/a/read?x=1")
        #expect(capture.body == "> Quote\n\nMy take.")
        #expect(capture.tags.isEmpty)
        #expect(capture.createdAt == Self.now)

        let titled = try IntentCapture.linkPost(url: url, title: " A Good Read ")
        #expect(titled.title == "A Good Read")
        #expect(titled.body == "")
    }

    @Test("A link post needs an http or https URL with a host",
          arguments: ["ftp://example.com/file", "mailto:me@example.com", "file:///tmp/x", "https:///nohost", "example.com"])
    func invalidURL(string: String) throws {
        let url = try #require(URL(string: string))
        #expect(throws: IntentCapture.Problem.invalidURL(url.absoluteString)) {
            try IntentCapture.linkPost(url: url)
        }
    }

    @Test("The result names the link post's title, its site, or the note's opening words")
    func summary() throws {
        let url = try #require(URL(string: "https://www.example.com/read"))
        #expect(IntentCapture.summary(of: try IntentCapture.linkPost(url: url, title: "A Good Read")) == "A Good Read")
        #expect(IntentCapture.summary(of: try IntentCapture.linkPost(url: url)) == "example.com")
        #expect(IntentCapture.summary(of: try IntentCapture.note(text: "\n  Short one  \nSecond line")) == "Short one")
        let long = try IntentCapture.note(text: "The quick brown fox jumps over the lazy dog and keeps on running")
        #expect(IntentCapture.summary(of: long) == "The quick brown fox jumps over the lazy…")
        let unbroken = try IntentCapture.note(text: String(repeating: "a", count: 50))
        #expect(IntentCapture.summary(of: unbroken) == String(repeating: "a", count: 40) + "…")
    }

    @Test("Intent captures become drafts on the normal import path")
    func imports() throws {
        let (drafts, _, _, captures) = CaptureImportTests.setup()
        let note = try IntentCapture.note(text: "Coffee, then code.", tags: ["Life"], now: Self.now)
        let url = try #require(URL(string: "https://example.com/read"))
        let link = try IntentCapture.linkPost(url: url, title: "A Good Read", commentary: "Worth it.",
                                              tags: ["Apple, Software Dev"], now: Self.now)
        try captures.save(note, images: [:])
        try captures.save(link, images: [:])

        #expect(Set(drafts.importCaptures()) == [note.id, link.id])
        #expect(drafts.draft(note.id)?.text == """
            ---
            layout: micro
            date: 2026-12-03
            tags: life
            ---

            Coffee, then code.

            """)
        #expect(drafts.draft(link.id)?.text == """
            ---
            layout: link_post
            title: A Good Read
            link_url: https://example.com/read
            date: 2026-12-03
            tags: apple softwaredev
            ---

            Worth it.

            """)
        #expect(captures.pending().isEmpty)
    }

    @Test("Shortcuts lists the three actions")
    func shortcuts() {
        #expect(MastheadShortcuts.appShortcuts.count == 3)
    }
}
