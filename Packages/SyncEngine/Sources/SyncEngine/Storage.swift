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
    /// The least time between two history revisions of a draft while it's being typed. Saves come
    /// every half second, so without this the 50 kept revisions covered under a minute of typing.
    public let revisionInterval: TimeInterval
    /// How many revisions each draft keeps.
    public static let revisionLimit = 50
    private let now: @Sendable () -> Date

    public init(directory: URL, revisionInterval: TimeInterval = 5 * 60, now: @escaping @Sendable () -> Date = { .now }) {
        self.directory = directory
        self.revisionInterval = revisionInterval
        self.now = now
    }

    public static func standard() -> DraftStore {
        DraftStore(directory: URL.applicationSupportDirectory.appending(path: "Masthead/Drafts", directoryHint: .isDirectory))
    }

    public struct LoadResult: Sendable {
        public var drafts: [Draft]
        public var unreadableFiles: [String]
    }

    public func loadReport() -> LoadResult {
        guard FileManager.default.fileExists(atPath: directory.path()) else {
            return LoadResult(drafts: [], unreadableFiles: [])
        }
        do {
            let names = try FileManager.default.contentsOfDirectory(atPath: directory.path())
            var result = LoadResult(drafts: [], unreadableFiles: [])
            for name in names.sorted() where name.hasSuffix(".json") {
                do {
                    let data = try Data(contentsOf: directory.appending(path: name))
                    result.drafts.append(try JSONDecoder().decode(Draft.self, from: data))
                } catch { result.unreadableFiles.append(name) }
            }
            result.drafts.sort { $0.updatedAt > $1.updatedAt }
            return result
        } catch {
            return LoadResult(drafts: [], unreadableFiles: [directory.path()])
        }
    }

    public func loadAll() -> [Draft] { loadReport().drafts }

    /// Immutable snapshots, saved before replacing the current document. Keep the latest 50.
    public func revisions(for id: Draft.ID) throws -> [Draft] {
        let folder = historyDirectory(id)
        guard FileManager.default.fileExists(atPath: folder.path()) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
            .compactMap { try? JSONDecoder().decode(Draft.self, from: Data(contentsOf: $0)) }
    }

    private func historyDirectory(_ id: Draft.ID) -> URL {
        directory.appending(path: "History/\(id.uuidString)", directoryHint: .isDirectory)
    }

    /// Saves the draft, first keeping the saved copy in its history when the text or images changed
    /// and the newest revision is at least `revisionInterval` old. `keepingRevision` keeps it
    /// regardless, for text replaced from outside the editor (GitHub's version, a restore, Publish's
    /// date stamp) so the words it replaces can always be got back.
    public func save(_ draft: Draft, keepingRevision: Bool = false) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let current = url(for: draft.id)
        if FileManager.default.fileExists(atPath: current.path()) {
            let previous = try Data(contentsOf: current)
            // Never overwrite a damaged original; surface the error and leave it recoverable.
            let old = try JSONDecoder().decode(Draft.self, from: previous)
            if old.text != draft.text || old.images != draft.images {
                let folder = historyDirectory(draft.id)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                    .filter { $0.pathExtension == "json" }
                let newest = files.compactMap { Self.revisionDate($0) }.max()
                if keepingRevision || newest.map({ now().timeIntervalSince($0) >= revisionInterval }) ?? true {
                    let name = String(format: "%.3f", now().timeIntervalSince1970) + "-\(UUID().uuidString).json"
                    try previous.write(to: folder.appending(path: name), options: .atomic)
                    let kept = (files + [folder.appending(path: name)]).sorted { $0.lastPathComponent > $1.lastPathComponent }
                    for file in kept.dropFirst(Self.revisionLimit) { try FileManager.default.removeItem(at: file) }
                }
            }
        }
        try encoder.encode(draft).write(to: current, options: .atomic)
    }

    /// When a revision was kept, from its filename: `<seconds since 1970>-<uuid>.json`.
    static func revisionDate(_ file: URL) -> Date? {
        file.lastPathComponent.split(separator: "-", maxSplits: 1).first
            .flatMap { TimeInterval($0) }.map(Date.init(timeIntervalSince1970:))
    }

    /// Deletes the draft, its images and its history.
    public func delete(_ id: Draft.ID) throws {
        for url in [url(for: id), imageDirectory(for: id), historyDirectory(id)] where FileManager.default.fileExists(atPath: url.path()) {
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

    /// Renames an image's file beside the draft. `to` must be free.
    public func renameImage(_ filename: String, to newName: String, for id: Draft.ID) throws {
        try FileManager.default.moveItem(at: try imageURL(filename, for: id), to: try imageURL(newName, for: id))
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
