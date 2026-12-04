import SiteKit
import Testing
@testable import PreviewKit

@Suite("Home-page cards like _includes/article-content.html")
struct HomeCardTests {
    @Test("A post shows its title, date, read time and description, not its body")
    func post() throws {
        let post = try Post(parsing: "---\nlayout: post\ntitle: Ice & Snow\ndescription: A <em>cold</em> morning.\ndate: 2026-12-02\ntags: winter\n---\n\nThe whole body.\n")
        let html = PostPage(post: post, filename: "_posts/2026-12-02-Ice.md").homeCardDocument(styles: .fallback)
        #expect(html.contains("<h2 class=\"article__title\"><a>Ice &amp; Snow"))
        #expect(html.contains("<time class=\"article__date\">02 December 2026</time> – <span class=\"article__minutes\">1 min read</span>"))
        #expect(html.contains("<div class=\"article__excerpt\">A <em>cold</em> morning.</div>"))
        #expect(!html.contains("The whole body."))
        #expect(html.contains("href=\"/tags/index.html#winter\" class=\"article__tag\">winter</a>"))
    }

    @Test("A link post shows its text as the excerpt and links to the original")
    func linkPost() throws {
        let post = try Post(parsing: "---\nlayout: link_post\ntitle: Worth reading\nlink_url: https://example.com/a\ndate: 2026-12-02\n---\n\nWhy it's **good**.\n")
        let html = PostPage(post: post, filename: "_posts/2026-12-02-Worth.md").homeCardDocument(styles: .fallback)
        #expect(html.contains("<a href=\"https://example.com/a\">🔗 Worth reading"))
        let excerpt = try #require(html.range(of: "article__excerpt")), text = try #require(html.range(of: "<strong>good</strong>"))
        #expect(excerpt.lowerBound < text.lowerBound)
        #expect(html.contains("Original Link</a> | <a>Permalink</a>"))
        #expect(!html.contains("min read"))
    }

    @Test("A note shows in full, with no title, and its date as the permalink")
    func note() throws {
        let post = try Post(parsing: "---\nlayout: micro\ndate: 2026-12-02\n---\n\nShort and **sweet**.\n")
        let html = PostPage(post: post, filename: "_posts/2026-12-02-Short.md").homeCardDocument(styles: .fallback)
        #expect(!html.contains("article__title"))
        #expect(html.contains("<strong>sweet</strong>"))
        #expect(html.contains("<a><time class=\"article__date\">02 December 2026</time></a>"))
    }
}
