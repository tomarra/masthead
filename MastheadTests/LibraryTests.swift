import Foundation
import PreviewKit
import SyncEngine
import Testing
@testable import Masthead

@MainActor
@Suite("Library")
struct LibraryTests {
    /// A temporary `_posts` folder served through the demo source, with throwaway caches.
    static func library(_ files: [String: String]) throws -> (Library, URL) {
        let root = URL.temporaryDirectory.appending(path: "library-tests-\(UUID().uuidString)")
        let posts = root.appending(path: "_posts")
        try FileManager.default.createDirectory(at: posts, withIntermediateDirectories: true)
        for (name, text) in files { try text.write(to: posts.appending(path: name), atomically: true, encoding: .utf8) }
        let library = Library(
            source: LocalPostSource(directory: posts),
            cache: BlobCache(directory: root.appending(path: "blobs")),
            store: PostIndexStore(url: root.appending(path: "index.json")),
            styleStore: SiteStylesStore(cacheURL: root.appending(path: "styles.json")) { _ in throw URLError(.notConnectedToInternet) },
            defaults: UserDefaults(suiteName: "library-tests-\(UUID().uuidString)")!
        )
        return (library, posts)
    }

    static let files = [
        "2026-06-22-Race.md": "---\nlayout: post\ntitle: Race\ndate: 2026-06-22\ntags: triathlon\n---\n\nSwim, bike, run.\n",
        "2025-01-29-Link.md": "---\nlayout: link_post\ntitle: A Link\nlink_url: https://example.com\ndate: 2025-01-29\ntags: software\n---\n\nWorth a read.\n",
        "2011-06-22-Old.md": "---\nlayout: post\ntitle: Old\ndate: 2011-06-22\ntags: software mac\n---\n\nHello.\n",
    ]

    @Test("Refresh fills the index; sections and search narrow the list")
    func sections() async throws {
        let (library, _) = try Self.library(Self.files)
        #expect(!library.hasLoaded)
        await library.refresh()
        #expect(library.hasLoaded)
        #expect(library.visiblePosts.map(\.slug) == ["Race", "Link", "Old"])

        library.section = .kind(.links)
        #expect(library.visiblePosts.map(\.slug) == ["Link"])
        library.section = .tag("software")
        #expect(library.visiblePosts.map(\.slug) == ["Link", "Old"])
        library.search = "mac"
        #expect(library.visiblePosts.map(\.slug) == ["Old"])
        library.section = .year(2026)
        library.search = ""
        #expect(library.visiblePosts.map(\.slug) == ["Race"])
        #expect(library.count(of: .posts) == 2)
    }

    @Test("The index survives a relaunch, and a deleted selection is cleared")
    func persistence() async throws {
        let (library, posts) = try Self.library(Self.files)
        await library.refresh()
        library.selection = library.index.posts.first { $0.slug == "Old" }?.id
        #expect(try await library.text(of: try #require(library.selectedPost)).contains("Hello."))

        try FileManager.default.removeItem(at: posts.appending(path: "2011-06-22-Old.md"))
        await library.refresh()
        #expect(library.selection == nil)
        #expect(library.index.posts.count == 2)
    }

    @Test("Sort By orders the list, and the choice is remembered")
    func sorting() async throws {
        let (library, _) = try Self.library(Self.files)
        await library.refresh()
        library.sort = .oldest
        #expect(library.visiblePosts.map(\.slug) == ["Old", "Link", "Race"])
        library.sort = .title
        #expect(library.visiblePosts.map(\.title) == ["A Link", "Old", "Race"])
        library.section = .tag("software")
        library.sort = .newest
        #expect(library.visiblePosts.map(\.slug) == ["Link", "Old"], "sorting applies after the filter")

        let defaults = UserDefaults(suiteName: "library-sort-\(UUID().uuidString)")!
        let root = URL.temporaryDirectory.appending(path: "library-sort-\(UUID().uuidString)")
        func make() -> Library {
            Library(source: LocalPostSource(directory: root), cache: BlobCache(directory: root.appending(path: "b")),
                    store: PostIndexStore(url: root.appending(path: "i.json")), defaults: defaults)
        }
        make().sort = .readTime
        #expect(make().sort == .readTime)
    }

    @Test("A window's section survives as a string", arguments: [
        Library.Section.drafts, .published, .dictionary, .linkHealth, .kind(.links), .tag("swift:ui"), .year(2011),
    ])
    func sectionStorage(_ section: Library.Section) {
        #expect(Library.Section(storageKey: section.storageKey) == section)
    }

    @Test func unknownStoredSectionsAreIgnored() {
        #expect(Library.Section(storageKey: "") == nil)
        #expect(Library.Section(storageKey: "kind:poems") == nil)
        #expect(Library.Section(storageKey: "year:later") == nil)
    }

    @Test("Without the network, styles fall back instead of failing")
    func stylesOffline() async throws {
        let (library, _) = try Self.library(Self.files)
        await library.refreshStyles()
        #expect(library.styles == .fallback)
    }
}
