import Foundation
import Testing
@testable import SiteKit

/// Golden tests against a copy of every post in the site repo (Tests/Fixtures/_posts).
@Suite("Site posts round-trip")
struct RoundTripTests {
    struct Fixture: CustomTestStringConvertible, Sendable {
        let name: String
        let data: Data
        var testDescription: String { name }
    }

    static let fixtures: [Fixture] = {
        let dir = Bundle.module.resourceURL!.appending(path: "Fixtures/_posts")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path())) ?? []
        return names.filter { $0.hasSuffix(".md") }.sorted().map {
            Fixture(name: $0, data: try! Data(contentsOf: dir.appending(path: $0)))
        }
    }()

    @Test("The fixture covers every post in the site")
    func fixtureCount() throws {
        // SOURCE.txt records how many posts were copied; all of them must be here.
        let source = try String(contentsOf: Bundle.module.resourceURL!.appending(path: "Fixtures/SOURCE.txt"), encoding: .utf8)
        let line = try #require(source.split(separator: "\n").first { $0.hasPrefix("posts: ") })
        #expect(Self.fixtures.count == Int(line.dropFirst(7)))
        #expect(Self.fixtures.count >= 78)
    }

    @Test("Parse and serialize is byte-identical", arguments: fixtures)
    func byteIdentical(_ fixture: Fixture) throws {
        let post = try Post(data: fixture.data)
        #expect(post.serializedData() == fixture.data)
    }

    @Test("Re-encoding every front-matter field reproduces the hand-written line", arguments: fixtures)
    func reencodeFields(_ fixture: Fixture) throws {
        var post = try Post(data: fixture.data)
        for key in post.frontMatter.keys {
            post.frontMatter.reencode(key)
        }
        #expect(post.serializedData() == fixture.data, "\(Self.firstDifference(post.serializedData(), fixture.data))")
    }

    @Test("Assigning every typed field its own value changes nothing", arguments: fixtures)
    func reassignTypedFields(_ fixture: Fixture) throws {
        var post = try Post(data: fixture.data)
        post.layout = post.layout
        post.title = post.title
        post.description = post.description
        post.linkURL = post.linkURL
        post.image = post.image
        post.date = post.date
        post.tags = post.tags
        #expect(post.serializedData() == fixture.data)
    }

    @Test("Every post has the fields its layout requires", arguments: fixtures)
    func requiredFields(_ fixture: Fixture) throws {
        let post = try Post(data: fixture.data)
        #expect(post.title?.isEmpty == false)
        #expect(post.date != nil)
        #expect(!post.tags.isEmpty)
        switch post.layout {
        case .post: #expect(post.linkURL == nil)
        case .linkPost: #expect(post.linkURL?.hasPrefix("https://") == true)
        default: Issue.record("unexpected layout \(String(describing: post.layout))")
        }
    }

    @Test("Filenames parse and rebuild exactly", arguments: fixtures)
    func filenames(_ fixture: Fixture) throws {
        let path = try #require(PostPath(path: "_posts/" + fixture.name))
        #expect(path.filename == fixture.name)
        #expect(Slug.isValid(path.slug), "slug \(path.slug)")
    }

    @Test("Permalinks match the live site's sitemap")
    func permalinksMatchSitemap() throws {
        let sitemap = try String(contentsOf: Bundle.module.resourceURL!.appending(path: "Fixtures/sitemap-post-urls.txt"), encoding: .utf8)
        let live = Set(sitemap.split(separator: "\n").map(String.init))
        let ours = try Set(Self.fixtures.map { f -> String in
            let post = try Post(data: f.data)
            let permalink = try #require(post.permalink(filename: f.name))
            return Site.url.absoluteString + permalink
        })
        #expect(ours.subtracting(live).sorted() == [])
        #expect(live.subtracting(ours).sorted() == [])
    }

    @Test("Tag counts cover every post")
    func tagCounts() throws {
        let posts = try Self.fixtures.map { try Post(data: $0.data) }
        let counts = Tags.counts(in: posts)
        #expect(counts.reduce(0) { $0 + $1.count } >= posts.count)
        #expect(counts.allSatisfy { $0.tag == Tags.normalize($0.tag) }, "every existing tag is already lowercase")
    }

    static func firstDifference(_ a: Data, _ b: Data) -> String {
        let a = String(decoding: a, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
        let b = String(decoding: b, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
        for (i, (x, y)) in zip(a, b).enumerated() where x != y {
            return "line \(i + 1): got «\(x)» expected «\(y)»"
        }
        return "line counts \(a.count) vs \(b.count)"
    }
}
