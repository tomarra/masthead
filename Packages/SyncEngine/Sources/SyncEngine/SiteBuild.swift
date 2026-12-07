import Foundation

/// What the live site's `build.json` says: the commit it was built from and when. The deploy
/// workflow writes it, so "is this merge live?" is a question about the site, not about which
/// workflow run shipped it (Pages cancels a queued deploy when a newer push arrives).
public struct SiteBuild: Hashable, Sendable {
    /// Where the stamp lives on the site.
    public static let path = "build.json"

    public let sha: String
    public let builtAt: Date?

    public init(sha: String, builtAt: Date? = nil) {
        self.sha = sha
        self.builtAt = builtAt
    }

    /// `{"sha":"<40 hex>","built_at":"2026-12-06T18:06:14Z"}`; nil for anything else, such as the
    /// site's 404 page before the stamp exists.
    public static func parse(_ data: Data) -> SiteBuild? {
        struct Stamp: Decodable { let sha: String; let built_at: String? }
        guard let stamp = try? JSONDecoder().decode(Stamp.self, from: data),
              stamp.sha.count == 40, stamp.sha.allSatisfy(\.isHexDigit)
        else { return nil }
        return SiteBuild(sha: stamp.sha, builtAt: stamp.built_at.flatMap { try? Date($0, strategy: .iso8601) })
    }
}

/// Reads the live site's build stamp. `URLSessionSiteBuild` in the app; a fake in tests.
public protocol SiteBuildSource: Sendable {
    /// The stamp the site serves now, or nil when there's none or it can't be read.
    func currentBuild() async -> SiteBuild?
}
