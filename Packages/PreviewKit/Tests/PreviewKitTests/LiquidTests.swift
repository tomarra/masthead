import Foundation
import SiteKit
import Testing
@testable import PreviewKit

@Suite("Liquid")
struct LiquidTests {
    @Test("site.baseurl resolves to the site root")
    func baseURL() {
        #expect(Liquid.resolveBaseURL(in: "![a]({{site.baseurl}}/images/posts/x.webp) {{ site.baseurl }}/y")
            == "![a](/images/posts/x.webp) /y")
    }

    @Test("Other Liquid becomes a placeholder chip")
    func chips() {
        let html = HTMLRenderer.render(markdown: Liquid.prepare("Hello {{ page.title }} and {% include x.html %}."))
        #expect(html == "<p>Hello <span class=\"masthead-liquid\">{{ page.title }}</span> and <span class=\"masthead-liquid\">{% include x.html %}</span>.</p>\n")
    }

    @Test("A Liquid tag across lines is one chip")
    func multilineChip() {
        let prepared = Liquid.prepare("{% include figure.html\n  src=\"a.webp\" %}")
        #expect(prepared == "<span class=\"masthead-liquid\">{% include figure.html\n  src=\"a.webp\" %}</span>")
    }
}

@Suite("HTML rendering")
struct HTMLRendererTests {
    @Test("Text is escaped; raw HTML passes through")
    func escaping() {
        #expect(HTMLRenderer.render(markdown: "a < b & c") == "<p>a &lt; b &amp; c</p>\n")
        let html = HTMLRenderer.render(markdown: "<div class=\"image-pair\">\n<figure><img src=\"/a.webp\"></figure>\n</div>\n")
        #expect(html.hasPrefix("<div class=\"image-pair\">"))
    }

    @Test("Images keep their alt text; captions stay italic")
    func image() {
        let html = HTMLRenderer.render(markdown: "![Pre-race with \"friends\"](/images/posts/x.webp)\n_Setting up T1_")
        #expect(html == "<p><img src=\"/images/posts/x.webp\" alt=\"Pre-race with &quot;friends&quot;\" />\n<em>Setting up T1</em></p>\n")
    }

    @Test("Tight lists have no paragraphs; loose lists do")
    func lists() {
        #expect(HTMLRenderer.render(markdown: "- a\n- b\n") == "<ul>\n<li>a\n</li>\n<li>b\n</li>\n</ul>\n")
        #expect(HTMLRenderer.render(markdown: "- a\n\n- b\n") == "<ul>\n<li><p>a</p>\n</li>\n<li><p>b</p>\n</li>\n</ul>\n")
    }

    @Test("Smart quotes and dashes, like kramdown", arguments: [
        ("It's \"done\"", "It’s “done”"),
        ("'quoted' -- and --- more...", "‘quoted’ – and — more…"),
        ("(\"inner\")", "(“inner”)"),
    ])
    func typography(input: String, output: String) {
        #expect(Typography.smarten(input) == output)
    }

    @Test("A quote right after emphasis or a link closes, as kramdown's does")
    func quotesAfterMarkup() {
        #expect(HTMLRenderer.render(markdown: "*Tom*'s bike") == "<p><em>Tom</em>’s bike</p>\n")
        #expect(HTMLRenderer.render(markdown: "[Apple](https://apple.com)'s \"[news](https://x.test)\"")
                == "<p><a href=\"https://apple.com\">Apple</a>’s “<a href=\"https://x.test\">news</a>”</p>\n")
        #expect(HTMLRenderer.render(markdown: "*\"Quoted\"*") == "<p><em>“Quoted”</em></p>\n")
    }

    @Test("Code is escaped and not smartened")
    func code() {
        #expect(HTMLRenderer.render(markdown: "`a<b>'c'`") == "<p><code>a&lt;b&gt;'c'</code></p>\n")
        #expect(HTMLRenderer.render(markdown: "```swift\nlet a = \"<x>\"\n```\n")
            == "<pre><code class=\"language-swift\">let a = \"&lt;x&gt;\"\n</code></pre>\n")
    }
}

@Suite("Post page")
struct PostPageTests {
    static let post = try! Post(parsing: """
    ---
    layout: post
    title: Fish & Chips
    date: 2026-06-22
    image: 2026_Hero.webp
    tags: food travel
    ---

    Hello.
    """)

    @Test("Laid out like _layouts/post.html")
    func layout() {
        let html = PostPage(post: Self.post, filename: "_posts/2026-06-22-Fish.md").document(styles: .fallback)
        #expect(html.contains("<h1 class=\"post__title\">Fish &amp; Chips</h1>"))
        #expect(html.contains("<time class=\"post__date\">22 June 2026</time>"))
        #expect(html.contains("<img src=\"/images/posts/2026_Hero.webp\" alt=\"Fish &amp; Chips\" />"))
        #expect(html.contains("<a href=\"/tags/#food\" class=\"post__tag\">food</a>"))
        #expect(html.contains("1 min read"))
        #expect(!html.contains(" dark "))
    }

    @Test("Link posts get the 🔗 title and Original Link, and no hero")
    func linkPost() throws {
        var post = Self.post
        post.layout = .linkPost
        post.linkURL = "https://example.com/a?b=1&c=2"
        let html = PostPage(post: post, filename: "x").document(styles: .fallback, appearance: .dark)
        #expect(html.contains("🔗 Fish &amp; Chips"))
        #expect(html.contains("<a href=\"https://example.com/a?b=1&amp;c=2\">Original Link</a>"))
        #expect(!html.contains("post-image"))
        #expect(html.contains("<html lang=\"en\" dark class=\"dark-mode\">"))
    }

    @Test("Dates use the filename when front matter has none, zero-padded like Jekyll")
    func dateFallback() throws {
        let post = try Post(parsing: "---\ntitle: x\n---\n")
        #expect(PostPage(post: post, filename: "_posts/2017-12-02-x.md").longDate == "02 December 2017")
    }
}

@Suite("Site styles")
struct SiteStylesTests {
    static func head() throws -> String {
        let url = try #require(Bundle.module.url(forResource: "site-head", withExtension: "html", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    @Test("Reads the inlined stylesheet and font links from the live page head")
    func extract() throws {
        let styles = try #require(SiteStyles.extract(fromPage: Self.head(), fetchedAt: Date(timeIntervalSince1970: 0)))
        #expect(styles.css.contains("--brand-color: #533feb"))
        #expect(styles.css.contains(".post__title"))
        #expect(styles.fontStylesheets.contains { $0.hasPrefix("https://fonts.googleapis.com/css2?family=Work+Sans") })
    }

    @Test("A page without styles gives nothing")
    func noStyles() {
        #expect(SiteStyles.extract(fromPage: "<html><head></head></html>") == nil)
    }

    @Test("Styles refresh weekly and survive a failed download")
    func refresh() async throws {
        let cache = FileManager.default.temporaryDirectory.appending(path: "styles-\(UUID().uuidString).json")
        let head = try Self.head()
        let day: TimeInterval = 86_400
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        let good = SiteStylesStore(cacheURL: cache) { _ in Data(head.utf8) }
        #expect(good.cached() == .fallback)
        let first = await good.refreshed(now: t0)
        #expect(first.css.contains(".post__title"))
        #expect(good.cached() == first)

        let failing = SiteStylesStore(cacheURL: cache) { _ in throw URLError(.notConnectedToInternet) }
        #expect(await failing.refreshed(now: t0.addingTimeInterval(3 * day)) == first, "not stale yet")
        #expect(await failing.refreshed(now: t0.addingTimeInterval(8 * day)) == first, "stale, but the download failed")
    }

    @Test("Reads /assets/css/site.css: its font imports become font stylesheets, a 404 page is no stylesheet")
    func stylesheetFile() throws {
        let font = "https://fonts.googleapis.com/css2?family=Work+Sans:ital,wght@0,400;0,500;0,700;0,900;1,900&display=swap"
        let file = "\u{FEFF}@import url(\"\(font)\");\n/*! MAIN */:root{--brand-color: #533feb}.post__title{font-size:2em}\n"
        let styles = try #require(SiteStyles.parse(stylesheet: file, fetchedAt: Date(timeIntervalSince1970: 0)))
        #expect(styles.fontStylesheets == [font])
        #expect(styles.css == "/*! MAIN */:root{--brand-color: #533feb}.post__title{font-size:2em}")
        #expect(SiteStyles.parse(stylesheet: "<!DOCTYPE html><html><title>404</title></html>") == nil)
        #expect(SiteStyles.parse(stylesheet: "  ") == nil)
    }

    @Test("The store prefers the stylesheet file and falls back to the page when the file isn't served")
    func stylesheetFirst() async throws {
        let head = try Self.head()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let cssURL = URL(string: "https://tomarra.com/assets/css/site.css")!

        let withFile = SiteStylesStore(cacheURL: FileManager.default.temporaryDirectory.appending(path: "styles-\(UUID().uuidString).json")) { url in
            Data((url == cssURL ? ".from-file{color:red}" : head).utf8)
        }
        #expect(await withFile.refreshed(now: t0).css == ".from-file{color:red}")

        let withoutFile = SiteStylesStore(cacheURL: FileManager.default.temporaryDirectory.appending(path: "styles-\(UUID().uuidString).json")) { url in
            if url == cssURL { throw URLError(.fileDoesNotExist) }
            return Data(head.utf8)
        }
        let fromPage = await withoutFile.refreshed(now: t0)
        #expect(fromPage.css.contains(".post__title"))
        #expect(fromPage.fontStylesheets.contains { $0.hasPrefix("https://fonts.googleapis.com/") })
    }
}

