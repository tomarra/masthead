import Foundation
import GitHubKit
import Observation
import PreviewKit
import SiteKit
import SyncEngine

/// The posts on `main`: the cached index, refreshes, the sidebar's filters and the site's styles.
@MainActor
@Observable
final class Library {
    enum Section: Hashable {
        case drafts
        case published
        case kind(PostFilter.Kind)
        case tag(String)
        case year(Int)
        /// Site › Dictionary: the cspell word list.
        case dictionary
        case linkHealth
    }

    private(set) var index: PostIndex
    private(set) var isRefreshing = false
    private(set) var problem: String?
    private(set) var styles: SiteStyles

    var section: Section = .published
    var search = ""
    var selection: IndexedPost.ID?

    private let indexer: PostIndexer
    private let store: PostIndexStore
    private let styleStore: SiteStylesStore
    private let now: @Sendable () -> Date

    init(
        source: any PostSource,
        cache: BlobCache = .standard(),
        store: PostIndexStore = .standard(),
        styleStore: SiteStylesStore = SiteStylesStore(),
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        indexer = PostIndexer(source: source, cache: cache)
        self.store = store
        self.styleStore = styleStore
        self.now = now
        index = store.load() ?? .empty
        styles = styleStore.cached()
    }

    var filter: PostFilter {
        var filter = PostFilter(search: search)
        switch section {
        case .drafts, .published, .dictionary, .linkHealth: break
        case .kind(let kind): filter.kind = kind
        case .tag(let tag): filter.tag = tag
        case .year(let year): filter.year = year
        }
        return filter
    }

    var visiblePosts: [IndexedPost] { filter.apply(to: index.posts) }

    var selectedPost: IndexedPost? {
        selection.flatMap { id in index.posts.first { $0.id == id } }
    }

    func count(of kind: PostFilter.Kind) -> Int {
        PostFilter(kind: kind).apply(to: index.posts).count
    }

    var hasLoaded: Bool { !index.treeOid.isEmpty }

    /// Brings the index up to date with `main`. Cheap when nothing changed: one GraphQL call.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let result = try await indexer.refresh(from: index, now: now())
            index = result.index
            try? store.save(index)
            problem = nil
            if let selection, !index.posts.contains(where: { $0.id == selection }) { self.selection = nil }
        } catch {
            problem = Session.describe(error)
        }
    }

    func refreshStyles(force: Bool = false) async {
        styles = await styleStore.refreshed(force: force, now: now())
    }

    func text(of post: IndexedPost) async throws -> String {
        try await indexer.text(of: post)
    }
}
