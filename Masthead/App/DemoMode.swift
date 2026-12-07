#if DEBUG
import Foundation
import GitHubKit
import SiteKit
import SyncEngine

/// Debug builds only: `MASTHEAD_DEMO_POSTS=/path/to/_posts` skips sign-in and reads posts from that
/// folder instead of GitHub. For screenshots, previews and UI checks without a token, for example:
///
///     SIMCTL_CHILD_MASTHEAD_DEMO_POSTS=$PWD/Packages/SiteKit/Tests/Fixtures/_posts \
///       xcrun simctl launch booted com.tomarra.masthead
///
/// `MASTHEAD_DEMO_OPEN=<slug>` opens that post, and `MASTHEAD_DEMO_PANE=preview` starts on the preview.
/// `MASTHEAD_DEMO_DRAFT=<slug>` opens that post as a new draft. `MASTHEAD_DEMO_SECTION=link-health` starts on
/// Link health, with a sample report.
/// Drafts sync to an in-memory GitHub that starts empty each launch. Site › Dictionary edits
/// `cspell.json` beside that folder (the SiteKit fixtures have one) on another in-memory GitHub.
enum DemoMode {
    static var openSlug: String? { ProcessInfo.processInfo.environment["MASTHEAD_DEMO_OPEN"] }
    /// `MASTHEAD_DEMO_DRAFT=<slug>` starts a draft from that post's text and opens it.
    static var draftSlug: String? { ProcessInfo.processInfo.environment["MASTHEAD_DEMO_DRAFT"] }
    /// `MASTHEAD_DEMO_SECTION=link-health` starts on Link health.
    static var startsOnLinkHealth: Bool { ProcessInfo.processInfo.environment["MASTHEAD_DEMO_SECTION"] == "link-health" }
    static var startsOnPreview: Bool { ProcessInfo.processInfo.environment["MASTHEAD_DEMO_PANE"] == "preview" }

    static var postsDirectory: URL? {
        ProcessInfo.processInfo.environment["MASTHEAD_DEMO_POSTS"].map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    @MainActor
    static func library() -> Library? {
        guard let directory = postsDirectory else { return nil }
        let scratch = URL.temporaryDirectory.appending(path: "masthead-demo-\(UUID().uuidString)")
        return Library(
            source: LocalPostSource(directory: directory),
            cache: BlobCache(directory: scratch.appending(path: "blobs")),
            store: PostIndexStore(url: scratch.appending(path: "index.json"))
        )
    }
}

extension DemoMode {
    /// Demo drafts sync to an in-memory GitHub, so the editor shows real sync states. Both start empty
    /// each launch.
    @MainActor
    static func drafts() -> Drafts {
        let scratch = URL.temporaryDirectory.appending(path: "masthead-demo-drafts-\(UUID().uuidString)")
        return Drafts(store: DraftStore(directory: scratch), remote: InMemoryGitHub(), idleDelay: .seconds(5), live: nil, build: nil)
    }
}

extension DemoMode {
    /// Site maintenance on an in-memory GitHub whose `main` has the `cspell.json` next to the demo posts.
    @MainActor
    static func site() -> SiteMaintenance {
        var files: [String: String] = [:]
        if let directory = postsDirectory,
           let text = try? String(contentsOf: directory.deletingLastPathComponent().appending(path: "cspell.json"), encoding: .utf8) {
            files[CSpellDictionary.path] = text
        }
        return SiteMaintenance(remote: InMemoryGitHub(main: files))
    }

    /// Demo Link health: an in-memory GitHub whose `main` holds the demo posts and the site's
    /// `.lycheeignore`, with one "Link Checker Report" naming links in two of those posts (when present).
    @MainActor
    static func linkHealth() -> LinkHealth {
        guard let directory = postsDirectory else { return LinkHealth(remote: nil) }
        var files: [String: String] = [".lycheeignore": ".*%7B%7B.*\n.*localhost.*\n.*twitter\\.com.*\n"]
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path())) ?? []
        for name in names where name.hasSuffix(".md") {
            files["_posts/\(name)"] = try? String(contentsOf: directory.appending(path: name), encoding: .utf8)
        }
        let github = InMemoryGitHub(main: files)
        github.addIssue(GitHubIssue(
            number: 101, title: LinkCheckReport.issueTitle,
            htmlURL: URL(string: "https://github.com/\(Site.owner)/\(Site.repo)/issues/101")!,
            body: """
            ## Errors per input

            ### Errors in _posts/2014-09-25-Nokia-Portable-Wireless-Speker-Review.md

            * [404] <http://www.microsoft.com/en/mobile/accessory/md-12/> (at 37:28) | Rejected status code: Not Found

            ### Errors in _posts/2025-01-29-DeepSeek-OpenAI.md

            * [410] <https://www.theverge.com/news/601195/openai-evidence-deepseek-distillation-ai-data> (at 4:11) | Rejected status code: Gone

            ### Timeouts in _posts/2011-06-22-GitHub-for-Mac.md

            * [TIMEOUT] <https://github.com/apps/desktop> (at 10:17) | Request timed out
            * [ERR] <https://www.git-tower.com/> (at 12:9) | Network error: too many redirects
            """,
            createdAt: Calendar.current.date(byAdding: .day, value: -3, to: .now) ?? .now,
            labels: ["report", LinkCheckReport.issueLabel]))
        return LinkHealth(remote: github, archive: WaybackArchive(), live: nil)
    }
}

/// A `_posts` folder on disk, presented as the GitHub tree and blobs.
struct LocalPostSource: PostSource {
    let directory: URL

    private func files() -> [(path: String, text: String, oid: String)] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path())) ?? []
        return names.sorted().compactMap { name in
            guard let text = try? String(contentsOf: directory.appending(path: name), encoding: .utf8) else { return nil }
            return ("_posts/\(name)", text, Self.oid(text))
        }
    }

    func tree(ref: String, path: String) async throws -> Tree? {
        // Say so when the folder can't be read (a sandboxed build can't see most folders), rather
        // than showing an empty site.
        guard (try? FileManager.default.contentsOfDirectory(atPath: directory.path())) != nil else {
            throw CocoaError(.fileReadNoPermission, userInfo: [NSFilePathErrorKey: directory.path()])
        }
        let files = files()
        let entries = files.map { TreeEntry(name: String($0.path.dropFirst(7)), path: $0.path, type: "blob", oid: $0.oid) }
        return Tree(oid: Self.oid(entries.map(\.oid).joined()), entries: entries)
    }

    func blobs(oids: [String], batchSize: Int) async throws -> [String: Blob] {
        let wanted = Set(oids)
        var result: [String: Blob] = [:]
        for file in files() where wanted.contains(file.oid) {
            result[file.oid] = Blob(oid: file.oid, byteSize: file.text.utf8.count, text: file.text)
        }
        return result
    }

    /// A stable stand-in for a git oid: 40 hex characters from FNV-1a.
    static func oid(_ text: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
        return String(repeating: "0", count: 24) + String(h, radix: 16).leftPadded(to: 16)
    }
}

private extension String {
    func leftPadded(to length: Int) -> String {
        String(repeating: "0", count: max(0, length - count)) + self
    }
}
#endif
