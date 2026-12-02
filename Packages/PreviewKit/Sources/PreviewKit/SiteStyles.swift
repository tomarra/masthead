import Foundation

/// The live site's compiled CSS. The site inlines its SCSS into a `<style>` in every page's head,
/// so this reads it from the home page and keeps a copy, refreshed weekly.
public struct SiteStyles: Codable, Hashable, Sendable {
    public let css: String
    /// Stylesheet links from the page head, such as Google Fonts.
    public let fontStylesheets: [String]
    public let fetchedAt: Date

    public init(css: String, fontStylesheets: [String], fetchedAt: Date) {
        self.css = css
        self.fontStylesheets = fontStylesheets
        self.fetchedAt = fetchedAt
    }

    /// Used until the first download succeeds: readable, not the site's look.
    public static let fallback = SiteStyles(
        css: """
        body { font: 18px/1.6 -apple-system, system-ui, sans-serif; margin: 0; color: #0c101a; }
        .container { max-width: 760px; margin: 0 auto; padding: 0 20px; }
        .post__title { font-size: 2.2em; line-height: 1.2; margin: 1em 0 .2em; }
        .post__meta { color: #6a6d76; font-size: .9em; margin-bottom: 1.5em; }
        img { max-width: 100%; height: auto; }
        .post__tag { display: inline-block; margin-right: .5em; color: #533feb; }
        .dark-mode body { background: #0c101a; color: #f0f0f0; }
        """,
        fontStylesheets: [],
        fetchedAt: .distantPast
    )

    public static let refreshInterval: TimeInterval = 7 * 24 * 60 * 60

    public func isStale(now: Date = .now) -> Bool {
        now.timeIntervalSince(fetchedAt) > Self.refreshInterval
    }

    /// Pulls the `<style>` blocks and stylesheet links out of a page's `<head>`.
    public static func extract(fromPage html: String, fetchedAt: Date = .now) -> SiteStyles? {
        let head = html.range(of: "</head>", options: .caseInsensitive).map { String(html[..<$0.lowerBound]) } ?? html
        let blocks = head.matches(of: /(?s)<style[^>]*>(.*?)<\/style>/).map { String($0.output.1) }
        guard !blocks.isEmpty else { return nil }
        let links = head.matches(of: /(?s)<link\b[^>]*>/).compactMap { match -> String? in
            let tag = String(match.output)
            guard tag.contains("stylesheet"), let href = tag.firstMatch(of: /href="([^"]+)"/)?.output.1 else { return nil }
            return String(href)
        }
        return SiteStyles(
            css: blocks.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
            fontStylesheets: links,
            fetchedAt: fetchedAt
        )
    }
}

/// Loads, caches and refreshes `SiteStyles`.
public struct SiteStylesStore: Sendable {
    public let cacheURL: URL
    public let pageURL: URL
    let load: @Sendable (URL) async throws -> Data

    public init(
        cacheURL: URL = URL.cachesDirectory.appending(path: "Masthead/site-styles.json"),
        pageURL: URL = URL(string: "https://tomarra.com/")!,
        load: @escaping @Sendable (URL) async throws -> Data = { try await URLSession.shared.data(from: $0).0 }
    ) {
        self.cacheURL = cacheURL
        self.pageURL = pageURL
        self.load = load
    }

    /// The cached styles, or the fallback.
    public func cached() -> SiteStyles {
        guard let data = try? Data(contentsOf: cacheURL),
              let styles = try? JSONDecoder().decode(SiteStyles.self, from: data)
        else { return .fallback }
        return styles
    }

    /// Downloads fresh styles when the cache is a week old (or `force`), keeping the old ones on failure.
    public func refreshed(force: Bool = false, now: Date = .now) async -> SiteStyles {
        let current = cached()
        guard force || current.isStale(now: now) else { return current }
        do {
            let page = String(decoding: try await load(pageURL), as: UTF8.self)
            guard let styles = SiteStyles.extract(fromPage: page, fetchedAt: now) else { return current }
            try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(styles).write(to: cacheURL, options: .atomic)
            return styles
        } catch {
            return current
        }
    }
}
