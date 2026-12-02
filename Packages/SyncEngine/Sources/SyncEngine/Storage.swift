import Foundation

/// File texts on disk, named by git blob oid. A blob's content never changes, so entries never go stale.
public struct BlobCache: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// `~/Library/Caches/Masthead/blobs` (or the app container's equivalent).
    public static func standard() -> BlobCache {
        BlobCache(directory: URL.cachesDirectory.appending(path: "Masthead/blobs", directoryHint: .isDirectory))
    }

    public func text(for oid: String) -> String? {
        guard isSafe(oid) else { return nil }
        return try? String(contentsOf: url(for: oid), encoding: .utf8)
    }

    public func store(_ text: String, for oid: String) throws {
        guard isSafe(oid) else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url(for: oid), options: .atomic)
    }

    private func url(for oid: String) -> URL {
        directory.appending(path: oid)
    }

    private func isSafe(_ oid: String) -> Bool {
        !oid.isEmpty && oid.allSatisfy(\.isHexDigit)
    }
}

/// Saves the last `PostIndex` as JSON so the post list shows instantly and works offline.
/// It's a cache: deleting it only means the next refresh downloads every post again.
public struct PostIndexStore: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public static func standard() -> PostIndexStore {
        PostIndexStore(url: URL.cachesDirectory.appending(path: "Masthead/post-index.json"))
    }

    public func load() -> PostIndex? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(PostIndex.self, from: data)
    }

    public func save(_ index: PostIndex) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(index).write(to: url, options: .atomic)
    }
}
