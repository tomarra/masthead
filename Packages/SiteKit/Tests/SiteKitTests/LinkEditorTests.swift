import Foundation
import Testing
@testable import SiteKit

@Suite("Link fixes: minimal text edits")
struct LinkEditorTests {
    static let old = "http://old.example.com/page"
    static let new = "https://web.archive.org/web/20140815000000/http://old.example.com/page"

    static func post(_ body: String, front: String = "") -> String {
        "---\nlayout: post\ntitle: \"Photo Backups\"\n\(front)date: 2014-08-15\ntags: photos\n---\n\n\(body)"
    }

    // MARK: Inline links

    @Test("A bare URL in emphasis is found; CRLF files get real line numbers")
    func emphasisAndCRLF() throws {
        let text = "---\r\nlayout: post\r\n---\r\nFirst.\r\n\r\nSee **https://old.test/a** now.\r\n"
        let found = LinkEditor.occurrences(of: "https://old.test/a", in: text)
        #expect(found.count == 1)
        #expect(found.first?.line == 6)
    }

    @Test("A replacement with spaces or quotes is encoded outside (…), so it can't break the link")
    func encodedReplacement() throws {
        let text = "---\nlayout: link_post\nlink_url: https://old.test\n---\n<a href=\"https://old.test\">x</a> and <https://old.test>\n"
        let result = try LinkEditor.replacing("https://old.test", with: "https://new.test/a b\"c", in: text)
        #expect(result == "---\nlayout: link_post\nlink_url: https://new.test/a%20b%22c\n---\n<a href=\"https://new.test/a%20b%22c\">x</a> and <https://new.test/a%20b%22c>\n")
    }

    @Test("Inline link: Replace swaps the URL only; Unlink keeps the words")
    func inline() throws {
        let text = Self.post("I use [Backblaze](\(Self.old)) for backups.\n")
        #expect(try LinkEditor.replacing(Self.old, with: Self.new, in: text) == Self.post("I use [Backblaze](\(Self.new)) for backups.\n"))
        #expect(try LinkEditor.unlinking(Self.old, in: text) == Self.post("I use Backblaze for backups.\n"))
        #expect(LinkEditor.occurrences(of: Self.old, in: text).map(\.kind) == [.inline])
        #expect(LinkEditor.occurrences(of: Self.old, in: text).first?.line == 8)
    }

    @Test("Inline link with a title, angle brackets and nested emphasis")
    func inlineVariants() throws {
        let text = Self.post("A [*great* app](\(Self.old) \"Title\") and [another](<\(Self.old)>).\n")
        #expect(try LinkEditor.replacing(Self.old, with: Self.new, in: text)
                == Self.post("A [*great* app](\(Self.new) \"Title\") and [another](<\(Self.new)>).\n"))
        #expect(try LinkEditor.unlinking(Self.old, in: text) == Self.post("A *great* app and another.\n"))
    }

    @Test("A replacement with parentheses is wrapped in <…> inside (…)")
    func parentheses() throws {
        let text = Self.post("[Moon](\(Self.old))\n")
        #expect(try LinkEditor.replacing(Self.old, with: "https://en.wikipedia.org/wiki/Moon_(film)", in: text)
                == Self.post("[Moon](<https://en.wikipedia.org/wiki/Moon_(film)>)\n"))
    }

    @Test("A URL that is the start of a longer one is left alone")
    func boundaries() throws {
        let text = Self.post("[Home](https://www.kickstarter.com/) and [a project](https://www.kickstarter.com/projects/1)\n")
        let result = try LinkEditor.replacing("https://www.kickstarter.com/", with: "https://kickstarter.com/", in: text)
        #expect(result == Self.post("[Home](https://kickstarter.com/) and [a project](https://www.kickstarter.com/projects/1)\n"))
        // And one inside an archive URL isn't matched either.
        let archived = Self.post("[a](https://web.archive.org/web/2014/http://x.test/) and [b](http://x.test/)\n")
        #expect(LinkEditor.occurrences(of: "http://x.test/", in: archived).count == 1)
    }

    // MARK: Images

    @Test("An image that links: Unlink keeps the image, Replace changes the link")
    func imageLink() throws {
        let image = "![Download on the AppStore]({{ site.baseurl }}/images/posts/Download_On_AppStore_Button.webp)"
        let text = Self.post("[\(image)](\(Self.old))\n")
        #expect(LinkEditor.occurrences(of: Self.old, in: text).map(\.kind) == [.inline])
        #expect(try LinkEditor.unlinking(Self.old, in: text) == Self.post("\(image)\n"))
        #expect(try LinkEditor.replacing(Self.old, with: Self.new, in: text) == Self.post("[\(image)](\(Self.new))\n"))
    }

    @Test("A broken image: Replace swaps its source; Unlink leaves its alt text")
    func image() throws {
        let text = Self.post("![A photo](\(Self.old) \"Caption\")\n_The caption_\n")
        #expect(LinkEditor.occurrences(of: Self.old, in: text).map(\.kind) == [.image])
        #expect(try LinkEditor.replacing(Self.old, with: Self.new, in: text) == Self.post("![A photo](\(Self.new) \"Caption\")\n_The caption_\n"))
        #expect(try LinkEditor.unlinking(Self.old, in: text) == Self.post("A photo\n_The caption_\n"))
    }

    // MARK: Reference links

    @Test("Reference link: Replace edits the definition; Unlink drops it and keeps every use's words")
    func reference() throws {
        let text = Self.post("""
        Try [Backblaze][bb] or [it again][BB], or [bb][] or just [bb].

        [bb]: \(Self.old) "Backblaze"
        [other]: https://other.test/

        """)
        #expect(LinkEditor.occurrences(of: Self.old, in: text).map(\.kind) == [.reference(label: "bb")])
        #expect(try LinkEditor.replacing(Self.old, with: Self.new, in: text) == Self.post("""
        Try [Backblaze][bb] or [it again][BB], or [bb][] or just [bb].

        [bb]: \(Self.new) "Backblaze"
        [other]: https://other.test/

        """))
        #expect(try LinkEditor.unlinking(Self.old, in: text) == Self.post("""
        Try Backblaze or it again, or bb or just bb.

        [other]: https://other.test/

        """))
    }

    @Test("Unlinking one reference leaves other references alone")
    func otherReferences() throws {
        let text = Self.post("[A][a] and [B][b].\n\n[a]: \(Self.old)\n[b]: https://b.test/\n")
        #expect(try LinkEditor.unlinking(Self.old, in: text) == Self.post("A and [B][b].\n\n[b]: https://b.test/\n"))
    }

    // MARK: Bare URLs and autolinks

    @Test("A bare URL: Replace swaps it; Unlink makes it inline code, which lychee skips")
    func bare() throws {
        let text = Self.post("More at \(Self.old). Thanks.\n")
        #expect(LinkEditor.occurrences(of: Self.old, in: text).map(\.kind) == [.bare])
        #expect(try LinkEditor.replacing(Self.old, with: Self.new, in: text) == Self.post("More at \(Self.new). Thanks.\n"))
        #expect(try LinkEditor.unlinking(Self.old, in: text) == Self.post("More at `\(Self.old)`. Thanks.\n"))
    }

    @Test("An autolink <url>")
    func autolink() throws {
        let text = Self.post("See <\(Self.old)>.\n")
        #expect(LinkEditor.occurrences(of: Self.old, in: text).map(\.kind) == [.autolink])
        #expect(try LinkEditor.replacing(Self.old, with: Self.new, in: text) == Self.post("See <\(Self.new)>.\n"))
        #expect(try LinkEditor.unlinking(Self.old, in: text) == Self.post("See `\(Self.old)`.\n"))
    }

    // MARK: HTML

    @Test("An HTML anchor: Unlink keeps its contents; an img src can only be replaced")
    func html() throws {
        let text = Self.post("<p>Burst pipe. <a href=\"\(Self.old)\">pic.twitter.com/x</a></p>\n")
        #expect(LinkEditor.occurrences(of: Self.old, in: text).map(\.kind) == [.htmlAnchor])
        #expect(try LinkEditor.unlinking(Self.old, in: text) == Self.post("<p>Burst pipe. pic.twitter.com/x</p>\n"))
        #expect(try LinkEditor.replacing(Self.old, with: Self.new, in: text)
                == Self.post("<p>Burst pipe. <a href=\"\(Self.new)\">pic.twitter.com/x</a></p>\n"))

        let img = Self.post("<img src=\"\(Self.old)\" alt=\"x\">\n")
        #expect(LinkEditor.occurrences(of: Self.old, in: img).map(\.kind) == [.htmlAttribute])
        #expect(!LinkEditor.canUnlink(Self.old, in: img))
        #expect(throws: LinkEditor.EditError.cannotUnlink(.htmlAttribute)) { try LinkEditor.unlinking(Self.old, in: img) }
    }

    // MARK: Front matter

    @Test("link_url in front matter: Replace edits that line only; Unlink is refused")
    func frontMatter() throws {
        let text = Self.post("Commentary on [the story](\(Self.old)).\n", front: "link_url: \(Self.old)\n")
        let kinds = LinkEditor.occurrences(of: Self.old, in: text).map(\.kind)
        #expect(kinds == [.frontMatter(key: "link_url"), .inline])
        #expect(try LinkEditor.replacing(Self.old, with: Self.new, in: text)
                == Self.post("Commentary on [the story](\(Self.new)).\n", front: "link_url: \(Self.new)\n"))
        #expect(!LinkEditor.canUnlink(Self.old, in: text))
        #expect(throws: LinkEditor.EditError.cannotUnlink(.frontMatter(key: "link_url"))) { try LinkEditor.unlinking(Self.old, in: text) }
        // A quoted value keeps its quotes.
        let quoted = Self.post("", front: "link_url: \"\(Self.old)\"\n")
        #expect(try LinkEditor.replacing(Self.old, with: Self.new, in: quoted) == Self.post("", front: "link_url: \"\(Self.new)\"\n"))
    }

    // MARK: Odd spellings and misses

    @Test("lychee's percent-encoded Liquid matches the file's spaces")
    func percentEncoded() throws {
        let text = "<a href=\"https://x.test/share?u={{ page.url }}\">Share</a>\n"
        #expect(try LinkEditor.replacing("https://x.test/share?u={{%20page.url%20}}", with: "https://y.test/", in: text)
                == "<a href=\"https://y.test/\">Share</a>\n")
    }

    @Test("A link that isn't there any more")
    func missing() {
        #expect(throws: LinkEditor.EditError.notFound) { try LinkEditor.replacing(Self.old, with: Self.new, in: Self.post("Nothing.\n")) }
        #expect(throws: LinkEditor.EditError.notFound) { try LinkEditor.unlinking(Self.old, in: Self.post("Nothing.\n")) }
    }

    @Test("CRLF files keep their line endings")
    func crlf() throws {
        let text = "---\r\nlayout: post\r\n---\r\n\r\nSee [it](\(Self.old)).\r\n\r\n[r]: \(Self.old)\r\nEnd [r].\r\n"
        #expect(try LinkEditor.replacing(Self.old, with: Self.new, in: text)
                == "---\r\nlayout: post\r\n---\r\n\r\nSee [it](\(Self.new)).\r\n\r\n[r]: \(Self.new)\r\nEnd [r].\r\n")
    }

    // MARK: Real posts

    static let postsDirectory = Bundle.module.resourceURL!.appending(path: "Fixtures/_posts")

    static func realPost(_ name: String) throws -> String {
        try String(contentsOf: postsDirectory.appending(path: name), encoding: .utf8)
    }

    @Test("A real post: the diff is exactly the one link")
    func realPostDiff() throws {
        let original = try Self.realPost("2025-01-26-New-Website-Design.md")
        let url = "https://jekyllthemes.io/theme/joseph-blog-jekyll-theme"
        let replaced = try LinkEditor.replacing(url, with: "https://web.archive.org/web/2025/\(url)", in: original)
        #expect(replaced.utf8.count == original.utf8.count + "https://web.archive.org/web/2025/".utf8.count)
        #expect(replaced.replacingOccurrences(of: "https://web.archive.org/web/2025/", with: "") == original)
        let unlinked = try LinkEditor.unlinking(url, in: original)
        #expect(unlinked == original.replacingOccurrences(of: "[Joseph theme](\(url))", with: "Joseph theme"))
    }

    @Test("Every link in every post: Replace there and back gives the same bytes")
    func everyPostRoundTrip() throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: Self.postsDirectory.path()).filter { $0.hasSuffix(".md") }
        #expect(names.count > 50)
        var checked = 0
        for name in names {
            let text = try Self.realPost(name)
            let urls = Set(text.matches(of: /https?:\/\/[^\s)\]>"'<]+/).map { String($0.output) })
            for url in urls {
                let found = LinkEditor.occurrences(of: url, in: text)
                guard !found.isEmpty else { continue }
                let marker = "https://masthead.invalid/\(checked)"
                let there = try LinkEditor.replacing(url, with: marker, in: text)
                #expect(there != text, "\(name): \(url)")
                let back = try LinkEditor.replacing(marker, with: url, in: there)
                #expect(back == text, "\(name): \(url)")
                checked += 1
            }
        }
        #expect(checked > 100)
    }
}

@Suite(".lycheeignore edits")
struct LycheeIgnoreTests {
    static let real = try! String(contentsOf: Bundle.module.resourceURL!.appending(path: "LinkReports/lycheeignore.txt"), encoding: .utf8)

    @Test("Ignore appends one anchored, escaped line and leaves the rest byte for byte")
    func adding() throws {
        let updated = try #require(LycheeIgnore.adding("https://pcpartpicker.com/b/dkp8TW?x=1", to: Self.real))
        #expect(updated == Self.real + "^https://pcpartpicker\\.com/b/dkp8TW\\?x=1$\n")
        #expect(LycheeIgnore.ignores("https://pcpartpicker.com/b/dkp8TW?x=1", in: updated))
        #expect(!LycheeIgnore.ignores("https://pcpartpicker.com/b/dkp8TW?x=12", in: updated))
        // Twice is once.
        #expect(LycheeIgnore.adding("https://pcpartpicker.com/b/dkp8TW?x=1", to: updated) == nil)
    }

    @Test("A file without a final newline, and an empty one")
    func edges() {
        #expect(LycheeIgnore.adding("https://a.test/", to: ".*localhost.*") == ".*localhost.*\n^https://a\\.test/$\n")
        #expect(LycheeIgnore.adding("https://a.test/", to: "") == "^https://a\\.test/$\n")
    }

    @Test("The site's existing patterns match what they meant to")
    func existing() {
        #expect(LycheeIgnore.ignores("https://twitter.com/tom_arra", in: Self.real))
        #expect(LycheeIgnore.ignores("http://www.codeyear.com/", in: Self.real))
        #expect(!LycheeIgnore.ignores("https://github.com/apps/desktop", in: Self.real))
    }
}
