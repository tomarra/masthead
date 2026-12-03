import Foundation

/// One local draft, as the extensions see it, for "Add to draft …".
public struct DraftSummary: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    /// The title, or a note's first words. Nil for a draft with neither yet.
    public var title: String?
    public var kind: PendingCapture.Kind
    public var updatedAt: Date

    public init(id: UUID, title: String?, kind: PendingCapture.Kind, updatedAt: Date) {
        self.id = id
        self.title = title
        self.kind = kind
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, kind, updatedAt = "updated_at"
    }
}

/// The app's local drafts, written to the App Group container whenever they change, because an
/// extension can't read the app's own storage:
///
///     <container>/drafts.json     [DraftSummary], most recently updated first
///
/// The file is replaced atomically, so a reader sees the old list or the new one.
public struct DraftList: Sendable {
    public static let filename = "drafts.json"

    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// The list in the shared App Group container. Nil when this process isn't entitled to the group.
    public static func shared() -> DraftList? {
        guard CaptureStore.isEntitledToAppGroup,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: CaptureStore.appGroupIdentifier)
        else { return nil }
        return DraftList(url: container.appending(path: filename))
    }

    public func write(_ drafts: [DraftSummary]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(drafts).write(to: url, options: .atomic)
    }

    /// The drafts, most recently updated first. Empty when there's no list yet. An entry this
    /// version can't read, such as a kind added later, is skipped rather than failing the rest.
    public func read() -> [DraftSummary] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let entries = (try? decoder.decode([Lenient].self, from: data)) ?? []
        return entries.compactMap(\.summary).sorted { $0.updatedAt > $1.updatedAt }
    }

    private struct Lenient: Decodable {
        let summary: DraftSummary?
        init(from decoder: any Decoder) throws {
            summary = try? DraftSummary(from: decoder)
        }
    }
}
