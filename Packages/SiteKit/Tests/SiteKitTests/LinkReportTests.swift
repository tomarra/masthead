import Foundation
import Testing
@testable import SiteKit

@Suite("Link Checker Report parsing (real issue bodies)")
struct LinkReportTests {
    static func report(_ name: String) throws -> String {
        try String(contentsOf: Bundle.module.resourceURL!.appending(path: "LinkReports/\(name)"), encoding: .utf8)
    }

    @Test("The newer format: timeouts with their line and column; redirects are skipped")
    func newerFormat() throws {
        let links = LinkCheckReport.brokenLinks(in: try Self.report("issue-101.md"))
        #expect(links == [
            BrokenLink(path: "_includes/footer.html", url: "https://jekyllthemes.io/developers/artem-sheludko",
                       status: .timeout, detail: "Request timed out", line: 16, column: 22),
            BrokenLink(path: "_posts/2025-01-26-New-Website-Design.md", url: "https://jekyllthemes.io/theme/joseph-blog-jekyll-theme",
                       status: .timeout, detail: "Request timed out", line: 13, column: 182),
        ])
    }

    @Test("The older format: [status] [url](url) | reason, in report order")
    func olderFormat() throws {
        let links = LinkCheckReport.brokenLinks(in: try Self.report("issue-41.md"))
        #expect(links.count == 5)
        #expect(links.map(\.path) == ["_posts/2011-07-10-What-Was-Once-Great-The-Tale-of-RIM.md", "about.md",
                                      "_posts/2011-06-28-Getting-Venture-Capital-from-Actual-Consumers.md",
                                      "_posts/2011-06-28-Getting-Venture-Capital-from-Actual-Consumers.md",
                                      "_posts/2011-06-28-Getting-Venture-Capital-from-Actual-Consumers.md"])
        #expect(links[0].url == "http://blogs.wsj.com/tech-europe/2011/02/09/full-text-nokia-ceo-stephen-elops-burning-platform-memo/")
        #expect(links[0].status == .http(401))
        #expect(links[0].detail == "Cached: Error (cached)")
        #expect(links[0].line == nil)
        #expect(links[3].url == "https://www.kickstarter.com/")
        #expect(links[3].status == .http(403))
        #expect(links[3].detail == "Failed: Network error: Forbidden")
    }

    @Test("ERR statuses, and URLs holding Liquid, pipes and dollar signs")
    func oddURLs() throws {
        let links = LinkCheckReport.brokenLinks(in: try Self.report("issue-37.md"))
        #expect(links.count == 8)
        let liquid = try #require(links.first { $0.path == "_layouts/post.html" })
        #expect(liquid.url == "https://www.facebook.com/sharer/sharer.php?u={{%20site.url%20}}{{%20page.url%20}}&t={{%20page.title%20|%20uri_escape%20}}")
        #expect(liquid.status == .http(500))
        let redirects = try #require(links.first { $0.path == "_posts/2017-05-31-Making-DASOW.md" })
        #expect(redirects.status == .error)
        #expect(redirects.url == "http://www.bluemic.com/products/yeti/")
        #expect(redirects.detail.hasPrefix("Failed: Network error: error following redirect"))
        #expect(links.contains { $0.url == "http://www.isuppli.com/Teardowns/News/Pages/HP-TouchPad-Carries-$318-Bill-of-Materials.aspx" })
    }

    @Test("A 404 in the newer format, with ./ dropped from the path")
    func notFound() throws {
        let links = LinkCheckReport.brokenLinks(in: try Self.report("issue-sample-404.md"))
        #expect(links.map(\.status) == [.http(404), .error, .http(410)])
        #expect(links[0] == BrokenLink(path: "_posts/2011-06-22-GitHub-for-Mac.md", url: "https://github.com/apps/desktop", status: .http(404),
                                       detail: "Rejected status code (this depends on your \"accept\" configuration): Not Found",
                                       line: 10, column: 17))
        #expect(links.map(\.status.description) == ["404", "Error", "410"])
    }

    @Test("A report with nothing broken, and junk, gives no links")
    func empty() {
        #expect(LinkCheckReport.brokenLinks(in: "").isEmpty)
        #expect(LinkCheckReport.brokenLinks(in: "## Redirects per input\n\n### Redirects in a.md\n\n* http://a --[301]--> https://a\n").isEmpty)
        #expect(LinkCheckReport.brokenLinks(in: "* [404] <https://outside-a-section>\n").isEmpty)
    }

    @Test("The same link listed twice for a file counts once")
    func duplicates() {
        let body = "### Errors in a.md\n\n* [404] <https://x.test/a> | Not Found\n* [404] <https://x.test/a> | Not Found\n"
        #expect(LinkCheckReport.brokenLinks(in: body).count == 1)
    }
}
