import Foundation
import GitHubKit
import Testing
@testable import SyncEngine

struct SiteAssetTests {
    @Test func replacementUsesPRAndStaleScanIsRejected() async throws {
        let remote = InMemoryGitHub(main: ["assets/Tom_Arra_Resume.pdf": "%PDF-old"])
        let chores = SiteChores(remote: remote)
        let head = try #require(remote.head("main"))
        let file = FileAddition(path: "assets/Tom_Arra_Resume.pdf", contents: Data("%PDF-new".utf8))
        let applied = try await chores.applyAssets(additions: [file], deletions: [], expectedHead: head)
        #expect(remote.files(on: "main")[file.path] == "%PDF-old")
        #expect(remote.files(on: applied.pullRequest.headRef)[file.path] == "%PDF-new")
        await #expect(throws: ReviewedEditProblem.self) {
            try await chores.applyAssets(additions: [file], deletions: [], expectedHead: head)
        }
    }
    @Test func pathsCannotEscapeAndResumeCannotBeDeleted() async throws {
        #expect(!SiteChores.allowedAssetPath("images/posts/../../_config.yml"))
        #expect(!SiteChores.allowedAssetPath("images/posts/nested/a.webp"))
        #expect(SiteChores.allowedAssetPath("images/posts/a.webp"))
        let remote = InMemoryGitHub()
        await #expect(throws: SiteChores.AssetProblem.self) {
            try await SiteChores(remote: remote).applyAssets(additions: [], deletions: ["assets/Tom_Arra_Resume.pdf"], expectedHead: "old")
        }
        #expect(remote.calls.isEmpty)
    }
}

extension SiteAssetTests {
    @Test func referenceScanIncludesPagesConfigurationAndStyles() async throws {
        let source = InventorySource(files: [
            "_posts/a.md": "hero.webp", "_pages/about.md": "page.webp",
            "_config.yml": "config.webp", "_sass/site.scss": "style.webp",
            "images/posts/hero.webp": "", "images/posts/page.webp": "",
            "images/posts/config.webp": "", "images/posts/style.webp": "", "images/posts/unused.webp": ""
        ])
        let inventory = try await SiteAssetInventory.load(source: source, head: "snapshot")
        #expect(inventory.images.count == 5)
        #expect(inventory.referenced.count == 4)
        #expect(!inventory.referenced.contains("images/posts/unused.webp"))
        await #expect(throws: GitHubError.self) {
            try await SiteAssetInventory.load(source: InventorySource(files: source.files, missingBlob: "_pages/about.md"), head: "snapshot")
        }
    }
}

private struct InventorySource: PostSource {
    var files: [String: String]
    var missingBlob: String? = nil
    func tree(ref: String, path: String) async throws -> Tree? {
        let prefix = path.isEmpty ? "" : path + "/"
        var entries: [String: TreeEntry] = [:]
        for file in files.keys where file.hasPrefix(prefix) {
            let remainder = String(file.dropFirst(prefix.count))
            let parts = remainder.split(separator: "/", maxSplits: 1)
            guard let name = parts.first.map(String.init) else { continue }
            let child = prefix + name
            entries[child] = TreeEntry(name: name, path: child, type: parts.count == 1 ? "blob" : "tree", oid: child)
        }
        return Tree(oid: path, entries: Array(entries.values))
    }
    func blobs(oids: [String], batchSize: Int) async throws -> [String: Blob] {
        Dictionary(uniqueKeysWithValues: oids.filter { $0 != missingBlob }.compactMap { oid in
            files[oid].map { (oid, Blob(oid: oid, byteSize: $0.utf8.count, text: $0)) }
        })
    }
}
