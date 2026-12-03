import Foundation
import GitHubKit
import SiteKit
import Testing
@testable import SyncEngine

/// A `_posts` tree and its blobs, in memory. Counts what was asked for.
final class FakeSource: PostSource, @unchecked Sendable {
    var files: [String: String]  // path → text
    private(set) var blobRequests: [[String]] = []
    private let lock = NSLock()

    init(_ files: [String: String]) { self.files = files }

    static func oid(_ text: String) -> String {
        // Stable fake oid: hex of a simple hash, padded to 40.
        var h: UInt64 = 1469598103934665603
        for b in text.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(repeating: "0", count: 24) + String(format: "%016llx", h)
    }

    func tree(ref: String, path: String) async throws -> Tree? {
        let entries = lock.withLock { files.sorted { $0.key < $1.key } }.map { path, text in
            TreeEntry(name: String(path.split(separator: "/").last!), path: path, type: "blob", oid: Self.oid(text))
        }
        return Tree(oid: Self.oid(entries.map { $0.path + $0.oid }.joined()), entries: entries)
    }

    func blobs(oids: [String], batchSize: Int) async throws -> [String: Blob] {
        lock.withLock { blobRequests.append(oids) }
        let byOid = Dictionary(lock.withLock { files.values }.map { (Self.oid($0), $0) }, uniquingKeysWith: { a, _ in a })
        return Dictionary(uniqueKeysWithValues: oids.compactMap { oid in
            byOid[oid].map { (oid, Blob(oid: oid, byteSize: $0.utf8.count, text: $0)) }
        })
    }

    var fetchedOids: Int { lock.withLock { blobRequests.joined().count } }
}

@Suite("Post index")
struct PostIndexerTests {
    static let race = """
    ---
    layout: post
    title: 2026 Happy Valley 70.3 Race Recap
    description: A good day overall.
    date: 2026-06-22
    image: 2026_Happy_Valley_Village.webp
    tags: triathlon
    ---

    Every race teaches you something.
    """
    static let link = """
    ---
    layout: link_post
    title: DeepSeek used OpenAI to train
    link_url: https://www.theverge.com/news/601195
    date: 2025-01-29
    tags: software ai
    ---

    Interesting, if [true](https://example.com). **Big** if.
    """
    static let old = """
    ---
    layout: post
    title: "GitHub for Mac"
    date: 2011-06-22
    tags: software mac
    ---

    ![Logo]({{site.baseurl}}/images/posts/Git_Logo.webp)

    GitHub released a Mac app today.
    """

    static func source() -> FakeSource {
        FakeSource([
            "_posts/2026-06-22-2026-Happy-Valley-70.3.md": race,
            "_posts/2025-01-29-DeepSeek.md": link,
            "_posts/2011-06-22-GitHub-for-Mac.md": old,
        ])
    }

    static func tempCache() -> BlobCache {
        BlobCache(directory: FileManager.default.temporaryDirectory.appending(path: "masthead-tests-\(UUID().uuidString)"))
    }

    @Test("First refresh downloads every post and indexes it newest first")
    func firstRefresh() async throws {
        let source = Self.source()
        let indexer = PostIndexer(source: source, cache: Self.tempCache())
        let result = try await indexer.refresh(from: .empty)
        #expect(result.fetched == 3)
        #expect(result.index.posts.map(\.slug) == ["2026-Happy-Valley-70.3", "DeepSeek", "GitHub-for-Mac"])

        let race = result.index.posts[0]
        #expect(race.title == "2026 Happy Valley 70.3 Race Recap")
        #expect(race.permalink == "/2026/06/22/2026-Happy-Valley-70.3.html")
        #expect(race.summary == "A good day overall.")
        #expect(race.image == "2026_Happy_Valley_Village.webp")

        let link = result.index.posts[1]
        #expect(link.postLayout == .linkPost)
        #expect(link.linkURL == "https://www.theverge.com/news/601195")
        #expect(link.summary == "Interesting, if true. Big if.")
        #expect(link.tags == ["software", "ai"])

        #expect(result.index.posts[2].summary == "GitHub released a Mac app today.", "images are skipped")
    }

    @Test("An unchanged tree downloads nothing")
    func unchanged() async throws {
        let source = Self.source()
        let indexer = PostIndexer(source: source, cache: Self.tempCache())
        let first = try await indexer.refresh(from: .empty)
        let second = try await indexer.refresh(from: first.index)
        #expect(second.fetched == 0)
        #expect(second.index.posts == first.index.posts)
        #expect(source.blobRequests.count == 1)
    }

    @Test("Only changed and new posts are downloaded; deleted ones drop out")
    func incremental() async throws {
        let source = Self.source()
        let indexer = PostIndexer(source: source, cache: Self.tempCache())
        let first = try await indexer.refresh(from: .empty)

        source.files["_posts/2025-01-29-DeepSeek.md"] = Self.link.replacingOccurrences(of: "train", with: "train it")
        source.files["_posts/2026-07-04-New.md"] = "---\nlayout: post\ntitle: New\ndate: 2026-07-04\ntags: misc\n---\n\nHi.\n"
        source.files["_posts/2011-06-22-GitHub-for-Mac.md"] = nil

        let second = try await indexer.refresh(from: first.index)
        #expect(second.fetched == 2)
        #expect(second.index.posts.map(\.slug) == ["New", "2026-Happy-Valley-70.3", "DeepSeek"])
        #expect(second.index.posts[2].title == "DeepSeek used OpenAI to train it")
    }

    @Test("A renamed file keeps its text but gets its new path")
    func rename() async throws {
        let source = Self.source()
        let indexer = PostIndexer(source: source, cache: Self.tempCache())
        let first = try await indexer.refresh(from: .empty)
        source.files["_posts/2011-06-22-GitHub-for-Mac.md"] = nil
        source.files["_posts/2011-06-22-GitHub-Mac.md"] = Self.old
        let second = try await indexer.refresh(from: first.index)
        #expect(second.fetched == 0, "same blob, already cached")
        #expect(second.index.posts.contains { $0.slug == "GitHub-Mac" })
        #expect(!second.index.posts.contains { $0.slug == "GitHub-for-Mac" })
    }

    @Test("Post text comes from the cache once fetched")
    func textFromCache() async throws {
        let source = Self.source()
        let indexer = PostIndexer(source: source, cache: Self.tempCache())
        let index = try await indexer.refresh(from: .empty).index
        let requestsBefore = source.blobRequests.count
        #expect(try await indexer.text(of: index.posts[0]) == Self.race)
        #expect(source.blobRequests.count == requestsBefore)
    }

    @Test("A fresh cache rebuilds from the saved index without re-downloading unchanged posts")
    func persistedIndex() async throws {
        let source = Self.source()
        let cache = Self.tempCache()
        let store = PostIndexStore(url: cache.directory.appending(path: "index.json"))
        let first = try await PostIndexer(source: source, cache: cache).refresh(from: .empty)
        try store.save(first.index)
        let loaded = try #require(store.load())
        #expect(loaded == first.index)
        #expect(try await PostIndexer(source: source, cache: cache).refresh(from: loaded).fetched == 0)
    }

    @Test("Non-post files in _posts are ignored")
    func ignoresOthers() async throws {
        let source = Self.source()
        source.files["_posts/README.md"] = "notes"
        source.files["_posts/2020-01-01-Broken.md"] = "no front matter"
        let index = try await PostIndexer(source: source, cache: Self.tempCache()).refresh(from: .empty).index
        #expect(index.posts.count == 3)
    }

    @Test("Filters by kind, tag, year and search terms")
    func filters() async throws {
        let index = try await PostIndexer(source: Self.source(), cache: Self.tempCache()).refresh(from: .empty).index
        let slugs = { (f: PostFilter) in f.apply(to: index.posts).map(\.slug) }
        #expect(slugs(PostFilter()) == ["2026-Happy-Valley-70.3", "DeepSeek", "GitHub-for-Mac"])
        #expect(slugs(PostFilter(kind: .links)) == ["DeepSeek"])
        #expect(slugs(PostFilter(kind: .posts)) == ["2026-Happy-Valley-70.3", "GitHub-for-Mac"])
        #expect(slugs(PostFilter(kind: .notes)) == [])
        #expect(slugs(PostFilter(tag: "software")) == ["DeepSeek", "GitHub-for-Mac"])
        #expect(slugs(PostFilter(year: 2011)) == ["GitHub-for-Mac"])
        #expect(slugs(PostFilter(search: "happy valley")) == ["2026-Happy-Valley-70.3"])
        #expect(slugs(PostFilter(search: "theverge")) == ["DeepSeek"])
        #expect(slugs(PostFilter(kind: .posts, tag: "software", search: "mac")) == ["GitHub-for-Mac"])
        #expect(index.tagCounts.first?.tag == "software")
        #expect(index.years == [2026, 2025, 2011])
    }

    @Test("Posts on the same day sort by time, newest first; no time sorts as midnight")
    func sameDayOrder() throws {
        func post(_ name: String, _ date: String) throws -> IndexedPost {
            try #require(IndexedPost(path: "_posts/2026-12-03-\(name).md", blobOid: name,
                                     text: "---\nlayout: micro\ndate: \(date)\n---\nHi\n"))
        }
        let index = PostIndex(treeOid: "t", posts: [
            try post("z-morning", "2026-12-03 08:15:00 -0600"),
            try post("a-evening", "2026-12-03 21:40:00 -0600"),
            try post("m-untimed", "2026-12-03"),
            try post("b-noon", "2026-12-03 12:00"),
        ], updatedAt: .now)
        #expect(index.posts.map(\.slug) == ["a-evening", "b-noon", "z-morning", "m-untimed"])
        #expect(index.posts.first?.time == PostTime(hour: 21, minute: 40, utcOffset: -21_600))
    }

    @Test("Summaries are trimmed at a word boundary")
    func summaryLength() {
        let body = "\n" + String(repeating: "word ", count: 100)
        let summary = IndexedPost.summary(ofBody: body, limit: 30)
        #expect(summary == "word word word word word word…")
    }
}
