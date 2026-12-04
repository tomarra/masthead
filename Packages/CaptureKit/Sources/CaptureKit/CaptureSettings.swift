import Foundation

/// The app's settings the extensions need, written to the App Group container because an extension
/// can't read the app's own preferences:
///
///     <container>/settings.json
///
/// Missing or unreadable means the defaults.
public struct CaptureSettings: Codable, Hashable, Sendable {
    public static let filename = "settings.json"

    /// Settings › Images › Maximum size: the long edge, in pixels, shared photos are scaled down to.
    /// Nil means MediaKit's default.
    public var imageMaxLongEdge: Int?

    public init(imageMaxLongEdge: Int? = nil) {
        self.imageMaxLongEdge = imageMaxLongEdge
    }

    private enum CodingKeys: String, CodingKey {
        case imageMaxLongEdge = "image_max_long_edge"
    }

    /// Where the settings live in the shared App Group container. Nil when this process isn't entitled to the group.
    public static func sharedURL() -> URL? {
        guard CaptureStore.isEntitledToAppGroup,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: CaptureStore.appGroupIdentifier)
        else { return nil }
        return container.appending(path: filename)
    }

    /// The settings at `url`, or the defaults.
    public static func read(from url: URL?) -> CaptureSettings {
        guard let url, let data = try? Data(contentsOf: url),
              let settings = try? JSONDecoder().decode(CaptureSettings.self, from: data) else { return CaptureSettings() }
        return settings
    }

    public func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
