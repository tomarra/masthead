import Foundation
import SiteKit
import Testing
@testable import PreviewKit

/// The M1 gate: every existing post previews cleanly. For every post in SiteKit's fixture copy of
/// `_posts/`, the preview must show the same title, date, read time and text as tomarra.com does
/// (Fixtures/live-posts.json, from scripts/record-live-posts.py).
@Suite("Every post previews like the live site")
struct LivePreviewTests {
    struct Live: Decodable, Sendable {
        let title: String
        let date: String
        let minutes: String
        let content: String
    }

    struct Fixture: CustomTestStringConvertible, Sendable {
        let filename: String
        let text: String
        var testDescription: String { filename }
    }

    /// SiteKit's fixtures, read from the source tree; resources can't be shared across packages.
    /// The iOS simulator can read host paths, so this works there too.
    static let postsDirectory = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "SiteKit/Tests/Fixtures/_posts")

    static let fixtures: [Fixture] = {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: postsDirectory.path())) ?? []
        return names.filter { $0.hasSuffix(".md") }.sorted().map {
            Fixture(filename: $0, text: try! String(contentsOf: postsDirectory.appending(path: $0), encoding: .utf8))
        }
    }()

    static let live: [String: Live] = {
        let url = Bundle.module.url(forResource: "live-posts", withExtension: "json", subdirectory: "Fixtures")!
        return try! JSONDecoder().decode([String: Live].self, from: Data(contentsOf: url))
    }()

    @Test("Fixtures cover every live post")
    func coverage() {
        #expect(Self.fixtures.count >= 78)
        #expect(Self.fixtures.count == Self.live.count)
    }

    @Test("Preview matches the live page", arguments: fixtures)
    func matchesLive(_ fixture: Fixture) throws {
        let post = try Post(parsing: fixture.text)
        let page = PostPage(post: post, filename: fixture.filename)
        let permalink = try #require(post.permalink(filename: fixture.filename))
        let live = try #require(Self.live[permalink], "no live page for \(permalink)")

        #expect(Self.normalize(live.title) == Self.normalize((post.layout == .linkPost ? "🔗 " : "") + (post.title ?? "")))
        #expect(page.longDate == live.date)

        // The read time uses the word count of the rendered HTML, which differs a little between
        // kramdown and swift-markdown; within a minute is the same to a reader.
        let liveMinutes = try #require(Int(live.minutes.split(separator: " ").first ?? ""))
        #expect(abs(page.readMinutes - liveMinutes) <= 1, "preview \(page.readMinutes), live \(liveMinutes)")

        let ours = Self.normalize(Self.visibleText(page.contentHTML))
        let theirs = Self.normalize(live.content)
        #expect(ours == theirs, "\(Self.firstDifference(ours, theirs))")
    }

    @Test("Every rendered post is clean HTML: no leftover markdown or Liquid", arguments: fixtures)
    func noArtifacts(_ fixture: Fixture) throws {
        let html = PostPage(post: try Post(parsing: fixture.text), filename: fixture.filename).contentHTML
        let text = Self.visibleText(html)
        #expect(!html.contains("{{") && !html.contains("{%"))
        #expect(!text.contains("]("), "unrendered link")
        #expect(!text.contains("**"), "unrendered bold")
        #expect(!html.contains("masthead-liquid"), "no post needs a Liquid placeholder")
    }

    // MARK: Text helpers

    /// What a reader sees: tags dropped (script and style contents too), entities decoded.
    static func visibleText(_ html: String) -> String {
        let stripped = html
            .replacing(/(?is)<(script|style)\b.*?<\/\1>/, with: "")
            .replacing(/(?s)<!--.*?-->/, with: "")
            .replacing(/(?s)<[^>]+>/, with: "")
        return decodeEntities(stripped)
    }

    static func decodeEntities(_ text: String) -> String {
        text.replacing(/&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);/) { match in
            let name = String(match.output.1)
            if name.hasPrefix("#x"), let v = UInt32(name.dropFirst(2), radix: 16), let s = Unicode.Scalar(v) { return String(s) }
            if name.hasPrefix("#"), let v = UInt32(name.dropFirst()), let s = Unicode.Scalar(v) { return String(s) }
            return ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "hellip": "…",
                    "mdash": "—", "ndash": "–", "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“"][name] ?? String(match.output.0)
        }
    }

    /// Whitespace collapsed. Quote and dash styles are compared as-is: the preview should match them.
    static func normalize(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func firstDifference(_ a: String, _ b: String) -> String {
        let a = Array(a), b = Array(b)
        let i = zip(a, b).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(a.count, b.count)
        let context = { (s: [Character]) in String(s[max(0, i - 40)..<min(s.count, i + 60)]) }
        return "at \(i):\n  preview «\(context(a))»\n  live    «\(context(b))»"
    }
}
