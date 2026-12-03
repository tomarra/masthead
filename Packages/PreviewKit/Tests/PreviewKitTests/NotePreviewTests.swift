import SiteKit
import Testing
@testable import PreviewKit

@Suite("Notes preview like _layouts/micro.html")
struct NotePreviewTests {
    @Test("No title or read time; the note, then its date as the permalink, then tags")
    func note() throws {
        let post = try Post(parsing: "---\nlayout: micro\ndate: 2026-12-02\ntags: masthead\n---\n\nShort and **sweet**.\n")
        let html = PostPage(post: post, filename: "_posts/2026-12-02-Short-and-sweet.md").document(styles: .fallback)
        #expect(html.contains("post post--micro"))
        #expect(!html.contains("class=\"post__title\""))
        #expect(!html.contains("min read"))
        #expect(html.contains("<strong>sweet</strong>"))
        #expect(html.contains("<time class=\"post__date\">02 December 2026</time>"))
        #expect(html.contains("class=\"post__tag\">masthead</a>"))
        let content = try #require(html.range(of: "Short and")), date = try #require(html.range(of: "post__date"))
        #expect(content.lowerBound < date.lowerBound)
    }
}
