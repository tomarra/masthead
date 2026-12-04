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
        case maintenance
        /// Site › Activity: open PRs, recent merges, deploys.
        case activity
    }

    private(set) var index: PostIndex
    private(set) var isRefreshing = false
    private(set) var problem: String?
    private(set) var styles: SiteStyles
    /// The site's cspell words on `main`, which the editor's spell checker accepts too. Remembered
    /// between launches, so it works offline.
    private(set) var knownWords: Set<String>

    var section: Section = .published
    var search = ""
    var selection: IndexedPost.ID?
    /// How the list orders posts (View › Sort By), remembered between launches.
    var sort: PostSort {
        didSet { defaults.set(sort.rawValue, forKey: PostSort.defaultsKey) }
    }

    private let indexer: PostIndexer
    private let source: any PostSource
    private let cache: BlobCache
    private let store: PostIndexStore
    private let styleStore: SiteStylesStore
    private let now: @Sendable () -> Date
    private let defaults: UserDefaults

    init(
        source: any PostSource,
        cache: BlobCache = .standard(),
        store: PostIndexStore = .standard(),
        styleStore: SiteStylesStore = SiteStylesStore(),
        defaults: UserDefaults = .standard,
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.defaults = defaults
        sort = PostSort(rawValue: defaults.string(forKey: PostSort.defaultsKey) ?? "") ?? .newest
        indexer = PostIndexer(source: source, cache: cache)
        self.source = source
        self.cache = cache
        knownWords = Set(defaults.stringArray(forKey: Self.knownWordsKey) ?? [])
        self.store = store
        self.styleStore = styleStore
        self.now = now
        index = store.load() ?? .empty
        styles = styleStore.cached()
    }

    var filter: PostFilter {
        var filter = PostFilter(search: search)
        switch section {
        case .drafts, .published, .dictionary, .linkHealth, .maintenance, .activity: break
        case .kind(let kind): filter.kind = kind
        case .tag(let tag): filter.tag = tag
        case .year(let year): filter.year = year
        }
        return filter
    }

    var visiblePosts: [IndexedPost] { sort.apply(to: filter.apply(to: index.posts)) }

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

    static let knownWordsKey = "library.knownWords"

    /// Rereads `.vscode/cspell.json` on `main`. Two small calls, and the text comes from the blob cache
    /// when it hasn't changed. A failure keeps the words already known.
    func refreshKnownWords() async {
        let path = CSpellDictionary.path as NSString
        do {
            guard let tree = try await source.tree(ref: Site.defaultBranch, path: path.deletingLastPathComponent),
                  let entry = tree.entries.first(where: { $0.name == path.lastPathComponent && $0.type == "blob" }) else { return }
            let text: String
            if let cached = cache.text(for: entry.oid) {
                text = cached
            } else {
                guard let fetched = try await source.blobs(oids: [entry.oid], batchSize: 1)[entry.oid]?.text else { return }
                try? cache.store(fetched, for: entry.oid)
                text = fetched
            }
            let words = Set(try CSpellDictionary(text: text).words)
            guard words != knownWords else { return }
            knownWords = words
            defaults.set(words.sorted(), forKey: Self.knownWordsKey)
        } catch {
            // Offline or unreadable: the remembered list still applies.
        }
    }

    func text(of post: IndexedPost) async throws -> String {
        try await indexer.text(of: post)
    }
}

extension Library.Section {
    /// A string for `@SceneStorage`, so a window reopens where it was.
    var storageKey: String {
        switch self {
        case .drafts: "drafts"
        case .published: "published"
        case .dictionary: "dictionary"
        case .linkHealth: "linkHealth"
        case .maintenance: "maintenance"
        case .activity: "activity"
        case .kind(let kind): "kind:\(kind.rawValue)"
        case .tag(let tag): "tag:\(tag)"
        case .year(let year): "year:\(year)"
        }
    }

    init?(storageKey: String) {
        switch storageKey {
        case "drafts": self = .drafts
        case "published": self = .published
        case "dictionary": self = .dictionary
        case "linkHealth": self = .linkHealth
        case "maintenance": self = .maintenance
        case "activity": self = .activity
        default:
            let parts = storageKey.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            switch parts[0] {
            case "kind": guard let kind = PostFilter.Kind(rawValue: parts[1]) else { return nil }; self = .kind(kind)
            case "tag": self = .tag(parts[1])
            case "year": guard let year = Int(parts[1]) else { return nil }; self = .year(year)
            default: return nil
            }
        }
    }
}

/// The post list's order.
enum PostSort: String, CaseIterable, Identifiable {
    case newest, oldest, title, readTime

    static let defaultsKey = "postSort"
    private static let midnight = PostTime(hour: 0, minute: 0)
    var id: Self { self }

    var name: String {
        switch self {
        case .newest: "Newest First"
        case .oldest: "Oldest First"
        case .title: "Title"
        case .readTime: "Longest Read"
        }
    }

    func apply(to posts: [IndexedPost]) -> [IndexedPost] {
        // Ties fall back to the path, so the order never shuffles between refreshes.
        func newer(_ a: IndexedPost, _ b: IndexedPost) -> Bool {
            if a.date != b.date { return a.date > b.date }
            if a.time != b.time { return (a.time ?? Self.midnight) > (b.time ?? Self.midnight) }
            return a.path > b.path
        }
        switch self {
        case .newest:
            return posts.sorted(by: newer)
        case .oldest:
            return posts.sorted { newer($1, $0) }
        case .title:
            return posts.sorted {
                let order = ($0.title ?? $0.slug).localizedStandardCompare($1.title ?? $1.slug)
                return order == .orderedSame ? newer($0, $1) : order == .orderedAscending
            }
        case .readTime:
            return posts.sorted { $0.wordCount != $1.wordCount ? $0.wordCount > $1.wordCount : newer($0, $1) }
        }
    }
}
