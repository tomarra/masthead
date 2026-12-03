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

/// Drafts on disk, one JSON file each. Unlike the caches above this isn't disposable: a draft that
/// hasn't synced yet exists only here, so it lives in Application Support, not Caches.
public struct DraftStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public static func standard() -> DraftStore {
        DraftStore(directory: URL.applicationSupportDirectory.appending(path: "Masthead/Drafts", directoryHint: .isDirectory))
    }

    /// Every readable draft, most recently edited first. A file that won't decode is skipped, not deleted.
    public func loadAll() -> [Draft] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path())) ?? []
        let decoder = JSONDecoder()
        return names.filter { $0.hasSuffix(".json") }.compactMap { name in
            (try? Data(contentsOf: directory.appending(path: name))).flatMap { try? decoder.decode(Draft.self, from: $0) }
        }
        .sorted { $0.updatedAt > $1.updatedAt }
    }

    public func save(_ draft: Draft) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(draft).write(to: url(for: draft.id), options: .atomic)
    }

    /// Deletes the draft and its images.
    public func delete(_ id: Draft.ID) throws {
        for url in [url(for: id), imageDirectory(for: id)] where FileManager.default.fileExists(atPath: url.path()) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private func url(for id: Draft.ID) -> URL {
        directory.appending(path: "\(id.uuidString).json")
    }

    // MARK: Images

    /// Saves an image's WebP bytes beside the draft. The filename must be a bare name, no slashes.
    public func saveImage(_ data: Data, filename: String, for id: Draft.ID) throws {
        let folder = imageDirectory(for: id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: try imageURL(filename, for: id), options: .atomic)
    }

    /// Where an image is on disk, for the preview. Nil when the draft doesn't have it.
    public func imageFileURL(_ filename: String, for id: Draft.ID) -> URL? {
        guard let url = try? imageURL(filename, for: id), FileManager.default.fileExists(atPath: url.path()) else { return nil }
        return url
    }

    private func imageDirectory(for id: Draft.ID) -> URL {
        directory.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    private func imageURL(_ filename: String, for id: Draft.ID) throws -> URL {
        guard !filename.isEmpty, !filename.contains("/"), !filename.hasPrefix(".") else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        return imageDirectory(for: id).appending(path: filename)
    }
}

/// Where a sync gets the bytes of a draft's images.
public protocol DraftImageSource: Sendable {
    func imageData(_ filename: String, for id: Draft.ID) throws -> Data
}

extension DraftStore: DraftImageSource {
    public func imageData(_ filename: String, for id: Draft.ID) throws -> Data {
        try Data(contentsOf: try imageURL(filename, for: id))
    }
}
