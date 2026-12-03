import Foundation

/// Finds an Internet Archive copy of a page, for Link health's Replace. The app asks the Wayback
/// Machine; tests use a fake, so they never reach the network.
public protocol ArchiveLookup: Sendable {
    /// The archived copy closest to `date` (the post's date), or nil when there is none.
    func snapshot(of url: String, near date: Date?) async throws -> ArchiveSnapshot?
}

public struct ArchiveSnapshot: Hashable, Sendable {
    /// Such as `http://web.archive.org/web/20140815000000/http://example.com/`.
    public let url: URL
    public let timestamp: Date?

    public init(url: URL, timestamp: Date?) {
        self.url = url
        self.timestamp = timestamp
    }
}

/// The Wayback Machine availability API: `https://archive.org/wayback/available?url=…&timestamp=YYYYMMDD`.
public enum WaybackAvailability {
    public static let endpoint = URL(string: "https://archive.org/wayback/available")!

    public static func request(for url: String, near date: Date?) -> URLRequest {
        // Encode the URL fully, so its own `?`, `&` and `=` stay part of the value.
        let value = url.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~:/"))) ?? url
        var query = "url=\(value)"
        if let date { query += "&timestamp=\(timestampFormatter.string(from: date))" }
        var request = URLRequest(url: URL(string: "\(endpoint.absoluteString)?\(query)")!, timeoutInterval: 20)
        request.setValue("Masthead", forHTTPHeaderField: "User-Agent")
        return request
    }

    /// The closest snapshot that loaded (status 200), as https. Nil when the archive has none.
    public static func parse(_ data: Data) throws -> ArchiveSnapshot? {
        struct Response: Decodable {
            struct Snapshots: Decodable { let closest: Closest? }
            struct Closest: Decodable { let available: Bool?; let url: String?; let timestamp: String?; let status: String? }
            let archived_snapshots: Snapshots?
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard let closest = response.archived_snapshots?.closest, closest.available != false,
              closest.status.map({ $0.hasPrefix("2") }) ?? true,
              var text = closest.url else { return nil }
        if text.hasPrefix("http://web.archive.org/") { text = "https://" + text.dropFirst("http://".count) }
        guard let url = URL(string: text) else { return nil }
        return ArchiveSnapshot(url: url, timestamp: closest.timestamp.flatMap { timestampParser.date(from: $0) })
    }

    nonisolated(unsafe) static let timestampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd"
        return f
    }()

    nonisolated(unsafe) static let timestampParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMddHHmmss"
        return f
    }()
}

/// The Wayback Machine over URLSession.
public struct WaybackArchive: ArchiveLookup {
    public init() {}

    public func snapshot(of url: String, near date: Date?) async throws -> ArchiveSnapshot? {
        let (data, response) = try await URLSession.shared.data(for: WaybackAvailability.request(for: url, near: date))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try WaybackAvailability.parse(data)
    }
}
