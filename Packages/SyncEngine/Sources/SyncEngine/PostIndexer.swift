import Foundation
import GitHubKit
import SiteKit

/// Where the indexer reads `main` from. `GitHubClient` in the app; a fake in tests.
public protocol PostSource: Sendable {
    func tree(ref: String, path: String) async throws -> Tree?
    func blobs(oids: [String], batchSize: Int) async throws -> [String: Blob]
}

extension GitHubClient: PostSource {}

/// Brings a `PostIndex` up to date with `main`, fetching only posts whose blob changed.
public struct PostIndexer: Sendable {
    let source: any PostSource
    let cache: BlobCache
    let ref: String

    public init(source: any PostSource, cache: BlobCache, ref: String = Site.defaultBranch) {
        self.source = source
        self.cache = cache
        self.ref = ref
    }

    public struct Result: Sendable {
        public let index: PostIndex
        /// How many post texts were downloaded; 0 when the tree hadn't changed.
        public let fetched: Int
    }

    public func refresh(from previous: PostIndex, now: Date = .now) async throws -> Result {
        guard let tree = try await source.tree(ref: ref, path: PostPath.directory) else {
            throw GitHubError.unexpectedResponse("\(ref):\(PostPath.directory) not found")
        }
        if tree.oid == previous.treeOid {
            return Result(index: PostIndex(treeOid: tree.oid, posts: previous.posts, updatedAt: now), fetched: 0)
        }

        let known = Dictionary(previous.posts.map { ($0.blobOid, $0) }, uniquingKeysWith: { a, _ in a })
        let files = tree.entries.filter { $0.type == "blob" && PostPath(path: $0.path) != nil }

        // Text for every changed file, from the cache when possible.
        var texts: [String: String] = [:]
        var missing: [String] = []
        for file in files where known[file.oid]?.path != file.path {
            if let text = cache.text(for: file.oid) { texts[file.oid] = text } else { missing.append(file.oid) }
        }
        let fetched = missing.isEmpty ? [:] : try await source.blobs(oids: missing, batchSize: 50)
        for (oid, blob) in fetched {
            guard let text = blob.text else { continue }
            try? cache.store(text, for: oid)
            texts[oid] = text
        }

        let posts = files.compactMap { file -> IndexedPost? in
            if let post = known[file.oid], post.path == file.path { return post }
            guard let text = texts[file.oid] else { return nil }
            return IndexedPost(path: file.path, blobOid: file.oid, text: text)
        }
        return Result(index: PostIndex(treeOid: tree.oid, posts: posts, updatedAt: now), fetched: fetched.count)
    }

    /// One post's full text, from the cache or GitHub.
    public func text(of post: IndexedPost) async throws -> String {
        if let text = cache.text(for: post.blobOid) { return text }
        guard let text = try await source.blobs(oids: [post.blobOid], batchSize: 1)[post.blobOid]?.text else {
            throw GitHubError.notFound
        }
        try? cache.store(text, for: post.blobOid)
        return text
    }
}
