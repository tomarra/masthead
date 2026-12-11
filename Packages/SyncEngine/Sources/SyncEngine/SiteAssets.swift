import Foundation
import GitHubKit
import SiteKit

public struct SiteAssetInventory: Sendable {
    public var head: String
    public var images: [TreeEntry]
    public var referenced: Set<String>

    /// Read all textual site sources at one immutable commit. Missing reads abort the scan.
    public static func load(source: any PostSource, head: String) async throws -> Self {
        var images: [TreeEntry] = []
        var textFiles: [TreeEntry] = []
        var folders = [""]
        let extensions: Set<String> = ["md", "markdown", "html", "yml", "yaml", "scss", "css", "js", "json", "xml", "liquid"]
        while let folder = folders.popLast() {
            guard let tree = try await source.tree(ref: head, path: folder) else { throw GitHubError.notFound }
            for entry in tree.entries {
                if entry.type == "tree" { folders.append(entry.path) }
                else if entry.path.hasPrefix("images/posts/") { images.append(entry) }
                else if extensions.contains((entry.name as NSString).pathExtension.lowercased()) { textFiles.append(entry) }
            }
        }
        let blobs = try await source.blobs(oids: Array(Set(textFiles.map(\.oid))), batchSize: 50)
        var texts: [String] = []
        for file in textFiles {
            guard let text = blobs[file.oid]?.text else { throw GitHubError.unexpectedResponse("Could not scan \(file.path)") }
            // Decode valid %XX runs without letting an unrelated '%' (e.g. CSS 100% or Liquid {%) fail the whole file.
            let decoded = text.replacing(/(?:%[0-9A-Fa-f]{2})+/) { String($0.output).removingPercentEncoding ?? String($0.output) }
            texts.append(decoded)
        }
        let referenced = Set(images.filter { image in texts.contains { $0.contains(image.name) } }.map(\.path))
        return Self(head: head, images: images.sorted { $0.path < $1.path }, referenced: referenced)
    }
}

extension SiteChores {
    /// Binary replacement or explicit cleanup based on a fully reviewed immutable head.
    public func applyAssets(additions: [FileAddition], deletions: [String], expectedHead: String) async throws -> Applied {
        let paths = additions.map(\.path) + deletions
        guard !paths.isEmpty, Set(paths).count == paths.count,
              additions.allSatisfy({ Self.allowedAssetPath($0.path) }),
              deletions.allSatisfy(Self.allowedDeletionPath) else { throw AssetProblem.invalidPath }
        for addition in additions {
            guard !addition.contents.isEmpty, addition.contents.count <= 20_000_000 else { throw AssetProblem.invalidData }
            if addition.path.hasSuffix(".webp") {
                guard addition.contents.prefix(4) == Data("RIFF".utf8), addition.contents.dropFirst(8).prefix(4) == Data("WEBP".utf8) else { throw AssetProblem.invalidData }
            } else if !addition.contents.starts(with: Data("%PDF-".utf8)) { throw AssetProblem.invalidData }
        }
        let open = try await openPullRequest()
        let head = try await remote.branchHead(open?.headRef ?? base)
        guard head == expectedHead else { throw ReviewedEditProblem.changed }
        let branch: String
        if let open { branch = open.headRef } else { branch = try await createBranch(from: head) }
        let commit = try await remote.commit(to: branch, expectedHeadOid: head, headline: "Update site assets", body: nil,
                                             additions: additions, deletions: deletions)
        let title = "chore: update site assets"
        let pr: PullRequest
        if let open {
            if open.title != title, open.title != Self.combinedTitle {
                pr = try await remote.updatePullRequest(number: open.number, title: Self.combinedTitle)
            } else {
                pr = open
            }
        } else {
            do {
                pr = try await remote.openPullRequest(title: title, head: branch, base: base, body: Self.pullRequestBody, draft: false)
            } catch GitHubError.pullRequestExists {
                guard let existing = try await remote.openPullRequests(base: base).first(where: { $0.headRef == branch }) else {
                    throw GitHubError.pullRequestExists
                }
                pr = existing
            }
        }
        return Applied(pullRequest: pr, commit: commit.oid)
    }

    public static func allowedAssetPath(_ path: String) -> Bool {
        if path == "assets/Tom_Arra_Resume.pdf" || path == "images/headshot.webp" { return true }
        return allowedPostImagePath(path, requireWebP: true)
    }

    public static func allowedDeletionPath(_ path: String) -> Bool {
        allowedPostImagePath(path, requireWebP: false)
    }

    private static func allowedPostImagePath(_ path: String, requireWebP: Bool) -> Bool {
        guard path.hasPrefix("images/posts/") else { return false }
        if requireWebP, !path.hasSuffix(".webp") { return false }
        let name = String(path.dropFirst("images/posts/".count))
        return !name.isEmpty && !name.contains("/") && !name.contains("\\") && !name.hasPrefix(".") && name != ".."
    }

    public enum AssetProblem: Error, LocalizedError {
        case invalidPath, invalidData
        public var errorDescription: String? {
            switch self {
            case .invalidPath: "Choose a supported site asset path."
            case .invalidData: "Choose a valid WebP image or PDF up to 20 MB."
            }
        }
    }
}
