import Foundation
import Testing
@testable import SiteKit

@Suite("Editing posts")
struct PostEditingTests {
    static let happyValley = """
    ---
    layout: post
    title: 2026 Happy Valley 70.3 Race Recap
    date: 2026-06-22
    image: 2026_Happy_Valley_Village.webp
    tags: triathlon
    ---

    Every race teaches you something.

    ## Race Morning

    ![Pre-race]({{site.baseurl}}/images/posts/2026_Happy_Valley_PreRace.webp)
    _Setting up T1_

    """

    @Test("A block scalar with a blank line is read whole, and replacing it leaves nothing behind")
    func blockScalarWithBlankLine() throws {
        var post = try Post(parsing: "---\nlayout: post\ntitle: T\ndescription: |\n  para one\n\n  para two\ndate: 2026-01-02\n---\nBody\n")
        #expect(post.description?.hasPrefix("para one\n\npara two") == true)
        post.description = "new"
        #expect(post.serialized() == "---\nlayout: post\ntitle: T\ndescription: new\ndate: 2026-01-02\n---\nBody\n")
    }

    @Test("Line and paragraph separators in a title are escaped, so it reads back the same")
    func unicodeSeparators() throws {
        var post = try Post(parsing: "---\nlayout: post\ntitle: T\n---\nBody\n")
        post.title = "One\u{2028}Two"
        #expect(post.title == "One\u{2028}Two")
        #expect(post.serialized().contains("title: \"One\\LTwo\""))
    }

    @Test("Changing the title touches only the title line")
    func changeTitle() throws {
        var post = try Post(parsing: Self.happyValley)
        post.title = "Happy Valley, Again"
        let expected = Self.happyValley.replacingOccurrences(
            of: "title: 2026 Happy Valley 70.3 Race Recap", with: "title: Happy Valley, Again")
        #expect(post.serialized() == expected)
    }

    @Test("A new description goes between title and date")
    func insertDescription() throws {
        var post = try Post(parsing: Self.happyValley)
        post.description = "A good day overall."
        #expect(post.frontMatter.keys == ["layout", "title", "description", "date", "image", "tags"])
        #expect(post.serialized().contains("title: 2026 Happy Valley 70.3 Race Recap\ndescription: A good day overall.\ndate:"))
    }

    @Test("link_url goes after title, before date")
    func insertLinkURL() throws {
        var post = try Post(parsing: Self.happyValley)
        post.layout = .linkPost
        post.linkURL = "https://example.com/a"
        #expect(post.frontMatter.keys == ["layout", "title", "link_url", "date", "image", "tags"])
    }

    @Test("Removing the hero image deletes its line")
    func removeImage() throws {
        var post = try Post(parsing: Self.happyValley)
        post.image = nil
        #expect(!post.serialized().contains("image:"))
        #expect(post.frontMatter.keys == ["layout", "title", "date", "tags"])
    }

    @Test("Tags are written space-separated")
    func setTags() throws {
        var post = try Post(parsing: Self.happyValley)
        post.tags = ["triathlon", "ironman"]
        #expect(post.serialized().contains("\ntags: triathlon ironman\n"))
        #expect(post.tags == ["triathlon", "ironman"])
    }

    @Test("The body is kept verbatim, Liquid and all")
    func body() throws {
        let post = try Post(parsing: Self.happyValley)
        #expect(post.body.hasPrefix("\nEvery race"))
        #expect(post.body.contains("{{site.baseurl}}/images/posts/2026_Happy_Valley_PreRace.webp"))
    }

    @Test("Values are quoted only when YAML needs it", arguments: [
        ("GitHub for Mac", "GitHub for Mac"),
        ("Let's Try This Again", "Let's Try This Again"),
        ("Inverted Scrolling?!? My laptop is not an iPad!", "Inverted Scrolling?!? My laptop is not an iPad!"),
        ("Rework: A Review", "\"Rework: A Review\""),
        ("2026", "\"2026\""),
        ("yes", "\"yes\""),
        ("null", "\"null\""),
        ("#1 Fan", "\"#1 Fan\""),
        ("- dash", "\"- dash\""),
        ("Say \"hi\"", "Say \"hi\""),
        ("[brackets]", "\"[brackets]\""),
        ("C# is fine", "C# is fine"),
        ("trailing space ", "\"trailing space \""),
        ("", "\"\""),
    ])
    func quoting(value: String, encoded: String) throws {
        #expect(FrontMatter.encode(value, preferring: .plain) == encoded)
        // Whatever we write must read back as the same string.
        var post = Post(layout: .post)
        post.title = value
        let reparsed = try Post(parsing: post.serialized())
        #expect(reparsed.title == value)
    }

    @Test("An already-quoted field stays quoted when changed")
    func keepsQuoteStyle() throws {
        var post = try Post(parsing: "---\nlayout: post\ntitle: \"GitHub for Mac\"\n---\n")
        post.title = "GitHub for Windows"
        #expect(post.serialized() == "---\nlayout: post\ntitle: \"GitHub for Windows\"\n---\n")

        var single = try Post(parsing: "---\ntitle: 'It''s here'\n---\n")
        #expect(single.title == "It's here")
        single.title = "It's gone"
        #expect(single.serialized() == "---\ntitle: 'It''s gone'\n---\n")
    }

    @Test("A time goes after the date unquoted, and changing the day keeps it")
    func dateTime() throws {
        var post = try Post(parsing: "---\nlayout: micro\ndate: 2026-12-03\n---\nHi\n")
        #expect(post.time == nil)
        post.time = PostTime(hour: 14, minute: 32, utcOffset: -21_600)
        #expect(post.serialized() == "---\nlayout: micro\ndate: 2026-12-03 14:32:00 -0600\n---\nHi\n")
        let reparsed = try Post(parsing: post.serialized())
        #expect(reparsed.date == PostDate(year: 2026, month: 12, day: 3))
        #expect(reparsed.time == PostTime(hour: 14, minute: 32, utcOffset: -21_600))
        post.date = PostDate(year: 2026, month: 12, day: 4)
        #expect(post.serialized() == "---\nlayout: micro\ndate: 2026-12-04 14:32:00 -0600\n---\nHi\n")
        post.time = nil
        #expect(post.serialized() == "---\nlayout: micro\ndate: 2026-12-04\n---\nHi\n")
    }

    @Test("A new post matches the hand-written house style")
    func newPost() throws {
        var post = Post(layout: .post, body: "First paragraph.\n")
        post.title = "2026 Happy Valley 70.3 Race Recap"
        post.date = PostDate(year: 2026, month: 6, day: 22)
        post.tags = ["triathlon"]
        post.image = "2026_Happy_Valley_Village.webp"
        post.description = "Why not."
        #expect(post.serialized() == """
        ---
        layout: post
        title: 2026 Happy Valley 70.3 Race Recap
        description: Why not.
        date: 2026-06-22
        image: 2026_Happy_Valley_Village.webp
        tags: triathlon
        ---

        First paragraph.

        """)
    }

    @Test("Unknown keys and comments survive edits")
    func unknownKeys() throws {
        let text = "---\nlayout: post\n# a comment\ntitle: Old\nredirect_from:\n  - /old.html\n  - /older.html\ncustom: 1\n---\nBody\n"
        var post = try Post(parsing: text)
        #expect(post.serialized() == text)
        #expect(post.frontMatter.keys == ["layout", "title", "redirect_from", "custom"])
        post.title = "New"
        #expect(post.serialized() == text.replacingOccurrences(of: "title: Old", with: "title: New"))
        post.frontMatter.remove("redirect_from")
        #expect(post.serialized() == "---\nlayout: post\n# a comment\ntitle: New\ncustom: 1\n---\nBody\n")
    }

    @Test("CRLF files round-trip and stay CRLF when edited")
    func crlf() throws {
        let text = "---\r\nlayout: post\r\ntitle: Old\r\n---\r\n\r\nBody\r\n"
        var post = try Post(parsing: text)
        #expect(post.serialized() == text)
        #expect(post.title == "Old")
        post.title = "New"
        #expect(post.serialized() == "---\r\nlayout: post\r\ntitle: New\r\n---\r\n\r\nBody\r\n")
    }

    @Test("Edge-case files round-trip", arguments: [
        "---\ntitle: x\n---",                 // no newline after closing fence
        "---\ntitle: x\n---\nno trailing newline",
        "---\n---\n",                         // empty front matter
        "---\ntitle: x\n---\n---\nA thematic break in the body\n",
    ])
    func edgeCases(_ text: String) throws {
        #expect(try Post(parsing: text).serialized() == text)
    }

    @Test("Files without front matter are rejected")
    func rejects() {
        #expect(throws: PostParseError.missingFrontMatter) { try Post(parsing: "# Just markdown\n") }
        #expect(throws: PostParseError.unterminatedFrontMatter) { try Post(parsing: "---\ntitle: x\n") }
    }

    @Test("Switching to a link post drops the description and cover, and adds back a stashed link")
    func postToLink() throws {
        var post = try Post(parsing: Self.happyValley)
        post.description = "A good day overall."
        let removed = post.changeLayout(to: .linkPost, restoring: ["link_url": "https://example.com"])
        #expect(removed == ["description": "A good day overall.", "image": "2026_Happy_Valley_Village.webp"])
        #expect(post.frontMatter.keys == ["layout", "title", "link_url", "date", "tags"])
        #expect(post.serialized().hasPrefix("---\nlayout: link_post\ntitle: 2026 Happy Valley 70.3 Race Recap\nlink_url: https://example.com\ndate:"))
    }

    @Test("Switching to a note and back restores the title and cover in the site's order")
    func roundTripThroughNote() throws {
        var post = try Post(parsing: Self.happyValley)
        let removed = post.changeLayout(to: .micro)
        #expect(post.frontMatter.keys == ["layout", "date", "tags"])
        post.changeLayout(to: .post, restoring: removed)
        #expect(post.serialized() == Self.happyValley)
    }

    @Test("A layout the app doesn't know keeps every key")
    func customLayoutKeepsKeys() throws {
        var post = try Post(parsing: Self.happyValley)
        #expect(post.changeLayout(to: .other("photo")).isEmpty)
        #expect(post.frontMatter.keys == ["layout", "title", "date", "image", "tags"])
    }
}
